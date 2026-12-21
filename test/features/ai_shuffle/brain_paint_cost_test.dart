import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_surface.dart';

/// Counts what a paint asks of the canvas, without drawing.
class _CountingCanvas implements ui.Canvas {
  int paths = 0;
  int vertices = 0;
  int lineBatches = 0;
  int lineSegments = 0;

  @override
  void drawPath(ui.Path path, ui.Paint paint) => paths++;

  @override
  void drawVertices(ui.Vertices vertices, ui.BlendMode blendMode, ui.Paint paint) => this.vertices++;

  @override
  void drawRawPoints(ui.PointMode pointMode, Float32List points, ui.Paint paint) {
    if (pointMode == ui.PointMode.lines) {
      lineBatches++;
      lineSegments += points.length ~/ 4;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  final surface = BrainSurface.shared();
  BrainView view(double yaw) => BrainView(yaw: yaw, pitch: 0.08, scale: 224, cx: 195, cy: 117);

  test('grooves are drawn as batches of plain lines, never as stroked paths', () {
    final c = _CountingCanvas();
    surface.paint(c, view(0.16), tissue: const ui.Color(0xFFFFFFFF), background: const ui.Color(0xFF000000));
    expect(c.paths, 0);
    expect(c.vertices, greaterThan(0));
    // A handful of batches, not one call per groove.
    expect(c.lineBatches, inInclusiveRange(1, 12));
    // The folds still show: thousands of groove segments face you.
    expect(c.lineSegments, greaterThan(1500));
  });

  test('triangles are still drawn far to near within each piece', () {
    for (final yaw in [0.16, 1.4, 3.0, -2.2]) {
      for (final depths in surface.debugDrawOrder(yaw: yaw, pitch: 0.2)) {
        for (var i = 1; i < depths.length; i++) {
          // Bucketed, so equal-ish neighbours may swap, but never by more than a bucket.
          expect(depths[i], greaterThanOrEqualTo(depths[i - 1] - 0.02), reason: 'yaw $yaw at $i');
        }
      }
    }
  });

  test('painting again at the same turn gives the same picture work', () {
    final a = _CountingCanvas(), b = _CountingCanvas();
    surface.paint(a, view(1.0), tissue: const ui.Color(0xFFFFFFFF), background: const ui.Color(0xFF000000));
    surface.paint(b, view(1.0), tissue: const ui.Color(0xFFFFFFFF), background: const ui.Color(0xFF000000));
    expect(b.lineSegments, a.lineSegments);
    expect(b.vertices, a.vertices);
  });
}
