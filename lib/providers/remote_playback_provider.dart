// =============================================================================
// Remote playback — what the playing device plays, as its remote shows it
//
// The session server's state, with this device's own button presses on top until
// the host reports them: play, pause, next, previous and seek answer at once,
// then settle on what the host says, and go back if it was refused.
// =============================================================================

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/song.dart';
import '../services/session_sync_service.dart';
import 'remote_queue_provider.dart';
import 'session_sync_provider.dart';

/// Where the playhead of [s] is now, projected from when the server stamped it.
///
/// The server stamped the position with its own clock, so "now" is the server's now:
/// [offsetMs] is the measured difference between its clock and this device's, which
/// keeps a phone whose clock is minutes off from showing a playhead that races or stalls.
Duration remotePosition(PlaybackState s, DateTime now, {int offsetMs = 0}) {
  var ms = s.positionMs;
  final stamp = s.positionAtServerMs ?? s.updatedAt?.millisecondsSinceEpoch;
  if (s.isPlaying && stamp != null) {
    final elapsed = now.millisecondsSinceEpoch + offsetMs - stamp;
    if (elapsed > 0) ms += elapsed;
  }
  final total = (s.durationS * 1000).round();
  if (total > 0 && ms > total) ms = total;
  return Duration(milliseconds: ms < 0 ? 0 : ms);
}

enum _Kind { transport, song, seek }

/// One press, until the host's report shows it.
class _Expected {
  final _Kind kind;
  final String action;
  final String? cmdId;

  /// The playhead from [atServerMs] on.
  final int positionMs;
  final int atServerMs;

  /// The song it was pressed on.
  final String? onTrack;

  final bool? isPlaying;
  final Song? song;
  final int? index;

  /// Songs the host may still name before it gets to [song].
  final Set<String?> before;

  bool accepted = false;
  Timer? patience;

  _Expected(
    this.kind,
    this.action, {
    required this.cmdId,
    required this.positionMs,
    required this.atServerMs,
    required this.onTrack,
    this.isPlaying,
    this.song,
    this.index,
    this.before = const {},
  });

  PlaybackState on(PlaybackState s) {
    final song = this.song;
    return s.copyWith(
      isPlaying: isPlaying,
      positionMs: positionMs,
      positionAtServerMs: atServerMs,
      queueIndex: index,
      trackId: song?.id,
      trackTitle: song?.title,
      artist: song?.artist,
      album: song?.album,
      coverArtId: song?.coverArt,
      durationS: song?.duration.toDouble(),
    );
  }
}

final remotePlaybackProvider = NotifierProvider<RemotePlaybackNotifier, PlaybackState>(RemotePlaybackNotifier.new);

class RemotePlaybackNotifier extends Notifier<PlaybackState> {
  /// A host that took the order but has not reported it after this long: what it
  /// said last counts.
  static const settleWithin = Duration(seconds: 5);

  PlaybackState _server = const PlaybackState.initial();
  final List<_Expected> _expected = [];

  SessionSyncService get _sync => ref.read(sessionSyncServiceProvider);

  @override
  PlaybackState build() {
    final results = ref.watch(sessionSyncServiceProvider).resultStream.listen(_onResult);
    ref.listen(syncPlaybackProvider, (_, next) {
      final s = next.asData?.value;
      if (s != null) _onServer(s);
    });
    ref.onDispose(() {
      results.cancel();
      _forget((_) => true);
    });
    _server = ref.read(syncPlaybackProvider).asData?.value ?? const PlaybackState.initial();
    return _view;
  }

  PlaybackState get _view => _expected.fold(_server, (s, e) => e.on(s));

  void _forget(bool Function(_Expected) which) => _expected.removeWhere((e) {
        if (!which(e)) return false;
        e.patience?.cancel();
        return true;
      });

  int _positionMs(PlaybackState s) =>
      remotePosition(s, DateTime.now(), offsetMs: _sync.clock.offsetMs).inMilliseconds;

  void _onServer(PlaybackState s) {
    final moved = !s.syncUnknown && s.activeDevice != _server.activeDevice;
    _server = s;
    _forget((e) => moved || _reported(e));
    state = _view;
  }

  /// Whether the host's last report already shows [e]. Only once the server took
  /// the order: a report from before it may look the same by chance.
  bool _reported(_Expected e) {
    final s = _server;
    if (!e.accepted || s.syncUnknown) return false;
    return switch (e.kind) {
      _Kind.transport => s.isPlaying == e.isPlaying,
      _Kind.song => s.trackId == e.song!.id || !e.before.contains(s.trackId),
      _Kind.seek => s.trackId != e.onTrack || (_positionMs(s) - _positionMs(e.on(s))).abs() < 2500,
    };
  }

  void _onResult(CommandResult r) {
    final e = _expected.where((e) => r.cmdId == null ? e.cmdId == null && e.action == r.action : e.cmdId == r.cmdId).firstOrNull;
    if (e == null) return;
    if (r.ok) {
      _accepted(e);
    } else {
      _forget((x) => identical(x, e));
    }
    state = _view;
  }

  void _accepted(_Expected e) {
    e.accepted = true;
    if (_reported(e)) return _forget((x) => identical(x, e));
    e.patience ??= Timer(settleWithin, () {
      _forget((x) => identical(x, e));
      state = _view;
    });
  }

  /// [action] was sent to the host as [cmdId] (null: an older server, which
  /// answers without an id). Shows what it will do.
  void expect(String action, {String? cmdId, int? positionMs, int? index}) {
    final now = _view;
    final at = _sync.serverNowMs();
    final position = _positionMs(now);

    void put(_Expected e) {
      // The newest press of a kind counts; a new song also makes an old seek moot.
      _forget((x) => x.kind == e.kind || (e.kind == _Kind.song && x.kind == _Kind.seek));
      _expected.add(e);
      if (cmdId == null) _accepted(e);
      state = _view;
    }

    void seekTo(int ms) => put(_Expected(_Kind.seek, action, cmdId: cmdId, positionMs: ms, atServerMs: at, onTrack: now.trackId));

    bool goTo(int index) {
      // Unknown (the end of the queue, or a song not looked up yet): the host says.
      final song = ref.read(remoteQueueProvider.notifier).songAt(index);
      if (song == null) return false;
      final earlier = _expected.where((e) => e.kind == _Kind.song).expand((e) => e.before);
      put(_Expected(_Kind.song, action,
          cmdId: cmdId, positionMs: 0, atServerMs: at, onTrack: now.trackId, song: song, index: index, before: {...earlier, now.trackId}));
      return true;
    }

    switch (action) {
      case 'play' || 'pause':
        put(_Expected(_Kind.transport, action,
            cmdId: cmdId, positionMs: position, atServerMs: at, onTrack: now.trackId, isPlaying: action == 'play'));
      case 'seek' when positionMs != null:
        seekTo(positionMs);
      case 'next':
        goTo(now.queueIndex + 1);
      case 'prev':
        // The host restarts a song that is more than a few seconds in.
        if (position > 3000 || !goTo(now.queueIndex - 1)) seekTo(0);
      case 'play_track' when index != null:
        goTo(index);
    }
  }
}
