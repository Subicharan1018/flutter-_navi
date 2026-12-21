/// Times the Smart Shuffle brain, frame by frame, as a phone would draw it.
///
///   flutter test tool/bench/brain_bench_test.dart
///
/// Debug JIT on a desktop is slower than a release build but the before and
/// after numbers compare fairly. "build" is the Dart work of one frame (what
/// the UI thread does), "raster" is turning that frame into pixels at 3x.
library;

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_mesh.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_field.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_surface.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_math.dart';

List<TastePoint> _points() => [
  for (var i = 0; i < 12; i++)
    TastePoint(
      id: '$i',
      title: 'Song $i',
      artist: 'A',
      score: 0.9 - i * 0.05,
      energy: (i * 0.37) % 1,
      valence: (i * 0.61) % 1,
      dance: 0.5,
    ),
];

double _median(List<int> us) {
  final s = [...us]..sort();
  return s[s.length ~/ 2] / 1000;
}

void main() {
  test('one-time setup', () {
    final a = Stopwatch()..start();
    BrainSurface.build();
    final surfaceMs = a.elapsedMilliseconds;
    final b = Stopwatch()..start();
    BrainSimulation();
    // ignore: avoid_print
    print('SETUP surface mesh $surfaceMs ms, neurons ${b.elapsedMilliseconds} ms');
  });

  test('parts', () {
    final s = BrainSurface.shared();
    final sim = BrainSimulation();
    final t = <int>[];
    final st = <int>[];
    for (var f = 0; f < 30; f++) {
      final r = ui.PictureRecorder();
      final c = ui.Canvas(r);
      final sw = Stopwatch()..start();
      s.paint(
        c,
        BrainView(yaw: f * 0.05, pitch: 0.08, scale: 224, cx: 195, cy: 117),
        tissue: const ui.Color(0xFFFFFFFF),
        background: const ui.Color(0xFF000000),
      );
      t.add(sw.elapsedMicroseconds);
      r.endRecording().dispose();
      final sw2 = Stopwatch()..start();
      sim.step(0.033);
      st.add(sw2.elapsedMicroseconds);
    }
    // ignore: avoid_print
    print(
      'PARTS surface ${_median(t)} ms sim ${_median(st)} ms verts ${s.vertexCount} tris ${s.triangleCount} grooves ${s.grooveT.length ~/ 2} edges ${sim.edges.length} nodes ${sim.nodes.length}',
    );
  });
  testWidgets('brain frame cost while dragging (phone 390x280 @3x)', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final tokens = AppThemeTokens.fallback;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(),
        child: ThemeTokens(
          tokens: tokens,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: ColoredBox(
              color: tokens.bgBase,
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: 390,
                  child: RepaintBoundary(
                    key: key,
                    child: BrainField(points: _points(), dial: null, selectedId: '2', onSelect: (_) {}, height: 280),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final gesture = await tester.startGesture(tester.getCenter(find.byType(BrainField)));
    final build = <int>[];
    final raster = <int>[];
    for (var f = 0; f < 40; f++) {
      await gesture.moveBy(const Offset(6, 0.5));
      final sw = Stopwatch()..start();
      await tester.pump(const Duration(milliseconds: 16));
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
    await gesture.up();
    // ignore: avoid_print
    print(
      'BRAIN build median ${_median(build).toStringAsFixed(1)} ms, '
      'raster median ${_median(raster).toStringAsFixed(1)} ms (frames ${build.length})',
    );
  });
}
