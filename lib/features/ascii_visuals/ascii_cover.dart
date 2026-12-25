import 'dart:math' as math;
import 'dart:typed_data';

import 'ascii_glyphs.dart';

/// A cover prepared for characters: brightness with its contrast opened up,
/// and its colours. Square, [size] pixels a side.
class AsciiCover {
  final String key;
  final int size;

  /// 0..1 per pixel.
  final Float32List luma;

  /// 0xRRGGBB per pixel.
  final Int32List rgb;

  const AsciiCover({required this.key, required this.size, required this.luma, required this.rgb});

  /// From RGBA bytes. Pure and a little slow: run it off the UI isolate.
  factory AsciiCover.fromRgba(String key, Uint8List rgba, int size) {
    final n = size * size;
    final raw = Float32List(n);
    final rgb = Int32List(n);
    final hist = Int32List(256);
    for (var i = 0; i < n; i++) {
      final r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
      rgb[i] = (r << 16) | (g << 8) | b;
      final y = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
      raw[i] = y;
      hist[(y * 255).round()]++;
    }
    // Stretch the darkest and brightest 2% to black and white, so a murky or
    // washed-out cover still uses the whole ramp. A nearly flat cover is left
    // alone: stretching it would only draw its noise.
    double cut(double share) {
      var seen = 0;
      for (var v = 0; v < 256; v++) {
        seen += hist[v];
        if (seen >= n * share) return v / 255;
      }
      return 1;
    }

    final lo = cut(0.02), hi = cut(0.98);
    final stretch = ((hi - lo) / 0.25).clamp(0.0, 1.0);
    final base = Float32List(n);
    for (var i = 0; i < n; i++) {
      final s = hi - lo < 1e-3 ? raw[i] : ((raw[i] - lo) / (hi - lo)).clamp(0.0, 1.0);
      base[i] = raw[i] + (s - raw[i]) * stretch;
    }
    // Local contrast: characters are a coarse grid, so shapes need a push.
    final soft = _blur(base, size, math.max(2, size ~/ 18));
    final luma = Float32List(n);
    for (var i = 0; i < n; i++) {
      luma[i] = (base[i] + (base[i] - soft[i]) * 0.7).clamp(0.0, 1.0);
    }
    return AsciiCover(key: key, size: size, luma: luma, rgb: rgb);
  }

  /// Stands in for a song with no cover: a record, its grooves and label.
  factory AsciiCover.record(String key) {
    const n = 96;
    final luma = Float32List(n * n);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final dx = (x + 0.5) / n - 0.5, dy = (y + 0.5) / n - 0.5;
        final r = math.sqrt(dx * dx + dy * dy);
        if (r > 0.44) continue;
        // Two soft glints across the grooves, as light falls on a record.
        final glint = math.pow(math.cos(math.atan2(dy, dx) * 2 + 0.9).abs(), 6);
        luma[y * n + x] = r < 0.025
            ? 0
            : r < 0.15
                ? 0.82
                : 0.16 + 0.07 * math.sin(r * 260) + 0.5 * glint;
      }
    }
    return AsciiCover(key: key, size: n, luma: luma, rgb: Int32List(n * n)..fillRange(0, n * n, 0xFFFFFF));
  }

  static Float32List _blur(Float32List src, int n, int r) {
    final tmp = Float32List(src.length), out = Float32List(src.length);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        var s = 0.0;
        for (var k = -r; k <= r; k++) {
          s += src[y * n + (x + k).clamp(0, n - 1)];
        }
        tmp[y * n + x] = s / (2 * r + 1);
      }
    }
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        var s = 0.0;
        for (var k = -r; k <= r; k++) {
          s += tmp[(y + k).clamp(0, n - 1) * n + x];
        }
        out[y * n + x] = s / (2 * r + 1);
      }
    }
    return out;
  }
}

/// A cover read onto a grid of characters: how bright each cell is, which way
/// an outline runs through it, and its colour.
class CoverCells {
  final Float32List tone;
  final Uint8List edge;
  final Int32List rgb;

  CoverCells(int n)
      : tone = Float32List(n),
        edge = Uint8List(n),
        rgb = Int32List(n);

  /// Reads [cover] onto [cols] x [rows] cells. [left], [top], [width] and
  /// [height] say which part of the cover the grid spans (0..1; it may reach
  /// past the edges, where the border is repeated).
  factory CoverCells.read(
    AsciiCover cover,
    int cols,
    int rows, {
    double left = 0,
    double top = 0,
    double width = 1,
    double height = 1,
  }) {
    final out = CoverCells(cols * rows);
    final n = cover.size;
    final cw = width * n / cols, ch = height * n / rows;
    // Mean brightness of a box of the cover, in cover pixels.
    double box(double x0, double y0, double x1, double y1) {
      final xa = x0.floor(), ya = y0.floor();
      final xb = math.max(xa + 1, x1.ceil()), yb = math.max(ya + 1, y1.ceil());
      var s = 0.0;
      for (var y = ya; y < yb; y++) {
        final row = y.clamp(0, n - 1) * n;
        for (var x = xa; x < xb; x++) {
          s += cover.luma[row + x.clamp(0, n - 1)];
        }
      }
      return s / ((xb - xa) * (yb - ya));
    }

    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final i = r * cols + c;
        final x0 = left * n + c * cw, y0 = top * n + r * ch;
        final mx = x0 + cw / 2, my = y0 + ch / 2;
        out.tone[i] = box(x0, y0, x0 + cw, y0 + ch);
        out.rgb[i] = _lift(cover.rgb[my.floor().clamp(0, n - 1) * n + mx.floor().clamp(0, n - 1)]);
        // The outline runs across the steepest change of brightness.
        final reach = math.max(cw, ch) * 0.75;
        final gx = box(mx, my - reach / 2, mx + reach, my + reach / 2) - box(mx - reach, my - reach / 2, mx, my + reach / 2);
        final gy = box(mx - reach / 2, my, mx + reach / 2, my + reach) - box(mx - reach / 2, my - reach, mx + reach / 2, my);
        if (gx * gx + gy * gy > 0.028) out.edge[i] = edgeDirection(gx, gy);
      }
    }
    return out;
  }

  /// The colour at a brightness that reads on black (hue untouched).
  static int _lift(int c) {
    final r = (c >> 16) & 0xFF, g = (c >> 8) & 0xFF, b = c & 0xFF;
    final top = math.max(r, math.max(g, b));
    if (top < 24) return 0xFFFFFF; // black has no colour to give
    final k = 255 / top;
    return ((r * k).round() << 16) | ((g * k).round() << 8) | (b * k).round();
  }
}

/// Which line character follows an outline whose brightness climbs along
/// ([gx], [gy]) (y down).
int edgeDirection(double gx, double gy) {
  final ax = gx.abs(), ay = gy.abs();
  if (ax > ay * 2.2) return EdgeDir.vertical;
  if (ay > ax * 2.2) return EdgeDir.flat;
  return (gx > 0) == (gy > 0) ? EdgeDir.rising : EdgeDir.falling;
}
