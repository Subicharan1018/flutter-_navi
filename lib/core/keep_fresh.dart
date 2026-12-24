// An autoDispose provider refetches every time its screen is opened again.
// Kept with [KeepFresh.keepFresh], its last answer shows at once and the server
// is asked again only when that answer is old. `ref.invalidate` and
// pull-to-refresh still fetch at once, as before.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show KeepAliveLink;

/// How old a kept answer may get before opening its screen asks again. The
/// server's own picks and stats are cached about this long.
const keepFreshFor = Duration(minutes: 15);

final _kept = <KeepAliveLink>{};

/// Forget every kept answer: they belong to the account that asked. Call on
/// sign-out and when the server or user changes.
void clearKeptAnswers() {
  for (final link in _kept.toList()) {
    link.close();
  }
  _kept.clear();
}

extension KeepFresh on Ref {
  /// Call once the fetch has succeeded (a failure is not kept, so the next
  /// opening tries again). The provider then outlives its screen, and a screen
  /// that listens again after [maxAge] gets this answer at once while a new one
  /// is fetched.
  void keepFresh([Duration maxAge = keepFreshFor]) {
    if (!mounted) return;
    final link = keepAlive();
    _kept.add(link);
    final at = DateTime.now();
    onDispose(() => _kept.remove(link));
    onResume(() {
      if (DateTime.now().difference(at) < maxAge) return;
      // Riverpod forbids invalidating from inside a life-cycle callback.
      Future.microtask(() {
        if (mounted) invalidateSelf();
      });
    });
  }
}
