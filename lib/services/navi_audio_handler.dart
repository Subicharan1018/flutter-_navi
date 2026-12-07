// ignore_for_file: deprecated_member_use, experimental_member_use

import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import '../models/song.dart';
import 'subsonic_service.dart';

import 'transcoding_service.dart';
import 'cache_settings_service.dart';
import 'play_cache.dart';
import 'fast_start.dart';
import 'seamless_swap.dart';
import 'head_start_source.dart';
import '../features/local_library/logic/local_models.dart' show isLocalSongId;
import '../providers/settings_provider.dart';
import '../features/local_library/logic/local_index.dart'; // also pendingLocalCoverId
import '../player/audio_quality.dart';
import '../offline_service.dart';
import 'shuffle_algorithms.dart';
import 'shuffle_bag.dart';
import 'playback_tuning.dart';
import 'playback_identity_log.dart';
import '../utils/async_lock.dart';
import 'player_volume.dart';
import '../core/hive_boxes.dart';
import '../features/equalizer/data/platform_eq_engine.dart';
import '../features/equalizer/logic/equalizer_service.dart';
import 'auto/browse_tree.dart';
import 'auto/car_browser.dart';
import 'open_intent.dart';
import '../utils/platform_utils.dart';

// ---------------------------------------------------------------------------
// AudioHandler
// ---------------------------------------------------------------------------

class NaviAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final AudioPlayer player;

  /// Replaced when the signed-in credentials change (audioHandlerProvider).
  /// The handler is created in main() before sign-in, so a final field pinned
  /// it to an empty-password service and stream URLs failed until restart.
  SubsonicService subsonicService;

  final TranscodingService _transcodingService;
  List<Song> _currentQueue = [];
  List<Song> _unshuffledQueue = [];
  ConcatenatingAudioSource? _playlist;
  int _playlistOffset = 0;

  static const int _recencyWindow = 20;
  final LinkedHashSet<String> _recentlyPlayedIds = LinkedHashSet<String>();



  /// True on desktop (Linux, Windows, macOS) — ConcatenatingAudioSource is not
  /// supported by just_audio_media_kit 2.1.0 in its platform-channel message form.
  static bool get _isDesktopBridge =>
      !kIsWeb &&
      (Platform.isLinux || Platform.isWindows || Platform.isMacOS) &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  /// Public getter for player_provider to coordinate completion advancement
  static bool get isDesktopBridge => _isDesktopBridge;

  /// The notification / lock screen seek bar, headset and car seek commands and the
  /// app's own seek bar all end here. audio_service's default does nothing, so
  /// without this override seeking silently failed on every phone.
  @override
  Future<void> seek(Duration position) {
    // A swap to the full copy in progress would land at the old position.
    if (_swapGen != 0) _fastGen++;
    return player.seek(position);
  }

  /// Streams play straight from the URL: on the desktop bridge (no caching
  /// source) and in a browser (LockCachingAudioSource needs a local proxy that
  /// the web can't run; the browser's own HTTP cache does the job).
  static bool get _plainUriSource => kIsWeb || _isDesktopBridge;

  // ── Desktop single-source bridge state ───────────────────────────────────────
  int _desktopIndex = 0;
  int _desktopTargetIndex = 0;
  int _desktopLoadGeneration = 0;
  StreamSubscription<PlayerState>? _desktopCompletionSub;

  /// Holds all long-lived stream subscriptions so dispose() can cancel them.
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  // MEM-OPT: Cache the offline-path lookup so desktop doesn't re-stat the
  // filesystem on every track skip. Invalidated when the queue changes.
  Map<String, String?>? _offlinePathsCache;
  int _offlinePathsQueueLength = 0;

  /// Mutex: true while setAudioSource() is in progress on desktop.
  /// Prevents the dual-completion-listener race (Bug 1 + Bug 3).
  bool _desktopLoading = false;

  /// Timer to detect stuck playback in loading or buffering state.
  Timer? _stuckTimer;

  /// The equalizer. Unsupported (no engine) on web, and when a test injects
  /// its own [AudioPlayer].
  late final EqualizerService equalizer;

  /// Looks up a song's loudness tags in the local library mirror, for queue
  /// entries that were built without them. Set by audioHandlerProvider.
  Future<Song?> Function(String id)? gainLookup;

  /// Loudness found after the fact, by song id; a null value means "asked,
  /// and the song has none".
  final Map<String, Song?> _foundGains = {};
  final Set<String> _findingGains = {};

  // ── ReplayGain / crossfade / speed ──────────────────────────────────────────
  ReplayGainMode _replayGainMode = ReplayGainMode.off;
  LoudnessLevel _loudness = LoudnessLevel.normal;
  int _fadeSeconds = 0;
  double _replayVolume = 1.0;
  double _fadeFactor = 1.0;
  bool _fadeInActive = false;
  double _speed = 1.0;
  double _appliedSpeed = 1.0;
  double _appliedVolume = 1.0;
  Song? _tunedSong;
  StreamSubscription<Duration>? _fadeSub;

  // ── Fast start and skip settling ────────────────────────────────────────────
  /// "Fast start" setting (set by the player provider; off until it says so).
  bool fastStartEnabled = false;

  /// The song playing from its low-rate copy right now, until the swap.
  String? _fastSongId;
  int _fastGen = 0;

  /// Sources built from the low-rate copy; they must never outlive the song's
  /// first seconds in the queue (see [_restoreLowChildren]).
  final List<AudioSource> _lowChildren = [];

  /// Set while the queue is edited behind the player's back, so the transient
  /// index changes are not mistaken for track changes.
  bool _surgery = false;

  /// True while the swap to the full copy briefly silences the player.
  bool _muteForSwap = false;

  /// Debounces skips; only the song the listener rests on is opened.
  late final SkipCoordinator _skips;
  bool _explicitJump = false;

  /// The song a skip or tap is on its way to, held as the song itself, not as a
  /// position: the queue can be reordered, shuffled or trimmed before it is
  /// opened, and an index kept from before then names another song (the screen
  /// showed one song while a different one played). [_targetHint] is where it
  /// was last seen.
  Song? _target;
  int _targetHint = 0;

  /// One change to the queue and the player's sources at a time. The sources the
  /// player holds are always `queue[_playlistOffset ..< _playlistOffset + n]`,
  /// and a change is two or more platform calls; two interleaved changes left
  /// that rule broken, so every later song played under another song's name.
  /// Not re-entrant: bodies call only the `...Unlocked` methods, and never
  /// await `player.play()` (see [_resume]).
  final AsyncLock _sources = AsyncLock();

  /// Writes down any time the song heard and the song shown differ.
  final PlaybackIdentityLog identityLog = PlaybackIdentityLog();

  /// The song the app's own screens show (set by the player provider).
  String? Function()? uiSongId;
  Timer? _identityTimer;

  Timer? _warmTimer;
  final FirstAudioProbe _probe = FirstAudioProbe();
  StreamSubscription<Duration>? _probeSub;

  NaviAudioHandler(
    this.subsonicService, {
    AudioPlayer? player,
    TranscodingService? transcodingService,
    EqualizerService? equalizer,
    Duration skipSettle = kSkipSettle,
  }) : player =
           player ??
           AudioPlayer(
             // Lossless over a shared home uplink: read far ahead (up to 2 min,
             // ~15–20 MB of FLAC) so short congestion never reaches the ears.
             // Time wins over ExoPlayer's default byte cap, which would
             // otherwise stop a FLAC buffer at ~13 MB.
             audioLoadConfiguration: const AudioLoadConfiguration(
               androidLoadControl: AndroidLoadControl(
                 minBufferDuration: Duration(seconds: 50),
                 maxBufferDuration: Duration(seconds: 120),
                 bufferForPlaybackDuration: Duration(milliseconds: 1500),
                 bufferForPlaybackAfterRebufferDuration: Duration(seconds: 3),
                 prioritizeTimeOverSizeThresholds: true,
               ),
               darwinLoadControl: DarwinLoadControl(
                 preferredForwardBufferDuration: Duration(seconds: 120),
               ),
             ),
           ),
       _transcodingService = transcodingService ?? TranscodingService() {
    this.equalizer = equalizer ??
        EqualizerService(player == null ? platformEqEngine(this.player) : null);
    this.equalizer.onApplied = _applyVolume;
    this.equalizer.load();
    _skips = SkipCoordinator(
      load: _settleLoad,
      settle: skipSettle,
      settleFor: _settleFor,
      onError: (e, _) {
        debugPrint('⚠️ [NaviAudioHandler] skip load failed: $e');
        _desktopLoading = false;
      },
    );
    _listenToPlayerEvents();
    _subscriptions.add(mediaItem.listen(_onMediaItemChanged));

    _subscriptions.add(this.player.currentIndexStream.listen((index) {
      // On desktop we manage index ourselves — ignore just_audio's index stream
      if (!_isDesktopBridge && index != null && !_surgery) {
        final globalIndex = _playlistOffset + index;
        if (globalIndex < _currentQueue.length) {
          _trackRecentlyPlayed(_currentQueue[globalIndex].id);
          _scheduleWarm(globalIndex);
        }
        // A gapless advance changes the position without changing
        // playerState, and the notification interpolates elapsed time from
        // the last broadcast: without this it kept counting from the previous
        // song (a 4-minute song then a 3-minute one showed "3:00 of 3:00").
        // Deferred a microtask so it runs after just_audio has reset position.
        scheduleMicrotask(() {
          try {
            _broadcastState();
          } on UnimplementedError {
            // Test doubles of AudioPlayer that only stub queue behaviour.
          }
        });
      }
    }));

    _subscriptions.add(this.player.playbackEventStream.listen(
      (event) {},
      onError: (Object e, StackTrace stackTrace) {
        debugPrint('❌ [NaviAudioHandler] Stream error: $e');
        if (e is PlayerException) {
          debugPrint('   Code: ${e.code}  Message: ${e.message}');
          // Trigger immediate recovery on playback exceptions.
          _recoverStuckPlayer();
        }
      },
    ));

    _subscriptions.add(this.player.playerStateStream.listen(
      (state) {
        if (state.processingState == ProcessingState.completed) {
          debugPrint('ℹ️ [NaviAudioHandler] Processing state: completed');
          // Desktop advances (or stops) in its own completion listener.
          if (!_isDesktopBridge && _atQueueEnd()) unawaited(_stopAtQueueEnd());
        }

        final isStuckState = state.playing &&
            (state.processingState == ProcessingState.loading ||
             state.processingState == ProcessingState.buffering);

        if (isStuckState) {
          if (_stuckTimer == null) {
            debugPrint('⏳ [NaviAudioHandler] Player entered buffering/loading. Starting 45s stuck timer.');
            _stuckTimer = Timer(const Duration(seconds: 45), () async {
              _stuckTimer = null;
              final currentState = this.player.playerState;
              final stillStuck = currentState.playing &&
                  (currentState.processingState == ProcessingState.loading ||
                   currentState.processingState == ProcessingState.buffering);
              if (stillStuck) {
                await _recoverStuckPlayer();
              }
            });
          }
        } else {
          if (_stuckTimer != null) {
            debugPrint('✅ [NaviAudioHandler] Player left buffering/loading. Stuck timer cleared.');
            _stuckTimer!.cancel();
            _stuckTimer = null;
          }
        }
      },
      onError: (Object e, StackTrace st) {
        debugPrint('❌ [NaviAudioHandler] Player state error: $e');
      },
    ));
  }

  void _listenToPlayerEvents() {
    // Broadcast state only on discrete player state changes (play/pause,
    // processingState). audio_service interpolates seekbar position between
    // updates, so we don't need to push on every position tick (~5/s).
    // Previously this subscribed to playbackEventStream which fires on
    // position updates and caused _broadcastState() to run 5+ times/second.
    _subscriptions.add(player.playerStateStream.listen((_) {
      _broadcastState();
    }));

    // Sync current media item when sequence or index changes
    // (non-desktop only — on desktop we push MediaItem manually via _emitDesktopMediaItem)
    if (!_isDesktopBridge) {
      _subscriptions.add(player.sequenceStateStream.listen((sequenceState) {
        if (sequenceState.currentSource == null || _surgery) return;
        final source = sequenceState.currentSource!;
        if (source.tag is MediaItem) {
          _publishMediaItem(source.tag as MediaItem);
        }
        _publishCarQueue();
        _scheduleIdentityCheck();
      }));
    }
  }

  // ── Heard == shown ─────────────────────────────────────────────────────────

  /// The id of the song in the player itself, read from its loaded sources
  /// rather than from the queue. Null when nothing is loaded.
  String? get _heardSongId {
    try {
      Object? tag;
      if (_isDesktopBridge) {
        final source = player.audioSource;
        tag = source is IndexedAudioSource ? source.tag : null;
      } else {
        final i = player.currentIndex;
        final pl = _playlist;
        if (pl == null || i == null || i < 0 || i >= pl.children.length) return null;
        tag = pl.children[i].sequence.firstOrNull?.tag;
      }
      return tag is MediaItem ? tag.id : null;
    } catch (_) {
      return null; // test doubles that stub only part of the player
    }
  }

  /// Compares once everything has been quiet for a moment: while a skip or an
  /// edit is under way the two are expected to differ.
  void _scheduleIdentityCheck() {
    _identityTimer?.cancel();
    _identityTimer = Timer(const Duration(seconds: 2), checkIdentity);
  }

  /// True when the song heard differs from the one shown; logged with the
  /// recent operations (see [PlaybackIdentityLog]).
  bool checkIdentity() {
    if (_skips.isBusy || _target != null || _sources.isLocked || _surgery) {
      _scheduleIdentityCheck();
      return false;
    }
    final index = currentIndex;
    final heard = _heardSongId;
    String? onScreen;
    try {
      onScreen = uiSongId?.call();
    } catch (_) {}
    return identityLog.check(
      heard: heard,
      current: index >= 0 && index < _currentQueue.length ? _currentQueue[index].id : null,
      published: mediaItem.valueOrNull?.id,
      onScreen: onScreen,
      detail: 'index=$index offset=$_playlistOffset loaded=${_playlist?.children.length} queue=${_currentQueue.length}',
    );
  }

  /// Shows the song the player really has, after a change that did not land.
  void _publishHeard() {
    final i = currentIndex;
    if (i >= 0 && i < _currentQueue.length && _currentQueue[i].id == _heardSongId) {
      _publishPending(i);
    }
  }

  /// Runs a queue change under [_sources].
  Future<void> _edit(String op, Future<void> Function() body) => _sources.run(() async {
        identityLog.note('$op @$currentIndex/${_currentQueue.length} off=$_playlistOffset');
        await body();
        _scheduleIdentityCheck();
      });

  /// Starts playback without waiting for it. just_audio's play() completes only
  /// when playback pauses or ends, and not at all when Android refuses audio
  /// focus (during a phone call): awaiting it held whatever came after.
  void _resume() {
    try {
      unawaited(player.play().catchError((Object e) {
        debugPrint('⚠️ [NaviAudioHandler] play failed: $e');
      }));
    } catch (e) {
      debugPrint('⚠️ [NaviAudioHandler] play failed: $e');
    }
  }

  /// Where [_target] is in the queue now: the same object, else the copy of that
  /// song nearest to where it was; if it was removed, whatever took its place.
  int? get _targetIndex {
    final song = _target;
    if (song == null || _currentQueue.isEmpty) return null;
    final hint = _targetHint.clamp(0, _currentQueue.length - 1);
    if (identical(_currentQueue[hint], song)) return hint;
    var best = -1;
    for (var i = 0; i < _currentQueue.length; i++) {
      final s = _currentQueue[i];
      if (identical(s, song)) return i;
      if (s.id == song.id && (best < 0 || (i - hint).abs() < (best - hint).abs())) best = i;
    }
    return best >= 0 ? best : hint;
  }

  void _aimAt(int index) {
    _target = _currentQueue[index];
    _targetHint = index;
  }

  void _broadcastState() {
    // just_audio keeps playing == true after the queue ends; reporting that
    // leaves the pill on "pause" for a finished queue.
    final playing = player.playing && player.processingState != ProcessingState.completed;
    final state = carState?.call() ??
        (liked: false, shuffle: player.shuffleModeEnabled, repeat: _repeatMode);
    final processingState = const {
      ProcessingState.idle: AudioProcessingState.idle,
      ProcessingState.loading: AudioProcessingState.loading,
      ProcessingState.buffering: AudioProcessingState.buffering,
      ProcessingState.ready: AudioProcessingState.ready,
      ProcessingState.completed: AudioProcessingState.completed,
    }[player.processingState]!;

    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          _likeControl(state.liked),
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          _shuffleControl(state.shuffle),
          _repeatControl(state.repeat),
        ],
        queueIndex: _isAndroid && _currentQueue.isNotEmpty
            ? (currentIndex - _carQueueOffset).clamp(0, _currentQueue.length - 1)
            : null,
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        // Counted among the notification's own buttons only: audio_service
        // leaves custom controls out of them, so previous, play and next are
        // 0, 1, 2. A wider index makes Android below 13 drop the whole player.
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processingState,
        playing: playing,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
        repeatMode: const {
          LoopMode.off: AudioServiceRepeatMode.none,
          LoopMode.one: AudioServiceRepeatMode.one,
          LoopMode.all: AudioServiceRepeatMode.all,
        }[_repeatMode]!,
        shuffleMode: state.shuffle
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  // Custom actions reach the car as well as the notification. The icons are
  // the app's own glyphs (res/drawable/navi_*); "on" states carry a dot.
  static MediaControl _likeControl(bool liked) => MediaControl.custom(
    androidIcon: liked ? 'drawable/navi_heart_filled' : 'drawable/navi_heart',
    label: liked ? 'Unlike' : 'Like',
    name: 'like',
  );

  static MediaControl _shuffleControl(bool on) => MediaControl.custom(
    androidIcon: on ? 'drawable/navi_shuffle_on' : 'drawable/navi_shuffle',
    label: on ? 'Shuffle on' : 'Shuffle',
    name: 'shuffle',
  );

  static MediaControl _repeatControl(LoopMode mode) => MediaControl.custom(
    androidIcon: switch (mode) {
      LoopMode.off => 'drawable/navi_repeat',
      LoopMode.all => 'drawable/navi_repeat_on',
      LoopMode.one => 'drawable/navi_repeat_one',
    },
    label: switch (mode) {
      LoopMode.off => 'Repeat',
      LoopMode.all => 'Repeat all',
      LoopMode.one => 'Repeat one',
    },
    name: 'repeat',
  );

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  // ── Android Auto / media-browser tree ──────────────────────────────────────

  /// Starts a queue through the player layer (wired in main()), so car playback
  /// goes through the same path as the UI. Null until wired.
  Future<void> Function(CarPlayRequest request)? onPlayRequest;

  /// Runs a custom action from the car or notification (`like`, `shuffle`,
  /// `repeat`) through the player layer. Null until wired.
  Future<void> Function(String action)? onCarAction;

  /// Linux: writes to MPRIS properties (volume, shuffle, loop, seek). True when
  /// it took the action. Null elsewhere.
  Future<bool> Function(String name, Object? value)? onDesktopMedia;

  /// Current like / shuffle / repeat state, for the custom-action icons.
  ({bool liked, bool shuffle, LoopMode repeat}) Function()? carState;

  late final CarBrowser _car = CarBrowser(
    SubsonicCarLibrary(() => subsonicService),
    currentSong: _currentSongOrNull,
    lastSongId: _lastSongIdOrNull,
  );

  Song? _currentSongOrNull() {
    final i = currentIndex;
    return i >= 0 && i < _currentQueue.length ? _currentQueue[i] : null;
  }

  String? _lastSongIdOrNull() {
    try {
      return HiveBoxes.session.get(HiveBoxes.kCurrentTrackId) as String?;
    } catch (_) {
      return null; // boxes not open (tests, very early start)
    }
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async => _forCar(await _car.children(parentMediaId));

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    final item = await _car.item(mediaId);
    return item == null ? null : _forCar([item]).single;
  }

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async => _forCar(await _car.search(query));

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) => _playRequest(_car.resolve(mediaId), 'playFromMediaId($mediaId)');

  /// Plays what Android opened the app for: a voice request, or an audio
  /// file chosen with "Open with". Files play through the local-file path.
  Future<void> playOpenIntent(OpenIntent intent) async {
    switch (intent) {
      case SearchIntent():
        await playFromSearch(intent.query, intent.extras);
      case ViewIntent():
        await playOpenFiles([intent]);
    }
  }

  /// Plays audio files opened with the app (Android "Open with", or a path on
  /// the desktop command line) as one queue, in order.
  Future<void> playOpenFiles(List<ViewIntent> files) async {
    if (files.isEmpty) return;
    final songs = <Song>[];
    for (final f in files) {
      final song = f.toSong();
      LocalLibraryIndex.instance.register(song.id, f.path);
      songs.add(song);
    }
    await _playRequest(Future.value(CarPlayRequest(songs)), 'view(${files.first.uri})');
  }

  /// Voice: "Hey Google, play Radiohead on NaviVibe".
  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) => _playRequest(
    _car.resolveVoice(
      query,
      focus: VoiceSearch.focusOf(extras?['android.intent.extra.focus'] as String?),
      artistHint: extras?['android.intent.extra.artist'] as String?,
      albumHint: extras?['android.intent.extra.album'] as String?,
    ),
    'playFromSearch($query)',
  );

  Future<void> _playRequest(Future<CarPlayRequest?> pending, String what) async {
    try {
      final request = await pending;
      final play = onPlayRequest;
      if (request == null || play == null) return;
      await play(request);
    } catch (e) {
      // A bad request from the car must never take the service down.
      debugPrint('⚠️ [NaviAudioHandler] $what failed: $e');
    }
  }

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    try {
      if (await onDesktopMedia?.call(name, extras?['value']) ?? false) return null;
      await onCarAction?.call(name);
    } catch (e) {
      debugPrint('⚠️ [NaviAudioHandler] customAction($name) failed: $e');
    }
  }

  /// Re-broadcasts state so the like / shuffle / repeat icons catch up after
  /// the player layer changed them.
  void refreshControls() => _broadcastState();

  /// Car-safe copies of [items]: artwork goes through the app's content
  /// provider on Android (the car can't fetch server URLs or private files).
  List<MediaItem> _forCar(List<MediaItem> items) => [
    for (final i in items) _carItem(i),
  ];

  MediaItem _carItem(MediaItem i) {
    final art = i.artUri;
    if (art == null || !_isAndroid) return i;
    return i.copyWith(
      artUri: CarArt.proxy(art),
      extras: {...?i.extras, 'artSrc': art.toString()},
    );
  }

  static bool get _isAndroid => PlatformUtils.isAndroid;

  // Auto's queue view: the whole queue up to this many items, windowed around
  // the current one beyond that (a MediaSession queue is a binder payload).
  static const int _carQueueMax = 100;
  int _carQueueOffset = 0;
  String? _carQueueKey;

  void _publishCarQueue() {
    if (!_isAndroid || _currentQueue.isEmpty) return;
    final cur = currentIndex.clamp(0, _currentQueue.length - 1);
    final start = _currentQueue.length <= _carQueueMax
        ? 0
        : (cur - 20).clamp(0, _currentQueue.length - _carQueueMax);
    final end = (start + _carQueueMax).clamp(0, _currentQueue.length);
    // Every id counts: a reorder in the middle left the car showing the old
    // order, so tapping a row there played a different song.
    final order = Object.hashAll([for (var i = start; i < end; i++) _currentQueue[i].id]);
    final key = '$start|$end|$order|${_currentQueue.length}';
    if (key == _carQueueKey) return;
    _carQueueKey = key;
    _carQueueOffset = start;
    queue.add([
      for (var i = start; i < end; i++)
        _carItem(BrowseTree.songItem(
          BrowseIds.ctxSingle,
          _currentQueue[i],
          (_) => _queueArt(_currentQueue[i]),
        )),
    ]);
  }

  Uri? _queueArt(Song song) {
    final local = OfflineService().getLocalCoverArtPath(song.id);
    return local != null
        ? Uri.file(local)
        : BrowseTree.uriOrNull(
            subsonicService.getCoverArtUrl(song.coverArt, size: 300),
          );
  }

  /// The playing item with car-readable artwork.
  void _publishMediaItem(MediaItem item) => mediaItem.add(_carItem(item));

  @override
  Future<void> skipToNext() {
    if (_isDesktopBridge) return _desktopSkipToNext();
    if (_currentQueue.isEmpty) return player.seekToNext();
    var next = currentIndex + 1;
    if (next >= _currentQueue.length) {
      if (_repeatMode != LoopMode.all) return player.seekToNext();
      next = 0;
    }
    _requestSkip(next);
    return Future.value();
  }

  @override
  Future<void> skipToPrevious() {
    if (_isDesktopBridge) return _desktopSkipToPrevious();
    if (_currentQueue.isEmpty) return player.seekToPrevious();
    // More than 3 s in: previous restarts the song, nothing to load.
    if (!_skips.hasPending && player.position.inSeconds > 3) return player.seekToPrevious();
    var prev = currentIndex - 1;
    if (prev < 0) {
      if (_repeatMode != LoopMode.all) return player.seekToPrevious();
      prev = _currentQueue.length - 1;
    }
    _requestSkip(prev);
    return Future.value();
  }

  /// Shows [index] as the current song at once and opens it once the listener
  /// stops skipping (see [kSkipSettle]); songs skipped over are never opened.
  void _requestSkip(int index) {
    // The clock starts at the tap, so the settle wait is part of the number.
    _beginProbe('skip from tap');
    identityLog.note('skip to $index ${_currentQueue[index].id}');
    _aimAt(index);
    _publishPending(index);
    _skips.request(index);
  }

  /// Tells the UI and the notification which song the listener skipped to
  /// while the player is still on the previous one.
  void _publishPending(int index) {
    if (index < 0 || index >= _currentQueue.length) return;
    if (_isDesktopBridge) {
      _emitDesktopMediaItem(index);
      return;
    }
    final song = _currentQueue[index];
    final local = index - _playlistOffset;
    final pl = _playlist;
    final tag = pl != null && local >= 0 && local < pl.children.length
        ? pl.children[local].sequence.firstOrNull?.tag
        : null;
    _publishMediaItem(tag is MediaItem ? tag : _mediaTag(song, isLocal: false));
    _broadcastState();
  }

  /// Opens the song the listener settled on. [index] is where it was when asked
  /// for; the song is looked up again at every step, since the queue may move.
  Future<void> _settleLoad(int index, bool Function() stale) async {
    final explicit = _explicitJump;
    _explicitJump = false;
    final wasPlaying = player.playing;
    var failed = true;
    try {
      await _landOn(stale, explicit: explicit, wasPlaying: wasPlaying);
      failed = false;
    } finally {
      // A newer skip owns the target; otherwise it has landed, or failed and
      // the screen must go back to the song that is really playing.
      if (!stale()) {
        _target = null;
        if (failed) {
          identityLog.note('load of $index failed');
          _publishHeard();
        }
        _scheduleIdentityCheck();
      }
    }
  }

  Future<void> _landOn(
    bool Function() stale, {
    required bool explicit,
    required bool wasPlaying,
  }) async {
    var index = _targetIndex;
    if (index == null) return;
    // Skipped forward and back within the settle time: nothing to load.
    if (!explicit && !_isDesktopBridge && _playlist != null && _heardSongId == _currentQueue[index].id &&
        index == _playlistOffset + (player.currentIndex ?? -1)) {
      _publishPending(index);
      return;
    }
    if (!_probe.running) _beginProbe(explicit ? 'tap' : 'skip');
    _probe.mark('settled');
    final paths = await _precomputeOfflinePaths(_currentQueue);
    index = _targetIndex;
    if (stale() || index == null) return;
    _probe.mark('paths');
    await _prepareLanding(index, paths);
    if (stale()) return;
    _probe.mark('decided');
    if (_isDesktopBridge) {
      index = _targetIndex;
      if (index == null) return;
      await _desktopLoadTrack(index, paths);
      if (stale()) return;
      if (wasPlaying && !player.playing) _resume();
    } else {
      var rebuilt = false;
      await _sources.run(() async {
        final index = _targetIndex;
        if (stale() || index == null) return;
        final local = index - _playlistOffset;
        final pl = _playlist;
        if (local >= 0 && pl != null && local < pl.children.length && _childIsSong(local, _currentQueue[index])) {
          if (player.currentIndex != local) {
            await _setChildLow(local, index);
            if (_fastSongId != _currentQueue[index].id) await _useHeadChild(local, index);
          }
          if (stale()) return;
          _probe.mark('child');
          await player.seek(Duration.zero, index: local);
          _probe.mark('seek');
          await _restoreLowChildren();
        } else {
          await _rebuildSourceUnlocked(index, decided: true);
          rebuilt = true;
        }
      });
      if (stale()) return;
      if (rebuilt && wasPlaying) _resume();
    }
    if (stale()) return;
    // Show what was opened: edits while it loaded may have moved it.
    final landed = _targetIndex;
    if (landed == null) return;
    _publishPending(landed);
    _armProbe();
    _startFullFetch(landed);
  }

  /// Whether loaded source [local] is [song]'s (a source with no tag is trusted).
  bool _childIsSong(int local, Song song) {
    final tag = _playlist!.children[local].sequence.firstOrNull?.tag;
    return tag is! MediaItem || tag.id == song.id;
  }

  /// Decides fast start for the song about to play and drops the previous
  /// song's low-rate work (its download, and its swap).
  Future<void> _prepareLanding(int index, Map<String, String?> paths) async {
    _fastGen++;
    final song = _currentQueue[index];
    final cacheOn = !kIsWeb && CacheSettingsService().getMusicCacheEnabled();
    final onDevice = isLocalSongId(song.id) ||
        LocalLibraryIndex.instance.pathFor(song.id) != null ||
        (cacheOn && paths[song.id] != null);
    final quality = _cacheQuality;
    final cached = cacheOn && !onDevice && await PlayCache.instance.completeFile(song.id, quality) != null;
    final warm = cacheOn && !onDevice && !cached && await PlayCache.instance.isWarm(song.id, quality);
    final decision = FastStartPolicy.decide(FastStartInput(
      // The full copy has to land in the play cache for the swap.
      // Not with the equalizer on: the swap's second player has none, so the
      // sound would change tone for the moment it carries the song.
      enabled: fastStartEnabled && !equalizer.isActive && cacheOn && PlayCache.instance.fileFor(song.id, quality) != null,
      durationSec: song.duration,
      suffix: song.suffix,
      songKbps: song.bitRate,
      targetKbps: _transcodingService.getCurrentBitrate() ?? 0,
      alreadyOnDevice: onDevice || cached,
      alreadyBuffered: warm,
      bytesPerSec: ThroughputTracker.instance.bytesPerSec,
    ));
    // Test hook for measuring the swap on a device (never in release builds):
    // flutter run --dart-define=FORCE_FAST_START=true
    final forced = !kReleaseMode &&
        const bool.fromEnvironment('FORCE_FAST_START') &&
        fastStartEnabled &&
        !onDevice &&
        !cached &&
        PlayCache.instance.fileFor(song.id, quality) != null;
    _fastSongId = decision.use || forced ? song.id : null;
    debugPrint('⚡ [FastStart] ${song.title}: $decision');
  }

  /// Android: swaps the child about to play between its low-rate and full
  /// source. Never the child that is playing.
  Future<void> _setChildLow(int local, int index) async {
    final pl = _playlist;
    if (pl == null) return;
    final song = _currentQueue[index];
    final child = pl.children[local];
    final isLow = _lowChildren.any((c) => identical(c, child));
    final wantLow = song.id == _fastSongId;
    if (isLow == wantLow) return;
    _surgery = true;
    try {
      await pl.removeAt(local);
      _lowChildren.removeWhere((c) => identical(c, child));
      await pl.insert(local, _toSource(song));
    } finally {
      _surgery = false;
    }
  }

  int _headsFor = -1;

  /// Keeps the first bytes of the next three songs and the previous one in the
  /// play cache, one small request at a time, once the song playing now has
  /// its own audio going (see [_scheduleWarm]). A skip onto one then starts
  /// from those bytes (see [_useHeadChild]). Songs that are skipped past
  /// within the settle time never get this far, since this only runs from the
  /// song the listener rests on.
  void _warmHeads(int index) {
    if (kIsWeb || _isDesktopBridge || _headsFor == index) return;
    if (!CacheSettingsService().getMusicCacheEnabled()) return;
    _headsFor = index;
    final quality = _cacheQuality;
    final wanted = <Song>[
      for (final i in [index + 1, index + 2, index + 3, index - 1])
        if (i >= 0 && i < _currentQueue.length) _currentQueue[i],
    ];
    unawaited(() async {
      for (final song in wanted) {
        if (_headsFor != index) return; // the listener moved on
        if (isLocalSongId(song.id) ||
            LocalLibraryIndex.instance.pathFor(song.id) != null ||
            OfflineService().getLocalPath(song.id) != null ||
            PlayCache.instance.hasCompleteSync(song.id, quality) ||
            PlayCache.instance.headSync(song.id, quality) != null) {
          continue;
        }
        await PlayCache.instance.prefetchHead(
          song.id,
          quality,
          Uri.parse(subsonicService.getStreamUrl(
            song.id,
            maxBitRate: _transcodingService.getCurrentBitrate(),
            format: _transcodingService.getCurrentFormat(),
          )),
        );
      }
    }());
  }

  /// Android: the child the skip lands on plays from its saved head when it
  /// has one and is not yet fully cached. Never the child that is playing.
  Future<void> _useHeadChild(int local, int index) async {
    final pl = _playlist;
    if (pl == null || kIsWeb || !CacheSettingsService().getMusicCacheEnabled()) return;
    final song = _currentQueue[index];
    if (isLocalSongId(song.id) ||
        LocalLibraryIndex.instance.pathFor(song.id) != null ||
        OfflineService().getLocalPath(song.id) != null) {
      return;
    }
    if (pl.children[local] is HeadStartSource) return;
    final quality = _cacheQuality;
    if (PlayCache.instance.hasCompleteSync(song.id, quality)) return;
    final head = PlayCache.instance.headSync(song.id, quality);
    if (head == null) return;
    final source = HeadStartSource(
      cache: PlayCache.instance,
      songId: song.id,
      quality: quality,
      url: Uri.parse(subsonicService.getStreamUrl(
        song.id,
        maxBitRate: _transcodingService.getCurrentBitrate(),
        format: _transcodingService.getCurrentFormat(),
      )),
      total: head.total,
      mime: head.mime,
      tag: _mediaTag(song, isLocal: false),
    );
    _surgery = true;
    try {
      await pl.removeAt(local);
      await pl.insert(local, source);
    } finally {
      _surgery = false;
    }
    debugPrint('⚡ [HeadStart] ${song.title}: playing from ${head.length ~/ 1024} KB saved head');
  }

  /// Puts the full-quality source back for every low-rate child that is no
  /// longer playing, so a song left early never plays low-rate later.
  Future<void> _restoreLowChildren() async {
    final pl = _playlist;
    if (pl == null || _lowChildren.isEmpty) return;
    final playing = player.currentIndex;
    for (final low in List<AudioSource>.of(_lowChildren)) {
      final i = pl.children.indexWhere((c) => identical(c, low));
      if (i < 0) {
        _lowChildren.remove(low);
        continue;
      }
      if (i == playing) continue;
      final id = (low.sequence.firstOrNull?.tag as MediaItem?)?.id;
      final global = _currentQueue.indexWhere((s) => s.id == id);
      if (global < 0) continue;
      final savedFast = _fastSongId;
      _fastSongId = null; // build the full source
      _surgery = true;
      try {
        await pl.removeAt(i);
        _lowChildren.remove(low);
        await pl.insert(i, _toSource(_currentQueue[global]));
      } finally {
        _surgery = false;
        _fastSongId = savedFast;
      }
    }
  }

  /// Fetches the full copy of the song that started on its low-rate copy and
  /// swaps to it, at the same position, once it is on disk.
  void _startFullFetch(int index) {
    final song = _currentQueue[index];
    if (_fastSongId != song.id) return;
    final gen = ++_fastGen;
    final quality = _cacheQuality;
    final url = Uri.parse(subsonicService.getStreamUrl(
      song.id,
      maxBitRate: _transcodingService.getCurrentBitrate(),
      format: _transcodingService.getCurrentFormat(),
    ));
    unawaited(() async {
      try {
        await PlayCache.instance.prefetch(song.id, quality, url, keep: _cacheKeepIds(index));
        if (gen == _fastGen) await _swapToFull(song, gen);
      } catch (e) {
        debugPrint('⚠️ [FastStart] swap failed: $e');
      }
    }());
  }

  Future<void> _swapToFull(Song song, int gen) async {
    final file = await PlayCache.instance.completeFile(song.id, _cacheQuality);
    final pos = player.position;
    final durMs = (player.duration ?? Duration(seconds: song.duration)).inMilliseconds;
    final ok = FastStartPolicy.shouldSwap(
      fullReady: file != null,
      sameSong: gen == _fastGen && _currentSongOrNull()?.id == song.id,
      skipPending: _skips.isBusy,
      positionMs: pos.inMilliseconds,
      durationMs: durMs,
    );
    if (!ok) {
      final left = durMs - pos.inMilliseconds;
      debugPrint('⚡ [FastStart] swap skipped for ${song.title}; '
          '${left > 10000 ? 'WARNING: ${(left / 1000).round()} s of it keep playing at the low rate' : 'little left'}');
      return;
    }
    if (!player.playing || file == null) {
      // Paused: nobody can hear a gap, so reload in place at the same position.
      _fastSongId = null;
      final reloadGen = ++_fastGen;
      await _sources.run(() async {
        if (_fastGen != reloadGen || _currentSongOrNull()?.id != song.id) return;
        await _rebuildSourceUnlocked(currentIndex, initialPosition: pos, decided: true);
      });
      return;
    }
    final watch = Stopwatch()..start();
    _fastSongId = null;
    final swapGen = ++_fastGen;
    _swapGen = swapGen;
    _muteForSwap = true;
    final helper = _swapHelperFactory();
    final timeline = <String>[];
    // Read now: the swap silences the player, and a player whose slider was
    // never moved reports its live volume as the slider.
    final slider = player.userVolume;
    void mark(String what) =>
        timeline.add('${watch.elapsedMilliseconds}ms $what main=${player.position.inMilliseconds}'
            ' helper=${helper.position.inMilliseconds} mainState=${player.processingState.name}');
    try {
      final stats = await SeamlessSwap(
        main: _PlayerVoice(player),
        helper: _PlayerVoice(helper),
        baseVolume: () => effectiveVolume(slider, _appGain, cubic: kCubicPlayerVolume),
        openHelper: (at) async {
          await helper.setFilePath(file.path);
          await helper.setVolume(0);
          await helper.seek(at);
          unawaited(helper.play());
          mark('helper open');
        },
        reloadMain: (at) async {
          mark('main reload begin');
          await _sources.run(() async {
            if (_fastGen != swapGen || _currentSongOrNull()?.id != song.id) return;
            await _rebuildSourceUnlocked(currentIndex, initialPosition: at, decided: true);
          });
          if (!player.playing) _resume();
          mark('main reload end');
        },
        closeHelper: () async {
          try {
            await helper.stop();
            await helper.dispose();
          } catch (_) {}
        },
        onStep: mark,
        isAborted: () => _swapGen != swapGen || _fastGen != swapGen || _skips.isBusy || !player.playing,
      ).run();
      debugPrint('⚡ [FastStart] swapped ${song.title} to full at ${pos.inMilliseconds} ms '
          '(${watch.elapsedMilliseconds} ms overlapped, never silent): $stats');
      debugPrint('⚡ [FastStart] swap timeline: ${timeline.join(' | ')}');
    } finally {
      if (_swapGen == swapGen) _swapGen = 0;
      _muteForSwap = false;
      _appliedVolume = -1;
      _applyVolume();
    }
  }

  /// The player the swap overlaps with (a test supplies its own).
  AudioPlayer _swapHelperFactory() => AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
        androidApplyAudioAttributes: false,
      );

  /// Generation of the swap in progress, 0 when none; a seek or skip bumps
  /// [_fastGen], which ends the swap early with the main player restored.
  int _swapGen = 0;

  /// True when opening [index] costs no request (a file on this device), so a
  /// skip onto it may settle quickly. Cheap: a few stats at most.
  Duration _settleFor(int index) {
    if (index < 0 || index >= _currentQueue.length) return kSkipSettle;
    final song = _currentQueue[index];
    if (isLocalSongId(song.id) || LocalLibraryIndex.instance.pathFor(song.id) != null) {
      return kSkipSettleReady;
    }
    if (!kIsWeb && CacheSettingsService().getMusicCacheEnabled()) {
      if (OfflineService().getLocalPath(song.id) != null) return kSkipSettleReady;
      if (PlayCache.instance.hasCompleteSync(song.id, _cacheQuality) ||
          PlayCache.instance.headSync(song.id, _cacheQuality) != null) {
        return kSkipSettleReady;
      }
    }
    return kSkipSettle;
  }

  // ── First-audio timing (debug and profile builds only) ─────────────────────
  void _beginProbe(String label) {
    if (kReleaseMode) return;
    _probeSub?.cancel();
    _probeSub = null;
    _probe.begin(label);
  }

  void _armProbe() {
    if (kReleaseMode || !_probe.running) return;
    try {
      debugPrint('⏱ [FastStart] probe armed: playing=${player.playing} pos=${player.position.inMilliseconds} ms state=${player.processingState}');
      _probeSub?.cancel();
      _probeSub = player
          .createPositionStream(
            minPeriod: const Duration(milliseconds: 20),
            maxPeriod: const Duration(milliseconds: 60),
          )
          .listen((p) {
            if (!player.playing || p < const Duration(milliseconds: 40)) return;
            final line = _probe.firstAudio();
            _probeSub?.cancel();
            _probeSub = null;
            if (line != null) debugPrint('⏱ [FastStart] time to first audio — $line');
          });
    } catch (_) {
      // A test double without position streams.
    }
  }

  @override
  Future<void> stop() async {
    await player.stop();
    await super.stop();
  }

  /// App swiped from recents: playing music carries on, but a paused or
  /// finished session is shut down so no stale pill is left behind (vivo /
  /// OriginOS kill the idle process and orphan the notification otherwise).
  @override
  Future<void> onTaskRemoved() async {
    if (!player.playing) await stop();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode == AudioServiceShuffleMode.all;
    await player.setShuffleModeEnabled(enabled);
    _broadcastState();
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) =>
      applyRepeatMode(switch (repeatMode) {
        AudioServiceRepeatMode.none => LoopMode.off,
        AudioServiceRepeatMode.one => LoopMode.one,
        AudioServiceRepeatMode.all || AudioServiceRepeatMode.group =>
          LoopMode.all,
      });

  /// The user's repeat choice. This — not `player.loopMode` — is the source
  /// of truth: on desktop only one track is loaded at a time, so setting
  /// LoopMode.all on the player would loop that single track forever and the
  /// queue would never advance or wrap.
  LoopMode _repeatMode = LoopMode.off;
  LoopMode get repeatMode => _repeatMode;

  /// Applies [mode] and re-broadcasts state immediately. Loop changes don't
  /// alter playerState, so without the explicit broadcast the UI (which reads
  /// repeatMode from playbackState) never saw the change.
  Future<void> applyRepeatMode(LoopMode mode) async {
    _repeatMode = mode;
    await player.setLoopMode(
      _isDesktopBridge && mode == LoopMode.all ? LoopMode.off : mode,
    );
    _broadcastState();
  }

  @visibleForTesting
  set currentQueue(List<Song> songs) => _currentQueue = songs;

  List<Song> get currentQueue => _currentQueue;
  List<Song> get unshuffledQueue => _unshuffledQueue;

  void _trackRecentlyPlayed(String songId) {
    _recentlyPlayedIds.remove(songId); // drop stale position if present
    _recentlyPlayedIds.add(songId);    // re-insert at the most-recent tail
    if (_recentlyPlayedIds.length > _recencyWindow) {
      _recentlyPlayedIds.remove(_recentlyPlayedIds.first); // evict least-recent
    }
  }

  AudioSource _toSource(Song song) {
    final musicCacheEnabled = CacheSettingsService().getMusicCacheEnabled();
    return _buildSource(
      song,
      LocalLibraryIndex.instance.pathFor(song.id) ??
          (musicCacheEnabled ? OfflineService().getLocalPath(song.id) : null),
    );
  }

  AudioSource _toSourceWithPaths(Song song, Map<String, String?> offlinePaths) {
    final musicCacheEnabled = CacheSettingsService().getMusicCacheEnabled();
    return _buildSource(
      song,
      LocalLibraryIndex.instance.pathFor(song.id) ??
          (musicCacheEnabled ? offlinePaths[song.id] : null),
    );
  }

  /// Transcoding settings as the cache key's quality part (see [PlayCache]).
  String get _cacheQuality => PlayCache.qualityKey(
        bitrate: _transcodingService.getCurrentBitrate(),
        format: _transcodingService.getCurrentFormat(),
      );

  /// One source for [song]: a file on this device ([localPath]: device-library
  /// copy first, then the download) always wins; else the stream, which on
  /// Android is written through to the play cache as it plays.
  AudioSource _buildSource(Song song, String? localPath) {
    final musicCacheEnabled = CacheSettingsService().getMusicCacheEnabled();
    final bitrate = _transcodingService.getCurrentBitrate();
    final format = _transcodingService.getCurrentFormat();
    if (localPath == null && song.id == _fastSongId) {
      // Fast start: a small copy for the first seconds. Not written to the play
      // cache (it is not the quality the cache is keyed by); the full copy is
      // fetched separately and swapped in.
      StreamQualityRegistry.instance.record(
        song.id,
        const StreamQuality(format: kFastStartLowFormat, maxBitRate: kFastStartLowKbps),
      );
      final low = AudioSource.uri(
        Uri.parse(subsonicService.getStreamUrl(song.id, maxBitRate: kFastStartLowKbps, format: kFastStartLowFormat)),
        tag: _mediaTag(song, isLocal: false),
      );
      _lowChildren.add(low);
      return low;
    }
    StreamQualityRegistry.instance.record(
      song.id,
      localPath != null ? const StreamQuality.local() : StreamQuality(format: format, maxBitRate: bitrate ?? 0),
    );
    final streamUri = localPath != null
        ? LocalLibraryIndex.uriFor(localPath)
        : Uri.parse(subsonicService.getStreamUrl(song.id, maxBitRate: bitrate, format: format));

    final tag = _mediaTag(song, isLocal: localPath != null);

    // Desktop plays a plain URI (the cache is filled by prefetch); the web has
    // no file system, so it streams and leaves caching to the browser.
    if (localPath != null || !musicCacheEnabled || _plainUriSource) {
      return AudioSource.uri(streamUri, tag: tag);
    }

    // Keyed by song + quality, not by URL: a new login token or a changed
    // salt used to make a cached song look new. A finished file is played
    // straight from disk with no request.
    return LockCachingAudioSource(
      streamUri,
      cacheFile: PlayCache.instance.fileFor(song.id, _cacheQuality),
      tag: tag,
    );
  }

  /// The cover for the notification / MPRIS. Null when there is no address the
  /// system could load: no cover, or a device song's cover that is not indexed
  /// yet (its in-app placeholder made audio_service log a download exception).
  Uri? _mediaArtUri(Song song, String? localCoverPath) {
    if (localCoverPath != null) return Uri.file(localCoverPath);
    final url = subsonicService.getCoverArtUrl(song.coverArt, size: 600);
    return url.isEmpty || pendingLocalCoverId(url) != null ? null : Uri.parse(url);
  }

  MediaItem _mediaTag(Song song, {required bool isLocal}) {
    final artUri = _mediaArtUri(song, OfflineService().getLocalCoverArtPath(song.id));
    return MediaItem(
      id: song.id,
      title: song.title,
      artist: song.artist,
      album: song.album,
      genre: song.genre,
      artUri: artUri,
      duration: Duration(seconds: song.duration),
      extras: {'composer': song.composer, 'isLocal': isLocal},
    );
  }

  /// Songs the play cache must not evict: the last 20 played and the next two.
  Set<String> _cacheKeepIds(int index) => {
        for (var i = index - 20; i <= index + 2; i++)
          if (i >= 0 && i < _currentQueue.length) _currentQueue[i].id,
      };

  /// Warms the cache for [index] once the song itself is playing: downloads
  /// for songs the listener has moved past are cancelled, and nothing new
  /// starts until the current song has its first audio buffered, so the song
  /// they landed on never competes with a preload for the connection.
  void _scheduleWarm(int index, {int attempt = 0}) {
    _warmTimer?.cancel();
    if (kIsWeb) return;
    if (attempt == 0) {
      PlayCache.instance.cancelPrefetches(keepSongIds: {
        for (var i = index; i <= index + 2; i++)
          if (i >= 0 && i < _currentQueue.length) _currentQueue[i].id,
      });
    }
    _warmTimer = Timer(const Duration(milliseconds: 1200), () {
      final ps = player.processingState;
      final settling = _skips.isBusy ||
          ps == ProcessingState.loading ||
          ps == ProcessingState.buffering;
      if (settling && attempt < 4) {
        _scheduleWarm(index, attempt: attempt + 1);
        return;
      }
      if (index != currentIndex) return;
      _warmHeads(index);
      final dur = (player.duration ?? Duration(seconds: _currentQueue[index].duration)).inMilliseconds;
      if (!nextPreloadDue(positionMs: player.position.inMilliseconds, durationMs: dur)) {
        _scheduleWarm(index, attempt: 5); // check again; attempt>0 keeps downloads running
        return;
      }
      _warmPlayCache(index);
    });
  }

  /// Downloads the next two songs ahead of time (and, on desktop where the
  /// stream is not written through, the current one), then trims the cache.
  void _warmPlayCache(int index) {
    if (kIsWeb || !CacheSettingsService().getMusicCacheEnabled()) return;
    final keep = _cacheKeepIds(index);
    final quality = _cacheQuality;
    for (var i = _isDesktopBridge ? index : index + 1; i <= index + 2; i++) {
      if (i < 0 || i >= _currentQueue.length) continue;
      final song = _currentQueue[i];
      if (isLocalSongId(song.id) ||
          LocalLibraryIndex.instance.pathFor(song.id) != null ||
          OfflineService().getLocalPath(song.id) != null) {
        continue; // already a file on this device
      }
      unawaited(PlayCache.instance.prefetch(
        song.id,
        quality,
        Uri.parse(subsonicService.getStreamUrl(
          song.id,
          maxBitRate: _transcodingService.getCurrentBitrate(),
          format: _transcodingService.getCurrentFormat(),
        )),
        keep: keep,
      ));
    }
    unawaited(PlayCache.instance.evict(keep: keep));
  }

  Future<Map<String, String?>> _precomputeOfflinePaths(List<Song> songs) async {
    // MEM-OPT: Return cached result if the queue hasn't changed.
    if (_offlinePathsCache != null && _offlinePathsQueueLength == songs.length) {
      return _offlinePathsCache!;
    }
    // Browser: no downloads, and initialize() would throw (no app folder),
    // which used to abort setQueue before anything played.
    if (kIsWeb) return {for (final s in songs) s.id: null};
    final offline = OfflineService();
    await offline.initialize(); // Ensure directory is resolved
    // Resolve all paths asynchronously (File.exists) instead of blocking the
    // main thread with existsSync per song — the prior approach janked queue
    // builds for large queues.
    final entries = await Future.wait(
      songs.map(
        (song) async =>
            MapEntry(song.id, await offline.getLocalPathAsync(song.id)),
      ),
    );
    _offlinePathsCache = Map.fromEntries(entries);
    _offlinePathsQueueLength = songs.length;
    return _offlinePathsCache!;
  }

  Future<void> setQueue(
    List<Song> songs,
    int startIndex, {
    List<Song>? unshuffledSongs,
  }) async {
    debugPrint('🎵 [NaviAudioHandler] setQueue: ${songs.length} songs, start: $startIndex');
    for (int i = 0; i < songs.length; i++) {
      debugPrint('   ${i + 1}. ${songs[i].title}');
    }
    _skips.cancel();
    _target = null;
    _beginProbe('tap');
    await _edit('setQueue ${songs.length} start $startIndex', () async {
      _currentQueue = List.from(songs);
      _unshuffledQueue = List.from(unshuffledSongs ?? songs);
      // MEM-OPT: Invalidate the offline paths cache when the queue is replaced.
      _offlinePathsCache = null;
      _offlinePathsQueueLength = 0;
      await _rebuildSourceUnlocked(startIndex);
    });
    _armProbe();
    _applyVolume();
  }

  /// Remembers the queue without loading any audio (offline restore of a song
  /// that is not on the device). [loadStaged] loads it later.
  void stageQueue(List<Song> songs, List<Song> unshuffled) {
    _currentQueue = List.from(songs);
    _unshuffledQueue = List.from(unshuffled);
    _offlinePathsCache = null;
    _offlinePathsQueueLength = 0;
  }

  Future<void> loadStaged(int index, Duration position) async {
    await _edit('loadStaged $index', () => _rebuildSourceUnlocked(index, initialPosition: position));
    _applyVolume();
  }

  // ---------------------------------------------------------------------------
  // ReplayGain, crossfade, speed
  // ---------------------------------------------------------------------------

  /// Applies the user's playback-tuning settings. Safe to call repeatedly.
  void configureTuning({
    required ReplayGainMode replayGainMode,
    required int crossfadeSeconds,
    required double speed,
    LoudnessLevel loudness = LoudnessLevel.normal,
  }) {
    _replayGainMode = replayGainMode;
    _loudness = loudness;
    _fadeSeconds = clampCrossfadeSeconds(crossfadeSeconds);
    _refreshReplayVolume();
    if (_fadeSeconds > 0) {
      _fadeSub ??= player
          .createPositionStream(
            minPeriod: const Duration(milliseconds: 60),
            maxPeriod: const Duration(milliseconds: 120),
          )
          .listen(_onFadeTick);
    } else {
      unawaited(_fadeSub?.cancel());
      _fadeSub = null;
      _fadeFactor = 1.0;
      _fadeInActive = false;
    }
    _applyVolume();
    _speed = clampPlaybackSpeed(speed);
    _pushSpeed();
  }

  void _pushSpeed({bool force = false}) {
    if (!force && _speed == _appliedSpeed) return;
    _appliedSpeed = _speed;
    try {
      unawaited(
        Future<void>.value(player.setSpeed(_speed)).catchError((Object e) {
          debugPrint('⚠️ [NaviAudioHandler] setSpeed failed: $e');
        }),
      );
    } catch (e) {
      debugPrint('⚠️ [NaviAudioHandler] setSpeed failed: $e');
    }
  }

  void _onMediaItemChanged(MediaItem? item) {
    if (item == null) return;
    // A no-op unless an earlier attempt failed (the native side not up yet).
    unawaited(equalizer.sync());
    final index = _currentGlobalIndex();
    Song? song;
    if (index != null && index < _currentQueue.length) {
      final candidate = _currentQueue[index];
      if (candidate.id == item.id) song = candidate;
    }
    song ??= _currentQueue.where((s) => s.id == item.id).firstOrNull;
    if (identical(song, _tunedSong)) return;
    // Arriving mid fade-out means this is a natural transition: ease in.
    _fadeInActive = _fadeSeconds > 0 && _fadeFactor < 0.999;
    _tunedSong = song;
    _refreshReplayVolume();
    _applyVolume();
    // Some backends reset the rate when a new source loads.
    if (_speed != 1.0) _pushSpeed(force: true);
  }

  void _refreshReplayVolume() {
    var song = _tunedSong;
    if (song != null &&
        _replayGainMode != ReplayGainMode.off &&
        song.trackGain == null &&
        song.albumGain == null) {
      if (_foundGains.containsKey(song.id)) {
        song = _foundGains[song.id] ?? song;
      } else {
        // Meanwhile it plays at the untagged level, which is close to most
        // songs' real one.
        unawaited(_findGain(song));
      }
    }
    _replayVolume = song == null
        ? 1.0
        : replayGainVolume(
            song,
            _replayGainMode,
            preampDb: _loudness.preampDb,
            untaggedDb: kUntaggedGainDb,
          );
  }

  /// Songs from caches written before loudness was kept, and from sources that
  /// never carry it: the library mirror first, then the server.
  Future<void> _findGain(Song song) async {
    bool has(Song? s) => s != null && (s.trackGain != null || s.albumGain != null);
    if (!_findingGains.add(song.id)) return; // already asking
    try {
      var found = await gainLookup?.call(song.id);
      if (!has(found) && !isLocalSongId(song.id)) {
        found = await subsonicService.getSong(song.id);
      }
      _foundGains[song.id] = has(found) ? found : null;
    } catch (e) {
      // Offline: try again the next time this song comes up.
      debugPrint('⚠️ [NaviAudioHandler] loudness lookup failed: $e');
      return;
    } finally {
      _findingGains.remove(song.id);
    }
    if (_foundGains[song.id] != null && _tunedSong?.id == song.id) {
      _refreshReplayVolume();
      _applyVolume();
    }
  }

  /// The amplitude factor the app puts on top of the listener's own volume.
  double get _appGain =>
      (_replayVolume * _fadeFactor * equalizer.headroom).clamp(0.0, 1.0).toDouble();

  int? _currentGlobalIndex() {
    if (_isDesktopBridge) return _desktopIndex;
    final i = player.currentIndex;
    return i == null ? null : _playlistOffset + i;
  }

  Song? _nextSong() {
    final index = _currentGlobalIndex();
    if (index == null || _currentQueue.isEmpty) return null;
    if (player.loopMode == LoopMode.one) return null;
    final next = index + 1;
    if (next < _currentQueue.length) return _currentQueue[next];
    return player.loopMode == LoopMode.all ? _currentQueue.first : null;
  }

  void _onFadeTick(Duration position) {
    final song = _tunedSong;
    if (song == null || _fadeSeconds <= 0) return;
    final durationMs =
        player.duration?.inMilliseconds ?? song.duration * 1000;
    final fadeOut = shouldCrossfade(
      fadeSeconds: _fadeSeconds,
      current: song,
      next: _nextSong(),
    );
    final factor = crossfadeGain(
      positionMs: position.inMilliseconds,
      durationMs: durationMs,
      fadeSeconds: _fadeSeconds,
      fadeOut: fadeOut,
      fadeIn: _fadeInActive,
    );
    if ((factor - _fadeFactor).abs() < 0.005) return;
    _fadeFactor = factor;
    _applyVolume();
  }

  void _applyVolume() {
    if (_muteForSwap) return;
    final v = _appGain;
    if ((_appliedVolume - v).abs() < 0.001) return;
    _appliedVolume = v;
    try {
      unawaited(Future<void>.value(player.setAppGain(v)).catchError((_) {}));
    } catch (e) {
      debugPrint('⚠️ [NaviAudioHandler] setVolume failed: $e');
    }
  }

  /// Updates the queue dynamically while keeping the currently playing track playing
  /// seamlessly without any audio interruption or playstate change.
  Future<void> updateQueuePreservingCurrent(
    List<Song> newQueue,
    int newCurrentIndex,
  ) => _edit('replaceAroundCurrent ${newQueue.length} at $newCurrentIndex',
      () => _updateQueuePreservingCurrentUnlocked(newQueue, newCurrentIndex));

  Future<void> _updateQueuePreservingCurrentUnlocked(
    List<Song> newQueue,
    int newCurrentIndex,
  ) async {
    debugPrint('🎵 [NaviAudioHandler] updateQueuePreservingCurrent: ${newQueue.length} songs, current: $newCurrentIndex');

    _currentQueue = List.from(newQueue);
    if (_unshuffledQueue.isEmpty) {
      _unshuffledQueue = List.from(newQueue);
    }
    _offlinePathsCache = null;
    _offlinePathsQueueLength = 0;

    if (_isDesktopBridge) {
      _desktopIndex = newCurrentIndex;
      _desktopTargetIndex = newCurrentIndex;
      return;
    }

    if (_playlist == null) {
      await _rebuildSourceUnlocked(newCurrentIndex);
      return;
    }

    final offlinePaths = await _precomputeOfflinePaths(newQueue);

    // Read after the wait above, and only keep the source if it really is the
    // song the new queue puts at [newCurrentIndex].
    final oldSequenceIndex = player.currentIndex;
    if (oldSequenceIndex == null ||
        oldSequenceIndex >= _playlist!.children.length ||
        !_childIsSong(oldSequenceIndex, newQueue[newCurrentIndex])) {
      await _rebuildSourceUnlocked(newCurrentIndex);
      return;
    }

    // 1. Remove all children after oldSequenceIndex
    final initialLen = _playlist!.children.length;
    if (initialLen > oldSequenceIndex + 1) {
      await _playlist!.removeRange(oldSequenceIndex + 1, initialLen);
    }

    // 2. Remove all children before oldSequenceIndex
    if (oldSequenceIndex > 0) {
      await _playlist!.removeRange(0, oldSequenceIndex);
    }

    // Now, the active item is the only item in the playlist (at index 0).

    // 3. Insert prefix items before active index (which is now at 0)
    final prefixSources = <AudioSource>[];
    for (int i = 0; i < newCurrentIndex; i++) {
      prefixSources.add(_toSourceWithPaths(newQueue[i], offlinePaths));
    }
    if (prefixSources.isNotEmpty) {
      await _playlist!.insertAll(0, prefixSources);
    }

    // 4. Append suffix items after active index (which is now at newCurrentIndex)
    final suffixSources = <AudioSource>[];
    for (int i = newCurrentIndex + 1; i < newQueue.length; i++) {
      suffixSources.add(_toSourceWithPaths(newQueue[i], offlinePaths));
    }
    if (suffixSources.isNotEmpty) {
      await _playlist!.addAll(suffixSources);
    }

    _playlistOffset = 0;
  }

  /// Clears the audio source and queue. Must be called AFTER player.stop().
  Future<void> clearQueue() async {
    _skips.cancel();
    _target = null;
    _currentQueue.clear();
    _playlist = null;
    _playlistOffset = 0;
    if (_isDesktopBridge) {
      _desktopCompletionSub?.cancel();
      _desktopCompletionSub = null;
      _desktopIndex = 0;
      _desktopTargetIndex = 0;
    }
  }

  Future<void> _rebuildSourceUnlocked(
    int startIndex, {
    Duration? initialPosition,
    bool decided = false,
  }) async {
    if (_currentQueue.isEmpty) return;
    final offlinePaths = await _precomputeOfflinePaths(_currentQueue);
    _lowChildren.clear();
    // A song that starts from the top (not a reorder or a swap) may fast-start.
    final startsNew = !decided && initialPosition == null;
    if (startsNew) {
      await _prepareLanding(startIndex.clamp(0, _currentQueue.length - 1), offlinePaths);
    }
    await _rebuildSourceDecided(startIndex, offlinePaths, initialPosition);
    if (startsNew) _startFullFetch(startIndex.clamp(0, _currentQueue.length - 1));
  }

  Future<void> _rebuildSourceDecided(
    int startIndex,
    Map<String, String?> offlinePaths,
    Duration? initialPosition,
  ) async {
    if (_isDesktopBridge) {
      // ── Desktop: ConcatenatingAudioSource is not supported by
      // just_audio_media_kit 2.1.0. Play one track at a time and advance
      // manually on completion.
      final start = startIndex.clamp(0, _currentQueue.length - 1);
      _desktopTargetIndex = start;
      _desktopIndex = start;
      _emitDesktopMediaItem(start);
      await _desktopLoadTrack(
        start,
        offlinePaths,
        initialPosition: initialPosition,
      );
      _startDesktopCompletionListener();
      return;
    }

    // ── Non-Desktop: original ConcatenatingAudioSource path ──────────────────
    // MEM-OPT: Cap at 100 sources. With a full album or shuffle queue of 500+
    // songs, ConcatenatingAudioSource pre-buffers adjacent tracks and holds a
    // MediaItem (~1 KB) per child. 100 songs = ~100 KB of tags + buffer memory.
    // Songs beyond the cap remain in _currentQueue / PlayerState for display.
    const int maxConcatSources = 100;
    final int effectiveStart;
    final int initialIndex;
    if (_currentQueue.length <= maxConcatSources) {
      effectiveStart = 0;
      initialIndex = startIndex.clamp(0, _currentQueue.length - 1);
    } else {
      effectiveStart = startIndex.clamp(0, _currentQueue.length - 1);
      initialIndex = 0;
    }
    _playlistOffset = effectiveStart;

    // Include the start track and as many subsequent songs as fit in the cap.
    final endIdx = (effectiveStart + maxConcatSources).clamp(0, _currentQueue.length);
    final sourceSongs = _currentQueue.sublist(effectiveStart, endIdx);
    final List<AudioSource> sources = sourceSongs
        .map((song) => _toSourceWithPaths(song, offlinePaths))
        .toList();
    _playlist = ConcatenatingAudioSource(
      useLazyPreparation: true,
      children: sources,
    );
    // Bounded like the desktop path: this runs inside the player's queue lock,
    // so a connection that never answers would otherwise hold every later
    // play/skip/queue edit behind it for good.
    await player
        .setAudioSource(
          _playlist!,
          initialIndex: initialIndex,
          initialPosition: initialPosition,
        )
        .timeout(
          const Duration(seconds: 30),
          onTimeout: () => throw TimeoutException('[NaviAudioHandler] setAudioSource timed out'),
        );
    if (_repeatMode != LoopMode.off) {
      await player.setLoopMode(_repeatMode);
    }
  }

  // ---------------------------------------------------------------------------
  // Desktop single-source bridge
  // ---------------------------------------------------------------------------

  int _indexOfSong(Song song, int hint) {
    if (hint < _currentQueue.length && _currentQueue[hint].id == song.id) return hint;
    var best = -1;
    for (var i = 0; i < _currentQueue.length; i++) {
      if (_currentQueue[i].id == song.id && (best < 0 || (i - hint).abs() < (best - hint).abs())) best = i;
    }
    return best;
  }

  /// Loads the track on desktop. False when loading failed (error or timeout,
  /// already handled by skipping on); a load a newer request replaced is not a failure.
  Future<bool> _desktopLoadTrack(
    int index,
    Map<String, String?> offlinePaths, {
    Duration? initialPosition,
  }) async {
    if (index < 0 || index >= _currentQueue.length) return false;
    final generation = ++_desktopLoadGeneration;
    _desktopLoading = true;
    try {
      final song = _currentQueue[index];
      // Heard before in this session: play the cached copy, no request.
      final cached = CacheSettingsService().getMusicCacheEnabled() &&
              offlinePaths[song.id] == null &&
              LocalLibraryIndex.instance.pathFor(song.id) == null
          ? await PlayCache.instance.completeFile(song.id, _cacheQuality)
          : null;
      if (cached != null) {
        StreamQualityRegistry.instance.record(
          song.id,
          StreamQuality(
            format: _transcodingService.getCurrentFormat(),
            maxBitRate: _transcodingService.getCurrentBitrate() ?? 0,
          ),
        );
      }
      final source = cached != null
          ? AudioSource.uri(Uri.file(cached.path), tag: _mediaTag(song, isLocal: false))
          : _toSourceWithPaths(song, offlinePaths);
      await player
          .setAudioSource(source, initialPosition: initialPosition)
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () =>
                throw TimeoutException('[Desktop] _desktopLoadTrack timed out'),
          );
      if (generation != _desktopLoadGeneration) {
        debugPrint('⚡ [Desktop] Load for track $index superseded by generation $_desktopLoadGeneration');
        return true;
      }
      // The queue may have been edited while this loaded: the song keeps
      // playing wherever it is now, not at the position it was asked for.
      final at = _indexOfSong(song, index);
      if (at < 0) return true;
      _desktopIndex = at;
      _desktopTargetIndex = at;
      _emitDesktopMediaItem(at);
      _trackRecentlyPlayed(song.id);
      _scheduleWarm(at);
      _scheduleIdentityCheck();
      debugPrint('🎵 [Desktop] Loaded track $at: ${song.title}');
      return true;
    } on PlayerInterruptedException {
      // Expected when a newer load supersedes this one (e.g. rapid Next press).
      // Safe to swallow — the newer load will complete instead.
      debugPrint('⚡ [Desktop] Load interrupted (superseded by newer request)');
      return true;
    } on PlayerException catch (e) {
      debugPrint(
        '❌ [Desktop] PlayerException loading track $index: ${e.message}',
      );
      if (generation == _desktopLoadGeneration) {
        _handleDesktopLoadError(index, e);
      }
      return false;
    } on TimeoutException catch (e) {
      debugPrint('❌ [Desktop] Timeout loading track $index: $e');
      if (generation == _desktopLoadGeneration) {
        _handleDesktopLoadError(index, e);
      }
      return false;
    } finally {
      if (generation == _desktopLoadGeneration) {
        _desktopLoading = false;
      }
    }
  }

  void _handleDesktopLoadError(int failedIndex, Object error) {
    if (_currentQueue.isEmpty) return;
    if (_networkDown) {
      _awaitingNetwork = true; // not the song's fault: wait, do not skip
      return;
    }
    debugPrint('⚠️ [Desktop] Handling load error for track $failedIndex. Attempting safe advance...');
    if (failedIndex + 1 < _currentQueue.length) {
      unawaited(_desktopSkipToNext());
    } else if (failedIndex > 0) {
      _desktopIndex = failedIndex - 1;
      _desktopTargetIndex = _desktopIndex;
      _emitDesktopMediaItem(_desktopIndex);
    }
  }

  void _emitDesktopMediaItem(int index) {
    if (index < 0 || index >= _currentQueue.length) return;
    final song = _currentQueue[index];
    final localCoverPath = OfflineService().getLocalCoverArtPath(song.id);
    final artUri = _mediaArtUri(song, localCoverPath);
    mediaItem.add(
      MediaItem(
        id: song.id,
        title: song.title,
        artist: song.artist,
        album: song.album,
        genre: song.genre,
        artUri: artUri,
        duration: Duration(seconds: song.duration),
        extras: {'composer': song.composer, 'isLocal': localCoverPath != null},
      ),
    );
  }

  /// True when the finished track was the last one and nothing repeats.
  /// (With more than 100 queued songs the concatenated source ends before the
  /// queue does; the player notifier advances those itself.)
  bool _atQueueEnd() {
    if (_repeatMode != LoopMode.off || _currentQueue.isEmpty) return false;
    final index = _currentGlobalIndex();
    return index == null || index >= _currentQueue.length - 1;
  }

  /// just_audio keeps `playing` true after the last track completes, so the
  /// UI would show Pause with a full bar forever. Pause, then rewind so Play
  /// restarts the last song.
  Future<void> _stopAtQueueEnd() async {
    debugPrint('🏁 [NaviAudioHandler] End of queue, stopping.');
    try {
      await player.pause();
      // Let the completion listeners that read the final position (scrobble,
      // listening stats) run before it is rewound.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (player.playing) return; // something started playback meanwhile
      await player.seek(Duration.zero);
    } catch (e) {
      debugPrint('⚠️ [NaviAudioHandler] Stop at queue end failed: $e');
    }
  }

  void _startDesktopCompletionListener() {
    _desktopCompletionSub?.cancel();
    _desktopCompletionSub = player.playerStateStream.listen((state) async {
      if (state.processingState != ProcessingState.completed) return;
      // Guard: if PlayerNotifier or a manual skip already kicked off a load,
      // don't double-advance.
      if (_desktopLoading) {
        debugPrint('⚡ [Desktop] Completion skipped (load already in progress)');
        return;
      }
      debugPrint('🏁 [Desktop] Track completed, advancing...');

      // Repeat one — restart current track
      if (_repeatMode == LoopMode.one) {
        await player.seek(Duration.zero);
        await player.play();
        return;
      }

      int next = _desktopTargetIndex + 1;
      if (next >= _currentQueue.length) {
        if (_repeatMode == LoopMode.all) {
          next = 0; // wrap around
        } else {
          await _stopAtQueueEnd();
          return;
        }
      }

      _desktopTargetIndex = next;
      _desktopIndex = next;
      _emitDesktopMediaItem(next);

      final offlinePaths = await _precomputeOfflinePaths(_currentQueue);
      try {
        await _desktopLoadTrack(next, offlinePaths);
        if (!player.playing) await player.play();
      } catch (e) {
        // Network glitch or timeout loading the next track — retry once after
        // a short delay instead of silently freezing the player.
        debugPrint('❌ [Desktop] Failed to load next track ($e). Retrying in 2s…');
        await Future.delayed(const Duration(seconds: 2));
        // Re-check queue is still valid after the delay.
        if (next < _currentQueue.length) {
          try {
            final retryPaths = await _precomputeOfflinePaths(_currentQueue);
            await _desktopLoadTrack(next, retryPaths);
            if (!player.playing) await player.play();
          } catch (e2) {
            debugPrint('❌ [Desktop] Retry also failed ($e2). Skipping to next…');
            // Try the track after that to avoid permanent freeze.
            final fallback = next + 1;
            if (fallback < _currentQueue.length) {
              final fallbackPaths = await _precomputeOfflinePaths(_currentQueue);
              try {
                await _desktopLoadTrack(fallback, fallbackPaths);
                if (!player.playing) await player.play();
              } catch (_) {
                debugPrint('❌ [Desktop] Fallback also failed. Player stopped.');
              }
            }
          }
        }
      }
    });
  }

  Future<void> _desktopSkipToNext() async {
    if (_currentQueue.isEmpty) return;
    int next = _desktopTargetIndex + 1;
    if (next >= _currentQueue.length) {
      if (_repeatMode == LoopMode.all) {
        next = 0;
      } else {
        return;
      }
    }
    _desktopTargetIndex = next;
    _desktopIndex = next;
    // Holds the completion listener back until the settled song has loaded.
    _desktopLoading = true;
    _requestSkip(next);
  }

  Future<void> _desktopSkipToPrevious() async {
    if (_currentQueue.isEmpty) return;
    // If more than 3 seconds in, restart current track
    if (!_skips.hasPending && player.position.inSeconds > 3) {
      await player.seek(Duration.zero);
      return;
    }
    int prev = _desktopTargetIndex - 1;
    if (prev < 0) {
      if (_repeatMode == LoopMode.all) {
        prev = _currentQueue.length - 1;
      } else {
        await player.seek(Duration.zero);
        return;
      }
    }
    _desktopTargetIndex = prev;
    _desktopIndex = prev;
    _desktopLoading = true;
    _requestSkip(prev);
  }

  /// Current index — Desktop uses _desktopIndex, other platforms use player.currentIndex.
  /// While a skip is settling this is the song skipped to, the one the UI shows.
  int get currentIndex =>
      _targetIndex ??
      (_isDesktopBridge ? _desktopIndex : (_playlistOffset + (player.currentIndex ?? 0)));

  /// Platform-adaptive index jump.
  /// On Desktop: loads the track at [index] via the single-source bridge.
  /// On other platforms: uses just_audio's seek(Duration.zero, index: index).
  Future<void> jumpToIndex(int index) async {
    if (index < 0 || index >= _currentQueue.length) return;
    await _jumpNow(index);
  }

  /// An explicit choice (a tap on the queue): no settling, and any skip still
  /// waiting or loading is dropped. Errors reach the caller.
  Future<void> _jumpNow(int index) {
    if (_isDesktopBridge) {
      _desktopTargetIndex = index;
      _desktopIndex = index;
      _desktopLoading = true;
      _emitDesktopMediaItem(index);
    }
    identityLog.note('jump to $index ${_currentQueue[index].id}');
    _aimAt(index);
    _explicitJump = true;
    return _skips.loadNow(index);
  }

  /// Override BaseAudioHandler.skipToQueueItem so callers (and platform media
  /// controls) land on the correct track on Desktop single-source mode.
  @override
  Future<void> skipToQueueItem(int index) async {
    index += _carQueueOffset; // the car's queue may be a window of ours
    if (index < 0 || index >= _currentQueue.length) return;
    await _jumpNow(index);
  }

  Future<void> _updateQueueAfterAnchor(
    int anchorIndex, {
    bool preferMoveBasedReorder = false,
    String? preserveActiveSongId,
  }) async {
    if (_isDesktopBridge) {
      _desktopIndex = anchorIndex;
      _desktopTargetIndex = anchorIndex;
      _emitDesktopMediaItem(anchorIndex);
      return;
    }

    if (_playlist == null) {
      final savedPosition = player.position;
      final wasPlaying = player.playing;
      await _rebuildSourceUnlocked(anchorIndex, initialPosition: savedPosition);
      if (wasPlaying) _resume();
      return;
    }

    await _moveBasedReorder(
      anchorIndex,
      preserveActiveSongId: preserveActiveSongId,
    );
  }

  Future<void> _moveBasedReorder(
    int anchorIndex, {
    String? preserveActiveSongId,
  }) async {
    debugPrint('🎵 [NaviAudioHandler] _moveBasedReorder at anchor: $anchorIndex');
    final int n = _currentQueue.length;
    final int playlistLen = _playlist!.children.length;
    // Queues over the source cap load a window starting at _playlistOffset;
    // reorder within that window rather than treating the size difference
    // as divergence (which rebuilt the source: an audible gap on every
    // Smart Shuffle reorder of a long playlist).
    final int windowEnd = (_playlistOffset + playlistLen).clamp(0, n);
    final List<Song> window = _playlistOffset < windowEnd
        ? _currentQueue.sublist(_playlistOffset, windowEnd)
        : const <Song>[];
    final loadedIds = [
      for (final src in _playlist!.children)
        if (src.sequence.isNotEmpty && src.sequence.first.tag is MediaItem) (src.sequence.first.tag as MediaItem).id,
    ]..sort();
    final windowIds = [for (final s in window) s.id]..sort();
    // The same songs the same number of times: moves alone can then match them.
    final sameSongs = window.length == playlistLen && const ListEquality<String>().equals(loadedIds, windowIds);

    // Guard: if the loaded sources hold different songs from the queue
    // window, move-based reorder is unsafe — fall back to a full source
    // rebuild to prevent the "Not in inclusive range 0..N: N+1" RangeError.
    if (!sameSongs) {
      final activeId = preserveActiveSongId ?? _currentQueue[anchorIndex.clamp(0, n - 1)].id;
      final activeIdx = _currentQueue.indexWhere((song) => song.id == activeId);
      final liveIndex = player.currentIndex;
      final liveTag = liveIndex != null && liveIndex < playlistLen
          ? _playlist!.children[liveIndex].sequence.firstOrNull?.tag
          : null;
      if (activeIdx >= 0 && liveTag is MediaItem && liveTag.id == activeId) {
        // The playing song is loaded: replace everything around it without
        // touching it, so the audio never stops.
        debugPrint('ℹ️ [Reorder] sources differ from queue — replacing around the playing song');
        await _updateQueuePreservingCurrentUnlocked(List<Song>.from(_currentQueue), activeIdx);
        return;
      }
      debugPrint('⚠️ [Reorder] playing song not loaded — rebuilding source at anchor $anchorIndex');
      final savedPosition = player.position;
      await _rebuildSourceUnlocked(
        (activeIdx >= 0 ? activeIdx : currentIndex).clamp(0, n - 1),
        initialPosition: savedPosition,
      );
      if (player.playing) _resume();
      return;
    }

    final List<String> liveIds = List.generate(playlistLen, (i) {
      final src = _playlist!.children[i];
      if (src.sequence.isNotEmpty && src.sequence.first.tag is MediaItem) {
        return (src.sequence.first.tag as MediaItem).id;
      }
      return '';
    });

    for (int targetIdx = 0; targetIdx < playlistLen; targetIdx++) {
      final wantedId = window[targetIdx].id;
      if (liveIds[targetIdx] == wantedId) continue;
      final fromIdx = liveIds.indexOf(wantedId, targetIdx + 1);
      if (fromIdx == -1) continue;
      await _playlist!.move(fromIdx, targetIdx);
      final moved = liveIds.removeAt(fromIdx);
      liveIds.insert(targetIdx, moved);
    }

    // Smart-local refills are allowed to overlap the end of a track. In that
    // case the audio engine may advance while the source moves are happening.
    // Seeking to the original anchor here would rewind playback to the song
    // that was active when the refill started, creating a UI/audio mismatch.
    // ConcatenatingAudioSource.move keeps the active media item in place, so
    // preserve that item and let just_audio maintain its live index.
    if (preserveActiveSongId == null) {
      final currentLiveIndex = currentIndex;
      final localAnchor = anchorIndex - _playlistOffset;
      if (currentLiveIndex != anchorIndex && localAnchor >= 0 && localAnchor < playlistLen) {
        await player.seek(player.position, index: localAnchor);
      }
    }
    if (player.playing) player.play();
  }

  // ---------------------------------------------------------------------------
  // Incremental queue mutations
  // ---------------------------------------------------------------------------

  Future<void> insertNext(Song song) async {
    await insertAllNext([song]);
  }

  // The loaded sources are a window on the queue:
  // `queue[_playlistOffset ..< _playlistOffset + children.length]`. It may stop
  // short of the queue's end (long queues load 100 songs). These two keep that
  // true through every edit; anything outside the window only moves the offset.

  /// [songs] have just been inserted into the queue at [at].
  Future<void> _windowInsert(int at, List<Song> songs) async {
    final pl = _playlist;
    if (pl == null) return;
    final local = at - _playlistOffset;
    if (local < 0) {
      _playlistOffset += songs.length;
    } else if (local <= pl.children.length) {
      await pl.insertAll(local, songs.map(_toSource).toList());
    }
    // Beyond the window: appending a source here would put this song's audio
    // where a different song belongs. It is loaded when the window gets there.
  }

  /// Queue items [start, end) have just been removed.
  Future<void> _windowRemove(int start, int end) async {
    final pl = _playlist;
    if (pl == null) return;
    final offset = _playlistOffset;
    final length = pl.children.length;
    final before = (end < offset ? end : offset) - start;
    final localStart = (start > offset ? start : offset) - offset;
    final localEnd = (end < offset + length ? end : offset + length) - offset;
    if (before > 0) _playlistOffset -= before;
    if (localEnd > localStart) await pl.removeRange(localStart, localEnd);
  }

  Future<void> insertAllNext(List<Song> songs, {int? atIndex}) =>
      songs.isEmpty ? Future.value() : _edit('insert ${songs.length} at ${atIndex ?? 'next'}',
          () => _insertAllNextUnlocked(songs, atIndex: atIndex));

  Future<void> _insertAllNextUnlocked(List<Song> songs, {int? atIndex}) async {
    final wasEmpty = _currentQueue.isEmpty;
    final targetIndex = (atIndex ?? (currentIndex + 1)).clamp(0, _currentQueue.length);

    _currentQueue.insertAll(targetIndex, songs);
    final unTarget = targetIndex.clamp(0, _unshuffledQueue.length);
    _unshuffledQueue.insertAll(unTarget, songs);

    if (_isDesktopBridge) {
      if (wasEmpty) {
        await _rebuildSourceUnlocked(0);
      } else if (targetIndex <= _desktopIndex) {
        _desktopIndex += songs.length;
        _desktopTargetIndex += songs.length;
      }
      return;
    }

    if (_playlist != null) {
      if (wasEmpty) {
        await _rebuildSourceUnlocked(0);
      } else {
        await _windowInsert(targetIndex, songs);
      }
    }
  }

  Future<void> addToQueue(Song song) async {
    await addAllToQueue([song]);
  }

  Future<void> addAllToQueue(List<Song> songs) =>
      songs.isEmpty ? Future.value() : _edit('append ${songs.length}', () => _addAllToQueueUnlocked(songs));

  Future<void> _addAllToQueueUnlocked(List<Song> songs) async {
    final wasEmpty = _currentQueue.isEmpty;
    final end = _currentQueue.length;
    _currentQueue.addAll(songs);
    _unshuffledQueue.addAll(songs);

    if (wasEmpty) {
      await _rebuildSourceUnlocked(0);
    } else {
      await _windowInsert(end, songs);
    }
  }

  Future<void> removeFromQueue(int index) =>
      _edit('remove $index', () => _removeFromQueueUnlocked(index));

  Future<void> _removeFromQueueUnlocked(int index) async {
    if (index < 0 || index >= _currentQueue.length) return;

    bool needsRebuild = true;
    if (_isDesktopBridge) {
      if (index < _desktopIndex) {
        _desktopIndex--;
        needsRebuild = false; // Currently playing track is unaffected
      } else if (index > _desktopIndex) {
        needsRebuild = false; // Currently playing track is unaffected
      }

      if (index < _desktopTargetIndex) {
        _desktopTargetIndex--;
      }
      _desktopTargetIndex = _desktopTargetIndex.clamp(
        0,
        _currentQueue.length - 2 >= 0 ? _currentQueue.length - 2 : 0,
      );
    }

    final song = _currentQueue.removeAt(index);
    final unIdx = _unshuffledQueue.indexWhere((s) => s.id == song.id);
    if (unIdx != -1) _unshuffledQueue.removeAt(unIdx);

    if (_playlist != null) {
      await _windowRemove(index, index + 1);
    } else if (needsRebuild) {
      await _rebuildSourceUnlocked(
        currentIndex.clamp(0, _currentQueue.length - 1),
      );
    }
  }

  Future<void> pruneRange(int start, int end) =>
      _edit('prune $start..$end', () => _pruneRangeUnlocked(start, end));

  Future<void> _pruneRangeUnlocked(int start, int end) async {
    if (start < 0 || end > _currentQueue.length || start >= end) return;

    final removedSongs = _currentQueue.sublist(start, end);
    _currentQueue.removeRange(start, end);
    for (final song in removedSongs) {
      _unshuffledQueue.removeWhere((s) => s.id == song.id);
    }

    if (_isDesktopBridge) {
      final prunedCount = end - start;
      if (_desktopIndex >= start && _desktopIndex < end) {
        _desktopIndex = start.clamp(0, _currentQueue.length - 1);
      } else if (_desktopIndex >= end) {
        _desktopIndex -= prunedCount;
      }

      if (_desktopTargetIndex >= start && _desktopTargetIndex < end) {
        _desktopTargetIndex = start.clamp(0, _currentQueue.length - 1);
      } else if (_desktopTargetIndex >= end) {
        _desktopTargetIndex -= prunedCount;
      }
    }

    await _windowRemove(start, end);
  }

  Future<void> reorderQueue(
    int oldIndex,
    int newIndex, {
    bool isShuffleMode = false,
  }) => _edit('move $oldIndex to $newIndex', () => _reorderQueueUnlocked(oldIndex, newIndex));

  Future<void> _reorderQueueUnlocked(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _currentQueue.length) return;
    if (newIndex < 0 || newIndex >= _currentQueue.length) return;

    if (_isDesktopBridge) {
      if (oldIndex == _desktopIndex) {
        _desktopIndex = newIndex;
      } else if (oldIndex < _desktopIndex && newIndex >= _desktopIndex) {
        _desktopIndex--;
      } else if (oldIndex > _desktopIndex && newIndex <= _desktopIndex) {
        _desktopIndex++;
      }

      if (oldIndex == _desktopTargetIndex) {
        _desktopTargetIndex = newIndex;
      } else if (oldIndex < _desktopTargetIndex && newIndex >= _desktopTargetIndex) {
        _desktopTargetIndex--;
      } else if (oldIndex > _desktopTargetIndex && newIndex <= _desktopTargetIndex) {
        _desktopTargetIndex++;
      }
    }

    // Where the window ends and what is playing, before the queue moves.
    final pl = _playlist;
    final length = pl?.children.length ?? 0;
    final from = oldIndex - _playlistOffset;
    final to = newIndex - _playlistOffset;
    final movesPlaying = pl != null && player.currentIndex == from;

    final song = _currentQueue.removeAt(oldIndex);
    _currentQueue.insert(newIndex, song);

    final unIdx = _unshuffledQueue.indexWhere((s) => s.id == song.id);
    if (unIdx != -1) {
      final unSong = _unshuffledQueue.removeAt(unIdx);
      final targetUnIdx = newIndex.clamp(0, _unshuffledQueue.length);
      _unshuffledQueue.insert(targetUnIdx, unSong);
    }

    if (pl == null) return;
    if (from >= 0 && from < length && to >= 0 && to < length) {
      await pl.move(from, to);
    } else if (movesPlaying) {
      // The playing song was dragged outside the loaded window.
      final savedPosition = player.position;
      await _rebuildSourceUnlocked(newIndex, initialPosition: savedPosition);
      if (player.playing) _resume();
    } else {
      await _windowRemove(oldIndex, oldIndex + 1);
      await _windowInsert(newIndex, [song]);
    }
  }

  // ---------------------------------------------------------------------------
  // 1. Standard Fisher-Yates
  // ---------------------------------------------------------------------------
  Future<void> standardShuffle() => _edit('shuffle standard', _standardShuffle);

  Future<void> _standardShuffle() async {
    if (_currentQueue.isEmpty) return;
    final currentIndex = this.currentIndex;
    final safeIndex = currentIndex.clamp(0, _currentQueue.length - 1);
    final currentSong = _currentQueue[safeIndex];
    final fullPool = _unshuffledQueue.isNotEmpty ? _unshuffledQueue : _currentQueue;
    final pool = fullPool.where((s) => s.id != currentSong.id).toList();
    if (pool.isEmpty) return;
    final shuffled = await compute(standardShuffleIsolate, pool);
    _currentQueue = [currentSong, ...shuffled];
    await _updateQueueAfterAnchor(0);
  }

  /// True Shuffle: unheard songs (per ShuffleBag) first, then the heard ones,
  /// each in uniform random order; the playing song stays first.
  Future<void> bagShuffle(Set<String> heard) => _edit('shuffle bag', () => _bagShuffle(heard));

  Future<void> _bagShuffle(Set<String> heard) async {
    if (_currentQueue.isEmpty) return;
    final safeIndex = currentIndex.clamp(0, _currentQueue.length - 1);
    final currentSong = _currentQueue[safeIndex];
    final fullPool = _unshuffledQueue.isNotEmpty ? _unshuffledQueue : _currentQueue;
    final pool = fullPool.where((s) => s.id != currentSong.id).toList();
    if (pool.isEmpty) return;
    final shuffled = await compute(bagShuffleIsolate, <String, dynamic>{'songs': pool, 'heard': heard.toList()});
    _currentQueue = [currentSong, ...shuffled];
    await _updateQueueAfterAnchor(0);
  }

  // ---------------------------------------------------------------------------
  // 2. Dithered Position Shuffle
  // ---------------------------------------------------------------------------
  Future<void> ditheredPositionShuffle(ShufflePreference preference) =>
      _edit('shuffle dithered', () => _ditheredPositionShuffle(preference));

  Future<void> _ditheredPositionShuffle(ShufflePreference preference) async {
    if (_currentQueue.isEmpty) return;
    debugPrint('🚀 [SHUFFLE] Dithered Position ($preference)');
    final currentIndex = this.currentIndex;
    final safeIndex = currentIndex.clamp(0, _currentQueue.length - 1);
    final currentSong = _currentQueue[safeIndex];
    final fullPool = _unshuffledQueue.isNotEmpty ? _unshuffledQueue : _currentQueue;
    final pool = fullPool.where((s) => s.id != currentSong.id).toList();
    if (pool.isEmpty) return;
    final result = await compute(
      ditheredPositionShuffleIsolate,
      <String, dynamic>{'songs': pool, 'pref': preference.index},
    );
    debugPrint('✅ [SHUFFLE] Dithered result: ${result.length} songs');
    _currentQueue = [currentSong, ...result];
    await _updateQueueAfterAnchor(0);
  }

  Future<void> spotifyDitherShuffle(ShufflePreference preference) =>
      ditheredPositionShuffle(preference);

  // ---------------------------------------------------------------------------
  // 3. Merge-Shuffle
  // ---------------------------------------------------------------------------
  Future<void> mergeShuffle(ShufflePreference preference) =>
      _edit('shuffle merge', () => _mergeShuffle(preference));

  Future<void> _mergeShuffle(ShufflePreference preference) async {
    if (_currentQueue.isEmpty) return;
    debugPrint('🚀 [SHUFFLE] Merge-Shuffle ($preference)');
    final currentIndex = this.currentIndex;
    final safeIndex = currentIndex.clamp(0, _currentQueue.length - 1);
    final currentSong = _currentQueue[safeIndex];
    final fullPool = _unshuffledQueue.isNotEmpty ? _unshuffledQueue : _currentQueue;
    final pool = fullPool.where((s) => s.id != currentSong.id).toList();
    if (pool.isEmpty) return;
    final result = await compute(mergeShuffleIsolate, <String, dynamic>{
      'songs': pool,
      'pref': preference.index,
    });
    debugPrint('✅ [SHUFFLE] Merge result: ${result.length} songs');
    _currentQueue = [currentSong, ...result];
    await _updateQueueAfterAnchor(0);
  }

  // ---------------------------------------------------------------------------
  // 4. Weighted Shuffle
  // ---------------------------------------------------------------------------
  Future<void> youtubeWeightedShuffle() => _edit('shuffle weighted', _youtubeWeightedShuffle);

  Future<void> _youtubeWeightedShuffle() async {
    if (_currentQueue.isEmpty) return;
    debugPrint('🚀 [SHUFFLE] Weighted Shuffle (O(n log n))');
    final currentIndex = this.currentIndex;
    final safeIndex = currentIndex.clamp(0, _currentQueue.length - 1);
    final currentSong = _currentQueue[safeIndex];
    final fullPool = _unshuffledQueue.isNotEmpty ? _unshuffledQueue : _currentQueue;
    final pool = fullPool.where((s) => s.id != currentSong.id).toList();
    if (pool.isEmpty) return;
    final shuffled = await compute(weightedShuffleIsolate, pool);
    _currentQueue = [currentSong, ...shuffled];
    await _updateQueueAfterAnchor(0);
  }

  // ---------------------------------------------------------------------------
  // 5. Album-Aware Shuffle
  // ---------------------------------------------------------------------------
  Future<void> albumAwareShuffle({bool shuffleTracksWithinAlbum = false}) =>
      _edit('shuffle album', () => _albumAwareShuffle(shuffleTracksWithinAlbum));

  Future<void> _albumAwareShuffle(bool shuffleTracksWithinAlbum) async {
    if (_currentQueue.isEmpty) return;
    debugPrint(
      '🚀 [SHUFFLE] Album-Aware (shuffleTracks=$shuffleTracksWithinAlbum)',
    );
    final currentIndex = this.currentIndex;
    final safeIndex = currentIndex.clamp(0, _currentQueue.length - 1);
    final currentSong = _currentQueue[safeIndex];
    final fullPool = _unshuffledQueue.isNotEmpty ? _unshuffledQueue : _currentQueue;
    final pool = fullPool.where((s) => s.id != currentSong.id).toList();
    if (pool.isEmpty) return;
    final result = await compute(albumAwareShuffleIsolate, <String, dynamic>{
      'songs': pool,
      'shuffleTracks': shuffleTracksWithinAlbum,
    });
    debugPrint('✅ [SHUFFLE] Album-Aware result: ${result.length} songs');
    _currentQueue = [currentSong, ...result];
    await _updateQueueAfterAnchor(0);
  }

  // ---------------------------------------------------------------------------
  // 6. Recency-Dampened Weighted Shuffle
  // ---------------------------------------------------------------------------
  Future<void> recencyDampenedWeightedShuffle() =>
      _edit('shuffle recency', _recencyDampenedWeightedShuffle);

  Future<void> _recencyDampenedWeightedShuffle() async {
    if (_currentQueue.isEmpty) return;
    debugPrint(
      '🚀 [SHUFFLE] Recency-Dampened Weighted Shuffle '
      '(window=$_recencyWindow, recent=${_recentlyPlayedIds.length})',
    );
    final currentIndex = this.currentIndex;
    final safeIndex = currentIndex.clamp(0, _currentQueue.length - 1);
    final currentSong = _currentQueue[safeIndex];
    final fullPool = _unshuffledQueue.isNotEmpty ? _unshuffledQueue : _currentQueue;
    final pool = fullPool.where((s) => s.id != currentSong.id).toList();
    if (pool.isEmpty) return;
    final result = await compute(
      recencyDampenedShuffleIsolate,
      <String, dynamic>{
        'songs': pool,
        'recentIds': _recentlyPlayedIds.toList(),
      },
    );
    _currentQueue = [currentSong, ...result];
    await _updateQueueAfterAnchor(0);
  }

  // ---------------------------------------------------------------------------
  // 7. Smart Local Shuffle
  //
  // FIX-LAG: count is now capped at _maxServerRequestCount (15).
  //
  // computeSmartLocalOrder() — Phase 1: HTTP fetch only, no platform channel.
  // commitSmartLocalOrder()  — Phase 2: apply order to player.
  // smartLocalShuffle()      — convenience wrapper (compute + commit).
  //
  // The count cap means:
  //   • Initial load: server receives count=15 instead of count=N.
  //     Response time drops from proportional-to-N to flat ~200ms.
  //   • setAudioSource: called with 16 sources (seed + 15) not N sources.
  //     Platform channel work drops by ~(N-16)/N.
  //   • Pool-based refill: each batch is also 15 songs max.
  // ---------------------------------------------------------------------------

  /// Phase 2: apply pre-computed order to _currentQueue and the player.
  Future<void> commitSmartLocalOrder({
    required List<Song> pastAndPresent,
    required List<Song> orderedFuture,
    required int anchorIndex,
    bool preferMoveBasedReorder = false,
  }) => _edit('smart order', () => _commitSmartLocalOrder(
        pastAndPresent: pastAndPresent,
        orderedFuture: orderedFuture,
        anchorIndex: anchorIndex,
        preferMoveBasedReorder: preferMoveBasedReorder,
      ));

  Future<void> _commitSmartLocalOrder({
    required List<Song> pastAndPresent,
    required List<Song> orderedFuture,
    required int anchorIndex,
    required bool preferMoveBasedReorder,
  }) async {
    debugPrint('🎵 [NaviAudioHandler] commitSmartLocalOrder: past=${pastAndPresent.length}, future=${orderedFuture.length}');
    for (int i = 0; i < orderedFuture.length; i++) {
      debugPrint('   Next ${i + 1}. ${orderedFuture[i].title}');
    }
    // Capture the audio engine's active song before replacing the in-memory
    // queue. A Smart Shuffle refill can finish at the same moment playback
    // advances, so the caller's numeric anchor may already be stale.
    String? activeSongId;
    if (preferMoveBasedReorder && _currentQueue.isNotEmpty) {
      final liveIndex = currentIndex;
      if (liveIndex >= 0 && liveIndex < _currentQueue.length) {
        activeSongId = _currentQueue[liveIndex].id;
      }
    }

    _currentQueue = [...pastAndPresent, ...orderedFuture];
    await _updateQueueAfterAnchor(
      anchorIndex,
      preferMoveBasedReorder: preferMoveBasedReorder,
      preserveActiveSongId: activeSongId,
    );
  }

  // ---------------------------------------------------------------------------
  // 8. Unshuffle
  // ---------------------------------------------------------------------------
  Future<void> unshuffle() => _edit('unshuffle', _unshuffle);

  Future<void> _unshuffle() async {
    if (_currentQueue.isEmpty || _unshuffledQueue.isEmpty) return;
    final currentIndex = this.currentIndex;
    final safeIndex = currentIndex.clamp(0, _currentQueue.length - 1);
    final currentSong = _currentQueue[safeIndex];
    _currentQueue = List.from(_unshuffledQueue);
    // Clamp anchor to the unshuffled queue length — songs added/removed since
    // the last setQueue can make safeIndex exceed _unshuffledQueue.length.
    final rawIndex = _unshuffledQueue.indexWhere((s) => s.id == currentSong.id);
    final anchorIndex = (rawIndex != -1 ? rawIndex : safeIndex).clamp(
      0,
      _currentQueue.length - 1,
    );
    await _updateQueueAfterAnchor(anchorIndex);
  }

  // ---------------------------------------------------------------------------
  // computeShuffle — for initial playlist shuffle play (non-smartLocal algos)
  //
  // FIX-LAG for smartLocal: count is capped to _maxServerRequestCount (15).
  // The pool-based design in PlayerNotifier means [pool] passed here for
  // smartLocal is already ≤15 songs; this cap is an additional safety net.
  // ---------------------------------------------------------------------------
  Future<List<Song>> computeShuffle(
    List<Song> pool,
    ShuffleAlgorithm algorithm,
    ShufflePreference preference, {
    bool albumShuffleTracks = false,
    Song? currentSong,
    String? contextName,
    Set<String> heard = const {},
  }) async {
    debugPrint('🎵 [NaviAudioHandler] computeShuffle: algorithm=$algorithm, poolSize=${pool.length}');
    switch (algorithm) {
      case ShuffleAlgorithm.standard:
        return compute(standardShuffleIsolate, pool);

      case ShuffleAlgorithm.trueRandom:
        return compute(bagShuffleIsolate, <String, dynamic>{'songs': pool, 'heard': heard.toList()});

      case ShuffleAlgorithm.spotify:
        return compute(ditheredPositionShuffleIsolate, <String, dynamic>{
          'songs': pool,
          'pref': preference.index,
        });

      case ShuffleAlgorithm.youtube:
        return compute(weightedShuffleIsolate, pool);

      case ShuffleAlgorithm.albumAware:
        return compute(albumAwareShuffleIsolate, <String, dynamic>{
          'songs': pool,
          'shuffleTracks': albumShuffleTracks,
        });

      case ShuffleAlgorithm.mergeShuffle:
        return compute(mergeShuffleIsolate, <String, dynamic>{
          'songs': pool,
          'pref': preference.index,
        });

      case ShuffleAlgorithm.recencyDampened:
        return compute(recencyDampenedShuffleIsolate, <String, dynamic>{
          'songs': pool,
          'recentIds': _recentlyPlayedIds.toList(),
        });

      case ShuffleAlgorithm.smartLocal:
        // Already handled externally via player_provider + v3 API.
        // Fall back to standard here if accidentally called.
        return compute(standardShuffleIsolate, pool);
    }
  }

  void updateSongWeight(Song song, bool suggestMore) {
    for (int i = 0; i < _currentQueue.length; i++) {
      if (_currentQueue[i].id == song.id) {
        final current = _currentQueue[i].dynamicWeight;
        final newWeight = suggestMore
            ? (current * 1.5).clamp(0.1, 10.0)
            : (current * 0.5).clamp(0.1, 10.0);
        _currentQueue[i] = _currentQueue[i].copyWith(dynamicWeight: newWeight);
        break;
      }
    }
  }

  bool _isRecovering = false;
  int? _lastFailedIndex;

  bool _networkDown = false;
  bool _awaitingNetwork = false;
  Timer? _restoreCheck;

  /// Whether the device has no connection. While it is down a stall or a
  /// failed load is the network, not the song: playback keeps what it has
  /// buffered and nothing is stopped, reloaded or skipped.
  bool get networkDown => _networkDown;

  void setNetworkDown(bool down) {
    if (_networkDown == down) return;
    _networkDown = down;
    if (down) {
      _restoreCheck?.cancel();
      return;
    }
    // Back online: a player still buffering usually resumes alone. Give it a
    // few seconds, then reload at the same spot if it is still stuck or failed.
    _restoreCheck?.cancel();
    _restoreCheck = Timer(const Duration(seconds: 6), () {
      if (_networkDown) return;
      final s = player.playerState;
      final stuck = _awaitingNetwork ||
          (s.playing &&
              (s.processingState == ProcessingState.idle ||
                  s.processingState == ProcessingState.loading ||
                  s.processingState == ProcessingState.buffering));
      _awaitingNetwork = false;
      if (stuck) unawaited(_recoverStuckPlayer());
    });
  }

  Future<void> _recoverStuckPlayer() async {
    if (_networkDown) {
      _awaitingNetwork = true;
      return;
    }
    if (_isRecovering) {
      debugPrint('⚡ [NaviAudioHandler] Recovery already in progress. Ignoring re-entrant call.');
      return;
    }
    _isRecovering = true;
    try {
      final int index = currentIndex;
      final Duration pos = player.position;
      final bool wasPlaying = player.playing;

      debugPrint('⚠️ [NaviAudioHandler] Stuck player detected at track index $index, position $pos. Attempting recovery...');

      if (_lastFailedIndex == index) {
        debugPrint('⚠️ [NaviAudioHandler] Track $index already failed once during recovery. Skipping to next track...');
        await _safeSkipToNext(wasPlaying);
        return;
      }
      _lastFailedIndex = index;

      // 1. Stop player to close hung network connections/decoders
      await player.stop();
      await Future.delayed(const Duration(seconds: 1));

      // 2. Re-resolve paths and reload source
      if (_isDesktopBridge) {
        final offlinePaths = await _precomputeOfflinePaths(_currentQueue);
        // A load that failed already skipped on; it is not a recovery, so the
        // "failed once" mark stays and a second failure on this track skips it.
        if (!await _desktopLoadTrack(index, offlinePaths, initialPosition: pos)) return;
      } else {
        await _edit('recover $index', () => _rebuildSourceUnlocked(currentIndex, initialPosition: pos));
      }

      // 3. Resume if it was playing. Not awaited: that held _isRecovering for
      // as long as the song played, so a second stall was never recovered.
      if (wasPlaying) _resume();
      _lastFailedIndex = null;
      debugPrint('✅ [NaviAudioHandler] Stuck player recovery successful!');
    } catch (e) {
      debugPrint('❌ [NaviAudioHandler] Stuck player recovery failed: $e. Skipping to next track...');
      await _safeSkipToNext(player.playing);
    } finally {
      _isRecovering = false;
    }
  }

  Future<void> _safeSkipToNext(bool wasPlaying) async {
    try {
      await skipToNext();
      if (wasPlaying) _resume();
    } catch (e2) {
      debugPrint('❌ [NaviAudioHandler] Skip to next track failed: $e2. Attempting jumpToIndex...');
      try {
        final nextIdx = (currentIndex + 1).clamp(0, _currentQueue.length - 1);
        await jumpToIndex(nextIdx);
        if (wasPlaying) _resume();
      } catch (e3) {
        debugPrint('❌ [NaviAudioHandler] jumpToIndex fallback also failed: $e3.');
      }
    }
  }

  Future<void> dispose() async {
    _restoreCheck?.cancel();
    _stuckTimer?.cancel();
    _stuckTimer = null;
    _warmTimer?.cancel();
    _identityTimer?.cancel();
    _skips.dispose();
    equalizer.onApplied = null;
    equalizer.dispose();
    await _probeSub?.cancel();
    await _fadeSub?.cancel();
    _fadeSub = null;
    for (final s in _subscriptions) {
      await s.cancel();
    }
    _subscriptions.clear();
    await _desktopCompletionSub?.cancel();
    _desktopCompletionSub = null;
    await player.stop();
    await player.dispose();
  }
}

/// A just_audio player as one voice of the Fast Start swap.
class _PlayerVoice implements SwapVoice {
  _PlayerVoice(this.p);
  final AudioPlayer p;

  @override
  Duration get position => p.position;
  @override
  Future<void> setVolume(double v) => p.setVolume(v);
  @override
  Future<void> seek(Duration to) => p.seek(to);
}
