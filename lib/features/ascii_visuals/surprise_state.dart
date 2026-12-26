import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show PositionDiscontinuityReason, ProcessingState;

import '../../core/hive_boxes.dart';
import '../../core/motion.dart';
import '../../database/app_database.dart';
import '../../models/song.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import 'ascii_cover.dart';
import 'ascii_sources.dart' show cachedAsciiCover;
import 'ascii_view.dart' show AsciiReveal;
import 'now_playing_visual.dart';
import 'scenes/ascii_scene.dart' show smooth01;

/// Whether [id] is starred or among the 25 most played (10 plays or more) in
/// the device's own copy of the library. Asks the database directly: the
/// library providers could start a refresh from the server.
Future<bool> isCachedFavourite(AppDatabase db, String id) async {
  final songs = db.songMetadata;
  final top = db.selectOnly(songs)
    ..addColumns([songs.songId])
    ..where(songs.playCount.isBiggerOrEqualValue(10))
    ..orderBy([OrderingTerm.desc(songs.playCount), OrderingTerm.asc(songs.songId)])
    ..limit(25);
  final match = db.selectOnly(songs)
    ..addColumns([songs.songId])
    ..where(songs.songId.equals(id) & (songs.starred | songs.songId.isInQuery(top)));
  return await match.getSingleOrNull() != null;
}

/// The surprise on a favourite song: one timeline read by every surface that
/// shows the song, each on its own ticks. A new value is made only when it
/// starts, pauses, resumes or ends.
class SurpriseState implements AsciiReveal {
  final String trackId;

  /// The song's cover, ready for characters.
  final AsciiCover cover;

  /// Time is running: the music plays and the app is in sight.
  final bool running;

  /// It has been on screen. Until then nothing has started.
  final bool shown;

  /// Turning back into the plain cover.
  final bool leaving;
  final Duration Function() _elapsed, _left;

  const SurpriseState({
    required this.trackId,
    required this.cover,
    required Duration Function() elapsed,
    this.running = true,
    this.shown = true,
    this.leaving = false,
    Duration Function() left = _none,
  })  : _elapsed = elapsed,
        _left = left;

  static Duration _none() => Duration.zero;

  static const Duration enter = Duration(milliseconds: 2000), leave = Duration(milliseconds: 650);

  /// Time since it began, without the pauses.
  Duration get elapsed => shown ? _elapsed() : Duration.zero;

  @override
  double get amount {
    final there = smooth01(elapsed.inMicroseconds / enter.inMicroseconds);
    return leaving ? there * (1 - smooth01(_left().inMicroseconds / leave.inMicroseconds)) : there;
  }

  @override
  bool get turning => movingUntil(enter);

  /// Whether something lasting [end] from the start still has to move.
  bool movingUntil(Duration end) => shown && (leaving ? _left() < leave : running && elapsed < end);
}

final surpriseProvider = NotifierProvider<SurpriseController, SurpriseState?>(SurpriseController.new);

/// Decides when the surprise happens: a favourite starts while the app is in
/// sight, at most once in six hours on this device. It changes no setting and
/// asks the server for nothing.
class SurpriseController extends Notifier<SurpriseState?> {
  SurpriseController({
    DateTime Function()? now,
    Future<bool> Function()? batterySaver,
    Future<AsciiCover?> Function(Ref ref, Song song)? cover,
  })  : _now = now ?? DateTime.now,
        _batterySaver = batterySaver ?? _powerSaving,
        _loadCover = cover ?? cachedAsciiCover;

  static const String lastShownKey = 'ascii_last_shown_ms';
  static const Duration cooldown = Duration(hours: 6);

  /// Further in than this, a song is being carried on with, not started: the
  /// app was opened, or came back into sight, in the middle of it.
  static const Duration _startWindow = Duration(seconds: 6);

  /// How long it may wait to be seen. After that the moment has passed.
  static const Duration _patience = Duration(seconds: 3);

  final DateTime Function() _now;
  final Future<bool> Function() _batterySaver;
  final Future<AsciiCover?> Function(Ref ref, Song song) _loadCover;

  static Future<bool> _powerSaving() async {
    if (kIsWeb || defaultTargetPlatform == TargetPlatform.linux) return false;
    try {
      return await Battery().isInBatterySaveMode;
    } catch (_) {
      // Unknown on a phone: assume it is saving.
      return defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
    }
  }

  String? _track;
  bool _started = false;

  bool _inSight = true;
  bool _debug = false;
  int _generation = 0;
  Timer? _timer;

  @override
  SurpriseState? build() {
    _inSight = _visible(WidgetsBinding.instance.lifecycleState);
    final life = AppLifecycleListener(onStateChange: (status) {
      _inSight = _visible(status);
      if (!_inSight && state?.shown != true) {
        dismiss();
      } else {
        _syncTime();
      }
    });
    ref.onDispose(() {
      _timer?.cancel();
      life.dispose();
    });
    ref.listen(nowPlayingVisualProvider, (_, _) => dismiss());
    ref.listen(asciiScreenOpenProvider, (_, open) {
      if (open) dismiss();
    });
    ref.listen(playerProvider.select((p) => (p.currentSong?.id, p.isPlaying, p.syncMode)), (_, _) => _syncSong());
    try {
      final audio = ref.read(playerProvider.notifier).player;
      final ends = audio.processingStateStream.listen((s) {
        if (s == ProcessingState.completed) dismiss();
      });
      ref.onDispose(ends.cancel);
      // Repeat-one starts the same song over: back to normal, and it doesn't
      // count as a new start.
      final loops = audio.positionDiscontinuityStream.listen((d) {
        if (d.reason == PositionDiscontinuityReason.autoAdvance &&
            d.event.currentIndex == d.previousEvent.currentIndex) {
          dismiss();
        }
      });
      ref.onDispose(loops.cancel);
    } catch (_) {
      // A player without these streams still changes song.
    }
    scheduleMicrotask(() {
      if (ref.mounted && _track == null) _syncSong();
    });
    return null;
  }

  static bool _visible(AppLifecycleState? s) =>
      s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;

  void _syncSong() {
    final player = ref.read(playerProvider);
    final id = player.currentSong?.id;
    if (id != _track) {
      dismiss();
      _track = id;
      _started = false;
    }
    if (id == null || player.syncMode == SyncMode.passive) {
      dismiss();
      return;
    }
    if (_started || !player.isPlaying) {
      _syncTime();
      return;
    }
    _started = true;
    unawaited(_offer());
  }

  bool get _justStarted {
    try {
      return ref.read(playerProvider.notifier).player.position <= _startWindow;
    } catch (_) {
      return true;
    }
  }

  bool get _allowed =>
      _inSight &&
      !WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations &&
      ref.read(visualStoreProvider).get(HiveBoxes.kMotionLevel) != MotionLevel.reduced.name &&
      ref.read(nowPlayingVisualProvider) != NowPlayingVisual.ascii &&
      !ref.read(asciiScreenOpenProvider);

  bool get _rested {
    final last = ref.read(visualStoreProvider).get(lastShownKey);
    if (last is! int) return true;
    final since = _now().millisecondsSinceEpoch - last;
    // A clock set back must not lock it out until that date comes round again.
    return since < 0 || since >= cooldown.inMilliseconds;
  }

  Future<void> _offer({bool debug = false}) async {
    final player = ref.read(playerProvider);
    final song = player.currentSong;
    if (song == null || !_allowed || (!debug && !_rested)) return;
    final generation = ++_generation;
    bool stale() => !ref.mounted || generation != _generation;
    try {
      if (!debug && !song.starred && !player.starredIds.contains(song.id)) {
        if (!await isCachedFavourite(ref.read(appDatabaseProvider), song.id) || stale()) return;
      }
      if (await _batterySaver() || stale()) return;
      final cover = await _loadCover(ref, song);
      if (cover == null || stale() || !_allowed || !ref.read(playerProvider).isPlaying) return;
      // Asked last: right after a skip the player may still tell the old
      // song's position.
      if (!debug && !_justStarted) return;
      _debug = debug;
      _timer?.cancel();
      _timer = Timer(_patience, dismiss);
      state = SurpriseState(trackId: song.id, cover: cover, shown: false, elapsed: () => Duration.zero);
    } catch (e) {
      // Decoration: whatever went wrong, the music and the player go on.
      debugPrint('[Visuals] skipped: $e');
    }
  }

  /// A surface showing [trackId]'s cover has painted. The first one to say so
  /// starts the clock, for all of them.
  void seen(String trackId) {
    final s = state;
    if (s == null || s.shown || s.trackId != trackId || !s.running || !_allowed) return;
    _timer?.cancel();
    final start = _now();
    if (!_debug) ref.read(visualStoreProvider).put(lastShownKey, start.millisecondsSinceEpoch);
    state = SurpriseState(trackId: trackId, cover: s.cover, elapsed: () => _now().difference(start));
  }

  void _syncTime() {
    final s = state;
    if (s == null || s.leaving) return;
    final run = _inSight && ref.read(playerProvider).isPlaying;
    if (s.running == run) return;
    final before = s.elapsed, start = _now();
    state = SurpriseState(
      trackId: s.trackId,
      cover: s.cover,
      running: run,
      shown: s.shown,
      elapsed: run ? () => before + _now().difference(start) : () => before,
    );
  }

  /// Ends it. What was seen turns back; what wasn't is simply gone. The same
  /// song never starts it again.
  void dismiss() {
    _generation++;
    final s = state;
    if (s == null || s.leaving) return;
    _timer?.cancel();
    if (!s.shown) {
      state = null;
      return;
    }
    final before = s.elapsed, start = _now();
    state = SurpriseState(
      trackId: s.trackId,
      cover: s.cover,
      running: false,
      leaving: true,
      elapsed: () => before,
      left: () => _now().difference(start),
    );
    _timer = Timer(SurpriseState.leave + const Duration(milliseconds: 60), () {
      if (ref.mounted) state = null;
    });
  }

  /// Plays it now for the current song, in debug builds only.
  void debugTrigger() {
    if (!kDebugMode) return;
    _timer?.cancel();
    state = null;
    unawaited(_offer(debug: true));
  }
}
