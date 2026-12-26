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

  AsciiCover({required this.key, required this.size, required this.luma, required this.rgb});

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
    final base = raw;
    for (var i = 0; i < n; i++) {
      final s = hi - lo < 1e-3 ? raw[i] : ((raw[i] - lo) / (hi - lo)).clamp(0.0, 1.0);
      base[i] = raw[i] + (s - raw[i]) * stretch;
    }
    // Local contrast: characters are a coarse grid, so shapes need a push.
    final soft = _blur(base, size, math.max(2, size ~/ 18));
    final luma = base;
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

  /// The two colours that say most about this cover, for the scenes that draw
  /// no picture: its strongest hue and the strongest clearly different one
  /// (the same twice when there is only one). White on a grey cover.
  late final (int, int) accents = _accents();

  (int, int) _accents() {
    // Hues in twelve bins, weighed by how vivid each pixel is, so a stray
    // bright pixel can't speak for the whole cover.
    const bins = 12;
    final weight = Float64List(bins), r = Float64List(bins), g = Float64List(bins), b = Float64List(bins);
    for (var i = 0; i < rgb.length; i += 3) {
      final c = rgb[i];
      final red = c >> 16, green = (c >> 8) & 0xFF, blue = c & 0xFF;
      final top = math.max(red, math.max(green, blue));
      final chroma = top - math.min(red, math.min(green, blue));
      if (chroma < 16) continue;
      final hue = top == red
          ? (green - blue) / chroma % 6
          : top == green
              ? (blue - red) / chroma + 2
              : (red - green) / chroma + 4;
      final bin = (hue * bins / 6).round() % bins;
      final w = chroma * chroma / 255;
      weight[bin] += w;
      r[bin] += red * w;
      g[bin] += green * w;
      b[bin] += blue * w;
    }
    int ink(int bin) => inkColour(((r[bin] / weight[bin]).round() << 16) |
        ((g[bin] / weight[bin]).round() << 8) |
        (b[bin] / weight[bin]).round());
    var first = 0;
    for (var i = 1; i < bins; i++) {
      if (weight[i] > weight[first]) first = i;
    }
    // A few coloured specks on a grey cover are not its colour.
    if (weight[first] < rgb.length * 0.3) return (0xFFFFFF, 0xFFFFFF);
    var second = first;
    for (var i = 0; i < bins; i++) {
      final apart = (i - first).abs();
      if (math.min(apart, bins - apart) < 2 || weight[i] < weight[first] * 0.1) continue;
      if (second == first || weight[i] > weight[second]) second = i;
    }
    return (ink(first), ink(second));
  }

  static Float32List _blur(Float32List src, int n, int r) {
    // Slide a fixed-size sum along each row and then each column.
    final tmp = Float32List(src.length);
    void pass(Float32List input, Float32List output) {
      for (var y = 0; y < n; y++) {
        final row = y * n;
        var sum = input[row] * (r + 1);
        for (var k = 1; k <= r; k++) {
          sum += input[row + math.min(k, n - 1)];
        }
        for (var x = 0; x < n; x++) {
          output[x * n + y] = sum / (2 * r + 1);
          sum += input[row + math.min(x + r + 1, n - 1)] - input[row + math.max(0, x - r)];
        }
      }
    }
    pass(src, tmp);
    final out = Float32List(src.length);
    pass(tmp, out);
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

    // Mean colour of the same box: one pixel would pick up grain.
    int colour(double x0, double y0, double x1, double y1) {
      final xa = x0.floor(), ya = y0.floor();
      final xb = math.max(xa + 1, x1.ceil()), yb = math.max(ya + 1, y1.ceil());
      var r = 0, g = 0, b = 0;
      for (var y = ya; y < yb; y++) {
        final row = y.clamp(0, n - 1) * n;
        for (var x = xa; x < xb; x++) {
          final c = cover.rgb[row + x.clamp(0, n - 1)];
          r += c >> 16;
          g += (c >> 8) & 0xFF;
          b += c & 0xFF;
        }
      }
      final count = (xb - xa) * (yb - ya);
      return ((r ~/ count) << 16) | ((g ~/ count) << 8) | (b ~/ count);
    }

    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final i = r * cols + c;
        final x0 = left * n + c * cw, y0 = top * n + r * ch;
        final mx = x0 + cw / 2, my = y0 + ch / 2;
        out.tone[i] = box(x0, y0, x0 + cw, y0 + ch);
        out.rgb[i] = inkColour(colour(x0, y0, x0 + cw, y0 + ch));
        // The outline runs across the steepest change of brightness.
        final reach = math.max(cw, ch) * 0.75;
        final gx = box(mx, my - reach / 2, mx + reach, my + reach / 2) - box(mx - reach, my - reach / 2, mx, my + reach / 2);
        final gy = box(mx - reach / 2, my, mx + reach / 2, my + reach) - box(mx - reach / 2, my - reach, mx + reach / 2, my);
        if (gx * gx + gy * gy > 0.028) out.edge[i] = edgeDirection(gx, gy);
      }
    }
    return out;
  }
}

/// A cover colour as ink for thin characters on black: the same hue, bright,
/// and a little richer than the cover's own, since a letter covers only part
/// of its cell. How light or dark the spot was is told by the character and
/// its strength, not by this. Greys stay white.
int inkColour(int c) {
  final r = (c >> 16) & 0xFF, g = (c >> 8) & 0xFF, b = c & 0xFF;
  final top = math.max(r, math.max(g, b)), chroma = top - math.min(r, math.min(g, b));
  // Near black, a chroma of a few steps is compression noise, not a colour.
  final sure = ((chroma - 4) / 10).clamp(0.0, 1.0);
  if (sure == 0) return 0xFFFFFF;
  final rich = math.min(0.8, 1.35 * math.pow(chroma / top, 0.8)) * sure;
  double channel(int v) => 1 - rich * (top - v) / chroma;
  final red = channel(r), green = channel(g), blue = channel(b);
  // Pure blue and red are dark to the eye: some white keeps them legible.
  final luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue;
  final white = luma < 0.46 ? (0.46 - luma) / (1 - luma) : 0.0;
  int out(double v) => ((v + (1 - v) * white) * 255).round();
  return (out(red) << 16) | (out(green) << 8) | out(blue);
}

/// Which line character follows an outline whose brightness climbs along
/// ([gx], [gy]) (y down).
int edgeDirection(double gx, double gy) {
  final ax = gx.abs(), ay = gy.abs();
  if (ax > ay * 2.2) return EdgeDir.vertical;
  if (ay > ax * 2.2) return EdgeDir.flat;
  return (gx > 0) == (gy > 0) ? EdgeDir.rising : EdgeDir.falling;
}
