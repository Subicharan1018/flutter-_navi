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

  group('colour', () {
    double luma(int c) => (0.2126 * (c >> 16) + 0.7152 * ((c >> 8) & 255) + 0.0722 * (c & 255)) / 255;
    double hue(int c) => HSVColor.fromColor(Color(0xFF000000 | c)).hue;
    double richness(int c) => HSVColor.fromColor(Color(0xFF000000 | c)).saturation;

    test('keeps its hue, is always legible, and an ordinary muted colour gets richer', () {
      for (final c in [0xB5523B, 0x101A60, 0x7A6A55, 0x2B4A3A, 0xE8D8C0, 0x0000FF, 0xFF0000]) {
        final ink = inkColour(c);
        expect((hue(ink) - hue(c) + 180) % 360 - 180, closeTo(0, 4), reason: c.toRadixString(16));
        expect(luma(ink), greaterThan(0.44), reason: c.toRadixString(16));
      }
      for (final c in [0x7A6A55, 0x2B4A3A, 0xE8D8C0]) {
        expect(richness(inkColour(c)), greaterThan(richness(c)), reason: c.toRadixString(16));
      }
    });

    test('grey, black and the noise in them stay white', () {
      for (final c in [0x000000, 0x808080, 0xFFFFFF, 0x0C0A0B, 0x7C7E7B]) {
        expect(inkColour(c), 0xFFFFFF, reason: c.toRadixString(16));
      }
    });

    AsciiCover painted(int Function(double x, double y) f) {
      const n = 60;
      final px = Uint8List(n * n * 4);
      for (var i = 0; i < n * n; i++) {
        final c = f((i % n) / n, (i ~/ n) / n);
        px[i * 4] = c >> 16;
        px[i * 4 + 1] = (c >> 8) & 255;
        px[i * 4 + 2] = c & 255;
        px[i * 4 + 3] = 255;
      }
      return AsciiCover.fromRgba('p', px, n);
    }

    test('the scenes without a picture take the cover\u2019s own two colours', () {
      final (a, b) = painted((x, y) => x < 0.6 ? 0xC03020 : 0x2040A0).accents;
      expect(hue(a), anyOf(lessThan(15), greaterThan(345)));
      expect(hue(b), closeTo(225, 12));
      final (one, same) = painted((x, y) => 0x208040).accents;
      expect(same, one);
      expect(painted((x, y) => 0x606060).accents, (0xFFFFFF, 0xFFFFFF));
      // A speck of red on grey is not the cover's colour.
      expect(painted((x, y) => x < 0.05 && y < 0.05 ? 0xFF0000 : 0x606060).accents, (0xFFFFFF, 0xFFFFFF));
    });
  });
}
