import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../widgets/instruments/live_sonar.dart';

/// Where Now Playing's sonar reads the song's sound from.
///
/// Prototype: an idle feed (the calm resting sweep). The live sources per
/// platform plug in here; tests override it with fixed frames.
final sonarFeedProvider = Provider<ValueListenable<SonarFrame>>((ref) {
  final idle = ValueNotifier<SonarFrame>(SonarFrame.silent);
  ref.onDispose(idle.dispose);
  return idle;
});
