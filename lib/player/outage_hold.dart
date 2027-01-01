import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;

/// How long a remote keeps the other device's song and buttons on screen while
/// its link is down, before this device stands on its own.
///
/// Counted from the first drop, and only while someone can see it: phones drop
/// the link whenever the app goes to the background, so a wait that ran out there
/// would make every return start on this device's own old song.
class OutageHold {
  /// Longer than a tap is held for delivery (15 s), so its refusal comes first.
  static const limit = Duration(seconds: 20);

  final Duration lasts;
  final void Function() onOver;
  final bool Function() isAway;
  final DateTime Function() _now;
  Timer? _timer;

  OutageHold({
    required this.onOver,
    this.lasts = limit,
    this.isAway = appIsAway,
    DateTime Function() now = DateTime.now,
  }) : _now = now;

  /// The link dropped. Does nothing while a hold is running.
  void begin() {
    if (!(_timer?.isActive ?? false)) _wait();
  }

  /// The link is back, or this device plays itself.
  void end() => _timer?.cancel();

  void _wait() {
    final due = _now().add(lasts);
    _timer = Timer(lasts, () {
      // A timer this late belongs to an app that was frozen and is just waking.
      final frozen = _now().difference(due) > const Duration(seconds: 3);
      if (frozen || isAway()) return _wait();
      onOver();
    });
  }
}

/// Whether the app is out of sight (not merely unfocused).
bool appIsAway() {
  try {
    return switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached => true,
      AppLifecycleState.resumed || AppLifecycleState.inactive || null => false,
    };
  } catch (_) {
    return false; // no binding (tests, a background isolate)
  }
}
