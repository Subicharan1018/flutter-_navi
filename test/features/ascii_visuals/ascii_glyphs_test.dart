import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/ascii_visuals/ascii_cover.dart';
import 'package:navivibe/features/ascii_visuals/ascii_glyphs.dart';

import '../../goldens/golden_fonts.dart';

/// A cover whose brightness is [f] at (x, y), both 0..1.
AsciiCover coverOf(double Function(double x, double y) f, {int n = 120}) {
  final px = Uint8List(n * n * 4);
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final v = (f((x + .5) / n, (y + .5) / n) * 255).round(), i = (y * n + x) * 4;
      px[i] = px[i + 1] = px[i + 2] = v;
      px[i + 3] = 255;
    }
  }
  return AsciiCover.fromRgba('t', px, n);
}

void main() {
  setUpAll(loadGoldenFonts);

  test('dark is blank, bright is the densest character, and it never goes back', () {
    expect(glyphForTone(0), kBlankGlyph);
    expect(glyphForTone(-3), kBlankGlyph);
    expect(glyphForTone(double.nan), kBlankGlyph);
    expect(glyphChar(glyphForTone(1)), '@');
    expect(glyphChar(glyphForTone(9)), '@');
    var last = -1;
    for (var t = 0.0; t <= 1; t += 0.01) {
      expect(rampStep(t), greaterThanOrEqualTo(last));
      last = rampStep(t);
    }
  });

  test('a stand-in character comes from the same step of the ramp', () {
    for (var t = 0.0; t <= 1; t += 0.05) {
      for (var v = 0; v < 6; v++) {
        expect(kAsciiRamp[rampStep(t)], contains(glyphChar(glyphForTone(t, v))));
      }
    }
  });

  testWidgets('the ramp really gets denser: measured on the drawn characters', (tester) async {
    await tester.runAsync(() async {
      final atlas = GlyphAtlas(24, 40);
      final px = (await atlas.image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      double ink(int g) {
        var s = 0;
        for (var y = 0; y < atlas.cellH; y++) {
          for (var x = 0; x < atlas.cellW; x++) {
            s += px[(y * atlas.image.width + atlas.leftOf(g).toInt() + x) * 4 + 3];
          }
        }
        return s / 255 / atlas.cellW / atlas.cellH;
      }

      var g = 0;
      final steps = <double>[];
      for (final step in kAsciiRamp) {
        steps.add([for (var i = 0; i < step.length; i++) ink(g++)].reduce((a, b) => a + b) / step.length);
      }
      for (var i = 1; i < steps.length; i++) {
        expect(steps[i], greaterThan(steps[i - 1]), reason: 'step $i "${kAsciiRamp[i]}": $steps');
      }
      atlas.dispose();
    });
  });

  test('cells are taller than wide, cover the area, and keep to the budget', () {
    for (final size in const [Size(390, 390), Size(390, 844), Size(1920, 1080), Size(960, 540)]) {
      for (final dpr in [1.0, 2.0, 2.75, 3.5]) {
        final g = AsciiGrid.fit(size, cellW: 5, maxCells: 2400, dpr: dpr);
        expect(g.length, lessThanOrEqualTo(2400));
        expect(g.cols * g.cellW, greaterThanOrEqualTo(size.width - 0.01));
        expect(g.rows * g.cellH, greaterThanOrEqualTo(size.height - 0.01));
        expect(g.cellW / g.cellH, closeTo(kCellAspect, 0.04));
        expect((g.cellW * dpr) % 1, closeTo(0, 1e-6), reason: 'whole device pixels stay sharp');
      }
    }
  });

  test('a circle on the cover stays a circle: no stretching', () {
    final cover = coverOf((x, y) => math.sqrt(math.pow(x - .5, 2) + math.pow(y - .5, 2)) < .3 ? 1 : 0);
    final g = AsciiGrid.fit(const Size(400, 400), cellW: 5, maxCells: 9000);
    final cells = CoverCells.read(cover, g.cols, g.rows);
    var left = 999.0, right = 0.0, top = 999.0, bottom = 0.0;
    for (var i = 0; i < g.length; i++) {
      if (cells.tone[i] < .5) continue;
      final x = (i % g.cols + .5) * g.cellW, y = (i ~/ g.cols + .5) * g.cellH;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
    }
    expect((right - left) / (bottom - top), closeTo(1, 0.08));
  });

  test('outlines get the line that runs along them', () {
    int middle(double Function(double, double) f) {
      final cells = CoverCells.read(coverOf(f), 21, 21);
      return cells.edge[10 * 21 + 10];
    }

    expect(middle((x, y) => x > .5 ? 1 : 0), EdgeDir.vertical);
    expect(middle((x, y) => y > .5 ? 1 : 0), EdgeDir.flat);
    expect(middle((x, y) => x + y > 1 ? 1 : 0), EdgeDir.rising); // border runs like /
    expect(middle((x, y) => x > y ? 1 : 0), EdgeDir.falling); // border runs like \
    expect([for (var d = 1; d <= 4; d++) glyphChar(glyphForEdge(d))].join(), r'|/-\');
  });

  test('a murky cover is opened up; a flat one is left alone', () {
    final murky = coverOf((x, y) => 0.2 + 0.25 * x);
    expect(murky.luma.reduce(math.max), greaterThan(0.95));
    expect(murky.luma.reduce(math.min), lessThan(0.05));
    final flat = coverOf((x, y) => 0.5 + 0.01 * ((x * 50).floor() % 2));
    expect(flat.luma.reduce(math.max) - flat.luma.reduce(math.min), lessThan(0.1));
  });

  test('a song without a cover gets a record', () {
    final r = AsciiCover.record('x');
    expect(r.luma.reduce(math.max), greaterThan(0.6));
    expect(r.luma[0], 0, reason: 'the corners stay dark');
  });

  test('ink mixes from white to the cover colour and keeps its alpha', () {
    expect(inkOf(1), 0xFFFFFFFF);
    expect(inkOf(0.5) >> 24, 127);
    expect(inkOf(1, 0xFF8000, 1), 0xFFFF8000);
  });
}
