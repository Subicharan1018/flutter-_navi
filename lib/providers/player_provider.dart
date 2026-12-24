import 'dart:async';
import 'dart:io' show Platform, ProcessInfo;
import 'dart:math';
import '../player/handover_window.dart';
import '../player/resume_position.dart';
import '../player/queue_snapshot.dart';
import '../player/shared_session.dart';
import '../offline_service.dart';
import '../player/offline_notice.dart' show needsNetworkToLoad;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart' hide PlaybackState;
import 'package:collection/collection.dart';
import '../models/song.dart';
import '../services/subsonic_service.dart';
import '../services/listening_event_collector.dart';
import 'settings_provider.dart';
import '../services/navi_audio_handler.dart';
import '../services/player_volume.dart';
import '../services/shuffle_bag.dart';
import '../utils/shuffle_payload.dart';
import '../features/rotation/logic/rotation_providers.dart' show backBiasProvider;
import '../core/hive_boxes.dart';
import '../core/app_constants.dart';

import '../services/scrobble_service.dart';
import '../main.dart';
import '../features/ai_shuffle/logic/shuffle_providers.dart';
import '../features/ai_shuffle/data/models/feedback_request.dart';
import '../features/ai_shuffle/data/models/recommended_song.dart';
import '../features/ai_shuffle/data/repositories/shuffle_exception.dart';
import '../features/offline/logic/offline_providers.dart' show offlineAccountProvider, savedPlaylistsStoreProvider;
import '../features/play_outbox/logic/play_event.dart';
import 'library_provider.dart';
import '../features/everyday/dont_count.dart';
import '../features/everyday/recent_queues.dart';
import '../features/everyday/song_trim.dart';
import '../features/everyday/song_trim_providers.dart';
import '../features/peak_moments/logic/reel.dart';
import '../features/peak_moments/logic/reel_provider.dart';
import '../features/everyday/recent_queues_providers.dart';
import '../services/session_sync_service.dart';
import 'session_sync_provider.dart';
import 'play_route.dart';
import '../features/local_library/logic/local_models.dart' show isLocalSongId;
import '../utils/async_lock.dart';
import '../utils/device_utils.dart';
import '../utils/user_activity.dart';

// ---------------------------------------------------------------------------
// Sync mode enum
// ---------------------------------------------------------------------------
enum SyncMode {
  /// Offline / reconnecting: local playback continues, no active-device enforcement
  standalone,

  /// This device is authoritative and active
  activeHere,

  /// Another device is active; local playback engine is stopped
  passive,

  /// No active device on the server; idle session
  idle,
}

// ---------------------------------------------------------------------------
// Player state
// ---------------------------------------------------------------------------
class PlayerState {
  final List<Song> queue;
  final int currentIndex;
  final bool isPlaying;
  final bool shuffleMode;
  final bool autoplayMode;
  final LoopMode repeatMode;
  final List<String> starredIds;
  final List<Song> history;

  // Session sync state fields (Step 5)
  final SyncMode syncMode;
  final String? remoteTrackId;
  final String? remoteTrackTitle;
  final String? remoteArtist;
  final int remotePositionMs;
  final bool remoteIsPlaying;
  final DateTime? remoteUpdatedAt;
  final String? remoteActiveDeviceName;

  static const int maxHistoryLength = AppConstants.playerHistoryMaxLength;

  const PlayerState({
    required this.queue,
    required this.currentIndex,
    required this.isPlaying,
    required this.shuffleMode,
    required this.autoplayMode,
    required this.repeatMode,
    required this.starredIds,
    this.history = const [],
    this.syncMode = SyncMode.idle,
    this.remoteTrackId,
    this.remoteTrackTitle,
    this.remoteArtist,
    this.remotePositionMs = 0,
    this.remoteIsPlaying = false,
    this.remoteUpdatedAt,
    this.remoteActiveDeviceName,
  });

  PlayerState copyWith({
    List<Song>? queue,
    int? currentIndex,
    bool? isPlaying,
    bool? shuffleMode,
    bool? autoplayMode,
    LoopMode? repeatMode,
    List<String>? starredIds,
    List<Song>? history,
    SyncMode? syncMode,
    String? remoteTrackId,
    String? remoteTrackTitle,
    String? remoteArtist,
    int? remotePositionMs,
    bool? remoteIsPlaying,
    DateTime? remoteUpdatedAt,
    String? remoteActiveDeviceName,
  }) {
    return PlayerState(
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      shuffleMode: shuffleMode ?? this.shuffleMode,
      autoplayMode: autoplayMode ?? this.autoplayMode,
      repeatMode: repeatMode ?? this.repeatMode,
      starredIds: starredIds ?? this.starredIds,
      history: history ?? this.history,
      syncMode: syncMode ?? this.syncMode,
      remoteTrackId: remoteTrackId ?? this.remoteTrackId,
      remoteTrackTitle: remoteTrackTitle ?? this.remoteTrackTitle,
      remoteArtist: remoteArtist ?? this.remoteArtist,
      remotePositionMs: remotePositionMs ?? this.remotePositionMs,
      remoteIsPlaying: remoteIsPlaying ?? this.remoteIsPlaying,
      remoteUpdatedAt: remoteUpdatedAt ?? this.remoteUpdatedAt,
      remoteActiveDeviceName:
          remoteActiveDeviceName ?? this.remoteActiveDeviceName,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlayerState &&
          runtimeType == other.runtimeType &&
          const ListEquality<Song>().equals(queue, other.queue) &&
          currentIndex == other.currentIndex &&
          isPlaying == other.isPlaying &&
          shuffleMode == other.shuffleMode &&
          autoplayMode == other.autoplayMode &&
          repeatMode == other.repeatMode &&
          const ListEquality<String>().equals(starredIds, other.starredIds) &&
          const ListEquality<Song>().equals(history, other.history) &&
          syncMode == other.syncMode &&
          remoteTrackId == other.remoteTrackId &&
          remoteTrackTitle == other.remoteTrackTitle &&
          remoteArtist == other.remoteArtist &&
          remotePositionMs == other.remotePositionMs &&
          remoteIsPlaying == other.remoteIsPlaying &&
          remoteUpdatedAt == other.remoteUpdatedAt &&
          remoteActiveDeviceName == other.remoteActiveDeviceName;

  @override
  int get hashCode => Object.hash(
        Object.hashAll(queue),
        currentIndex,
        isPlaying,
        shuffleMode,
        autoplayMode,
        repeatMode,
        Object.hashAll(starredIds),
        Object.hashAll(history),
        syncMode,
        remoteTrackId,
        remoteTrackTitle,
        remoteArtist,
        remotePositionMs,
        remoteIsPlaying,
        remoteUpdatedAt,
        remoteActiveDeviceName,
      );

  List<Song> get historySongs => history;
  Song? get currentSong => queue.isNotEmpty && currentIndex < queue.length
      ? queue[currentIndex]
      : null;
  List<Song> get upNext => queue.isNotEmpty && currentIndex + 1 < queue.length
      ? queue.sublist(currentIndex + 1)
      : const [];
}

// ---------------------------------------------------------------------------
// Player notifier
// ---------------------------------------------------------------------------
/// What a Smart Reshuffle did.
enum ReshuffleOutcome {
  /// The server picked a fresh Up Next.
  smart,

  /// The server couldn't answer; Up Next was shuffled randomly instead.
  random,

  /// The queue changed while waiting (another action won); nothing applied.
  superseded,

  /// Nothing is playing or there is nothing else to pick from.
  nothingToShuffle,
}

/// True while a Smart Reshuffle request is out — the button shows a spinner.
class SmartReshuffleBusy extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool busy) => state = busy;
}

final smartReshuffleBusyProvider = NotifierProvider<SmartReshuffleBusy, bool>(SmartReshuffleBusy.new);

class PlayerNotifier extends StateNotifier<PlayerState> {
  final Ref _ref;
  final NaviAudioHandler _audioHandler;
  SubsonicService _subsonicService;

  /// False when the handler is the app-wide one from `main()`: it outlives
  /// this notifier, so disposing the notifier must not tear it down.
  final bool _ownsAudioHandler;

  /// Point server calls at the live service after a credentials change.
  void useSubsonicService(SubsonicService service) => _subsonicService = service;
  final ListeningEventCollector _collector;
  final List<StreamSubscription> _subscriptions = [];

  bool _isFetchingSimilar = false;
  String? _lastFetchedForSongId;

  /// Serialises every queue mutation (see [AsyncLock]). Network calls happen
  /// outside it; results are validated against [_queueEpoch] on commit.
  final AsyncLock _queueLock = AsyncLock();

  /// Bumped by every user-initiated queue change. An async result computed
  /// for an older epoch is stale — a later action superseded it — and is
  /// dropped instead of overwriting what the listener just did. Natural track
  /// advances don't bump it; commits rebase onto the live current song.
  int _queueEpoch = 0;

  /// The in-flight Smart Reshuffle, shared by every tap until it settles.
  Future<ReshuffleOutcome>? _smartReshuffleInFlight;
  // RC-2: replaced single bool with two concerns:
  // _suppressDepth: reentrant counter for synchronous suppress blocks.
  // _shuffleSettling: single logical 500ms post-shuffle window.
  int _suppressDepth = 0;
  bool _shuffleSettling = false;
  bool get _suppressEvents => _suppressDepth > 0 || _shuffleSettling;

  int? _pendingIndexAfterShuffle;
  Timer? _shuffleGuardTimer;

  final Set<String> _starTogglingIds = {};
  Timer? _persistTimer;
  Timer? _trackChangeTimer;
  String? _currentPlaylistName;

  // ─── Smart-local playlist pool ───────────────────────────────────────────
  // Holds the remaining songs from the active playlist that have NOT yet been
  // queued. Populated on playPlaylist() and drained by
  // _fetchAndReorderSmartLocal() as batches of 16 are appended to the queue.
  //
  // Rules:
  //   • Only songs whose id is in this list will ever be appended.
  //   • The server orders them; it never injects songs from outside the pool.
  //   • When the pool is empty no more fetches are triggered.
  List<Song> _playlistPool = [];

  // How many songs to load initially and per refill batch.
  static const int _smartLocalBatchSize = 16;
  // Refill when this many songs remain ahead of the current position.
  static const int _smartLocalRefillThreshold = 3;
  static const int _maxQueueSize = 50;

  Completer<void>? _smartLocalFetchCompleter;

  bool get _isFetchingSmartLocal =>
      _smartLocalFetchCompleter != null &&
      !_smartLocalFetchCompleter!.isCompleted;

  String _nextSourceContext = 'autoplay';
  String _nextTransitionType = 'autoplay';

  /// The queue index [_nextTransitionType] was set for, when known. The type
  /// is consumed by the next track-change event; if that event is for a
  /// different index, the marked change never surfaced (its event was dropped
  /// or never emitted) and this one is a natural advance, so a stale
  /// 'user_selected' can't leak onto it and block autoplay or Smart Shuffle
  /// refills.
  int? _nextTransitionIndex;

  void _markTransition(String type, {int? index}) {
    _nextTransitionType = type;
    _nextTransitionIndex = index;
  }

  String? _myDeviceId;
  Timer? _positionTickTimer;
  StreamSubscription<PlaybackState>? _syncSub;
  final Future<String> Function() _deviceIdProvider;

  PlayerNotifier(
    this._ref,
    this._audioHandler,
    this._subsonicService,
    this._collector, {
    Future<String> Function()? deviceIdProvider,
    bool ownsAudioHandler = true,
  })  : _deviceIdProvider = deviceIdProvider ?? getOrCreateDeviceId,
        _ownsAudioHandler = ownsAudioHandler,
        super(
          const PlayerState(
            queue: [],
            currentIndex: 0,
            isPlaying: false,
            shuffleMode: false,
            // On until the saved choice loads, so a song that ends right
            // after launch still continues (Spotify's default).
            autoplayMode: true,
            repeatMode: LoopMode.off,
            starredIds: [],
            history: [],
            syncMode: SyncMode.idle,
          ),
        ) {
    _init();
    addListener(_onOwnStateForQueueMirror, fireImmediately: false);
    unawaited(_initSync());
    unawaited(_loadPersistedState().whenComplete(_restoreQueue));
  }

  Future<void> _initSync() async {
    try {
      _myDeviceId = await _deviceIdProvider();
      final syncService = _ref.read(sessionSyncServiceProvider);
      _syncSub = syncService.stateStream.listen(_onSyncStateChanged);
      _commandSub = syncService.commandStream.listen(_onRemoteCommand);
      _prepareSub = syncService.prepareStream.listen(_onPrepareTransfer);
      _resultSub = syncService.resultStream.listen(_onSyncResult);
      _onSyncStateChanged(syncService.currentState);
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ SessionSyncService init note: $e');
    }
  }

  StreamSubscription<RemoteCommand>? _commandSub;
  StreamSubscription<PrepareTransfer>? _prepareSub;
  StreamSubscription<CommandResult>? _resultSub;

  /// The server refused (or could not carry out) something this device asked
  /// of another one: a routed play, a handover, a remote button. Said once, in
  /// words. Queue edits are explained by the remote queue instead.
  void _onSyncResult(CommandResult r) {
    if (!r.ok && r.action == 'transfer') {
      // Our claim was refused: stop acting as host so Play can claim again.
      _claimedAt = null;
      _claimIsOwn = false;
      final server = _ref.read(sessionSyncServiceProvider).currentState;
      if (server.activeDevice != null && server.activeDevice != _myDeviceId) {
        _onSyncStateChanged(server);
      } else if (state.isPlaying) {
        // Nobody else plays and the music goes on here: not worth a notice.
        _lookAgain(const Duration(seconds: 2));
        return;
      }
    }
    if (r.ok || r.action.startsWith('queue_')) return;
    _ref.read(playNoticeProvider.notifier).say(r.message);
  }

  // ── Where a play goes (see play_route.dart) ──────────────────────────────

  /// Set while "Play here" runs: that play stays on this device.
  bool _hereOnce = false;
  RoutedPlay? _lastRouted;
  String? _lastActiveSeen;

  /// A play the person started, sent to another of their devices when that is
  /// where it belongs. True: it was sent (or refused with a notice), so nothing
  /// starts here.
  Future<bool> _routePlay(List<Song> songs, int index, String? name) async {
    if (songs.isEmpty || !UserActivity.recent()) return false;
    // Nothing to route unless another device holds playback or one was picked.
    if (state.syncMode != SyncMode.passive && _ref.read(playTargetProvider) == null) return false;
    _myDeviceId ??= await _deviceIdProvider();
    final sync = _ref.read(sessionSyncServiceProvider);
    final route = resolvePlayRoute(
      myId: _myDeviceId,
      activeId: sync.currentState.activeDevice,
      chosenId: _ref.read(playTargetProvider),
      person: UserActivity.recent(),
      here: _hereOnce || DateTime.now().isBefore(_claimPermittedUntil),
    );
    if (route is PlayHere) return false;
    final at = index.clamp(0, songs.length - 1);
    final notice = _ref.read(playNoticeProvider.notifier);
    final deviceId = switch (route) {
      PlayOnHost(:final deviceId) || PlayOnOther(:final deviceId) => deviceId,
      PlayHere() => '',
    };
    final host = deviceNameFor(sync, deviceId, fallback: state.remoteActiveDeviceName);
    if (!sendPlay(_ref, sync, route, songs, at)) {
      notice.say(const CommandResult(ok: false, action: 'play', reason: 'offline').message);
      return true;
    }
    _lastRouted = (songs: songs, index: at, name: name);
    notice.say('Playing on $host', canPlayHere: true);
    return true;
  }

  /// "Play here instead": starts what was just sent to another device on this one.
  Future<void> playHereInstead() async {
    _ref.read(playTargetProvider.notifier).choose(null);
    final last = _lastRouted;
    if (last == null) return claimActiveDevice();
    _hereOnce = true;
    try {
      await setQueue(last.songs, last.index, playlistName: last.name, unshuffledSongs: last.songs);
    } finally {
      _hereOnce = false;
    }
  }

  /// The server is about to make this device the host: load the song where it is now,
  /// paused, and say ready. The current host keeps playing until then, so the handover
  /// has no gap; if anything here fails the server times out and nothing moves.
  Future<void> _onPrepareTransfer(PrepareTransfer p) async {
    // The server also sends this for a claim this device made while another one
    // was still host. What plays here is then already what was asked for: answer
    // at once and load nothing. Staying silent left the transfer pending until
    // it timed out (every claim meanwhile was refused as `busy`, and playback
    // here was paused); loading the room's song replaced the listener's queue
    // under the one on screen.
    if (_playingOurOwnClaim) {
      _ref.read(sessionSyncServiceProvider).sendReady(p.transferId);
      return;
    }
    try {
      // The server waits only a few seconds for "ready". Load just the song that is
      // playing and the next few (from this device's library copy where it can,
      // then the server), say ready, and add the rest of the queue afterwards.
      final w = handoverWindow(queue: p.queue, trackId: p.trackId, queueIndex: p.queueIndex);
      if (w.first.isEmpty) return;
      final songs = await _resolveSongs(w.first);
      if (songs.isEmpty) return;
      // In the queue lock: a song tapped here while this loaded would otherwise
      // be overwritten in the player while staying on screen.
      final loaded = await _queueLock.run(() async {
        if (_playingOurOwnClaim) return false; // something was started here meanwhile
        // Loading is not listening: the media-item events it causes must not be counted as plays.
        _suppressDepth++;
        try {
          await _audioHandler.setQueue(songs, 0, unshuffledSongs: songs);
          await _audioHandler.pause();
          await _audioHandler.seek(Duration(milliseconds: p.positionMs));
          state = state.copyWith(queue: songs, currentIndex: 0);
          return true;
        } finally {
          _suppressDepth--;
        }
      });
      _ref.read(sessionSyncServiceProvider).sendReady(p.transferId);
      if (loaded) unawaited(_fillQueue(after: w.rest));
    } catch (e) {
      debugPrint('[PlayerNotifier] ⚠️ Could not prepare for a handover: $e');
    }
  }

  /// [ids] as songs, in that order: the ones already in this queue, then this
  /// device's library copy (no network), the server only for the rest.
  Future<List<Song>> _resolveSongs(List<String> ids) async {
    final byId = await findSongs(
      ids,
      db: () => _ref.read(appDatabaseProvider),
      service: () => _subsonicService,
      known: state.queue,
    );
    return [for (final id in ids) ?byId[id]];
  }

  // ── The rest of a queue whose first songs are already loaded ─────────────

  /// Ids still to be added in front of and behind [PlayerState.queue].
  List<String> _fillBefore = const [];
  List<String> _fillAfter = const [];
  int _fillRun = 0;

  /// The queue as other devices should know it: also the part that is still on
  /// its way, so taking over right after opening never shortens it.
  List<String> _queueIds() => [..._fillBefore, for (final s in state.queue) s.id, ..._fillAfter];
  int get _queueIndex => state.currentIndex + _fillBefore.length;

  /// The queue was replaced or cut: what was still to come belongs to the old one.
  void _stopFilling() {
    _fillRun++;
    _fillBefore = const [];
    _fillAfter = const [];
  }

  /// Adds the songs that were left out of the first window, in small batches:
  /// [after] behind the queue first (they are next), then [before] in front.
  Future<void> _fillQueue({List<String> before = const [], List<String> after = const []}) async {
    _stopFilling();
    if (before.isEmpty && after.isEmpty) return;
    final run = _fillRun;
    _fillBefore = before;
    _fillAfter = after;
    var failures = 0;
    while (_fillAfter.isNotEmpty || _fillBefore.isNotEmpty) {
      final behind = _fillAfter.isNotEmpty;
      final left = behind ? _fillAfter : _fillBefore;
      final n = min(40, left.length);
      final batch = behind ? left.sublist(0, n) : left.sublist(left.length - n);
      if (state.queue.isEmpty) return _stopFilling();
      final edge = behind ? state.queue.last.id : state.queue.first.id;
      try {
        final songs = await _resolveSongs(batch);
        if (!mounted || run != _fillRun) return;
        await _queueLock.run(() async {
          if (!mounted || run != _fillRun) return;
          final q = state.queue;
          if (q.isEmpty || (behind ? q.last.id : q.first.id) != edge) {
            _stopFilling(); // reordered or cut by hand meanwhile: it no longer fits
            return;
          }
          _queueEpoch++;
          _suppressDepth++;
          try {
            if (behind) {
              _fillAfter = left.sublist(n);
              if (songs.isEmpty) return;
              state = state.copyWith(queue: [...q, ...songs]);
              await _audioHandler.addAllToQueue(songs);
            } else {
              _fillBefore = left.sublist(0, left.length - n);
              if (songs.isEmpty) return;
              state = state.copyWith(queue: [...songs, ...q], currentIndex: state.currentIndex + songs.length);
              if (_trackedIndexForCompletion >= 0) _trackedIndexForCompletion += songs.length;
              final st = _staged;
              if (st != null) _staged = (st.$1 + songs.length, st.$2);
              await _audioHandler.insertAllNext(songs, atIndex: 0);
            }
          } finally {
            _suppressDepth--;
          }
        });
      } catch (e) {
        debugPrint('[PlayerNotifier] ℹ️ Could not add the rest of the queue yet: $e');
        if (!mounted || run != _fillRun) return;
        if (++failures > 3) return _stopFilling();
        await Future<void>.delayed(Duration(seconds: 3 * failures));
      }
      if (!mounted || run != _fillRun) return;
    }
    _persistState(); // whole now: worth keeping
  }

  /// Another of this account's devices is controlling this one. Only the
  /// device that holds playback obeys; a passive one ignores strays.
  Future<void> _onRemoteCommand(RemoteCommand c) async {
    if (state.syncMode != SyncMode.activeHere) return;
    try {
      switch (c.action) {
        case 'play':
          await play();
        case 'pause':
          await pause();
        case 'toggle':
          await togglePlay();
        case 'next':
          await playNext();
        case 'prev':
          await playPrev();
        case 'seek':
          if (c.positionMs != null) await seekMs(c.positionMs!);
        case 'volume':
          if (c.volume != null) await player.setUserVolume(c.volume!.clamp(0.0, 1.0));
        case 'play_track':
          final byId = c.trackId == null ? -1 : state.queue.indexWhere((s) => s.id == c.trackId);
          final i = byId >= 0 ? byId : (c.index ?? -1);
          if (i >= 0 && i < state.queue.length) await jumpTo(i);
        case 'set_queue':
          if (c.queue.isEmpty) return;
          final songs = await _resolveSongs(c.queue);
          if (songs.isNotEmpty) await setQueue(songs, (c.index ?? 0).clamp(0, songs.length - 1));
        case 'queue_insert' || 'queue_remove' || 'queue_move' || 'queue_clear_upcoming':
          await _applyRemoteQueueEdit(c);
      }
    } catch (e) {
      debugPrint('[PlayerNotifier] ⚠️ Remote command ${c.action} failed: $e');
    }
  }

  /// A queue edit another of this account's devices made (protocol 4). The
  /// server already checked it against the queue this device last reported and
  /// resolved its indices; the song id is checked again here, because this
  /// player may have moved on since (a song ended, a local edit). An edit that
  /// no longer fits is dropped, and the real queue is pushed so every device
  /// shows the truth instead.
  Future<void> _applyRemoteQueueEdit(RemoteCommand c) async {
    if (_queueFollowsJam) {
      _pushQueueNow(); // the Jam owns this queue; show the others what it really is
      return;
    }
    int? locate(int? index, String? id) {
      final q = state.queue;
      if (id == null) return null;
      if (index != null && index >= 0 && index < q.length && q[index].id == id) return index;
      final at = [for (var i = 0; i < q.length; i++) if (q[i].id == id) i];
      return at.length == 1 ? at.first : null;
    }

    var applied = false;
    switch (c.action) {
      case 'queue_insert':
        if (c.trackIds.isEmpty) break;
        final songs = await _resolveSongs(c.trackIds);
        if (songs.isEmpty) break;
        final at = (c.index ?? state.currentIndex + 1).clamp(0, state.queue.length);
        await insertAllNext(songs, atIndex: at, track: false);
        applied = true;
      case 'queue_remove':
        final i = locate(c.index, c.trackId);
        if (i != null && i != state.currentIndex) {
          await removeFromQueue(i, track: false);
          applied = true;
        }
      case 'queue_move':
        final i = locate(c.from, c.trackId);
        final to = c.to;
        if (i != null && to != null && to >= 0 && to < state.queue.length) {
          await reorderQueue(i, to, track: false);
          applied = true;
        }
      case 'queue_clear_upcoming':
        await clearUpcoming();
        applied = true;
    }
    if (!applied) _pushQueueNow();
  }

  // ── Queue mirror: the other devices see this queue (protocol 4) ──────────

  /// True while this device's queue follows a Jam: other devices may not edit
  /// it (the Jam's own rules decide who changes a Jam's queue).
  bool _queueFollowsJam = false;

  /// Set by the Jam controller when this device joins or leaves a Jam.
  void setQueueFollowsJam(bool on) {
    if (_queueFollowsJam == on) return;
    _queueFollowsJam = on;
    _pushQueueNow();
  }

  List<String> _lastPushedQueue = const [];
  bool _queuePushScheduled = false;

  /// Every change of the queue while this device plays is reported, so a
  /// controller's queue view (and its edits' base) stay current. Several
  /// changes in one turn of the event loop are sent once.
  void _onOwnStateForQueueMirror(PlayerState s) {
    if (s.syncMode != SyncMode.activeHere || _queuePushScheduled) return;
    final before = _fillBefore.length;
    if (before + s.queue.length + _fillAfter.length == _lastPushedQueue.length) {
      var same = true;
      for (var i = 0; i < s.queue.length; i++) {
        if (s.queue[i].id != _lastPushedQueue[before + i]) {
          same = false;
          break;
        }
      }
      if (same) return;
    }
    _queuePushScheduled = true;
    scheduleMicrotask(() {
      _queuePushScheduled = false;
      if (mounted) _pushQueueNow();
    });
  }

  void _pushQueueNow() {
    if (state.syncMode != SyncMode.activeHere) return;
    _lastPushedQueue = _queueIds();
    // The queue and its index only: the song itself is reported where it changes.
    _pushUpdate(queue: _lastPushedQueue);
  }

  /// Controls the device that holds playback (this one is only a remote).
  void remoteControl(
    String action, {
    int? positionMs,
    double? volume,
    int? index,
    String? trackId,
    List<String>? queue,
  }) {
    try {
      _ref.read(sessionSyncServiceProvider).sendCommand(
        action,
        positionMs: positionMs,
        volume: volume,
        index: index,
        trackId: trackId,
        queue: queue,
      );
    } catch (e) {
      debugPrint('[PlayerNotifier] ⚠️ Remote command $action failed to send: $e');
    }
  }

  /// "Playing on" → a device was picked. This device claims playback itself,
  /// or hands it to [deviceId]; the server carries the playhead across.
  Future<void> transferTo(String deviceId) async {
    _myDeviceId ??= await _deviceIdProvider();
    final sync = _ref.read(sessionSyncServiceProvider);
    if (deviceId == _myDeviceId) {
      if (state.syncMode == SyncMode.activeHere) return;
      _claimedAt = DateTime.now();
      _claimIsOwn = false; // "move it here": the other device's song is what is wanted
      sync.transferPlayback(deviceId, deviceName: sync.deviceName, force: true);
      return;
    }
    if (state.syncMode == SyncMode.activeHere) {
      // Tell the server exactly where we are before it hands the playhead over.
      _pushSession();
    }
    sync.transferPlayback(deviceId, force: true);
  }

  Future<void> claimActiveDevice() async {
    if (state.syncMode != SyncMode.passive) return; // only meaningful when stealing from another active device
    _myDeviceId ??= await _deviceIdProvider();
    if (_myDeviceId != null) {
      _claimIsOwn = false;
      try {
        _ref.read(sessionSyncServiceProvider).transferPlayback(_myDeviceId!, force: true);
      } catch (e) {
        debugPrint('[PlayerNotifier] ⚠️ Failed to claim active device: $e');
      }
    }
    // Do NOT start local playback here. Wait for the confirming broadcast.
    // Unlike Step 5's play(), this device is stealing from something actively
    // playing elsewhere — starting the engine optimistically risks a longer
    // double-audio window since the other device is mid-playback, not idle.
  }

  void _onSyncStateChanged(PlaybackState syncState) {
    if (!syncState.syncUnknown && syncState.activeDevice != _lastActiveSeen) {
      // Playback changed hands: a device picked for new music no longer applies.
      _lastActiveSeen = syncState.activeDevice;
      _ref.read(playTargetProvider.notifier).choose(null);
    }
    final wasPassive = state.syncMode == SyncMode.passive;
    final isMineNow = syncState.activeDevice != null &&
        syncState.activeDevice == _myDeviceId;

    if (syncState.syncUnknown) {
      // Outage / reconnecting: degrade to standalone mode.
      // Local playback continues uninterrupted, no active-device enforcement.
      if (state.syncMode == SyncMode.activeHere) _hostBeforeOutage = true;
      _freshLink = true;
      state = state.copyWith(syncMode: SyncMode.standalone);
      return;
    }

    final fromServer = syncState.epoch != null || syncState.activeDevice != null || syncState.trackId != null;
    // The first state on a link tells what was so before it: nothing in it was
    // just asked for, so it never starts the music.
    final leftOver = _freshLink && fromServer;
    if (fromServer) _freshLink = false;
    if (leftOver && _claimIsOwn && state.isPlaying && _claimedAt != null &&
        DateTime.now().difference(_claimedAt!) < const Duration(seconds: 15)) {
      _claimedAt = DateTime.now(); // it left with this link: its answer is still to come
    }

    // A broadcast that predates our own claim is stale: keep playing until the
    // server confirms (or the grace runs out).
    if (!isMineNow && _claimPending && (syncState.activeDevice != null || _claimIsOwn)) {
      _lookAgain(_claimGrace);
      return;
    }

    if (isMineNow && leftOver && !_claimPending) {
      if (_hostBeforeOutage || state.isPlaying) {
        // The link dropped for a moment and the seat was kept. What happened
        // here meanwhile (paused, another song) is what counts.
        _hostBeforeOutage = false;
        state = state.copyWith(syncMode: SyncMode.activeHere);
        _pushSession();
        if (state.isPlaying) _startPositionTick();
      } else {
        // This app was closed or crashed as the host and is back before the server
        // noticed: the song waits, paused, at the last second it reported.
        state = state.copyWith(syncMode: SyncMode.activeHere);
        unawaited(_comeBackPaused(syncState));
      }
      return;
    }

    if (isMineNow) {
      _claimedAt = null;
      _hostBeforeOutage = false;
      if (_claimIsOwn) {
        // Our own claim came through. The server's picture is still the old
        // host's song: report what really plays here instead of loading that.
        _claimIsOwn = false;
        state = state.copyWith(syncMode: SyncMode.activeHere);
        _pushSession();
        if (state.isPlaying) _startPositionTick();
        return;
      }
      // Just made the host of music that plays: it was moved here.
      final reconcile = state.syncMode != SyncMode.activeHere &&
          !state.isPlaying &&
          syncState.isPlaying &&
          !_claimPending;
      state = state.copyWith(syncMode: SyncMode.activeHere);
      if (wasPassive || reconcile) {
        // Transfer just confirmed — resume from the state we were tracking as
        // passive. Already the host, so nothing in it may claim again.
        _resumeFromRemoteState(syncState);
      }
    } else if (syncState.activeDevice != null) {
      // Another device is active — this device goes passive.
      // Stop local playback if it was running; UI rendering handled in Step 7.
      if (state.isPlaying) {
        _stopLocalPlaybackOnly();
      }
      _stopPositionTick();
      _claimIsOwn = false;
      _hostBeforeOutage = false;
      state = state.copyWith(
        syncMode: SyncMode.passive,
        remoteTrackId: syncState.trackId,
        remoteTrackTitle: syncState.trackTitle,
        remoteArtist: syncState.artist,
        remotePositionMs: syncState.positionMs,
        remoteIsPlaying: syncState.isPlaying,
        remoteUpdatedAt: syncState.updatedAt,
        remoteActiveDeviceName: syncState.activeDeviceName,
      );
    } else {
      // activeDevice == null, nobody active
      final wasHost = _hostBeforeOutage || (fromServer && state.isPlaying);
      _hostBeforeOutage = false;
      _claimIsOwn = false;
      state = state.copyWith(syncMode: SyncMode.idle);
      if (state.isPlaying) {
        // Music plays here and the server has no host: it gave up on this device
        // during an outage, or this device started while offline. Take the seat so
        // the other devices see the music that is really playing. Nobody else holds
        // it, so this is not a takeover and needs no force.
        if (wasHost) unawaited(_reassertHost());
      } else if (fromServer) {
        _considerSession(syncState);
      }
    }
  }

  /// True from the moment the link dropped while this device was the host.
  bool _hostBeforeOutage = false;

  /// True until the first state on a new link has been read.
  bool _freshLink = true;

  /// Reads the server's state again after [wait], for when an answer to a claim
  /// never came or was no.
  void _lookAgain(Duration wait) {
    _lookAgainTimer?.cancel();
    _lookAgainTimer = Timer(wait, () {
      if (!mounted || state.syncMode == SyncMode.standalone) return;
      final s = _ref.read(sessionSyncServiceProvider).currentState;
      if (s.activeDevice != _myDeviceId && !s.syncUnknown) _onSyncStateChanged(s);
    });
  }

  Timer? _lookAgainTimer;
  Timer? _unclaimedPlayTimer;

  // ── The session nobody is playing (see player/shared_session.dart) ───────

  /// When what is loaded here last played, by the server's clock. Null: unknown.
  int? _localAtMs;

  /// Whose session that is: it is never told to, or measured against, another account's.
  String? _localAccount;
  int? _reportedAtMs;
  bool _considerAfterRestore = false;
  Future<void>? _adopting;
  (String?, DateTime?)? _adoptingWhat;

  String? _accountNow() {
    try {
      final s = _ref.read(settingsProvider);
      return SavedQueue.accountKey(s.serverUrl, s.username);
    } catch (_) {
      return null;
    }
  }

  /// This device's session is happening now.
  void _touchSession() {
    try {
      _localAtMs = _ref.read(sessionSyncServiceProvider).serverNowMs();
      _localAccount = _accountNow();
    } catch (_) {}
  }

  bool get _mayAdopt =>
      mounted &&
      !state.isPlaying &&
      state.syncMode == SyncMode.idle &&
      !_queueFollowsJam &&
      !(_claimIsOwn && _claimPending);

  /// Nobody plays, and the server holds [s]: what played last, wherever that was.
  /// Shows it here, paused, unless this device played something later; then the
  /// server is told. Never starts anything.
  void _considerSession(PlaybackState s) {
    if (!_mayAdopt) return;
    final foreign = _localAccount != null && _localAccount != _accountNow();
    final local = state.currentSong?.id ?? (_restoreSettled ? null : _pendingSeekTrackId);
    final choice = chooseSession(
      serverTrack: s.trackId,
      serverAtMs: s.updatedAt?.millisecondsSinceEpoch,
      localTrack: foreign ? null : local,
      localAtMs: foreign ? null : _localAtMs,
    );
    if (choice == SessionChoice.adopt) {
      final what = (s.trackId, s.updatedAt);
      if (_adoptingWhat == what) return; // already on it
      _adoptingWhat = what;
      late final Future<void> run;
      run = _adoptSession(s).catchError((Object e) {
        debugPrint('[PlayerNotifier] ℹ️ Could not show the last session: $e');
      }).whenComplete(() {
        if (identical(_adopting, run)) _adopting = null;
        if (_adoptingWhat == what) _adoptingWhat = null;
      });
      _adopting = run;
    } else if (!_restoreSettled) {
      _considerAfterRestore = true; // this device's own queue is not back yet
    } else if (choice == SessionChoice.report &&
        s.queueRev != null && // an older server would take it for news, however old
        _reportedAtMs != _localAtMs &&
        !isLocalSongId(state.currentSong!.id)) {
      _reportedAtMs = _localAtMs;
      _pushSession(asOfMs: _localAtMs);
    }
  }

  /// The server still names this device as the host, but nothing plays here.
  Future<void> _comeBackPaused(PlaybackState s) async {
    if (!s.isPlaying) return; // it was paused: its own saved queue is the same story
    final at = s.updatedAt?.millisecondsSinceEpoch;
    _ref.read(sessionSyncServiceProvider).pushStateUpdate(positionMs: s.positionMs, isPlaying: false, asOfMs: at);
    if (s.queue.isEmpty) return; // no more than this device's own saved queue knows
    try {
      final loaded = await _loadSession(
        s,
        s.positionMs,
        wanted: () => mounted && !state.isPlaying && state.syncMode == SyncMode.activeHere,
        history: true,
        onLoaded: () {
          _localAtMs = at;
          _localAccount = _accountNow();
        },
      );
      if (loaded) _persistState();
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Could not put the song back: $e');
    }
  }

  Future<void> _adoptSession(PlaybackState s) async {
    final at = s.updatedAt?.millisecondsSinceEpoch;
    void stamp() {
      _localAtMs = at;
      _localAccount = _accountNow();
    }

    final loaded = await _loadSession(s, s.positionMs, wanted: () => _mayAdopt, history: true, onLoaded: stamp);
    if (loaded) _persistState();
  }

  /// Loads [s] around its current song, paused at [positionMs]: that song and the
  /// next few from this device's library first, the rest of the queue afterwards.
  /// Keeps what is loaded when it is the same queue already. [wanted] is asked
  /// again right before anything changes. False: nothing was changed.
  Future<bool> _loadSession(
    PlaybackState s,
    int positionMs, {
    required bool Function() wanted,
    required bool history,
    void Function()? onLoaded,
  }) async {
    final id = s.trackId;
    if (id == null) return false;
    final at = sessionIndex(queue: s.queue, trackId: id, queueIndex: s.queueIndex);

    ({List<String> before, List<String> after})? missing() => state.currentSong?.id != id || s.queue.isEmpty
        ? null
        : missingAround(local: _queueIds(), localIndex: _queueIndex, server: s.queue, serverIndex: at);

    if (missing() != null) {
      final kept = await _queueLock.run(() async {
        final rest = missing();
        if (rest == null || !wanted()) return false;
        final song = state.currentSong!;
        final ms = _startMs(song, positionMs);
        final staged = _staged;
        if (staged != null) {
          _staged = (staged.$1, ms);
        } else if ((player.position.inMilliseconds - ms).abs() > 1500) {
          await _audioHandler.seek(Duration(milliseconds: ms));
        }
        onLoaded?.call();
        final before = [if (history) ...rest.before, ..._fillBefore];
        final after = [..._fillAfter, ...rest.after];
        if (before.length != _fillBefore.length || after.length != _fillAfter.length) {
          unawaited(_fillQueue(before: before, after: after));
        }
        return true;
      });
      if (kept) return true;
      if (!wanted()) return false;
    }

    final w = handoverWindow(queue: s.queue, trackId: id, queueIndex: s.queueIndex);
    final listed = w.first.first == id;
    var songs = const <Song>[];
    try {
      songs = await _resolveSongs(listed ? w.first : [id, ...w.first]);
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Song details not found, using what the other device said: $e');
    }
    final whole = songs.isNotEmpty;
    if (songs.isEmpty || songs.first.id != id) songs = [_songOfState(s), ...songs];

    final loaded = await _queueLock.run(() async {
      if (!wanted()) return false;
      _queueEpoch++;
      _stopFilling();
      _suppressDepth++; // loading is not listening
      try {
        final ms = _startMs(songs.first, positionMs);
        _playlistPool = [];
        _currentPlaylistName = null;
        _pendingSeekMs = 0;
        _pendingSeekTrackId = null;
        state = state.copyWith(queue: songs, currentIndex: 0);
        if (needsNetworkToLoad(offline: _isOffline, songId: id, hasLocalCopy: _hasLocalCopy)) {
          _audioHandler.stageQueue(songs, songs);
          _staged = (0, ms);
        } else {
          _staged = null;
          await _audioHandler.setQueue(songs, 0, unshuffledSongs: songs);
          await _audioHandler.pause();
          await _audioHandler.seek(Duration(milliseconds: ms));
        }
        _trackedIndexForCompletion = 0;
        _positionAtCompletion = Duration(milliseconds: ms);
        onLoaded?.call();
        // Before anything else can ask for the queue: the rest is already known.
        unawaited(_fillQueue(
          before: history && s.queue.isNotEmpty ? s.queue.sublist(0, at) : const [],
          after: whole ? w.rest : [...w.first.where((x) => x != id), ...w.rest],
        ));
        return true;
      } finally {
        _suppressDepth--;
      }
    });
    return loaded;
  }

  /// A second worth starting [song] at: inside it, and not at its very end.
  int _startMs(Song song, int positionMs) => resumeSeekMs(
        savedTrackId: song.id,
        savedMs: positionMs,
        startingTrackId: song.id,
        durationMs: song.duration * 1000,
      );

  /// The song of [s] from what the other device said about it, for when neither
  /// the library nor the server can say more.
  Song _songOfState(PlaybackState s) => Song(
        id: s.trackId!,
        title: s.trackTitle ?? 'Unknown Title',
        artist: s.artist ?? 'Unknown Artist',
        album: s.album ?? '',
        genre: '',
        composer: '',
        coverArt: s.coverArtId ?? '',
        duration: s.durationS > 0 ? s.durationS.round() : (s.positionMs / 1000).ceil() + 60,
        track: 1,
        year: 0,
      );

  /// Where the song of [s] is now, if it kept playing since that was said.
  int _positionNow(PlaybackState s) {
    final since = s.updatedAt;
    if (!s.isPlaying || since == null) return s.positionMs;
    final elapsed = _ref.read(sessionSyncServiceProvider).serverNowMs() - since.millisecondsSinceEpoch;
    return s.positionMs + max(0, elapsed);
  }

  // ── This device closes ───────────────────────────────────────────────────

  /// The app is about to end: stops, saves, and if this device is the host tells
  /// the others where it stopped and lets go. About a second at most.
  Future<void> leaveSession() async {
    try {
      final playing = state.isPlaying;
      if (playing) {
        _touchSession();
        _stopPositionTick();
        final at = player.position;
        await _audioHandler.pause().timeout(const Duration(milliseconds: 100), onTimeout: () {});
        if (!mounted) return;
        state = state.copyWith(isPlaying: false);
        if (state.syncMode == SyncMode.activeHere) _pushSession(positionMs: at.inMilliseconds);
      } else if (state.syncMode == SyncMode.activeHere) {
        _pushSession();
      }
      flushPersist();
      await _ref.read(sessionSyncServiceProvider).leave();
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Could not say goodbye to the session: $e');
    }
  }

  /// The window was hidden. Paused, this device lets go of the session, so Play
  /// on the phone plays there instead of waking a player nobody can see.
  void releaseIfPaused() {
    if (state.syncMode != SyncMode.activeHere || state.isPlaying) return;
    flushPersist();
    _pushSession();
    _ref.read(sessionSyncServiceProvider).releasePlayback();
  }

  Future<void> _reassertHost() async {
    _myDeviceId ??= await _deviceIdProvider();
    final id = _myDeviceId;
    if (id == null || !state.isPlaying) return;
    _claimedAt = DateTime.now();
    _claimIsOwn = true;
    final sync = _ref.read(sessionSyncServiceProvider);
    sync.transferPlayback(id, deviceName: sync.deviceName);
    _pushSession();
    _startPositionTick();
    _lookAgain(_claimGrace);
  }

  Future<void> _resumeFromRemoteState(PlaybackState syncState) async {
    // Where the song is now, the way the screen showed it. What the handover
    // already loaded is kept; otherwise the song and the next few come first.
    final loaded = await _loadSession(
      syncState,
      _positionNow(syncState),
      wanted: () => mounted && state.syncMode == SyncMode.activeHere,
      history: true,
    );
    if (!loaded) return;
    if (syncState.isPlaying) _startPlayback();
    _pushSession(isPlaying: syncState.isPlaying);
    _startPositionTick();
  }

  Future<void> _stopLocalPlaybackOnly() async {
    _stopPositionTick();
    await _audioHandler.pause();
  }

  /// Whether what happens here is the shared session: this device is the host, is
  /// becoming it, or was it when the link dropped. An idle or passive device that
  /// moves its own song must not move everyone's.
  bool get _speaksForSession => switch (state.syncMode) {
        SyncMode.activeHere => true,
        SyncMode.passive => false,
        SyncMode.idle => _claimIsOwn && _claimPending,
        SyncMode.standalone => _hostBeforeOutage || state.isPlaying || (_claimIsOwn && _claimPending),
      };

  /// Everything at once: song, second, queue. [asOfMs] reports a session this
  /// device played on its own, and is the only push an idle device may make.
  void _pushSession({int? positionMs, bool? isPlaying, int? asOfMs}) {
    final song = state.currentSong;
    final playing = isPlaying ?? state.isPlaying;
    if (song == null && !playing) return; // nothing here: what the server knows is better
    _pushUpdate(
      trackId: song?.id,
      positionMs: positionMs ?? _positionMs,
      isPlaying: playing,
      queue: song == null ? null : _queueIds(),
      asOfMs: asOfMs ?? (playing ? null : _localAtMs),
      report: asOfMs != null,
    );
  }

  /// Where this device is in its song, also when that song is not loaded yet.
  int get _positionMs => _staged?.$2 ?? player.position.inMilliseconds;

  void _pushUpdate({
    String? trackId,
    int? positionMs,
    bool? isPlaying,
    List<String>? queue,
    int? asOfMs,
    bool report = false,
  }) {
    if (!report && !_speaksForSession) return;
    try {
      // Every update carries what the other devices need to show this one:
      // the song's name, artist and cover, its length, and where it sits in the queue.
      final song = state.currentSong;
      final describes = song != null && (trackId == null || trackId == song.id);
      _ref.read(sessionSyncServiceProvider).pushStateUpdate(
        trackId: trackId,
        positionMs: positionMs,
        isPlaying: isPlaying,
        queue: queue,
        trackTitle: describes ? song.title : null,
        artist: describes ? song.artist : null,
        album: describes ? song.album : null,
        coverArtId: describes && song.coverArt.isNotEmpty ? song.coverArt : null,
        durationS: describes ? song.duration.toDouble() : null,
        queueIndex: _queueIndex,
        queueLocked: _queueFollowsJam,
        asOfMs: asOfMs,
      );
    } catch (e) {
      debugPrint('[PlayerNotifier] ⚠️ Failed to push sync update: $e');
    }
  }

  /// When this device last claimed playback because the listener started
  /// something here. Until the server confirms the claim, a broadcast naming
  /// another device is stale (sent before the transfer was processed); acting
  /// on it paused this phone, then the confirmation reloaded and re-seeked
  /// the track — the one-second drop on every change.
  DateTime? _claimedAt;

  /// Longer than the server waits for `ready` (5 s) before it gives up.
  static const Duration _claimGrace = Duration(seconds: 6);

  bool get _claimPending =>
      _claimedAt != null && DateTime.now().difference(_claimedAt!) < _claimGrace;

  /// The pending claim is for audio this device starts itself (Play, a tapped
  /// song), as opposed to "move the other device's playback here".
  bool _claimIsOwn = false;

  bool get _playingOurOwnClaim =>
      state.syncMode == SyncMode.activeHere || (_claimIsOwn && _claimPending);

  /// Code that runs by itself (a restored queue, an autoplay refill, a Jam, a
  /// remote state) may take playback only inside this window, opened with
  /// [permitClaim]. A touch or key also opens it: see [UserActivity].
  DateTime _claimPermittedUntil = DateTime.fromMillisecondsSinceEpoch(0);

  void permitClaim([Duration d = const Duration(seconds: 6)]) => _claimPermittedUntil = DateTime.now().add(d);

  bool get _mayClaim => UserActivity.recent() || DateTime.now().isBefore(_claimPermittedUntil);

  /// Makes this device the host before it starts playing. False means playback
  /// must not start: another device holds it and nobody here asked to take it.
  Future<bool> _ensureActiveDevice() async {
    if (state.syncMode == SyncMode.activeHere) return true;
    // One claim at a time: a second one while the first is on its way is
    // refused by the server (`busy`, "Playback is already moving").
    if (_claimIsOwn && _claimPending) return true;
    final stealing = state.syncMode == SyncMode.passive;
    if (stealing && !_mayClaim) {
      debugPrint('[PlayerNotifier] ⏭ another device is playing and nobody asked to take over; not claiming');
      return false;
    }
    _myDeviceId ??= await _deviceIdProvider();
    if (_myDeviceId != null) {
      _claimedAt = DateTime.now();
      _claimIsOwn = true;
      try {
        // Taking it from a playing device is a person's decision: say so. (Also when
        // nobody plays: right after the other device let go, only a person's claim counts.)
        _ref.read(sessionSyncServiceProvider).transferPlayback(_myDeviceId!, force: stealing || UserActivity.recent());
      } catch (e) {
        debugPrint('[PlayerNotifier] ⚠️ Failed to transfer playback: $e');
      }
    }
    return true;
  }

  void _startPositionTick() {
    _positionTickTimer?.cancel();
    _positionTickTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (state.isPlaying && state.syncMode == SyncMode.activeHere) {
        _pushUpdate(positionMs: player.position.inMilliseconds);
      }
    });
  }

  void _stopPositionTick() {
    _positionTickTimer?.cancel();
    _positionTickTimer = null;
  }

  /// Play pressed here while another device was the host and this device holds
  /// no queue (the handover had not finished): load the song the other device
  /// is on, where it is, so Play has something to play.
  Future<void> _loadRemoteSongIfEmpty() async {
    if (state.queue.isNotEmpty) return;
    final s = _ref.read(sessionSyncServiceProvider).currentState;
    if (s.trackId == null) return;
    try {
      await _loadSession(s, _positionNow(s), wanted: () => mounted && state.queue.isEmpty, history: true);
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Could not load the other device\'s song here: $e');
    }
  }

  Future<void> play() async {
    // The last session is just being put on this screen: that is what Play means.
    final coming = state.syncMode == SyncMode.idle ? _adopting : null;
    if (coming != null) await coming.timeout(const Duration(seconds: 4), onTimeout: () {});
    if (!await _ensureActiveDevice()) return;
    await _loadRemoteSongIfEmpty();
    if (_staged != null && !await loadStagedRestore()) return; // still offline: stay paused
    // State first: the player's own events correct it if audio is refused.
    state = state.copyWith(isPlaying: true, syncMode: SyncMode.activeHere);
    _startPlayback();
    _touchSession();
    _pushSession();
    _startPositionTick();
  }

  /// Not awaited anywhere: just_audio's play() completes only when playback
  /// pauses or ends, and never when Android refuses audio focus (a phone call).
  /// Waiting for it left this device "not yet host" for the whole song.
  void _startPlayback() {
    unawaited(_audioHandler.play().catchError((Object e) {
      debugPrint('[PlayerNotifier] ⚠️ play failed: $e');
    }));
  }

  Future<void> pause() async {
    if (state.isPlaying) _touchSession();
    await _audioHandler.pause();
    state = state.copyWith(isPlaying: false);
    _pushUpdate(
      isPlaying: false,
      positionMs: player.position.inMilliseconds,
    );
    _stopPositionTick();
    flushPersist(); // where it stopped is what a restart resumes
  }

  Future<void> togglePlay() async {
    if (state.isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> seek(Duration position) async {
    await _audioHandler.seek(position);
    _pushUpdate(positionMs: position.inMilliseconds);
  }

  Future<void> seekMs(int ms) async {
    await seek(Duration(milliseconds: ms));
  }

  /// Where the song that was playing when the app closed stopped; applied only
  /// if that same song is what starts first (see [resumeSeekMs]).
  int _pendingSeekMs = 0;
  String? _pendingSeekTrackId;

  Future<void> _loadPersistedState() async {
    try {
      final s = HiveBoxes.session;
      final p = HiveBoxes.prefs;
      _pendingSeekMs =
          s.get(HiveBoxes.kLastPositionMs, defaultValue: 0) as int;
      _pendingSeekTrackId = s.get(HiveBoxes.kCurrentTrackId) as String?;
      final playedAt = s.get(HiveBoxes.kLastPlayedAtMs);
      if (playedAt is int && playedAt > 0) _localAtMs = playedAt;
      final shuffle =
          p.get(HiveBoxes.kShufflePreference, defaultValue: false) as bool;
      final repeatIdx = p.get('repeatMode', defaultValue: 0) as int;
      final loopMode =
          LoopMode.values[repeatIdx.clamp(0, LoopMode.values.length - 1)];
      // Autoplay defaults to on when the listener never chose.
      final autoplay =
          p.get(HiveBoxes.kAutoplayPreference, defaultValue: true) as bool;
      state = state.copyWith(
        shuffleMode: shuffle,
        repeatMode: loopMode,
        autoplayMode: autoplay,
      );
      // Apply to the just_audio player so audio behavior matches persisted UI
      // state. Without this, the player stays on LoopMode.off after a restart
      // even though the notification + UI correctly show repeat-one/all.
      if (loopMode != LoopMode.off) {
        await _audioHandler.applyRepeatMode(loopMode);
      }
    } catch (_) {}
  }

  void _persistState() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(seconds: 2), _persistNow);
  }

  /// Writes everything now instead of after the debounce: for pause, the app
  /// going to the background and the window closing.
  void flushPersist() {
    _persistTimer?.cancel();
    _persistNow();
  }

  // The queue last written, so position ticks (every few seconds) do not
  // re-encode a queue that has not changed.
  List<Song>? _savedQueueRef;
  int _savedIndex = -1;
  bool? _savedShuffle;
  int? _savedRepeat;
  String? _savedSource;

  /// False until the launch restore has had its say: until then the queue is
  /// empty only because nothing was loaded yet, and must not wipe the snapshot.
  bool _restoreSettled = false;

  void _persistNow() {
    try {
      final s = HiveBoxes.session;
      final p = HiveBoxes.prefs;
      if (state.queue.isNotEmpty && state.currentIndex < state.queue.length) {
        s.put(HiveBoxes.kCurrentTrackId, state.queue[state.currentIndex].id);
      }
      // The position belongs to the song the player has loaded. While a
      // switch is under way the state already names the new song but the
      // player still reports the old one's time: save zero then.
      final settled = _audioHandler.currentIndex == state.currentIndex;
      s.put(HiveBoxes.kLastPositionMs, settled ? player.position.inMilliseconds : 0);
      if (state.isPlaying) _touchSession();
      // Half a queue (the rest still loading) must not pass for the newest one.
      final whole = _fillBefore.isEmpty && _fillAfter.isEmpty;
      s.put(HiveBoxes.kLastPlayedAtMs, whole ? _localAtMs ?? 0 : 0);
      p.put(HiveBoxes.kShufflePreference, state.shuffleMode);
      p.put('repeatMode', state.repeatMode.index);
    } catch (_) {}
    _persistQueueSnapshot();
  }

  /// Bookkeeping only: a failure here never touches playback.
  void _persistQueueSnapshot() {
    if (!_restoreSettled || state.syncMode == SyncMode.passive) return;
    try {
      final unchanged = identical(state.queue, _savedQueueRef) &&
          state.currentIndex == _savedIndex &&
          state.shuffleMode == _savedShuffle &&
          state.repeatMode.index == _savedRepeat &&
          _currentPlaylistName == _savedSource;
      if (unchanged) return;
      final settings = _ref.read(settingsProvider);
      final snap = SavedQueue.capture(
        account: SavedQueue.accountKey(settings.serverUrl, settings.username),
        queue: state.queue,
        currentIndex: state.currentIndex,
        unshuffled: _audioHandler.unshuffledQueue,
        shuffle: state.shuffleMode,
        repeat: state.repeatMode.index,
        source: _currentPlaylistName,
      );
      // An emptied queue forgets the snapshot too.
      if (snap == null) {
        HiveBoxes.session.delete(HiveBoxes.kQueueSnapshot);
      } else {
        HiveBoxes.session.put(HiveBoxes.kQueueSnapshot, snap.encode());
      }
      _savedQueueRef = state.queue;
      _savedIndex = state.currentIndex;
      _savedShuffle = state.shuffleMode;
      _savedRepeat = state.repeatMode.index;
      _savedSource = _currentPlaylistName;
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Could not save the queue: $e');
    }
  }

  /// Puts the last session's queue back, paused, at the saved position.
  ///
  /// Skipped when something already started (the listener was quicker), when
  /// another device holds the session, when the snapshot is damaged, or when
  /// it belongs to another account. Never throws.
  Future<void> _restoreQueue() async {
    try {
      final raw = HiveBoxes.session.get(HiveBoxes.kQueueSnapshot);
      final snap = SavedQueue.tryDecode(raw is String ? raw : null);
      if (raw != null && snap == null) {
        await HiveBoxes.session.delete(HiveBoxes.kQueueSnapshot); // damaged: start clean
      }
      if (snap == null) return;
      final settings = _ref.read(settingsProvider);
      final account = SavedQueue.accountKey(settings.serverUrl, settings.username);
      if (account != snap.account) return;
      _localAccount = account;

      final gone = await _goneFromLibrary(snap.songs.map((s) => s.id).toList());
      final restored = snap.resolve(
        account: account,
        isGone: gone,
        savedTrackId: _pendingSeekTrackId,
        savedPositionMs: _pendingSeekMs,
      );
      if (restored == null) return;

      await _queueLock.run(() async {
        if (!mounted || state.queue.isNotEmpty || state.syncMode == SyncMode.passive) return;
        _suppressDepth++; // loading is not listening
        try {
          state = state.copyWith(
            queue: restored.songs,
            currentIndex: restored.index,
            isPlaying: false,
            shuffleMode: restored.shuffle,
            repeatMode: LoopMode.values[restored.repeat.clamp(0, LoopMode.values.length - 1)],
          );
          _currentPlaylistName = restored.source;
          if (needsNetworkToLoad(
            offline: _isOffline,
            songId: restored.songs[restored.index].id,
            hasLocalCopy: _hasLocalCopy,
          )) {
            // Shown paused where it was; loaded when the network is back (or on Play).
            _audioHandler.stageQueue(restored.songs, restored.unshuffled);
            _staged = (restored.index, restored.positionMs);
          } else {
            await _audioHandler.setQueue(restored.songs, restored.index, unshuffledSongs: restored.unshuffled);
            await _audioHandler.pause();
            if (restored.positionMs > 0) await player.seek(Duration(milliseconds: restored.positionMs));
          }
          _trackedIndexForCompletion = restored.index;
          _positionAtCompletion = Duration(milliseconds: restored.positionMs);
        } finally {
          _suppressDepth--;
        }
        // Used up, like a position applied by setQueue.
        _pendingSeekMs = 0;
        _pendingSeekTrackId = null;
        _savedQueueRef = state.queue;
        _savedIndex = state.currentIndex;
        _savedShuffle = state.shuffleMode;
        _savedRepeat = state.repeatMode.index;
        _savedSource = _currentPlaylistName;
      });
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Could not restore the queue: $e');
    } finally {
      _restoreSettled = true;
      if (_considerAfterRestore && mounted) {
        // The server's session came first and had to wait for this one.
        _considerAfterRestore = false;
        final s = _ref.read(sessionSyncServiceProvider).currentState;
        if (s.activeDevice == null && !s.syncUnknown) _considerSession(s);
      }
    }
  }

  (int, int)? _staged;

  bool get _isOffline {
    try {
      return _ref.read(isOfflineProvider);
    } catch (_) {
      return false;
    }
  }

  bool _hasLocalCopy(String id) {
    try {
      return isLocalSongId(id) || OfflineService().isSongDownloaded(id);
    } catch (_) {
      return false;
    }
  }

  /// Loads a queue that was restored offline, paused at its saved second.
  /// False (and still staged) when the load fails.
  Future<bool> loadStagedRestore() async {
    final st = _staged;
    if (st == null || !mounted) return true;
    try {
      await _queueLock.run(() async {
        _suppressDepth++;
        try {
          await _audioHandler.loadStaged(st.$1, Duration(milliseconds: st.$2));
          await _audioHandler.pause();
        } finally {
          _suppressDepth--;
        }
      });
      _staged = null;
      return true;
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Staged queue not loaded yet: $e');
      return false;
    }
  }

  /// Which saved songs the library no longer has. Null when that cannot be
  /// known (library not mirrored yet): then every song is kept. Downloaded
  /// and local songs are always kept.
  Future<bool Function(String)?> _goneFromLibrary(List<String> ids) async {
    try {
      // The mirror also holds songs added one by one as they are played, so it
      // only says what is missing once a full library sync has finished.
      if (librarySyncedAt() == null) return null;
      final db = _ref.read(appDatabaseProvider);
      // A slow database must not hold the player back: after 3 s, keep every song.
      final mirrored = await (db.select(db.songMetadata)..limit(1)).get().timeout(const Duration(seconds: 3));
      if (mirrored.isEmpty) return null;
      final rows = await (db.select(db.songMetadata)..where((t) => t.songId.isIn(ids))).get().timeout(const Duration(seconds: 3));
      final known = {
        for (final r in rows) r.songId,
        ...OfflineService().getDownloadedSongIds(),
      };
      return (id) => !known.contains(id) && !isLocalSongId(id);
    } catch (_) {
      return null;
    }
  }

  AudioPlayer get player => _audioHandler.player;

  /// Test seam: the clock that measures listened time for the 4-minute scrobble cap.
  @visibleForTesting
  static DateTime Function() scrobbleNow = DateTime.now;

  Duration _scrobbleThreshold = Duration.zero;
  bool _hasScrobbled = false;
  String? _currentScrobbleSongId;
  Duration _scrobbleListenDuration = Duration.zero;
  DateTime? _scrobblePlayStart;

  /// Identity of the play in progress: one id (also the play-history row's)
  /// and the moment it began, so both servers hear about it under the same
  /// id and date however late the report is delivered.
  String? _currentPlayId;
  int _currentPlayStartMs = 0;

  /// Measures how long the listener really listened to the play in progress
  /// (seconds_played), and notices scrubs and repeat-one loops.
  final ListenTracker _tracker = ListenTracker();

  /// Where the play in progress came from (source, slot, score, engine, holdout).
  PlayOrigin _currentOrigin = const PlayOrigin(source: PlaySource.other);

  /// Songs the app placed WITHOUT the AI on purpose (the 5 % holdout), by song
  /// id, with the slot they were given. Cleared when a new queue starts.
  final Map<String, int> _holdoutSlots = {};
  int _holdoutOrdinal = 0;
  int _seekEventsThisPlay = 0;
  Timer? _startEventTimer;

  /// False while "Don't count this" is on (R3): nothing is recorded or sent.
  bool get _counting {
    try {
      // A highlight reel plays 20 s cuts: counting them would read as skips.
      return !_ref.read(dontCountProvider) && _ref.read(reelProvider) == null;
    } catch (_) {
      return true;
    }
  }

  void _sendFeedback(FeedbackRequest request) {
    if (!_counting) return;
    sendShuffleFeedback(
      _ref,
      request,
      playId: _currentPlayId,
      startedAtMs: _currentPlayStartMs,
    );
  }

  /// Where [song] came from, for its play event. A song reached by advancing
  /// through the queue keeps the server's placement; a tapped song is what the
  /// listener tapped (album, playlist, search, queue).
  PlayOrigin _originFor(Song song, String context) {
    final advancing = context == 'autoplay' || context == 'manual_next';
    final heldOutSlot = _holdoutSlots[song.id];
    if (advancing && heldOutSlot != null) {
      return PlayOrigin(
        source: PlaySource.smartShuffle,
        slot: heldOutSlot,
        servedBy: 'holdout_random',
        holdout: true,
      );
    }
    if (advancing) {
      final served = _ref.read(shuffleQueueProvider.notifier).servedOrigin(song.title);
      if (served != null) return served;
    }
    return PlayOrigin(source: sourceFromContext(context, serverPlaced: false));
  }

  /// The event for a song that just ended, or null when nothing true can be said
  /// (a "natural" end with nothing heard was the old app's fake burst row).
  ({FeedbackRequest request, EndVerdict verdict})? _finishRequest(
    Song song, {
    required bool natural,
    required double snapshotSeconds,
  }) {
    final heard = _tracker.isOpen && _tracker.songId == song.id ? _tracker.finish() : ListenResult.none;
    final verdict = classifyEnd(
      heard: heard,
      durationS: song.duration,
      naturalHint: natural,
      snapshotSeconds: snapshotSeconds,
    );
    if (verdict == null) {
      debugPrint('[PlayEvent] nothing heard of "${song.title}" — no finish event');
      return null;
    }
    final shuffle = _ref.read(shuffleQueueProvider.notifier);
    final o = _currentOrigin;
    return (
      request: FeedbackRequest(
        title: song.title,
        filePath: song.id,
        genreBucket: song.genre.isNotEmpty ? song.genre : 'unknown',
        composer: song.composer.isNotEmpty ? song.composer : song.artist,
        listenRatio: verdict.ratio,
        endReason: verdict.endReason,
        durationS: song.duration,
        sessionId: shuffle.hasActiveSession ? shuffle.sessionId : '',
        sessionDepth: shuffle.state.sessionDepth,
        eventType: verdict.type,
        secondsPlayed: verdict.secondsPlayed,
        playSource: o.source,
        slot: o.slot,
        score: o.score,
        servedBy: o.servedBy,
        servedId: o.servedId,
        holdout: o.holdout,
      ),
      verdict: verdict,
    );
  }

  /// A non-finish event (start, seek, queue edit) about [song]. Sent only to a
  /// server that keeps the v2 log; the outbox key is [eventId].
  void _sendAuxEvent(
    Song song,
    PlayEventType type, {
    required String eventId,
    String? parentPlayId,
    QueueEditKind? kind,
    int? fromIndex,
    int? toIndex,
    int? seekFromMs,
    int? seekToMs,
    PlayOrigin? origin,
  }) {
    final shuffle = _ref.read(shuffleQueueProvider.notifier);
    // Asked first: it is plain memory, and an older server never takes these events,
    // so settings (Hive) are not even read for them.
    if (!shuffle.eventsSupported) return;
    if (!_counting || !_ref.read(settingsProvider).dataCollectionEnabled) return;
    final o = origin ?? _currentOrigin;
    sendShuffleFeedback(
      _ref,
      FeedbackRequest(
        title: song.title,
        filePath: song.id,
        genreBucket: song.genre.isNotEmpty ? song.genre : 'unknown',
        composer: song.composer.isNotEmpty ? song.composer : song.artist,
        listenRatio: 0,
        endReason: type.wire,
        durationS: song.duration,
        sessionId: shuffle.hasActiveSession ? shuffle.sessionId : '',
        eventType: type,
        parentPlayId: parentPlayId,
        playSource: o.source,
        slot: o.slot,
        servedId: o.servedId,
        queueEditKind: kind,
        fromIndex: fromIndex,
        toIndex: toIndex,
        seekFromMs: seekFromMs,
        seekToMs: seekToMs,
      ),
      playId: eventId,
      startedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// A queue edit the listener made. [songs] are the entries touched.
  void _logQueueEdit(QueueEditKind kind, List<Song> songs, {int? from, int? to}) {
    if (songs.isEmpty) return;
    final isSmart = _ref.read(shuffleQueueProvider.notifier).hasActiveSession;
    for (final s in songs.take(5)) {
      _sendAuxEvent(
        s,
        PlayEventType.queueEdit,
        eventId: ListeningEventCollector.newPlayId(),
        kind: kind,
        fromIndex: from,
        toIndex: to,
        origin: PlayOrigin(source: isSmart ? PlaySource.smartShuffle : PlaySource.queue),
      );
    }
  }

  /// Moves about 5 % of a smart-shuffle batch to a place the AI did not choose,
  /// and remembers which songs, so their plays carry `holdout: true`. The song at
  /// the front is never touched: it is the next one the listener hears.
  List<Song> _applyHoldout(List<Song> batch) {
    final shuffle = _ref.read(shuffleQueueProvider.notifier);
    if (!shuffle.hasActiveSession || !_ref.read(settingsProvider).dataCollectionEnabled || batch.length < 4) {
      return batch;
    }
    final session = shuffle.sessionId;
    if (_holdoutSession != session) {
      _holdoutSession = session;
      _holdoutOrdinal = 0;
      _holdoutSlots.clear();
    }
    final out = List<Song>.of(batch);
    for (var slot = 1; slot < out.length - 1; slot++) {
      final ordinal = _holdoutOrdinal++;
      if (!HoldoutPolicy.isHoldout(session, ordinal)) continue;
      final from = slot + 1 + HoldoutPolicy.offset(session, ordinal, out.length - slot - 1);
      final moved = out.removeAt(from);
      out.insert(slot, moved);
      _holdoutSlots[moved.id] = slot;
    }
    if (_holdoutSlots.length > 300) _holdoutSlots.remove(_holdoutSlots.keys.first);
    return out;
  }

  String _holdoutSession = '';

  /// The play in progress started a few seconds ago and is still going: tell the
  /// server it began (this survives a crash that loses the finish event).
  void _scheduleStartEvent(Song song, String playId, PlayOrigin origin) {
    _startEventTimer?.cancel();
    _startEventTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _currentPlayId != playId) return;
      _sendAuxEvent(
        song,
        PlayEventType.start,
        eventId: '$playId:s',
        parentPlayId: playId,
        origin: origin,
      );
    });
  }

  void _onListenSignal(ListenSignal signal) {
    final song = state.currentSong;
    final playId = _currentPlayId;
    if (song == null || playId == null) return;
    switch (signal) {
      case SeekSignal(:final fromMs, :final toMs):
        if (_seekEventsThisPlay >= 5) return; // a scrub is many ticks: keep the first few
        _sendAuxEvent(
          song,
          PlayEventType.seek,
          eventId: '$playId:k${_seekEventsThisPlay++}',
          parentPlayId: playId,
          seekFromMs: fromMs,
          seekToMs: toMs,
        );
      case LoopSignal():
        final fin = _finishRequest(song, natural: true, snapshotSeconds: 0);
        if (fin != null) {
          _sendFeedback(fin.request.copyWith(eventType: PlayEventType.replay));
        }
        // The next lap is a new play.
        _currentPlayId = ListeningEventCollector.newPlayId();
        _currentPlayStartMs = DateTime.now().millisecondsSinceEpoch;
        _seekEventsThisPlay = 0;
        _tracker.begin(song.id, song.duration);
    }
  }
  Duration _lastKnownPosition = Duration.zero;
  int _lastKnownIndex = 0;
  // Ordering-independent listen ratio snapshot.
  // Updated on every positionStream tick for the currently tracked index.
  // Consumed (then reset) in the completion/skip handler — NOT in the media
  // item listener — so callback ordering between streams is irrelevant.
  Duration _positionAtCompletion = Duration.zero;
  int _trackedIndexForCompletion = -1;
  // True after processingState==completed sends natural-completion feedback.
  // Prevents double-fire in mediaItem.listen when the completed-state handler
  // already covered the song (Linux all tracks; non-Linux last track/edge cases).
  bool _naturalFeedbackSent = false;
  bool _isShuffling = false;
  bool get isShuffling => _isShuffling;
  int _lastPersistSecond = -1;
  int _actionSequenceToken = 0;

  void _init() {
    _lastKnownIndex = _audioHandler.currentIndex;

    _subscriptions.add(
      _audioHandler.mediaItem.listen((mediaItem) {
        if (mediaItem == null) return;

        // The audio handler owns the authoritative playback index. Looking up
        // the index by media-item ID in Riverpod's queue can return a stale
        // position while Smart Shuffle is appending/reordering a batch (and is
        // ambiguous if a song was deliberately queued twice).
        final liveQueue = _audioHandler.currentQueue;
        final index = _audioHandler.currentIndex;
        if (index < 0 || index >= liveQueue.length) return;
        if (liveQueue[index].id != mediaItem.id) return;

        if (!_suppressEvents &&
            (state.queue.length != liveQueue.length ||
                !const ListEquality<Song>().equals(state.queue, liveQueue))) {
          state = state.copyWith(
            queue: List<Song>.from(liveQueue),
            currentIndex: index,
          );
        }

        if (_pendingIndexAfterShuffle != null) {
          if (index == _pendingIndexAfterShuffle) {
            _pendingIndexAfterShuffle = null;
            _shuffleGuardTimer?.cancel();
            _shuffleGuardTimer = null;
            _shuffleSettling = false;
            // BUG-004 FIX (Change 3): Sync internal tracking variable when the
            // guard resolves early (player emits the correct index before the
            // 500ms timer fires). Without this, _lastKnownIndex stays at a
            // pre-shuffle value and the next stream event is processed with
            // stale prevIndex, causing the UI to accept a transient index=0.
            _lastKnownIndex = index;
          } else {
            return; // Drop transient event
          }
        }

        if (_suppressEvents) return;

        final prevIndex = _lastKnownIndex;
        final positionAtSwitch = _lastKnownPosition;
        final settings = _ref.read(settingsProvider);
        final analyticsEnabled = settings.dataCollectionEnabled && _counting;

        final Song? prevSong = prevIndex >= 0 && prevIndex < state.queue.length
            ? state.queue[prevIndex]
            : null;
        final Song? newSong = index >= 0 && index < state.queue.length
            ? state.queue[index]
            : null;

        if (index == prevIndex && state.repeatMode != LoopMode.one) return;

        _lastKnownIndex = index;
        _trimGuard.trackChanged(newSong?.id, newSong?.duration ?? 0);
        _onReelTrack(index, newSong);
        // Track the new index for the completion snapshot.
        // Do NOT reset _positionAtCompletion here — it must still hold the
        // previous song's last position until the completion handler consumes it.
        _trackedIndexForCompletion = index;

        // Capture source/transition context in the outer scope and reset to
        // 'autoplay' here — UNCONDITIONALLY. The autoplay guard below needs the
        // transition type, and the reset must happen even when analytics is off
        // (otherwise a 'user_selected' start would never clear, permanently
        // suppressing autoplay on natural advancement for analytics-off users).
        final marked = _nextTransitionIndex == null || _nextTransitionIndex == index;
        final sourceContext = marked ? _nextSourceContext : 'autoplay';
        final transitionType = marked ? _nextTransitionType : 'autoplay';
        _nextSourceContext = 'autoplay';
        _markTransition('autoplay');

        if (analyticsEnabled && newSong != null) {
          final sourceCtx = sourceContext;
          final transCtx = transitionType;

          // ── Natural-completion feedback (autoplay transition) ──────────────
          // Two-path architecture:
          //   PRIMARY:  processingState==completed handler fires first and sets
          //             _naturalFeedbackSent=true. This covers:
          //               • Linux — all tracks (single-source bridge always goes
          //                 through completed).
          //               • All platforms — last track in queue.
          //               • Non-Linux — any edge case where completed fires.
          //   FALLBACK: This block, for Android mid-queue tracks where
          //             ConcatenatingAudioSource advances WITHOUT emitting
          //             ProcessingState.completed, so the primary path never
          //             runs. The _naturalFeedbackSent guard prevents
          //             double-firing when the primary path already fired.
          if (transCtx == 'autoplay' && prevSong != null && !_naturalFeedbackSent) {
            // The position at the switch is often already the NEW song's 0:00,
            // which used to be logged as "finished naturally at 0 %". What was
            // really heard comes from the tracker; with nothing heard, nothing
            // is sent.
            final fin = _finishRequest(
              prevSong,
              natural: true,
              snapshotSeconds: positionAtSwitch.inMilliseconds / 1000.0,
            );
            if (fin != null) {
              _ref.read(shuffleQueueProvider.notifier).recordPlay(
                title: prevSong.title,
                listenRatio: fin.verdict.ratio,
                endReason: fin.verdict.endReason,
              );
              _sendFeedback(fin.request);
            }
          }
          // Reset for the next track regardless of which path fired.
          _naturalFeedbackSent = false;

          _trackChangeTimer?.cancel();
          final capturedPrev = prevSong;
          final capturedNew = newSong;
          final capturedPos = positionAtSwitch;
          final capturedIdx = index;
          final capturedShuffle = state.shuffleMode;
          _currentPlayId = ListeningEventCollector.newPlayId();
          _currentPlayStartMs = DateTime.now().millisecondsSinceEpoch;
          final capturedPlayId = _currentPlayId;
          _tracker.begin(newSong.id, newSong.duration);
          _seekEventsThisPlay = 0;
          _currentOrigin = _originFor(newSong, sourceCtx);
          _scheduleStartEvent(newSong, capturedPlayId!, _currentOrigin);

          _trackChangeTimer = Timer(const Duration(milliseconds: 200), () {
            if (!mounted) return;
            // No process info in a browser (it throws there).
            if (!kIsWeb) {
              final rssMb = ProcessInfo.currentRss / (1024 * 1024);
              debugPrint('⚡ [Memory] RSS: ${rssMb.toStringAsFixed(2)} MB (Song: ${capturedNew.title})');
            }
            _collector.onSongStarted(
              song: capturedNew,
              sourceContext: sourceCtx,
              prevSong: capturedPrev,
              positionAtSwitch: capturedPos,
              queuePosition: capturedIdx,
              shuffleActive: capturedShuffle,
              playId: capturedPlayId,
            );
            // Refresh the home screen recently-played carousel.
            _ref.invalidate(recentlyPlayedSongsProvider);
          });

          _hasScrobbled = false;
          _currentScrobbleSongId = newSong.id;
          _scrobbleListenDuration = Duration.zero;
          _scrobblePlayStart = player.playing ? scrobbleNow() : null;
          _scrobbleThreshold = Duration(seconds: newSong.duration) * 0.5;

          _ref.read(scrobbleServiceProvider).nowPlaying(newSong.id);
          _ref
              .read(recommendationProvider)
              .trackSongPlay(
                newSong,
                durationPlayed: positionAtSwitch.inSeconds,
                completed:
                    prevSong != null &&
                    positionAtSwitch.inSeconds >
                        (prevSong.duration * 0.8).toInt(),
              );
        }

        if (!_suppressNextHistoryPush &&
            index > prevIndex &&
            prevIndex >= 0 &&
            prevIndex < state.queue.length &&
            positionAtSwitch.inSeconds >= 2) {
          _pushToHistory(state.queue[prevIndex]);
        }
        _suppressNextHistoryPush = false;
        _lastKnownPosition = Duration.zero;

        state = state.copyWith(currentIndex: index);
        _noteHeardForBag(index);

        final isSmartLocal =
            settings.shuffleAlgorithm == ShuffleAlgorithm.smartLocal &&
            state.shuffleMode;

        if (state.queue.isNotEmpty) {
          final remainingAhead = state.queue.length - 1 - index;
          if (isSmartLocal && remainingAhead <= _smartLocalRefillThreshold) {
            // Only refill on natural playback advancement — NOT when the user
            // jumps directly to a song near the end (jumpTo sets the transition
            // type to 'user_selected'). Without this guard, tapping the last
            // song in Up Next instantly regenerates the queue and reorders the
            // songs that were already sitting ahead of it. Refill resumes when
            // the jumped-to song finishes naturally.
            if (_playlistPool.isNotEmpty && transitionType != 'user_selected') {
              _triggerSmartLocalFetchIfNeeded();
            } else if (_playlistPool.isEmpty &&
                state.autoplayMode &&
                transitionType != 'user_selected') {
              // FIX 3: Autoplay handoff on Smart Shuffle pool exhaustion.
              // When the playlist pool has been fully queued and remainingAhead <= 3,
              // seamlessly fetch Subsonic similar songs so music doesn't stop.
              _triggerAutoplayIfNeeded();
            }
          } else if (state.autoplayMode && !isSmartLocal) {
            // Only pre-fetch on natural playback advancement — NOT when the user
            // jumps directly to a song (setQueue / jumpTo set the transition type
            // to 'user_selected'). Without this guard, tapping the last song in a
            // list instantly appends a freshly-generated radio queue right after it.
            final queueLen = state.queue.length;
            if (index >= queueLen - 3 && transitionType != 'user_selected') {
              _triggerAutoplayIfNeeded();
            }
          }
        }
      }),
    );

    bool? lastPlaying;
    LoopMode? lastLoopMode;
    AudioProcessingState? lastProcessingState;

    _subscriptions.add(
      _audioHandler.playbackState.listen((ps) async {
        if (_suppressEvents) return;

        // 1. Handle playing state changes
        final playing = ps.playing;
        if (playing != lastPlaying) {
          if (playing || lastPlaying == true) _touchSession();
          lastPlaying = playing;
          if (playing && _scrobblePlayStart == null) {
            _scrobblePlayStart = scrobbleNow();
          } else if (!playing && _scrobblePlayStart != null) {
            _scrobbleListenDuration += scrobbleNow().difference(
              _scrobblePlayStart!,
            );
            _scrobblePlayStart = null;
          }
          state = state.copyWith(isPlaying: playing);

          if (playing) {
            if (state.syncMode == SyncMode.activeHere) {
              _startPositionTick();
              _pushUpdate(
                isPlaying: true,
                positionMs: player.position.inMilliseconds,
              );
            } else if (state.syncMode == SyncMode.idle && _suppressDepth == 0 && !(_claimIsOwn && _claimPending)) {
              // Started from the lock screen, a headset or the car, not from this
              // app's own Play: the others should see it all the same. A moment later,
              // so another device's news that is already on its way comes first.
              _unclaimedPlayTimer?.cancel();
              _unclaimedPlayTimer = Timer(const Duration(milliseconds: 250), () {
                if (!mounted || state.syncMode != SyncMode.idle || (_claimIsOwn && _claimPending)) return;
                unawaited(_reassertHost());
              });
            }
          } else {
            _stopPositionTick();
            if (state.syncMode == SyncMode.activeHere) {
              _pushUpdate(
                isPlaying: false,
                positionMs: player.position.inMilliseconds,
              );
            }
          }
        }

        // 2. Handle loop mode changes
        final loopMode =
            const {
              AudioServiceRepeatMode.none: LoopMode.off,
              AudioServiceRepeatMode.one: LoopMode.one,
              AudioServiceRepeatMode.all: LoopMode.all,
              AudioServiceRepeatMode.group: LoopMode.all,
            }[ps.repeatMode] ??
            LoopMode.off;

        if (loopMode != lastLoopMode) {
          lastLoopMode = loopMode;
          state = state.copyWith(repeatMode: loopMode);
        }

        // 3. Handle processing state changes
        final processingState = ps.processingState;
        if (processingState != lastProcessingState) {
          lastProcessingState = processingState;
          if (processingState == AudioProcessingState.completed) {
            // ── Natural completion feedback ───────────────────────────────────
            // Send shuffle feedback for ALL natural track completions here,
            // regardless of position in queue. This is the only safe location
            // because on non-Linux the subsequent skipToNext() call is wrapped
            // in _suppressDepth++, which causes mediaItem.listen (the previous
            // home for mid-queue feedback) to be suppressed and silently skip
            // the sendShuffleFeedback call.
            if (state.queue.isNotEmpty &&
                state.currentIndex < state.queue.length) {
              final completedSong = state.queue[state.currentIndex];

              // Consume the ordering-safe snapshot, then reset it.
              // Reading _positionAtCompletion here is safe regardless of which
              // stream (mediaItem vs processingState) fired first — the snapshot
              // is only zeroed AFTER we read it, not in the media item listener.
              final snapshot = _positionAtCompletion;
              _positionAtCompletion = Duration.zero;
              _trackedIndexForCompletion = -1;

              final fin = _finishRequest(
                completedSong,
                natural: true,
                snapshotSeconds: snapshot.inMilliseconds / 1000.0,
              );

              // Primary path: send feedback and mark it sent so the
              // mediaItem.listen fallback path skips this song.
              _naturalFeedbackSent = true;
              if (_counting) _collector.onSongEnded(completedSong, player.position);
              if (fin != null) {
                _ref.read(shuffleQueueProvider.notifier).recordPlay(
                  title: completedSong.title,
                  listenRatio: fin.verdict.ratio,
                  endReason: fin.verdict.endReason,
                );
                _sendFeedback(fin.request);
              }
            }

            // On Desktop (Linux/Windows/macOS), the NaviAudioHandler._startLinuxCompletionListener handles
            // advancement via the single-source bridge. Calling skipToNext() here
            // would cause a race with _linuxLoadTrack ("Loading interrupted").
            if (!NaviAudioHandler.isDesktopBridge &&
                state.currentIndex < state.queue.length - 1) {
              _suppressDepth++;
              try {
                await _audioHandler.skipToNext();
              } finally {
                _suppressDepth--;
              }
              return;
            }

            // We're on the last track — attempt autoplay (fetch similar songs).
            if (!state.autoplayMode) return;
            _triggerAutoplayIfNeeded();
          }
        }
      }),
    );

    Duration prevPosition = Duration.zero;
    final positionStream = (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST'))
        ? player.positionStream
        : AudioService.position;
    _subscriptions.add(
      positionStream.listen((position) {
        if (_audioHandler.currentIndex == _lastKnownIndex) {
          _lastKnownPosition = position;
          // Real listening time, and scrubs / repeat-one loops. Ticks from a
          // song change are ignored (the index differs until the switch lands).
          final signal = _tracker.onPosition(position, playing: state.isPlaying);
          if (signal != null) _onListenSignal(signal);
        }
        // Update the ordering-safe completion snapshot using integer index
        // comparison (O(1), no string allocation, no Riverpod state read).
        if (_audioHandler.currentIndex == _trackedIndexForCompletion &&
            _trackedIndexForCompletion >= 0) {
          _positionAtCompletion = position;
        }
        final posSec = position.inSeconds;
        if (posSec > 0 && posSec % 5 == 0 && posSec != _lastPersistSecond) {
          _lastPersistSecond = posSec;
          _persistState();
        }

        if (state.queue.isEmpty || state.currentIndex >= state.queue.length) {
          prevPosition = position;
          return;
        }
        final currentSong = state.queue[state.currentIndex];
        final duration = currentSong.duration;

        if (_reel == null) {
          _applyTrim(position.inMilliseconds);
        } else {
          _applySegment(position.inMilliseconds);
        }

        if (state.repeatMode == LoopMode.one &&
            prevPosition.inSeconds > (duration * 0.5) &&
            position.inSeconds < 2) {
          _collector.onSongRepeated();
        }
        prevPosition = position;

        if (!_hasScrobbled && _currentScrobbleSongId != null) {
          Duration totalListened = _scrobbleListenDuration;
          if (state.isPlaying && _scrobblePlayStart != null) {
            totalListened += scrobbleNow().difference(_scrobblePlayStart!);
          }
          final positionMet = position >= _scrobbleThreshold;
          final fourMinMet = totalListened >= const Duration(minutes: 4);

          if (positionMet || fourMinMet) {
            _hasScrobbled = true;
            _ref
                .read(scrobbleServiceProvider)
                .submit(
                  _currentScrobbleSongId!,
                  song: currentSong,
                  playId: _currentPlayId,
                  startedAtMs: _currentPlayStartMs,
                );
          }
        }
      }),
    );
  }

  bool _suppressNextHistoryPush = false;

  void _pushToHistory(Song song) {
    if (state.history.isNotEmpty && state.history.last.id == song.id) return;
    final updated = [...state.history, song];
    if (updated.length > PlayerState.maxHistoryLength) {
      updated.removeRange(0, updated.length - PlayerState.maxHistoryLength);
    }
    state = state.copyWith(history: updated);
  }

  Song? _popFromHistory() {
    if (state.history.isEmpty) return null;
    final updated = [...state.history];
    final song = updated.removeLast();
    state = state.copyWith(history: updated);
    return song;
  }

  // ── R9: the listener's own start and end points ─────────────────────────────

  late final TrimGuard _trimGuard = TrimGuard(lookup: (id) {
    try {
      return _ref.read(songTrimsProvider).of(id);
    } catch (_) {
      return SongTrim.none;
    }
  });

  /// The trim of the song playing was edited: take the new points now.
  void trimChanged() => _trimGuard.refresh();

  /// Where the current song is, in ms (the last position the player reported).
  int get positionMs => _lastKnownPosition.inMilliseconds;

  void _applyTrim(int positionMs) {
    final action = _trimGuard.onPosition(positionMs, repeatOne: state.repeatMode == LoopMode.one);
    switch (action) {
      case TrimNothing():
        break;
      case TrimSeek(:final ms):
        unawaited(_audioHandler.seek(Duration(milliseconds: ms)));
      case TrimAdvance():
        unawaited(_advancePastTrimEnd());
    }
  }

  /// The end point was reached. Goes on exactly as a song that ended by
  /// itself does (no skip is recorded: the listener chose this end).
  Future<void> _advancePastTrimEnd() async {
    try {
      if (state.queue.isEmpty || state.currentIndex >= state.queue.length) return;
      final isLast = state.currentIndex >= state.queue.length - 1;
      if (isLast && state.repeatMode != LoopMode.all) {
        // Nothing after it: run the song out so the usual end-of-queue
        // handling (autoplay) takes over.
        await _audioHandler.seek(Duration(seconds: state.queue[state.currentIndex].duration));
        return;
      }
      await _audioHandler.skipToNext();
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Trim end could not advance: $e');
    }
  }

  // ── Highlight reel: only the marked parts, back to back ─────────────────────

  final SegmentGuard _segGuard = SegmentGuard();
  Timer? _segTimer;
  bool _reelStarting = false;

  ReelPlan? get _reel {
    try {
      return _ref.read(reelProvider);
    } catch (_) {
      return null;
    }
  }

  /// Plays [plan]: the queue becomes one entry per segment, each started at
  /// its mark and cut at its end. Any other queue started later (or a queue
  /// edit that moves entries) ends reel mode and normal playback resumes.
  Future<void> playReel(ReelPlan plan, {String name = 'Highlights'}) async {
    if (plan.isEmpty) return;
    _reelStarting = true;
    _ref.read(reelProvider.notifier).set(plan);
    try {
      await setQueue(plan.songs, 0, playlistName: name, unshuffledSongs: plan.songs);
    } finally {
      _reelStarting = false;
    }
    final q = state.queue;
    if (q.length != plan.songs.length || q.isEmpty || q.first.id != plan.songs.first.id) {
      _endReel(); // the queue was not taken (another device is active)
    } else {
      _onReelTrack(state.currentIndex, state.currentSong);
    }
  }

  /// Back to normal playback; the song playing carries on as an ordinary one.
  void _endReel() {
    _segTimer?.cancel();
    _segGuard.reset();
    try {
      if (_ref.read(reelProvider) != null) _ref.read(reelProvider.notifier).clear();
    } catch (_) {}
  }

  void _onReelTrack(int index, Song? song) {
    final plan = _reel;
    if (plan == null) return;
    final seg = song == null ? null : plan.segmentAt(index, song.id);
    if (seg == null) return _endReel(); // not the reel's entry any more
    _segTimer?.cancel();
    _segGuard.trackChanged(index, seg, isLast: index >= plan.segments.length - 1);
  }

  void _applySegment(int positionMs) =>
      _runSegment(_segGuard.onPosition(positionMs, repeatOne: state.repeatMode == LoopMode.one));

  void _runSegment(SegmentAction action) {
    switch (action) {
      case SegmentNothing():
        break;
      case SegmentSeek(:final ms):
        _segTimer?.cancel();
        unawaited(_audioHandler.seek(Duration(milliseconds: ms)));
      case SegmentAdvance():
        _segTimer?.cancel();
        unawaited(_advanceReel());
      case SegmentAdvanceIn(:final ms):
        _segTimer?.cancel();
        _segTimer = Timer(Duration(milliseconds: ms), _onSegmentTimer);
      case SegmentCancel():
        _segTimer?.cancel();
      case SegmentFinish():
        _segTimer?.cancel();
        unawaited(_finishReel());
    }
  }

  /// The exact-end timer. Paused: do nothing, the next position past the end
  /// (after resuming) cuts it instead.
  void _onSegmentTimer() {
    if (!state.isPlaying) return;
    _runSegment(_segGuard.onTimer(repeatOne: state.repeatMode == LoopMode.one));
  }

  Future<void> _advanceReel() async {
    try {
      await _audioHandler.skipToNext();
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Reel could not advance: $e');
    }
  }

  /// The last segment ended: stop rather than let the song run on (or
  /// autoplay start something else).
  Future<void> _finishReel() async {
    _endReel();
    try {
      await pause();
    } catch (e) {
      debugPrint('[PlayerNotifier] ℹ️ Reel could not stop: $e');
    }
  }

  /// R6: the queue about to be replaced goes on the "recent queues" list.
  void _rememberOutgoingQueue() {
    if (state.queue.length < RecentQueues.minSongs) return;
    try {
      _ref.read(recentQueuesProvider.notifier).remember(
        state.queue,
        source: _currentPlaylistName,
        index: state.currentIndex,
      );
    } catch (_) {} // bookkeeping never breaks playback
  }

  void _clearHistory() {
    state = state.copyWith(history: []);
    _lastFetchedForSongId = null;
    _lastKnownIndex = -1;
    _ref.read(shuffleQueueProvider.notifier).clearQueue();
  }

  // ── Playlist pool helpers ─────────────────────────────────────────────────

  /// Initialise the pool with all playlist songs except the seed song.
  /// Shuffles the pool so the server sees variety across refill batches.
  void _initPlaylistPool(List<Song> allSongs, String seedId) {
    _playlistPool = List<Song>.from(allSongs)
      ..removeWhere((s) => s.id == seedId)
      ..shuffle(Random());
  }

  /// Remove songs already in the queue from the pool (called after each
  /// successful commit so we never re-queue a song).
  void _drainPoolOfQueuedSongs() {
    final queuedIds = state.queue.map((s) => s.id).toSet();
    _playlistPool.removeWhere((s) => queuedIds.contains(s.id));
  }

  void _syncQueueFromAudioHandler() {
    final liveQueue = List<Song>.from(_audioHandler.currentQueue);
    final liveIndex = liveQueue.isEmpty
        ? 0
        : _audioHandler.currentIndex.clamp(0, liveQueue.length - 1);

    state = state.copyWith(
      queue: liveQueue,
      currentIndex: liveIndex,
    );
    _lastKnownIndex = liveIndex;
    _trackedIndexForCompletion = liveQueue.isEmpty ? -1 : liveIndex;
  }

  /// Take up to [_smartLocalBatchSize] songs from the front of the pool.
  /// Returns an empty list when the pool is exhausted.
  List<Song> _takeFromPool([int? count]) {
    final n = min(count ?? _smartLocalBatchSize, _playlistPool.length);
    if (n == 0) return [];
    final batch = _playlistPool.sublist(0, n);
    _playlistPool = _playlistPool.sublist(n);
    return batch;
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    _commandSub?.cancel();
    _prepareSub?.cancel();
    _resultSub?.cancel();
    _positionTickTimer?.cancel();
    _lookAgainTimer?.cancel();
    _unclaimedPlayTimer?.cancel();
    _stopFilling();
    _shuffleGuardTimer?.cancel();
    _persistTimer?.cancel();
    _trackChangeTimer?.cancel();
    _startEventTimer?.cancel();
    _segTimer?.cancel();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    if (_ownsAudioHandler) _audioHandler.dispose();
    super.dispose();
  }

  String? get currentPlaylistName => _currentPlaylistName;

  /// The song this device's screens show as playing; null while another device
  /// is the one shown.
  Song? get shownSong => state.syncMode == SyncMode.passive ? null : state.currentSong;

  // ---------------------------------------------------------------------------
  // Queue management
  // ---------------------------------------------------------------------------

  Future<void> setQueue(
    List<Song> songs,
    int startIndex, {
    String? playlistName,
    List<Song>? unshuffledSongs,
  }) async {
    debugPrint('🎵 [PlayerProvider] setQueue called with ${songs.length} songs, start: $startIndex, playlist: $playlistName');
    if (await _routePlay(songs, startIndex, playlistName)) return;
    await _queueLock.run(() async {
      _queueEpoch++;
      if (!await _ensureActiveDevice()) return;
      _stopFilling();
      _staged = null;
      if (!_reelStarting) _endReel();
      _rememberOutgoingQueue();
      _clearHistory(); // also calls shuffleNotifier.clearQueue() → _sessionId = null
      _ref.read(shuffleQueueProvider.notifier).initSession(); // start session so feedback fires
      _playlistPool = []; // clear pool — not a playlist-shuffle context
      _currentPlaylistName = playlistName;
      _nextSourceContext = playlistName != null ? 'playlist' : 'user_queue';
      _markTransition('user_selected');
      _suppressDepth++;
      try {
        state = state.copyWith(
          queue: songs,
          currentIndex: startIndex,
          syncMode: SyncMode.activeHere,
        );
        await _audioHandler.setQueue(
          songs,
          startIndex,
          unshuffledSongs: unshuffledSongs ?? songs,
        );
        // Fix 2: init completion tracking for the first song, which doesn't
        // arrive via the media item change callback.
        if (songs.isNotEmpty) {
          _trackedIndexForCompletion = startIndex;
          _positionAtCompletion = Duration.zero;
        }
      } finally {
        _suppressDepth--;
      }
      // The remembered time resumes the song it belongs to; whatever else
      // starts first begins at zero. Either way it is used up.
      final startingSong = songs.isNotEmpty && startIndex < songs.length ? songs[startIndex] : null;
      final resumeMs = resumeSeekMs(
        savedTrackId: _pendingSeekTrackId,
        savedMs: _pendingSeekMs,
        startingTrackId: startingSong?.id,
        durationMs: startingSong == null ? null : startingSong.duration * 1000,
      );
      _pendingSeekMs = 0;
      _pendingSeekTrackId = null;
      if (resumeMs > 0) {
        try {
          await player.seek(Duration(milliseconds: resumeMs));
        } catch (_) {}
      }
      _pushUpdate(
        trackId: startingSong?.id,
        positionMs: resumeMs,
        isPlaying: true,
        queue: songs.map((s) => s.id).toList(),
      );
      _startPositionTick();
      player.play();
    });
  }

  // ---------------------------------------------------------------------------
  // playPlaylist
  //
  // FIX-SHUFFLE-LAG + 16-song smart queue:
  //
  // OLD: load ALL songs → HTTP fetch for full count → setAudioSource(all)
  //      → lag = HTTP wait + building N audio sources
  //
  // NEW (smartLocal):
  //   1. Pick random start song.
  //   2. Build _playlistPool from remaining songs (shuffled).
  //   3. Take first batch (up to 16) from pool.
  //   4. HTTP fetch: ask server to order those 16 relative to seed.
  //      count=16 instead of count=N — much faster response.
  //   5. setAudioSource with only [seed + 16] = 17 sources total.
  //      Playback starts immediately.
  //   6. When song 13 starts, _triggerSmartLocalFetchIfNeeded() fires,
  //      takes next 16 from pool, fetches ordering, appends silently.
  //
  // The pool enforces client-side playlist isolation — songs outside the
  // original playlist.songs list never enter the queue.
  // ---------------------------------------------------------------------------
  Future<void> playPlaylist(
    List<Song> songs, {
    bool shuffle = false,
    String? playlistName,
  }) async {
    debugPrint('🎵 [PlayerProvider] playPlaylist called with ${songs.length} songs, shuffle: $shuffle, name: $playlistName');
    if (songs.isEmpty) return;
    if (await _routePlay(shuffle ? (List.of(songs)..shuffle()) : songs, 0, playlistName)) return;
    await _queueLock.run(() async {
      _queueEpoch++;
      if (!await _ensureActiveDevice()) return;
      _stopFilling();
      _staged = null;
      _endReel();
      _rememberOutgoingQueue();
      _clearHistory();
      _nextSourceContext = 'playlist';
      _markTransition('user_selected');
      _currentPlaylistName = playlistName;

      final settings = _ref.read(settingsProvider);

      // ── Non-shuffle: load all songs, play from index 0 ──────────────────
      if (!shuffle) {
        _playlistPool = [];
        _suppressDepth++;
        _ref.read(shuffleQueueProvider.notifier).initSession(); // session for feedback
        try {
          state = state.copyWith(
            shuffleMode: false,
            queue: songs,
            currentIndex: 0,
            syncMode: SyncMode.activeHere,
          );
          await _audioHandler.setQueue(songs, 0, unshuffledSongs: songs);
        } finally {
          _suppressDepth--;
        }
        _pushUpdate(
          trackId: songs.isNotEmpty ? songs[0].id : null,
          positionMs: 0,
          isPlaying: true,
          queue: songs.map((s) => s.id).toList(),
        );
        _startPositionTick();
        player.play();
        return;
      }

      // Suppress stream events BEFORE emitting shuffleMode:true.
      // Without this, Riverpod listeners that watch shuffleMode react to the
      // state change and call applyShuffleAlgorithm(), firing a second /next
      // request with the wrong playlist context (kuthu instead of melody).
      _shuffleSettling = true;
      _isShuffling = true;

      try {
        // True Shuffle starts on a song this bag has not played yet.
        final trueShuffle = settings.shuffleAlgorithm == ShuffleAlgorithm.trueRandom;
        final startIndex = trueShuffle ? songs.indexOf(_bag.pickStart(songs)) : Random().nextInt(songs.length);
        final currentSong = songs[startIndex];
        if (trueShuffle) _bag.markHeard(songs, currentSong.id);

        // ── Smart Local: 16-song initial load, pool-based refill ──────────
        if (settings.shuffleAlgorithm == ShuffleAlgorithm.smartLocal) {
          // 1. Initialise pool with all songs except the seed.
          _initPlaylistPool(songs, currentSong.id);

          // 2. Take the first batch from the pool (up to 16).
          final firstBatch = _takeFromPool(_smartLocalBatchSize);

          // 3. Ask server to order the first batch relative to seed.
          final shuffleNotifier = _ref.read(shuffleQueueProvider.notifier);
          shuffleNotifier.initSession(); // Fix: Ensure session exists for feedback
          List<Song>? ordered;
          try {
            final candidateTitles = firstBatch.map((s) => s.title).toList();

            shuffleNotifier.recordPlay(
              title: currentSong.title,
              listenRatio: 1.0,
              endReason: 'natural',
            );

            debugPrint('🎵 [PlayerProvider] shuffleNotifier.fetchNext(source: smart, candidates: ${candidateTitles.length})');
            // source: 'smart' because playPlaylist has no Navidrome playlistId.
            // candidates constrains the server to score only the pool batch.
            final response = await shuffleNotifier.fetchNext(
              source: 'smart',
              playlistName: playlistName,
              candidates: candidateTitles,
              count: firstBatch.length,
            );
            if (!mounted) return;

            // Map recommendations back to local Songs using title+artist compound key
            // to handle same-title remixes common in Tamil film music.
            final resolved = <Song>[];
            for (final rec in response.queue) {
              final match = songs.firstWhereOrNull(
                (s) =>
                    s.title.toLowerCase() == rec.title.toLowerCase() &&
                    s.artist.toLowerCase() == rec.composer.toLowerCase(),
              ) ?? songs.firstWhereOrNull(
                // Fallback to title-only if artist mismatch (e.g. various-artists albums)
                (s) => s.title.toLowerCase() == rec.title.toLowerCase(),
              );
              if (match != null && !resolved.contains(match)) {
                resolved.add(match);
              }
            }

            // Pad with any unmatched firstBatch songs to guarantee ~16 songs
            for (final s in firstBatch) {
              if (!resolved.contains(s) && resolved.length < firstBatch.length) {
                resolved.add(s);
              }
            }
            ordered = resolved;
          } catch (e) {
            debugPrint('[Smart Local Init] API Error: $e');
            ordered = null;
          }

          // 4. Build initial queue: seed + ordered batch (or raw batch on
          //    server failure). Pool songs not in this batch stay in pool.
          final initialQueue = [currentSong, ...(ordered ?? firstBatch)];

          // Emit shuffleMode:true together with the ready queue in one
          // copyWith so no intermediate state is ever broadcast.
          state = state.copyWith(
            shuffleMode: true,
            queue: initialQueue,
            currentIndex: 0,
            syncMode: SyncMode.activeHere,
          );
          await _audioHandler.setQueue(initialQueue, 0, unshuffledSongs: songs);
          // Fix 2: init completion tracking for the first song (seed at index 0).
          _trackedIndexForCompletion = 0;
          _positionAtCompletion = Duration.zero;
          _shuffleSettling = false;
          _pushUpdate(
            trackId: currentSong.id,
            positionMs: 0,
            isPlaying: true,
            queue: initialQueue.map((s) => s.id).toList(),
          );
          _startPositionTick();
          player.play();

          // 5. Remove anything we just queued from the pool (safety drain).
          _drainPoolOfQueuedSongs();

          // v3.0.0: session reset is handled server-side; no client call needed.
        } else {
          // ── Other algorithms: original behaviour, full pool ──────────────
          _playlistPool = [];
          final pool = List<Song>.from(songs)..removeAt(startIndex);
          final shuffled = await _audioHandler.computeShuffle(
            pool,
            settings.shuffleAlgorithm,
            settings.shufflePreference,
            currentSong: currentSong,
            contextName: playlistName,
            heard: trueShuffle ? _bag.heard(songs) : const {},
          );
          if (!mounted) return;
          final finalQueue = [currentSong, ...shuffled];
          // Emit shuffleMode:true + queue in one copyWith — same guard as
          // the smartLocal branch above to prevent double applyShuffleAlgorithm.
          state = state.copyWith(
            shuffleMode: true,
            queue: finalQueue,
            currentIndex: 0,
            syncMode: SyncMode.activeHere,
          );
          await _audioHandler.setQueue(finalQueue, 0, unshuffledSongs: songs);
          _shuffleSettling = false;
          _pushUpdate(
            trackId: currentSong.id,
            positionMs: 0,
            isPlaying: true,
            queue: finalQueue.map((s) => s.id).toList(),
          );
          _startPositionTick();
          player.play();
        }
      } finally {
        _isShuffling = false;
        // Safety: ensure _shuffleSettling is cleared if any branch exited early
        // (e.g. !mounted) without explicitly clearing it.
        _shuffleSettling = false;
      }
    });
  }

  void refreshShuffleUrl() {}

  Future<void> playNext() async {
    debugPrint('🎵 [PlayerProvider] playNext');
    await _queueLock.run(_playNextLocked);
  }

  Future<void> _playNextLocked() async {
    final actionToken = ++_actionSequenceToken;
    final originalIdx = state.currentIndex;

    if (state.queue.isNotEmpty && state.currentIndex < state.queue.length) {
      final currentSong = state.queue[state.currentIndex];
      _pushToHistory(currentSong);
      if (_lastKnownPosition.inSeconds < 30) {
        _ref.read(recommendationProvider).trackSkip(currentSong);
      }

      // Consume the ordering-safe position snapshot, then reset it.
      final snapshot = _positionAtCompletion;
      _positionAtCompletion = Duration.zero;
      _trackedIndexForCompletion = -1;

      final fin = _finishRequest(
        currentSong,
        natural: false,
        snapshotSeconds: snapshot.inMilliseconds / 1000.0,
      );
      if (fin != null) {
        _ref.read(shuffleQueueProvider.notifier).recordPlay(
          title: currentSong.title,
          listenRatio: fin.verdict.ratio,
          endReason: fin.verdict.endReason,
        );
        _sendFeedback(fin.request);
      }
    }

    _suppressNextHistoryPush = true;
    _markTransition('manual_next');
    _nextSourceContext = 'manual_next';

    // Optimistic index switch on Desktop
    if (NaviAudioHandler.isDesktopBridge && state.queue.isNotEmpty) {
      int nextIdx = state.currentIndex + 1;
      if (nextIdx >= state.queue.length) {
        if (state.repeatMode == LoopMode.all) {
          nextIdx = 0;
        } else {
          return;
        }
      }
      state = state.copyWith(currentIndex: nextIdx);
    }

    try {
      await _audioHandler.skipToNext();
    } catch (e) {
      if (actionToken == _actionSequenceToken && mounted) {
        state = state.copyWith(currentIndex: originalIdx);
      }
    }
  }

  Future<void> stop() async {
    _stopPositionTick();
    _startEventTimer?.cancel();
    _tracker.finish();
    _hasScrobbled = false;
    _currentScrobbleSongId = null;
    _currentPlayId = null;
    _scrobbleListenDuration = Duration.zero;
    _scrobblePlayStart = null;
    await player.stop();
    _pushUpdate(isPlaying: false, positionMs: 0);
  }

  Future<void> playPrev() async {
    debugPrint('🎵 [PlayerProvider] playPrev');
    await _queueLock.run(_playPrevLocked);
  }

  Future<void> _playPrevLocked() async {
    final actionToken = ++_actionSequenceToken;
    final originalIdx = state.currentIndex;
    try {
      if (player.position.inSeconds > 3) {
        await player.seek(Duration.zero);
        return;
      }
      final historySong = _popFromHistory();
      if (historySong != null) {
        // historyIndex is a resolved queue index (sublist search by song id),
        // so passing it to jumpToIndex is safe on all platforms.
        final historyIndex = state.queue
            .sublist(0, state.currentIndex)
            .lastIndexWhere((s) => s.id == historySong.id);
        _suppressNextHistoryPush = true;
        if (historyIndex >= 0) {
          state = state.copyWith(currentIndex: historyIndex);
          await _audioHandler.jumpToIndex(historyIndex);
        } else {
          final prevIdx = state.currentIndex > 0 ? state.currentIndex - 1 : 0;
          state = state.copyWith(currentIndex: prevIdx);
          await _audioHandler.jumpToIndex(prevIdx);
        }
        return;
      }
      // No history — fall back to handler's skipToPrevious (Desktop-aware).
      _suppressNextHistoryPush = true;
      if (NaviAudioHandler.isDesktopBridge && state.queue.isNotEmpty) {
        int prevIdx = state.currentIndex - 1;
        if (prevIdx < 0) {
          if (state.repeatMode == LoopMode.all) {
            prevIdx = state.queue.length - 1;
          } else {
            prevIdx = 0;
          }
        }
        state = state.copyWith(currentIndex: prevIdx);
      }
      await _audioHandler.skipToPrevious();
    } catch (e, stack) {
      debugPrint('playPrev failed: $e\n$stack');
      _suppressNextHistoryPush = true;
      if (actionToken == _actionSequenceToken && mounted) {
        state = state.copyWith(currentIndex: originalIdx);
      }
      final prevIdx = state.currentIndex > 0 ? state.currentIndex - 1 : 0;
      await _audioHandler.jumpToIndex(prevIdx);
    }
  }

  /// An explicit jump supersedes the post-shuffle guard. The guard waits for
  /// the reshuffled anchor index and drops every other index event; if the
  /// listener jumps inside that window, the jump's own event would be dropped
  /// too, leaving its 'user_selected' transition to leak onto the next
  /// natural track change (which then skipped the Smart Shuffle refill).
  void _releaseShuffleGuard() {
    if (_pendingIndexAfterShuffle == null) return;
    _shuffleGuardTimer?.cancel();
    _shuffleGuardTimer = null;
    _pendingIndexAfterShuffle = null;
    _shuffleSettling = false;
  }

  Future<void> jumpTo(int index) async {
    debugPrint('🎵 [PlayerProvider] jumpTo: $index');
    _markTransition('user_selected', index: index);
    _nextSourceContext = 'user_selected';
    await _queueLock.run(() => _jumpToInternal(index, pushHistory: true));
  }

  Future<void> _jumpToInternal(int index, {required bool pushHistory}) async {
    final actionToken = ++_actionSequenceToken;
    final originalIdx = state.currentIndex;
    if (pushHistory &&
        state.queue.isNotEmpty &&
        state.currentIndex < state.queue.length) {
      _pushToHistory(state.queue[state.currentIndex]);
    }
    _suppressNextHistoryPush = true;
    _releaseShuffleGuard();
    state = state.copyWith(currentIndex: index);
    try {
      await _audioHandler.jumpToIndex(index);
    } catch (e) {
      if (actionToken == _actionSequenceToken && mounted) {
        state = state.copyWith(currentIndex: originalIdx);
      }
    }
  }

  Future<void> insertNext(Song song) async {
    await insertAllNext([song]);
  }

  /// [track] false for edits the app makes itself (restore, a synced remote edit,
  /// a flow engine), which are not the listener's and are not logged.
  Future<void> insertAllNext(List<Song> songs, {int? atIndex, bool track = true}) async {
    debugPrint('🎵 [PlayerProvider] insertAllNext: ${songs.length} songs');
    if (songs.isEmpty) return;
    await _queueLock.run(() async {
    _queueEpoch++;
    _suppressDepth++;
    try {
      final currentQueue = List<Song>.from(state.queue);
      final insertIndex = atIndex ??
          (currentQueue.isEmpty
              ? 0
              : (state.currentIndex + 1).clamp(0, currentQueue.length));
      currentQueue.insertAll(insertIndex, songs);

      int newIndex = state.currentIndex;
      if (state.queue.isNotEmpty && insertIndex <= state.currentIndex) {
        newIndex += songs.length;
      }
      state = state.copyWith(queue: currentQueue, currentIndex: newIndex);
      await _audioHandler.insertAllNext(songs, atIndex: insertIndex);
      if (track) _logQueueEdit(atIndex == null ? QueueEditKind.playNext : QueueEditKind.add, songs, to: insertIndex);
    } finally {
      _suppressDepth--;
    }
    });
  }

  Future<void> addToQueue(Song song, {bool track = true}) async {
    debugPrint('🎵 [PlayerProvider] addToQueue: ${song.title}');
    await _queueLock.run(() async {
      _queueEpoch++;
      final currentQueue = List<Song>.from(state.queue)..add(song);
      state = state.copyWith(queue: currentQueue);
      await _audioHandler.addToQueue(song);
      if (track) _logQueueEdit(QueueEditKind.add, [song], to: currentQueue.length - 1);
    });
  }

  /// Batch-add multiple songs — single state update → single UI rebuild.
  /// Uses the handler's batch method for a single platform-channel round trip.
  Future<void> addAllToQueue(List<Song> songs, {bool track = true}) async {
    debugPrint('🎵 [PlayerProvider] addAllToQueue: ${songs.length} songs');
    if (songs.isEmpty) return;
    await _queueLock.run(() async {
      _queueEpoch++;
      final currentQueue = List<Song>.from(state.queue)..addAll(songs);
      state = state.copyWith(queue: currentQueue);
      await _audioHandler.addAllToQueue(songs);
      if (track) _logQueueEdit(QueueEditKind.add, songs, to: currentQueue.length - songs.length);
    });
  }

  Future<void> removeFromQueue(int index, {bool track = true}) async {
    debugPrint('🎵 [PlayerProvider] removeFromQueue at index: $index');
    await _queueLock.run(() async {
    if (index < 0 || index >= state.queue.length) return;
    final removed = state.queue[index];
    _queueEpoch++;
    _suppressDepth++;
    try {
      final currentQueue = List<Song>.from(state.queue)..removeAt(index);
      int newIndex = state.currentIndex;
      if (index < state.currentIndex) {
        newIndex--;
      } else if (index == state.currentIndex && currentQueue.isNotEmpty) {
        if (newIndex >= currentQueue.length) newIndex = 0;
      }
      state = state.copyWith(queue: currentQueue, currentIndex: newIndex);
      await _audioHandler.removeFromQueue(index);
      if (track) _logQueueEdit(QueueEditKind.remove, [removed], from: index);
    } finally {
      _suppressDepth--;
    }
    });
  }

  /// Removes every song after the one playing (History and the current song
  /// stay). Removed from the end so the playing song is never disturbed.
  Future<void> clearUpcoming() async {
    await _queueLock.run(() async {
      _fillAfter = const []; // what was still coming is upcoming too
      final keep = state.currentIndex + 1;
      if (keep >= state.queue.length) return;
      _queueEpoch++;
      _suppressDepth++;
      try {
        final last = state.queue.length - 1;
        state = state.copyWith(queue: state.queue.sublist(0, keep));
        for (var i = last; i >= keep; i--) {
          await _audioHandler.removeFromQueue(i);
        }
      } finally {
        _suppressDepth--;
      }
    });
  }

  Future<void> reorderQueue(int oldIndex, int newIndex, {bool track = true}) async {
    await _queueLock.run(() async {
    final len = state.queue.length;
    if (oldIndex < 0 || oldIndex >= len || newIndex < 0 || newIndex >= len) return;
    _queueEpoch++;
    _suppressDepth++;
    try {
      final currentQueue = List<Song>.from(state.queue);
      final item = currentQueue.removeAt(oldIndex);
      currentQueue.insert(newIndex, item);
      int currentIndex = state.currentIndex;
      if (oldIndex == currentIndex) {
        currentIndex = newIndex;
      } else if (oldIndex < currentIndex && newIndex >= currentIndex) {
        currentIndex--;
      } else if (oldIndex > currentIndex && newIndex <= currentIndex) {
        currentIndex++;
      }
      state = state.copyWith(queue: currentQueue, currentIndex: currentIndex);
      await _audioHandler.reorderQueue(
        oldIndex,
        newIndex,
        isShuffleMode: state.shuffleMode,
      );
      if (track) _logQueueEdit(QueueEditKind.reorder, [item], from: oldIndex, to: newIndex);
    } finally {
      _suppressDepth--;
    }
    });
  }

  Future<void> toggleStar(String songId) async {
    // Songs from Settings > Local music have no server entry to star.
    if (isLocalSongId(songId) || _starTogglingIds.contains(songId)) return;
    _starTogglingIds.add(songId);
    try {
      final currentlyStarred = state.starredIds.contains(songId);
      if (currentlyStarred) {
        await _subsonicService.unstar(songId);
        state = state.copyWith(
          starredIds: state.starredIds.where((id) => id != songId).toList(),
          queue: state.queue
              .map((s) => s.id == songId ? s.copyWith(starred: false) : s)
              .toList(),
        );
      } else {
        await _subsonicService.star(songId);
        state = state.copyWith(
          starredIds: [...state.starredIds, songId],
          queue: state.queue
              .map((s) => s.id == songId ? s.copyWith(starred: true) : s)
              .toList(),
        );
      }
      _ref.invalidate(favoritesProvider); // a kept list must show this at once
    } finally {
      _starTogglingIds.remove(songId);
    }
  }

  // ---------------------------------------------------------------------------
  // Shuffle — two different actions
  //
  //   Shuffle (toggle)   local and instant: a random order in the listener's
  //                      shuffle style; off restores the original order. Never
  //                      calls the server.
  //   Smart Reshuffle    POST /next with reshuffle:true — the server picks a
  //                      fresh run for right now. See [smartReshuffle].
  // ---------------------------------------------------------------------------

  Future<void> toggleShuffle() => setShuffleMode(!state.shuffleMode);

  Future<void> setShuffleMode(bool enabled) => _queueLock.run(() async {
        _queueEpoch++;
        state = state.copyWith(shuffleMode: enabled);
        if (enabled) {
          await _localShuffleLocked();
        } else {
          await _unshuffleLocked();
        }
      });

  /// Re-randomises Up Next in the current local shuffle style (the queue
  /// sheet's "Shuffle Up Next", and after the style changes).
  Future<void> applyShuffleAlgorithm() => _queueLock.run(() async {
        _queueEpoch++;
        state = state.copyWith(shuffleMode: true);
        await _localShuffleLocked();
      });

  /// Starts the post-shuffle guard: index events from the reorder are dropped
  /// until the player settles on [anchor] (or 500 ms pass).
  void _armShuffleGuard(int anchor) {
    _shuffleGuardTimer?.cancel();
    _lastKnownIndex = anchor;
    _pendingIndexAfterShuffle = anchor;
    _shuffleGuardTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _pendingIndexAfterShuffle = null;
      // BUG-004: resync so the first event after the window has a correct
      // prevIndex. Play/pause taps inside the 500 ms window are dropped on
      // purpose — they would race the transient just_audio emissions.
      _lastKnownIndex = state.currentIndex;
      _shuffleSettling = false;
    });
  }

  /// True Shuffle's memory (see ShuffleBag).
  final ShuffleBag _bag = ShuffleBag();

  /// The list being shuffled: the original order when it is kept, else the queue.
  List<Song> _bagSource() => _audioHandler.unshuffledQueue.isNotEmpty ? _audioHandler.unshuffledQueue : state.queue;

  /// While True Shuffle plays, the song that just started counts as heard.
  void _noteHeardForBag(int index) {
    if (!state.shuffleMode || index < 0 || index >= state.queue.length) return;
    if (_ref.read(settingsProvider).shuffleAlgorithm != ShuffleAlgorithm.trueRandom) return;
    _bag.markHeard(_bagSource(), state.queue[index].id);
  }

  Future<void> _unshuffleLocked() async {
    _shuffleGuardTimer?.cancel();
    _isShuffling = true;
    _shuffleSettling = true;
    _playlistPool = []; // the original order holds every song
    try {
      await _audioHandler.unshuffle();
      final postIndex = _audioHandler.currentIndex;
      state = state.copyWith(queue: _audioHandler.currentQueue, currentIndex: postIndex);
      _armShuffleGuard(postIndex);
    } finally {
      _isShuffling = false;
    }
  }

  /// Local shuffle in the chosen style. Smart Shuffle as a *style* applies to
  /// shuffle-playing a playlist; this toggle is the plain random one, so it
  /// uses a standard shuffle then — the smart one is [smartReshuffle].
  Future<void> _localShuffleLocked() async {
    final settings = _ref.read(settingsProvider);
    _shuffleGuardTimer?.cancel();
    _isShuffling = true;
    _shuffleSettling = true;
    try {
      // BUG-004: track the current song by id; indexes go stale on reorder.
      final pre = _audioHandler.currentIndex;
      final currentSongId =
          pre < _audioHandler.currentQueue.length ? _audioHandler.currentQueue[pre].id : null;

      switch (settings.shuffleAlgorithm) {
        case ShuffleAlgorithm.spotify:
          await _audioHandler.spotifyDitherShuffle(settings.shufflePreference);
        case ShuffleAlgorithm.youtube:
          await _audioHandler.youtubeWeightedShuffle();
        case ShuffleAlgorithm.albumAware:
          await _audioHandler.albumAwareShuffle();
        case ShuffleAlgorithm.mergeShuffle:
          await _audioHandler.mergeShuffle(settings.shufflePreference);
        case ShuffleAlgorithm.recencyDampened:
          await _audioHandler.recencyDampenedWeightedShuffle();
        case ShuffleAlgorithm.trueRandom:
          await _audioHandler.bagShuffle(_bag.heard(_bagSource()));
        case ShuffleAlgorithm.standard:
        case ShuffleAlgorithm.smartLocal:
          await _audioHandler.standardShuffle();
      }

      var post = _audioHandler.currentIndex;
      if (currentSongId != null) {
        final found = _audioHandler.currentQueue.indexWhere((s) => s.id == currentSongId);
        if (found != -1) post = found;
      }
      state = state.copyWith(queue: _audioHandler.currentQueue, currentIndex: post);
      _armShuffleGuard(post);
    } finally {
      _isShuffling = false;
    }
  }

  Future<void> cycleRepeat() async {
    final LoopMode nextMode;
    switch (state.repeatMode) {
      case LoopMode.off:
        nextMode = LoopMode.one; // first tap → repeat single song
        break;
      case LoopMode.one:
        nextMode = LoopMode.all; // second tap → repeat playlist
        break;
      case LoopMode.all:
        nextMode = LoopMode.off; // third tap → off
        break;
    }
    // Through the handler, which owns repeat (desktop wraps the queue itself)
    // and re-broadcasts immediately; update + persist our state optimistically
    // so the button responds on the same frame.
    await _audioHandler.applyRepeatMode(nextMode);
    state = state.copyWith(repeatMode: nextMode);
    _persistState();
  }

  Future<void> handleSuggestAction(Song song, bool isMore) async {
    if (isMore) {
      if (!song.starred) await toggleStar(song.id);
      await _subsonicService.setRating(song.id, 5);
    } else {
      if (song.starred) await toggleStar(song.id);
      await _subsonicService.setRating(song.id, 1);
    }
    _audioHandler.updateSongWeight(song, isMore);
    state = state.copyWith(queue: _audioHandler.currentQueue);
  }

  Future<void> toggleAutoplay() async {
    final newMode = !state.autoplayMode;
    HiveBoxes.prefs.put(HiveBoxes.kAutoplayPreference, newMode);
    state = state.copyWith(autoplayMode: newMode);
    if (newMode && state.queue.isNotEmpty) {
      _triggerAutoplayIfNeeded();
    }
  }

  /// Clears all queued songs and stops playback. Used when the user explicitly
  /// wants to exit AI Shuffle and start fresh.
  ///
  /// IMPORTANT: This method resets shuffleMode to false. If the intent is to
  /// stay in shuffle mode but clear the queue, the caller should re-enable it.
  Future<void> clearAiShuffleQueue() => _queueLock.run(_clearAiShuffleQueueLocked);

  Future<void> _clearAiShuffleQueueLocked() async {
    _queueEpoch++;
    // 1. Pause to prevent autoplay/lookahead from racing
    await player.pause();

    // 2. Drain the pool completely
    _playlistPool = [];

    // 3. Cancel any pending shuffle guards
    _shuffleGuardTimer?.cancel();
    _shuffleGuardTimer = null;
    _pendingIndexAfterShuffle = null;
    // Hard player reset — clear both suppression mechanisms.
    _suppressDepth = 0;
    _shuffleSettling = false;

    // 4. Stop the player
    await player.stop();

    // 5. Clear the audio handler's source
    await _audioHandler.clearQueue();

    // 6. Reset state
    _lastKnownIndex = 0;
    _lastFetchedForSongId = null;
    state = state.copyWith(
      queue: [],
      currentIndex: 0,
      shuffleMode: false,
      isPlaying: false,
      history: [],
    );

    // 7. Persist cleared state
    _persistState();
  }

  // ---------------------------------------------------------------------------
  // Smart Reshuffle — POST /next with reshuffle:true
  //
  // Race-free by construction:
  //   • single-flight: taps while a request is out join it (no request bursts);
  //   • the network call runs OUTSIDE the queue lock, so skips stay instant;
  //   • the commit runs INSIDE it and checks the queue epoch: if the listener
  //     changed the queue meanwhile (shuffle toggle, new album, reorder…), the
  //     answer is stale and is dropped; a natural track advance is fine — the
  //     result is rebased onto whatever is playing now;
  //   • songs are matched by Navidrome id (server-provided), title as fallback.
  // ---------------------------------------------------------------------------

  /// Whether a Smart Reshuffle is running (drives the button's spinner).
  bool get isSmartReshuffling => _smartReshuffleInFlight != null;

  /// A fresh, server-picked Up Next for this moment. Turns shuffle on.
  /// Falls back to a random shuffle when the server can't answer, and says so
  /// through the returned outcome.
  Future<ReshuffleOutcome> smartReshuffle({List<Song>? library}) {
    final running = _smartReshuffleInFlight;
    if (running != null) return running;
    _setSmartBusy(true);
    final run = _smartReshuffle(library).whenComplete(() {
      _smartReshuffleInFlight = null;
      _setSmartBusy(false);
    });
    _smartReshuffleInFlight = run;
    return run;
  }

  void _setSmartBusy(bool busy) {
    try {
      _ref.read(smartReshuffleBusyProvider.notifier).set(busy);
    } catch (_) {
      // The provider container is gone (disposal) — nothing to show.
    }
  }

  Future<ReshuffleOutcome> _smartReshuffle(List<Song>? library) async {
    // Let queued operations land first so the snapshot is current.
    await _queueLock.idle;
    final epoch = _queueEpoch;
    final current = state.currentSong;
    if (current == null) return ReshuffleOutcome.nothingToShuffle;

    // The candidates: what's being played — the playlist/album's original
    // order, plus any pool not queued yet — else the queue itself; only a
    // lone song reshuffles across the whole library.
    final List<Song>? context = _audioHandler.unshuffledQueue.isNotEmpty
        ? [..._audioHandler.unshuffledQueue, ..._playlistPool]
        : (_playlistPool.isNotEmpty || state.queue.length > 1)
            ? [...state.queue, ..._playlistPool]
            : null;
    final fromLibrary = context == null;
    final pool = context ??
        library ??
        await _ref.read(allSongsProvider.future).catchError((Object _) => const <Song>[]);
    final candidates = <String, Song>{
      for (final s in pool)
        if (s.id != current.id) s.id: s,
    };
    if (candidates.isEmpty) return ReshuffleOutcome.nothingToShuffle;

    // Ban what is already coming up next, not just the song playing: the
    // server's picks lean on the same few top songs, so with only the current
    // one banned a reshuffle came back with the same queue. Keep at least a
    // full batch to choose from (a short playlist still reshuffles).
    const batch = 16;
    final upcomingTitles = <String>[
      for (final s in state.queue.skip(state.currentIndex + 1).take(batch))
        if (s.id != current.id && candidates.containsKey(s.id)) s.title,
    ];
    final banRoom = (candidates.length - batch).clamp(0, upcomingTitles.length);
    final excluded = [current.title, ...upcomingTitles.take(banRoom)];

    List<Song>? picks;
    try {
      Future<List<Song>> ask({String? playlistId}) async {
        final recs = await _ref.read(shuffleQueueProvider.notifier).reshuffle(
              source: playlistId == null ? 'smart' : 'playlist',
              playlistId: playlistId,
              playlistName: _currentPlaylistName,
              // A library-wide reshuffle needs no list: the server's catalog
              // is this library. A saved playlist is named by its id (the
              // server reads it); anything else sends its titles.
              candidates: fromLibrary || playlistId != null
                  ? const []
                  : reshuffleCandidateTitles(candidates.values, excluded: excluded),
              excludedTitlesOverride: excluded,
            );
        return _resolveRecommendations(recs, candidates);
      }

      final playlistId = fromLibrary ? null : _reshufflePlaylistId(candidates.length);
      if (playlistId == null) {
        picks = await ask();
      } else {
        // The server answers from the whole library when it can't read the
        // playlist: too few picks from the playing list means ask by title.
        List<Song> byId = const [];
        try {
          byId = await ask(playlistId: playlistId);
        } on ShuffleServerError catch (e) {
          debugPrint('[SmartReshuffle] playlist request refused: $e');
        } on ShuffleEmptyResponse catch (e) {
          debugPrint('[SmartReshuffle] playlist request refused: $e');
        }
        picks = byId.length * 2 >= min(batch, candidates.length) ? byId : await ask();
      }
      if (picks.isEmpty) {
        picks = null;
      } else {
        // Back in rotation: a few old favourites among the recommender's picks.
        picks = await _ref.read(backBiasProvider).blend(picks, candidates);
      }
    } catch (e) {
      debugPrint('[SmartReshuffle] server unavailable: $e');
    }
    if (!mounted) return ReshuffleOutcome.superseded;

    return _queueLock.run(() async {
      if (_queueEpoch != epoch) {
        debugPrint('[SmartReshuffle] queue changed while waiting — dropping stale picks');
        return ReshuffleOutcome.superseded;
      }
      if (picks == null) {
        // Offline / server error: still give the listener a new order.
        _queueEpoch++;
        state = state.copyWith(shuffleMode: true);
        await _localShuffleLocked();
        return ReshuffleOutcome.random;
      }
      final live = state.currentSong;
      if (live == null) return ReshuffleOutcome.superseded;

      // Rebase onto the song playing now (the track may have advanced).
      final upNext = [for (final s in picks) if (s.id != live.id) s];
      final used = {live.id, for (final s in upNext) s.id};
      final rest = [for (final s in candidates.values) if (!used.contains(s.id)) s]..shuffle();

      final smartStyle = _ref.read(settingsProvider).shuffleAlgorithm == ShuffleAlgorithm.smartLocal;
      if (smartStyle) {
        // Keep the rest in the pool: refills keep asking the server as the
        // listener nears the end, so the queue stays smart.
        _playlistPool = rest;
      } else {
        // Plain styles have no refill: append the rest in random order. A
        // library-wide reshuffle is capped so the queue never holds thousands.
        _playlistPool = [];
        const libraryCap = 200;
        upNext.addAll(fromLibrary ? rest.take(libraryCap - upNext.length.clamp(0, libraryCap)) : rest);
      }

      final newQueue = [live, ...upNext];
      _queueEpoch++;
      _lastFetchedForSongId = null; // allow the next refill
      _suppressDepth++;
      try {
        state = state.copyWith(queue: newQueue, currentIndex: 0, shuffleMode: true);
        _trackedIndexForCompletion = 0;
        await _audioHandler.updateQueuePreservingCurrent(newQueue, 0);
      } finally {
        _suppressDepth--;
      }
      // Hold the anchor against stale index events from the old order.
      _shuffleSettling = true;
      _armShuffleGuard(0);
      _persistState();
      return ReshuffleOutcome.smart;
    });
  }

  /// The id of the saved playlist being played, when it is certain: exactly one
  /// playlist in the kept list has the playing name, and it is big enough to
  /// hold every candidate. Read from the device, never fetched.
  String? _reshufflePlaylistId(int candidateCount) {
    final name = _currentPlaylistName;
    if (name == null || name.isEmpty) return null;
    final kept = _ref.read(savedPlaylistsStoreProvider).read(_ref.read(offlineAccountProvider));
    final named = [for (final p in kept ?? const []) if (p.name == name) p];
    if (named.length != 1 || named.single.songCount < candidateCount) return null;
    return named.single.id;
  }

  /// Server picks → local songs: by Navidrome id first (exact), then by
  /// title + artist, then title. Duplicates are dropped.
  List<Song> _resolveRecommendations(List<RecommendedSong> recs, Map<String, Song> candidates) {
    final byTitle = <String, List<Song>>{};
    for (final s in candidates.values) {
      byTitle.putIfAbsent(s.title.toLowerCase(), () => []).add(s);
    }
    final out = <Song>[];
    final seen = <String>{};
    for (final rec in recs) {
      Song? match = rec.navidromeId != null ? candidates[rec.navidromeId] : null;
      if (match == null) {
        final same = byTitle[rec.title.toLowerCase()] ?? const <Song>[];
        final artist = (rec.artist ?? rec.composer).toLowerCase();
        match = same.firstWhereOrNull((s) => s.artist.toLowerCase() == artist) ?? same.firstOrNull;
      }
      if (match != null && seen.add(match.id)) out.add(match);
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Autoplay — Subsonic similar songs
  // ---------------------------------------------------------------------------

  void _triggerAutoplayIfNeeded() {
    if (!state.autoplayMode || _isFetchingSimilar || state.queue.isEmpty) {
      return;
    }

    final currentSong = state.currentSong;
    if (currentSong == null) return;
    if (_lastFetchedForSongId == currentSong.id) return;

    _lastFetchedForSongId = currentSong.id;
    _fetchAndAppendSimilar(currentSong);
  }

  /// Songs to keep the music going after [seed], none already queued.
  /// Similar songs first (Last.fm-backed, often empty for regional music),
  /// then the artist's top songs, the same album, and finally random songs.
  Future<List<Song>> _autoplayCandidates(Song seed) async {
    final sources = <Future<List<Song>> Function()>[
      () => _subsonicService.getSimilarSongs(seed.id, count: 10),
      () => seed.artist.isEmpty
          ? Future.value(const <Song>[])
          : _subsonicService.getTopSongs(seed.artist, count: 10),
      () => seed.albumId.isEmpty
          ? Future.value(const <Song>[])
          : _subsonicService.getAlbum(seed.albumId),
      () => _subsonicService.getRandomSongs(size: 10),
    ];
    for (final source in sources) {
      try {
        final found = await source();
        // Re-read the queue each time: it may change while we wait.
        final existing = state.queue.map((s) => s.id).toSet();
        final seen = <String>{};
        final fresh = found
            .where((s) => !existing.contains(s.id) && seen.add(s.id))
            .take(10)
            .toList();
        if (fresh.isNotEmpty) return fresh;
      } catch (e) {
        debugPrint('[AUTOPLAY] Source failed: $e');
      }
    }
    return const [];
  }

  Future<void> _fetchAndAppendSimilar(Song seedSong) async {
    _isFetchingSimilar = true;
    try {
      debugPrint('[AUTOPLAY] Fetching similar songs for: ${seedSong.title}');

      final indexBeforeFetch = state.currentIndex;

      final fresh = await _autoplayCandidates(seedSong);
      if (fresh.isEmpty) {
        debugPrint('[AUTOPLAY] Nothing new to add');
        _lastFetchedForSongId = null; // ← Allow retry with different seed
        return;
      }

      await _queueLock.run(() async {
        // The queue was replaced while we looked: these songs belong to the old one.
        if (!state.queue.any((s) => s.id == seedSong.id)) return;

        // Capture boundary synchronously at append time (same tick as newQueue
        // construction) so it accurately reflects the first freshly-appended
        // song regardless of any concurrent queue mutations during the fetch.
        final lenBeforeAppend = state.queue.length;
        final newQueue = [...state.queue, ...fresh];
        state = state.copyWith(queue: newQueue);
        await _audioHandler.addAllToQueue(fresh);

        debugPrint(
          '[AUTOPLAY] Appended ${fresh.length} songs. Queue: ${newQueue.length}',
        );

        final currentIndexNow = state.currentIndex;
        final wasAtEnd = currentIndexNow >= lenBeforeAppend - 1;
        final userNavigatedAway = currentIndexNow < indexBeforeFetch;

        if (wasAtEnd && !userNavigatedAway) {
          // Give just_audio a frame to process the new source items
          await Future.delayed(const Duration(milliseconds: 50));
          final nextIndex = lenBeforeAppend;
          if (nextIndex < state.queue.length) {
            // Through the handler: a queue index is not a player source index
            // (long queues load a window of it, desktop loads one song), so
            // seeking the player directly played another song, or none.
            await _audioHandler.jumpToIndex(nextIndex);
            _startPlayback();
            state = state.copyWith(currentIndex: nextIndex);
          }
        }
      });
    } catch (e) {
      debugPrint('[AUTOPLAY] Failed: $e');
    } finally {
      _isFetchingSimilar = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Smart Local — pool-based refill at song 13
  //
  // How it works:
  //   Triggered from currentIndexStream when remainingAhead <= 3 AND
  //   _playlistPool is not empty.
  //
  //   1. Snapshot anchor (safeIndex, pastAndPresent).
  //   2. Take next batch (up to 16) from _playlistPool.
  //   3. Concurrently:
  //      A. HTTP fetch: ask server to order the batch from current song.
  //      B. addAllToQueue(batch): append sources to ConcatenatingAudioSource.
  //   4. commitSmartLocalOrder with move-based reorder (no rebuffer).
  //   5. Drain pool of anything now in queue.
  //
  // Pool enforcement: only songs originally in playlist.songs ever appear.
  // The server cannot inject outside songs because the candidate list (batch)
  // is taken entirely from _playlistPool, which came from the original
  // playlist. Songs already queued ahead (existingFuture) are preserved in
  // place and never sent to the server for reordering.
  // ---------------------------------------------------------------------------

  void _triggerSmartLocalFetchIfNeeded() {
    if (_isFetchingSmartLocal) return;
    if (_playlistPool.isEmpty) return;

    final currentSong = state.currentSong;
    if (currentSong == null) return;
    if (_lastFetchedForSongId == currentSong.id) return;

    _lastFetchedForSongId = currentSong.id;
    _fetchAndReorderSmartLocal(currentSong);
  }

  Future<void> _fetchAndReorderSmartLocal(Song seedSong) async {
    final fetchCompleter = Completer<void>();
    _smartLocalFetchCompleter = fetchCompleter;
    try {
      debugPrint(
        '[SMART LOCAL] Refilling queue for: ${seedSong.title} '
        '(pool remaining: ${_playlistPool.length})',
      );

      // Phase 1 (locked): snapshot, take the next batch from the pool and
      // append it, so it's playable even if the server never answers.
      final snap = await _queueLock.run(() async {
        final batch = _takeFromPool(_smartLocalBatchSize);
        if (batch.isEmpty) return null;
        final queue = _audioHandler.currentQueue;
        final anchor = _audioHandler.currentIndex.clamp(0, queue.length - 1);
        final ahead = queue.length > anchor + 1 ? queue.sublist(anchor + 1) : const <Song>[];
        await _audioHandler.addAllToQueue(batch);
        _syncQueueFromAudioHandler();
        // Order the batch off the last song already queued, so transitions
        // chain from what the listener will actually hear next.
        return (batch: batch, epoch: _queueEpoch, seed: ahead.isNotEmpty ? ahead.last : seedSong);
      });
      if (snap == null) {
        debugPrint('[SMART LOCAL] Pool exhausted — no more songs to queue');
        return;
      }

      // Phase 2 (unlocked): ask the server to order the batch.
      List<Song>? orderedBatch;
      try {
        final response = await _ref.read(shuffleQueueProvider.notifier).fetchNext(
              source: 'smart',
              playlistName: _currentPlaylistName,
              candidates: [for (final s in snap.batch) s.title],
              count: snap.batch.length,
              seedTitle: snap.seed.title,
            );
        final byId = {for (final s in snap.batch) s.id: s};
        orderedBatch = _resolveRecommendations(response.queue, byId);
        final placed = {for (final s in orderedBatch) s.id};
        orderedBatch.addAll(snap.batch.where((s) => !placed.contains(s.id)));
        // ~5 % of the places are given to songs the AI did not choose for them,
        // and flagged, so there is a fair baseline to evaluate it against.
        orderedBatch = _applyHoldout(orderedBatch);
      } catch (e) {
        debugPrint('[Smart Local Refill] API Error: $e — batch stays in pool order');
      }
      if (!mounted || orderedBatch == null) return;

      // Phase 3 (locked): commit the order if nothing superseded it.
      await _queueLock.run(() async {
        final liveQueue = List<Song>.from(_audioHandler.currentQueue);
        final liveIds = {for (final s in liveQueue) s.id};
        if (_queueEpoch != snap.epoch) {
          // The listener replaced/reshuffled the queue meanwhile. Songs from
          // this batch that are no longer queued go back to the pool.
          _playlistPool.addAll(snap.batch.where((s) => !liveIds.contains(s.id)));
          return;
        }
        final anchor = _audioHandler.currentIndex.clamp(0, liveQueue.length - 1);
        final batchIds = {for (final s in snap.batch) s.id};
        // Everything after the live song that isn't from this batch (earlier
        // queue + anything inserted meanwhile) keeps its place, ahead of it.
        final userUpcoming = [for (final s in liveQueue.sublist(anchor + 1)) if (!batchIds.contains(s.id)) s];
        final stillAhead = [for (final s in orderedBatch!) if (liveQueue.indexWhere((q) => q.id == s.id) > anchor) s];
        _suppressDepth++;
        try {
          await _audioHandler.commitSmartLocalOrder(
            pastAndPresent: liveQueue.sublist(0, anchor + 1),
            orderedFuture: [...userUpcoming, ...stillAhead],
            anchorIndex: anchor,
            preferMoveBasedReorder: true,
          );
          _syncQueueFromAudioHandler();
          _drainPoolOfQueuedSongs();
          await _prunePlayedSongs();
        } finally {
          _suppressDepth--;
        }
        debugPrint('[SMART LOCAL] Refill complete. Queue: ${state.queue.length}  Pool: ${_playlistPool.length}');
      });
    } catch (e) {
      debugPrint('[SMART LOCAL] Refill failed: $e');
    } finally {
      fetchCompleter.complete();
    }
  }

  Future<void> _prunePlayedSongs() async {
    if (state.queue.length <= _maxQueueSize) return;

    final targetPruneCount = state.queue.length - _maxQueueSize;
    final maxPrunableIndex = state.currentIndex - 5;
    if (maxPrunableIndex <= 0) return;

    final pruneCount = targetPruneCount < maxPrunableIndex ? targetPruneCount : maxPrunableIndex;
    if (pruneCount <= 0) return;

    debugPrint('[PRUNING] Pruning $pruneCount songs from queue of size ${state.queue.length}');

    final pruned = _audioHandler.pruneRange(0, pruneCount);

    final newQueue = List<Song>.from(state.queue)..removeRange(0, pruneCount);
    final newIndex = state.currentIndex - pruneCount;

    state = state.copyWith(
      queue: newQueue,
      currentIndex: newIndex,
    );

    _lastKnownIndex = newIndex;
    if (_trackedIndexForCompletion >= 0) {
      _trackedIndexForCompletion = (_trackedIndexForCompletion - pruneCount).clamp(0, newQueue.length - 1);
    }
    if (_pendingIndexAfterShuffle != null) {
      _pendingIndexAfterShuffle = (_pendingIndexAfterShuffle! - pruneCount).clamp(0, newQueue.length - 1);
    }
    await pruned;
  }

  void clearHistory() => _clearHistory();
}

// ---------------------------------------------------------------------------
// Providers
// ---------------------------------------------------------------------------
final audioHandlerProvider = Provider<NaviAudioHandler>((ref) {
  NaviAudioHandler handler;
  try {
    handler = globalAudioHandler;
  } catch (_) {
    handler = NaviAudioHandler(ref.read(subsonicServiceProvider));
    ref.onDispose(handler.dispose);
  }
  // The global handler outlives any one SubsonicService: keep it on the live
  // one without rebuilding this provider (which would tear down playback).
  handler.subsonicService = ref.read(subsonicServiceProvider);
  ref.listen<SubsonicService>(
    subsonicServiceProvider,
    (_, next) => handler.subsonicService = next,
  );
  return handler;
});

final playerProvider = StateNotifierProvider<PlayerNotifier, PlayerState>((
  ref,
) {
  final handler = ref.watch(audioHandlerProvider);
  final service = ref.read(subsonicServiceProvider);
  final collector = ref.watch(listenerCollectorProvider);
  handler.gainLookup = (id) async {
    final db = ref.read(appDatabaseProvider);
    final row = await (db.select(db.songMetadata)..where((t) => t.songId.equals(id))).getSingleOrNull();
    return row == null ? null : songFromMetadata(row);
  };
  ref.listen(
    settingsProvider.select(
      (s) => (s.replayGainMode, s.crossfadeSeconds, s.playbackSpeed, s.loudnessLevel),
    ),
    (_, t) => handler.configureTuning(
      replayGainMode: t.$1,
      crossfadeSeconds: t.$2,
      speed: t.$3,
      loudness: t.$4,
    ),
    fireImmediately: true,
  );
  ref.listen(
    settingsProvider.select((s) => s.fastStart),
    (_, on) => handler.fastStartEnabled = on,
    fireImmediately: true,
  );
  // A dropped connection is not a broken song: the handler holds still.
  handler.setNetworkDown(ref.read(isOfflineProvider));
  final notifier =
      PlayerNotifier(ref, handler, service, collector, ownsAudioHandler: false);
  // So the handler can tell when the screen names another song than it plays.
  handler.uiSongId = () => notifier.mounted && notifier.shownSong != null ? notifier.shownSong!.id : null;
  ref.onDispose(() => handler.uiSongId = null);
  ref.listen<SubsonicService>(
    subsonicServiceProvider,
    (_, next) => notifier.useSubsonicService(next),
  );
  ref.listen<bool>(isOfflineProvider, (_, offline) {
    handler.setNetworkDown(offline);
    if (!offline) unawaited(notifier.loadStagedRestore());
  });
  return notifier;
});
