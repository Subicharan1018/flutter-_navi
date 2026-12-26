import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// The characters the ASCII visuals are drawn with, and how they get to the
/// screen: one small texture holding every glyph ([GlyphAtlas]), stamped
/// thousands of times in a single draw call ([GlyphBatch]). No text is laid
/// out while anything moves.

/// Brightness ramp, faintest ink first. Every entry lists characters of about
/// the same ink, so one can stand in for another (treble flicker) without the
/// picture changing brightness. The order is checked against the real pixels
/// in `ascii_glyphs_test.dart`.
const List<String> kAsciiRamp = [
  ' ',
  ".'`",
  ':;~',
  '+=r',
  '<>?',
  'czx',
  'soY',
  'ean',
  'XA',
  'OKS',
  'D8#',
  'W&M',
  '@',
];

/// Line characters for the outlines in a cover: index = [EdgeDir] - 1.
const String kAsciiEdges = r'|/-\';

/// Which way an outline runs through a cell. 0 is "no clear outline".
abstract final class EdgeDir {
  static const int none = 0, vertical = 1, rising = 2, flat = 3, falling = 4;
}

final String _all = kAsciiRamp.join() + kAsciiEdges;

/// Glyph index of the first character of each ramp step.
final List<int> _rampStart = () {
  final out = <int>[];
  var i = 0;
  for (final step in kAsciiRamp) {
    out.add(i);
    i += step.length;
  }
  return out;
}();

final int _edgeStart = _all.length - kAsciiEdges.length;

int get glyphCount => _all.length;
String glyphChar(int index) => _all[index];

/// Glyph index 0 is the space: nothing to draw.
const int kBlankGlyph = 0;

/// The ramp step for a brightness of 0..1.
@pragma('vm:prefer-inline')
int rampStep(double tone) {
  final last = kAsciiRamp.length - 1;
  if (!(tone > 0)) return 0; // also catches NaN
  if (tone >= 1) return last;
  return (tone * last + 0.5).floor();
}

/// The character for a brightness of 0..1. [variant] picks among characters
/// of the same ink.
@pragma('vm:prefer-inline')
int glyphForTone(double tone, [int variant = 0]) {
  final step = rampStep(tone);
  return _rampStart[step] + variant % kAsciiRamp[step].length;
}

/// The line character for an outline direction (not [EdgeDir.none]).
@pragma('vm:prefer-inline')
int glyphForEdge(int dir) => _edgeStart + dir - 1;

/// How wide a character cell is for its height. Characters are taller than
/// wide; every grid is laid out with this, so covers never look stretched.
const double kCellAspect = 0.6;

/// A grid of character cells covering an area.
class AsciiGrid {
  final int cols, rows;

  /// Cell size in logical pixels; [cellW] / [cellH] is [kCellAspect] (to the
  /// nearest device pixel, so resting characters stay sharp).
  final double cellW, cellH;

  const AsciiGrid(this.cols, this.rows, this.cellW, this.cellH);

  int get length => cols * rows;

  /// The finest grid with cells at least [cellW] wide that stays under
  /// [maxCells], covering [size] completely.
  factory AsciiGrid.fit(Size size, {required double cellW, required int maxCells, double dpr = 1}) {
    var w = cellW;
    final needed = size.width * size.height / (w * w / kCellAspect);
    if (needed > maxCells) w *= math.sqrt(needed / maxCells);
    for (;;) {
      final pw = (w * dpr).ceilToDouble();
      final ph = (pw / kCellAspect).roundToDouble();
      final cw = pw / dpr, ch = ph / dpr;
      final cols = (size.width / cw).ceil().clamp(1, 1 << 12);
      final rows = (size.height / ch).ceil().clamp(1, 1 << 12);
      if (cols * rows <= maxCells || cols * rows <= 1) return AsciiGrid(cols, rows, cw, ch);
      w = cw + 0.5 / dpr; // the partial cells at the edges tipped it over
    }
  }
}

/// Every glyph, white on clear, in one row of cells at device resolution.
///
/// The letters are the app's own Inter, set one per cell and squeezed where a
/// letter is wider than its cell: Inter isn't monospaced, so the cells are
/// what line it up. Laid out once per cell size, never per frame.
class GlyphAtlas {
  final ui.Image image;

  /// Cell size in atlas pixels.
  final int cellW, cellH;

  /// Clear pixels between cells, so smoothing never picks up a neighbour.
  static const int _gap = 2;

  GlyphAtlas._(this.image, this.cellW, this.cellH)
      : _lefts = Float32List.fromList([for (var i = 0; i <= glyphCount; i++) _left(i, cellW)]);

  final Float32List _lefts;

  /// Not a character: a cell filled solid, for the ground under one.
  static final int solid = glyphCount;

  factory GlyphAtlas(int cellW, int cellH) {
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    for (var i = 1; i < glyphCount; i++) {
      final tp = TextPainter(
        text: TextSpan(
          text: glyphChar(i),
          style: TextStyle(
            fontFamily: 'Inter',
            fontWeight: FontWeight.w600,
            fontSize: cellH * 0.86,
            height: 1,
            color: const Color(0xFFFFFFFF),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final squeeze = tp.width > cellW * 0.98 ? cellW * 0.98 / tp.width : 1.0;
      canvas
        ..save()
        ..clipRect(Rect.fromLTWH(_left(i, cellW), 0, cellW.toDouble(), cellH.toDouble()))
        ..translate(_left(i, cellW) + (cellW - tp.width * squeeze) / 2, (cellH - tp.height) / 2)
        ..scale(squeeze, 1);
      tp.paint(canvas, Offset.zero);
      canvas.restore();
      tp.dispose();
    }
    canvas.drawRect(
      Rect.fromLTWH(_left(solid, cellW), 0, (cellW + _gap).toDouble(), cellH.toDouble()),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    final picture = rec.endRecording();
    final image = picture.toImageSync((glyphCount + 1) * (cellW + _gap), cellH);
    picture.dispose();
    return GlyphAtlas._(image, cellW, cellH);
  }

  static double _left(int glyph, int cellW) => glyph * (cellW + _gap).toDouble();

  @pragma('vm:prefer-inline')
  double leftOf(int glyph) => _lefts[glyph];

  void dispose() => image.dispose();
}

/// A frame's worth of characters, drawn with one `drawRawAtlas`. The buffers
/// are kept between frames; filling them allocates nothing.
class GlyphBatch {
  GlyphBatch(int capacity)
      : _place = Float32List(capacity * 4),
        _source = Float32List(capacity * 4),
        _ink = Int32List(capacity);

  final Float32List _place, _source;
  final Int32List _ink;
  int _n = 0;

  int get length => _n;
  int get capacity => _ink.length;

  void clear() => _n = 0;

  /// Puts a glyph centred on ([cx], [cy]). [scale] is logical pixels per
  /// atlas pixel; [argb] is its ink.
  @pragma('vm:prefer-inline')
  void add(GlyphAtlas atlas, int glyph, double cx, double cy, double scale, int argb) {
    if (glyph == kBlankGlyph || _n >= _ink.length) return;
    final l = atlas.leftOf(glyph);
    _put(l, 0, atlas.cellW.toDouble(), atlas.cellH.toDouble(), cx, cy, scale, 0, argb);
  }

  /// Puts any rectangle of the image, turned: [cos] and [sin] already include
  /// the scale.
  @pragma('vm:prefer-inline')
  void addRect(double l, double t, double w, double h, double cx, double cy, double cos, double sin, int argb) {
    if (_n >= _ink.length) return;
    _put(l, t, w, h, cx, cy, cos, sin, argb);
  }

  @pragma('vm:prefer-inline')
  void _put(double l, double t, double w, double h, double cx, double cy, double cos, double sin, int argb) {
    final i = _n * 4;
    _place[i] = cos;
    _place[i + 1] = sin;
    _place[i + 2] = cx - cos * w / 2 + sin * h / 2;
    _place[i + 3] = cy - sin * w / 2 - cos * h / 2;
    _source[i] = l;
    _source[i + 1] = t;
    _source[i + 2] = l + w;
    _source[i + 3] = t + h;
    _ink[_n++] = argb;
  }

  static final Paint _paint = Paint()..filterQuality = FilterQuality.low;

  void draw(Canvas canvas, ui.Image image) {
    if (_n == 0) return;
    canvas.drawRawAtlas(
      image,
      Float32List.sublistView(_place, 0, _n * 4),
      Float32List.sublistView(_source, 0, _n * 4),
      Int32List.sublistView(_ink, 0, _n),
      BlendMode.modulate,
      null,
      _paint,
    );
  }
}

/// [a] turned [t] (0..1) of the way to [b], both 0xRRGGBB.
int blendInk(int a, int b, double t) {
  int channel(int shift) {
    final from = (a >> shift) & 0xFF;
    return (from + (((b >> shift) & 0xFF) - from) * t).round() << shift;
  }

  return channel(16) | channel(8) | channel(0);
}

/// White at [alpha] (0..1), turned [mix] (0..1) of the way to [rgb].
@pragma('vm:prefer-inline')
int inkOf(double alpha, [int rgb = 0xFFFFFF, double mix = 0]) {
  final a = alpha <= 0 ? 0 : (alpha >= 1 ? 255 : (alpha * 255).toInt());
  if (mix <= 0) return (a << 24) | 0xFFFFFF;
  if (mix >= 1) return (a << 24) | rgb;
  final m = (mix * 256).toInt();
  final r = 255 + (((((rgb >> 16) & 0xFF) - 255) * m) >> 8);
  final g = 255 + (((((rgb >> 8) & 0xFF) - 255) * m) >> 8);
  final b = 255 + ((((rgb & 0xFF) - 255) * m) >> 8);
  return (a << 24) | (r << 16) | (g << 8) | b;
}
