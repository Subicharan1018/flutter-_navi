/// Times Now Playing's live sonar, frame by frame, as a phone would draw it.
///
///   flutter test tool/bench/live_sonar_bench_test.dart
///
/// Same method as brain_bench_test.dart (debug JIT on a desktop: slower than
/// a release build, fair to compare). "build" is one frame's Dart work,
/// "raster" turning that frame into pixels at 3x.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/widgets/instruments/live_sonar.dart';

double _median(List<int> us) {
  final s = [...us]..sort();
  return s[s.length ~/ 2] / 1000;
}

SonarFrame _frame(int f) {
  final bands = Float32List(SonarFrame.bandCount);
  final beat = math.exp(-((f % 15) / 15) * 5);
  for (var i = 0; i < bands.length; i++) {
    bands[i] = ((0.9 - 0.6 * i / 31) * (0.4 + 0.6 * beat) * (0.85 + 0.15 * math.sin(f * 0.3 + i))).clamp(0.0, 1.0);
  }
  return SonarFrame(level: 0.3 + 0.6 * beat, bands: bands);
}

void main() {
  testWidgets('live sonar frame cost (phone, 378x378 @3x, a loud song)', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final feed = ValueNotifier<SonarFrame>(_frame(0));
    final tokens = AppThemeTokens.fallback;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(),
        child: ThemeTokens(
          tokens: tokens,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: ColoredBox(
              color: const Color(0xFF0B3B2A),
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox.square(
                  dimension: 378,
                  child: RepaintBoundary(
                    key: key,
                    child: LiveSonar(feed: feed, ink: const Color(0xFFFFFFFF), tint: const Color(0xFF3DDC97)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final build = <int>[];
    final raster = <int>[];
    for (var f = 0; f < 60; f++) {
      feed.value = _frame(f);
      final sw = Stopwatch()..start();
      await tester.pump(const Duration(milliseconds: 34));
      build.add(sw.elapsedMicroseconds);
      if (f % 4 == 0) {
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final layer = boundary.debugLayer! as OffsetLayer;
        await tester.runAsync(() async {
          final rw = Stopwatch()..start();
          final img = await layer.toImage(Offset.zero & boundary.size, pixelRatio: 3);
          raster.add(rw.elapsedMicroseconds);
          img.dispose();
        });
      }
    }
    // ignore: avoid_print
    print(
      'SONAR build median ${_median(build).toStringAsFixed(1)} ms, '
      'raster median ${_median(raster).toStringAsFixed(1)} ms (frames ${build.length})',
    );
    await tester.pumpWidget(const SizedBox());
  });
}
