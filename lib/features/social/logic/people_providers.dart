import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/hive_boxes.dart';
import '../../../services/app_notifier.dart';
import '../data/social_api.dart';
import '../data/social_models.dart';
import 'reaction_rules.dart';
import 'social_providers.dart';
import 'social_rules.dart';

// ── alert settings (this device) ─────────────────────────────────────────────

/// Where the alert switches live. Hive in the app; swapped for a memory store in tests.
abstract class AlertPrefsStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class HiveAlertPrefsStore implements AlertPrefsStore {
  static const _key = 'friend_alerts_v1';

  @override
  Map<String, Object?> read() {
    try {
      final v = HiveBoxes.prefs.get(_key);
      return v is Map ? Map<String, Object?>.from(v) : const {};
    } catch (_) {
      return const {};
    }
  }

  @override
  void write(Map<String, Object?> value) {
    try {
      HiveBoxes.prefs.put(_key, value);
    } catch (_) {}
  }
}

final alertPrefsStoreProvider = Provider<AlertPrefsStore>((ref) => HiveAlertPrefsStore());

/// "Tell me when a friend starts listening": off until switched on; per-friend
/// mute; quiet hours. Saved on this device.
class FriendAlertSettingsNotifier extends Notifier<FriendAlertSettings> {
  @override
  FriendAlertSettings build() {
    final m = ref.read(alertPrefsStoreProvider).read();
    return FriendAlertSettings(
      enabled: m['enabled'] == true,
      muted: {for (final n in (m['muted'] as List? ?? const [])) n.toString().toLowerCase()},
      quietFromMin: m['quiet_from'] as int?,
      quietToMin: m['quiet_to'] as int?,
    );
  }

  void _set(FriendAlertSettings s) {
    state = s;
    ref.read(alertPrefsStoreProvider).write({
      'enabled': s.enabled,
      'muted': s.muted.toList(),
      'quiet_from': s.quietFromMin,
      'quiet_to': s.quietToMin,
    });
  }

  void setEnabled(bool on) => _set(state.copyWith(enabled: on));

  void setMuted(String friend, bool muted) {
    final next = {...state.muted};
    muted ? next.add(friend.toLowerCase()) : next.remove(friend.toLowerCase());
    _set(state.copyWith(muted: next));
  }

  /// Both null clears quiet hours.
  void setQuietHours(int? fromMin, int? toMin) => _set(state.copyWith(quietFromMin: fromMin, quietToMin: toMin));
}

final friendAlertSettingsProvider =
    NotifierProvider<FriendAlertSettingsNotifier, FriendAlertSettings>(FriendAlertSettingsNotifier.new);

// ── showing an alert ─────────────────────────────────────────────────────────

/// Raises one "friend started listening" notification. The real one (local
/// notifications on Android, a toast on Windows) is set at startup; the default
/// does nothing, so tests and unsupported platforms stay quiet.
abstract class FriendAlertSink {
  Future<void> show(FriendAlert alert);
}

class NoAlertSink implements FriendAlertSink {
  const NoAlertSink();
  @override
  Future<void> show(FriendAlert alert) async {}
}

final friendAlertSinkProvider = Provider<FriendAlertSink>((ref) => const NoAlertSink());

// ── reactions received ───────────────────────────────────────────────────────

/// Raises one "a friend reacted to your song" notification. Like
/// [FriendAlertSink]: the real one is set at startup, the default is silent.
abstract class ReactionAlertSink {
  Future<void> show(Reaction reaction);
}

class NoReactionSink implements ReactionAlertSink {
  const NoReactionSink();
  @override
  Future<void> show(Reaction reaction) async {}
}

final reactionAlertSinkProvider = Provider<ReactionAlertSink>((ref) => const NoReactionSink());

/// The highest reaction id already shown, kept on this device so a restart
/// doesn't replay the day's reactions.
abstract class ReactionSeenStore {
  int? read();
  void write(int id);
}

class HiveReactionSeenStore implements ReactionSeenStore {
  static const _key = 'reaction_seen_v1';

  @override
  int? read() {
    try {
      final v = HiveBoxes.prefs.get(_key);
      return v is int ? v : null;
    } catch (_) {
      return null;
    }
  }

  @override
  void write(int id) {
    try {
      HiveBoxes.prefs.put(_key, id);
    } catch (_) {}
  }
}

final reactionSeenStoreProvider = Provider<ReactionSeenStore>((ref) => HiveReactionSeenStore());

// ── last seen (this device) ──────────────────────────────────────────────────

/// When each person was last seen (lower-case name -> Unix seconds): the last
/// poll that found them online or idle, a friend's latest play, or the
/// server's own time when it sends one. Kept on this device, so it only knows
/// what this app saw while it was polling.
abstract class LastSeenStore {
  Map<String, int> read();
  void write(Map<String, int> value);
}

class HiveLastSeenStore implements LastSeenStore {
  static const _key = 'people_last_seen_v1';

  @override
  Map<String, int> read() {
    try {
      final v = HiveBoxes.prefs.get(_key);
      if (v is! Map) return const {};
      return {
        for (final e in v.entries)
          if (e.value is int) e.key.toString(): e.value as int,
      };
    } catch (_) {
      return const {};
    }
  }

  @override
  void write(Map<String, int> value) {
    try {
      HiveBoxes.prefs.put(_key, value);
    } catch (_) {}
  }
}

final lastSeenStoreProvider = Provider<LastSeenStore>((ref) => HiveLastSeenStore());

// ── People, polled ───────────────────────────────────────────────────────────

class PeopleState {
  final PeopleList? list;
  final bool loading;
  final bool failed;

  /// Last-seen times, lower-case name -> Unix seconds (see [LastSeenStore]).
  final Map<String, int> lastSeen;
  const PeopleState({this.list, this.loading = false, this.failed = false, this.lastSeen = const {}});

  PeopleState withLastSeen(Map<String, int> seen) =>
      PeopleState(list: list, loading: loading, failed: failed, lastSeen: seen);

  int? lastSeenOf(String username) => lastSeen[username.toLowerCase()];
}

/// Polls /social/people while social features are on and either the People view
/// is open or friend alerts are switched on. Each poll feeds the alert policy.
///
/// Battery: one small request per [interval] (60 s) and none at all when neither
/// the People view nor alerts need it. It only runs while the app process is
/// alive (the foreground, or while music keeps it running); there is no push
/// service on a self-hosted server.
class PeopleNotifier extends Notifier<PeopleState> {
  static const interval = Duration(seconds: 60);
  static const viewInterval = Duration(seconds: 20);

  Timer? _timer;
  bool _busy = false;
  int _viewers = 0;
  PeopleList? _previous;
  int? _reactionMark;
  bool _markLoaded = false;
  late final FriendAlertPolicy _policy = FriendAlertPolicy();

  @override
  PeopleState build() {
    ref.onDispose(() => _timer?.cancel());
    // Start, stop and re-time whenever the things that decide it change.
    final enabled = ref.watch(socialEnabledProvider);
    final alerts = ref.watch(friendAlertSettingsProvider.select((s) => s.enabled));
    _schedule(enabled && (alerts || _viewers > 0));
    if (!enabled) _previous = null;
    return PeopleState(lastSeen: ref.read(lastSeenStoreProvider).read());
  }

  /// Saves [next] when it differs from what is kept, and shows it.
  void _keepSeen(Map<String, int> next, PeopleState base) {
    if (!mapEquals(next, base.lastSeen)) ref.read(lastSeenStoreProvider).write(next);
    state = base.withLastSeen(next);
  }

  /// The friend feed loaded: its plays move last-seen times forward.
  void notePlays(FriendFeed feed) =>
      _keepSeen(seenFromFeed(state.lastSeen, feed, DateTime.now().millisecondsSinceEpoch ~/ 1000), state);

  /// The People view calls this while it is on screen (and the returned
  /// function when it leaves) so the list refreshes quickly while looked at.
  VoidCallback watching() {
    _viewers++;
    _schedule(ref.read(socialEnabledProvider));
    unawaited(refresh());
    var done = false;
    return () {
      if (done) return;
      done = true;
      _viewers--;
      _schedule(ref.read(socialEnabledProvider) && (ref.read(friendAlertSettingsProvider).enabled || _viewers > 0));
    };
  }

  void _schedule(bool on) {
    _timer?.cancel();
    _timer = null;
    if (!on) return;
    _timer = Timer.periodic(_viewers > 0 ? viewInterval : interval, _onTurn);
  }

  /// With the app hidden only friend alerts need the list, and only at their
  /// own pace, however fast the People view was asking.
  void _onTurn(Timer timer) {
    if (AppNotifier.isHidden()) {
      if (!ref.read(friendAlertSettingsProvider).enabled) return;
      if (_viewers > 0 && timer.tick % (interval.inSeconds ~/ viewInterval.inSeconds) != 0) return;
    }
    refresh();
  }

  /// Notifies once per new reaction, then moves the mark past everything seen.
  /// Only when friend alerts are on (that is what keeps the poll running in the
  /// background); the People view lists them either way.
  void _announceReactions(PeopleList list) {
    if (list.reactions.isEmpty) return;
    final store = ref.read(reactionSeenStoreProvider);
    if (!_markLoaded) {
      _reactionMark = store.read();
      _markLoaded = true;
    }
    final settings = ref.read(friendAlertSettingsProvider);
    final fresh = settings.enabled
        ? reactionsToAnnounce(list.reactions, lastSeen: _reactionMark, settings: settings, now: DateTime.now())
        : const <Reaction>[];
    final top = highestReactionId(list.reactions, _reactionMark);
    if (top != null && top != _reactionMark) {
      _reactionMark = top;
      store.write(top);
    }
    for (final r in fresh) {
      unawaited(ref.read(reactionAlertSinkProvider).show(r));
    }
  }

  Future<void> refresh() async {
    if (_busy || !ref.read(socialEnabledProvider)) return;
    _busy = true;
    if (state.list == null) state = PeopleState(loading: true, lastSeen: state.lastSeen);
    try {
      final list = await ref.read(socialApiProvider).people();
      final now = DateTime.now();
      final alerts = _policy.evaluate(
        previous: _previous,
        current: list,
        settings: ref.read(friendAlertSettingsProvider),
        now: now,
      );
      _previous = list;
      _keepSeen(recordSeen(state.lastSeen, list.people, now.millisecondsSinceEpoch ~/ 1000),
          PeopleState(list: list, lastSeen: state.lastSeen));
      for (final a in alerts) {
        unawaited(ref.read(friendAlertSinkProvider).show(a));
      }
      _announceReactions(list);
    } on SocialException catch (e) {
      debugPrint('[People] ${e.message}');
      state = PeopleState(list: state.list, failed: true, lastSeen: state.lastSeen);
    } finally {
      _busy = false;
    }
  }
}

final peopleProvider = NotifierProvider<PeopleNotifier, PeopleState>(PeopleNotifier.new);
