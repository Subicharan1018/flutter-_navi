import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_anatomy.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_mesh.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_surface.dart';

/// Points spread over both hemispheres of the cerebrum.
List<BrainSurfacePoint> _cortex({int n = 1600}) {
  const golden = 2.399963229728653;
  return [
    for (final side in const [-1.0, 1.0])
      for (var i = 0; i < n; i++)
        () {
          final u = ((i + 0.5) / n) * 2 - 1;
          final r = math.sqrt(math.max(0.0, 1 - u * u));
          final th = i * golden;
          return BrainAnatomy.cortex(math.cos(th) * r, u, math.sin(th) * r, side);
        }(),
  ];
}

void main() {
  final cortex = _cortex();
  double minOf(Iterable<double> v) => v.reduce(math.min);
  double maxOf(Iterable<double> v) => v.reduce(math.max);

  test('two hemispheres with a clear gap down the middle', () {
    final upper = cortex.where((p) => p.y > 0.05);
    expect(minOf(upper.map((p) => p.z.abs())), greaterThan(0.03));
    expect(cortex.where((p) => p.z > 0).length, closeTo(cortex.length / 2, cortex.length * 0.05));
  });

  test('a brain\'s proportions: long, wide and lower than it is long', () {
    final length = maxOf(cortex.map((p) => p.x)) - minOf(cortex.map((p) => p.x));
    final height = maxOf(cortex.map((p) => p.y)) - minOf(cortex.map((p) => p.y));
    final width = maxOf(cortex.map((p) => p.z)) - minOf(cortex.map((p) => p.z));
    expect(length / height, inInclusiveRange(1.3, 1.85), reason: 'length $length height $height');
    expect(width / length, inInclusiveRange(0.7, 0.92), reason: 'width $width length $length');
  });

  test('the temporal lobe hangs lowest, under the middle, with the frontal and occipital floors higher', () {
    double floorAt(double x) =>
        minOf(cortex.where((p) => (p.x - x).abs() < 0.05 && p.z.abs() > 0.1).map((p) => p.y));
    final temporal = [for (var x = -0.15; x <= 0.2; x += 0.05) floorAt(x)].reduce(math.min);
    expect(floorAt(0.5) - temporal, greaterThan(0.08), reason: 'frontal floor above the temporal pole');
    expect(floorAt(-0.55) - temporal, greaterThan(0.04), reason: 'occipital floor above the temporal lobe');
  });

  test('the surface is folded: many sulci cross a line along the side', () {
    var crossings = 0;
    var inSulcus = false;
    for (var x = -0.6; x <= 0.6; x += 0.004) {
      final p = BrainAnatomy.towards(x, 0.12, 0.62, 1.0);
      final s = p.gyrus < 0.35;
      if (s && !inSulcus) crossings++;
      inSulcus = s;
    }
    expect(crossings, greaterThanOrEqualTo(8));
  });

  test('cerebellum tucks under the back, brainstem drops below everything', () {
    final cereb = [
      for (var u = 0.0; u < 1; u += 0.05)
        for (var v = 0.05; v < 0.95; v += 0.05)
          for (final s in const [-1.0, 1.0]) BrainAnatomy.cerebellum(u, v, s),
    ];
    final stem = [
      for (var u = 0.0; u < 1; u += 0.1)
        for (var v = 0.0; v <= 1; v += 0.1) BrainAnatomy.brainstem(u, v),
    ];
    final occipitalFloor = minOf(cortex.where((p) => p.x < -0.5).map((p) => p.y));
    final cerebCx = cereb.map((p) => p.x).reduce((a, b) => a + b) / cereb.length;
    final cerebCy = cereb.map((p) => p.y).reduce((a, b) => a + b) / cereb.length;
    expect(cerebCy, lessThan(occipitalFloor), reason: 'below the occipital lobe');
    expect(cerebCx, lessThan(minOf(stem.map((p) => p.x)) + 0.05), reason: 'behind the brainstem');
    expect(minOf(stem.map((p) => p.y)), lessThan(minOf(cortex.map((p) => p.y)) - 0.15));
  });

  test('the firing neurons sit on that surface', () {
    final sim = BrainSimulation();
    final onCortex = sim.nodes.where((n) => n.region == BrainRegion.cortex);
    expect(onCortex.length, greaterThan(800));
    // Off the midline, like the cortex they sit on.
    expect(onCortex.where((n) => n.y > 0.05 && n.z.abs() < 0.02), isEmpty);
  });

  group('surface mesh', () {
    test('has both hemispheres, the cerebellum and the brainstem within budget', () {
      final full = BrainSurface.build();
      final small = BrainSurface.build(constrained: true);
      expect(full.vertexCount, inInclusiveRange(10000, 26000));
      expect(small.vertexCount, lessThan(full.vertexCount * 0.6));
      for (final part in BrainPart.values) {
        expect(full.trianglesOf(part), greaterThan(0), reason: '$part');
      }
    });

    test('only the side facing you is drawn', () {
      final s = BrainSurface.build(constrained: true);
      final shown = s.visibleTriangles(yaw: 0.2, pitch: 0.1);
      expect(shown, lessThan(s.triangleCount * 0.75));
      expect(shown, greaterThan(s.triangleCount * 0.25));
    });

    test('is built once and shared', () {
      expect(identical(BrainSurface.shared(), BrainSurface.shared()), isTrue);
    });
  });
}
