import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../../core/theme.dart' show trackingFor;
import '../../../widgets/instruments/instrument_canvas.dart' show hash01, noise2d;
import '../ascii_glyphs.dart';
import '../ascii_pulse.dart';
import 'ascii_scene.dart';

/// Full screen, scene three: the words of the song.
///
/// The lyric line being sung (the title when there is none) is built from
/// hundreds of characters that fly in and lock together. A kick strikes one
/// spot and blasts the characters there loose, wider the louder the song, and
/// they spring back; a faint ghost of the letters stays so the line can still
/// be read. When the line changes the old one blows away as the next arrives.
class WordsScene extends AsciiScene {
  WordsScene({required super.maxCells});

  String _words = '';
  _Line? _now, _gone;
  int _kicks = 0;
  GlyphBatch _batch = GlyphBatch(1);
  AsciiGrid _dust = const AsciiGrid(1, 1, 1, 1);
  GlyphBatch _dustBatch = GlyphBatch(1);

  String get words => _words;

  /// How far the letters are from their places, on average (logical px).
  double get disorder => _now?.disorder ?? 0;

  @override
  bool get busy => _gone != null || (_now?.disorder ?? 0) > 0.25;

  @override
  void layout() {
    if (size.isEmpty) return;
    _dust = AsciiGrid.fit(size, cellW: (size.shortestSide / 48).clamp(8.0, 14.0), maxCells: maxCells ~/ 2, dpr: dpr);
    useAtlas(_dust.cellW, _dust.cellH);
    _dustBatch = GlyphBatch(_dust.length);
    _gone?.dispose();
    _gone = null;
    _now?.dispose();
    _now = _words.isEmpty ? null : _make(_words);
  }

  _Line _make(String words) {
    final line = _Line.set(words, size, dpr, maxCells);
    if (_batch.capacity < line.count) _batch = GlyphBatch(line.count);
    return line;
  }

  @override
  void setWords(String words, {required bool animate}) {
    if (words == _words) return;
    _words = words;
    if (size.isEmpty) return;
    _gone?.dispose();
    _gone = null;
    final old = _now;
    if (animate) {
      _gone = old?..blowAway();
    } else {
      old?.dispose();
    }
    _now = words.isEmpty ? null : _make(words);
    if (animate) _now?.scatter();
  }

  @override
  void step(AsciiPulse p, double dt) {
    final hit = p.kicks != _kicks;
    _kicks = p.kicks;
    _now?.step(dt, kick: hit ? p.kickStrength * (0.25 + 0.75 * smooth01((p.swell - 0.3) / 0.35)) : 0);
    final gone = _gone;
    if (gone != null) {
      gone.step(dt, kick: 0);
      if (gone.spent) {
        gone.dispose();
        _gone = null;
      }
    }
  }

  @override
  void paint(Canvas canvas, AsciiPulse p) {
    _paintDust(canvas, p);
    for (final line in [_gone, _now]) {
      if (line == null) continue;
      line.paintGhost(canvas);
      _batch.clear();
      line.fill(_batch, p);
      _batch.draw(canvas, line.sheet);
    }
  }

  /// Loose characters drifting behind the words, clear of them, thicker where
  /// the sound is: low notes at the bottom, high notes at the top.
  void _paintDust(Canvas canvas, AsciiPulse p) {
    final atlas = this.atlas;
    if (atlas == null) return;
    final cols = _dust.cols, rows = _dust.rows;
    final clear = _now?.bounds.inflate(_dust.cellH) ?? Rect.zero;
    final t = p.time;
    _dustBatch.clear();
    for (var r = 0; r < rows; r++) {
      final y = (r + 0.5) * _dust.cellH;
      final band = p.bandAt(1 - (r + 0.5) / rows);
      final cut = 0.36 - band * 0.62;
      for (var c = 0; c < cols; c++) {
        final x = (c + 0.5) * _dust.cellW;
        final v = noise2d(c * 0.11 + t * 0.35, r * 0.21 - t * 0.12);
        if (v < cut) continue;
        final i = r * cols + c;
        final grain = hash01(i * 31 + 1);
        if (grain > 0.6) continue;
        var tone = (v - cut) * 0.5 * (0.5 + grain);
        if (x > clear.left && x < clear.right && y > clear.top && y < clear.bottom) tone *= 0.25;
        if (tone < 0.05) continue;
        if (tone > 0.62) tone = 0.62;
        _dustBatch.add(atlas, glyphForTone(tone, i), x, y, unit, inkOf(0.14 + tone * 0.5));
      }
    }
    _dustBatch.draw(canvas, atlas.image);
  }

  @override
  void dispose() {
    _now?.dispose();
    _gone?.dispose();
    _now = _gone = null;
    super.dispose();
  }
}

/// One line of words cut into small tiles, each a character of the texture
/// inside the letters. The letters are set once, as a picture; after that only
/// tiles move. Works for any script, and never reads pixels back.
class _Line {
  final ui.Image sheet;
  final int count;
  final Rect bounds;

  /// Tile size in sheet pixels, and logical pixels per sheet pixel.
  final int tileW, tileH;
  final double unit;
  final Float32List homeX, homeY, srcX, srcY;
  final Float32List dx, dy, vx, vy, rand, delay;
  final int variants, sheetRows;
  double age = 9;
  double disorder = 0;
  bool leaving = false;
  int _strikes = 0;

  static const double _leaveTime = 0.75;
  static const int _variants = 3;

  _Line._(this.sheet, this.count, this.bounds, this.tileW, this.tileH, this.unit, this.homeX, this.homeY, this.srcX,
      this.srcY, this.rand, this.delay, this.sheetRows)
      : variants = _variants,
        dx = Float32List(count),
        dy = Float32List(count),
        vx = Float32List(count),
        vy = Float32List(count);

  bool get spent => leaving && age > _leaveTime;

  factory _Line.set(String words, Size size, double dpr, int maxTiles) {
    // The largest type that keeps the words in the middle of the screen.
    final maxW = size.width * 0.88, maxH = size.height * 0.62;
    var font = math.min(size.width * 0.24, size.height * 0.34);
    late TextPainter tp;
    for (;;) {
      tp = TextPainter(
        text: TextSpan(
          text: words,
          style: TextStyle(
            fontFamily: 'InterDisplay',
            fontWeight: FontWeight.w800,
            fontSize: font,
            height: 1.08,
            letterSpacing: trackingFor(font),
            color: const Color(0xFFFFFFFF),
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: 5,
      )..layout(maxWidth: maxW);
      final longest = _longestWord(words, tp.text!.style!);
      if ((!tp.didExceedMaxLines && tp.height <= maxH && longest <= maxW) || font < 18) break;
      tp.dispose();
      font *= 0.9;
    }

    final box = Size(tp.width, tp.height);
    var cell = (font * 0.075).clamp(3.2, 11.0);
    final grid = AsciiGrid.fit(box, cellW: cell, maxCells: maxTiles, dpr: dpr);
    cell = grid.cellW;
    final tw = (grid.cellW * dpr).round(), th = (grid.cellH * dpr).round();
    final atlas = GlyphAtlas(tw, th);
    final w = grid.cols * tw, h = grid.rows * th;

    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    final marks = GlyphBatch(grid.length);
    for (var v = 0; v < _variants; v++) {
      final rect = Rect.fromLTWH(0, (v * h).toDouble(), w.toDouble(), h.toDouble());
      canvas
        ..save()
        ..clipRect(rect)
        ..translate(0, rect.top)
        ..saveLayer(Rect.fromLTWH(0, 0, rect.width, rect.height), Paint());
      marks.clear();
      for (var i = 0; i < grid.length; i++) {
        final tone = 0.62 + 0.38 * hash01(i * 7 + v * 1009 + 1);
        marks.add(atlas, glyphForTone(tone, i + v), (i % grid.cols + 0.5) * tw, (i ~/ grid.cols + 0.5) * th, 1, 0xFFFFFFFF);
      }
      marks.draw(canvas, atlas.image);
      canvas.saveLayer(Rect.fromLTWH(0, 0, rect.width, rect.height), Paint()..blendMode = BlendMode.dstIn);
      canvas.scale(dpr);
      tp.paint(canvas, Offset.zero);
      canvas
        ..restore()
        ..restore()
        ..restore();
    }
    // Last, the plain letters: the ghost under the characters.
    canvas
      ..translate(0, (_variants * h).toDouble())
      ..scale(dpr);
    tp.paint(canvas, Offset.zero);
    final picture = rec.endRecording();
    final sheet = picture.toImageSync(w, h * (_variants + 1));
    picture.dispose();
    atlas.dispose();

    // Only the tiles that a line of text passes through.
    final lines = tp.computeLineMetrics();
    final origin = Offset((size.width - box.width) / 2, (size.height - box.height) / 2);
    final keep = <int>[];
    for (var i = 0; i < grid.length; i++) {
      final x = (i % grid.cols) * grid.cellW, y = (i ~/ grid.cols) * grid.cellH;
      for (final l in lines) {
        final slack = font * 0.12;
        if (x + grid.cellW < l.left - slack || x > l.left + l.width + slack) continue;
        if (y + grid.cellH < l.baseline - l.ascent || y > l.baseline + l.descent) continue;
        keep.add(i);
        break;
      }
    }
    final n = keep.length;
    final hx = Float32List(n), hy = Float32List(n), sx = Float32List(n), sy = Float32List(n);
    final rand = Float32List(n), delay = Float32List(n);
    for (var k = 0; k < n; k++) {
      final c = keep[k] % grid.cols, r = keep[k] ~/ grid.cols;
      hx[k] = origin.dx + (c + 0.5) * grid.cellW;
      hy[k] = origin.dy + (r + 0.5) * grid.cellH;
      sx[k] = (c * tw).toDouble();
      sy[k] = (r * th).toDouble();
      rand[k] = hash01(keep[k] * 41 + 9);
      delay[k] = (c / grid.cols) * 0.30 + (r / grid.rows) * 0.12 + rand[k] * 0.10;
    }
    tp.dispose();
    return _Line._(sheet, n, origin & box, tw, th, 1 / dpr, hx, hy, sx, sy, rand, delay, h);
  }

  static double _longestWord(String words, TextStyle style) {
    var longest = 0.0;
    for (final w in words.split(RegExp(r'\s+'))) {
      final tp = TextPainter(text: TextSpan(text: w, style: style), textDirection: TextDirection.ltr)..layout();
      longest = math.max(longest, tp.width);
      tp.dispose();
    }
    return longest;
  }

  /// Sends every tile out to where it will fly in from.
  void scatter() {
    age = 0;
    final reach = math.max(bounds.width, bounds.height);
    for (var i = 0; i < count; i++) {
      final a = rand[i] * math.pi * 2, far = reach * (0.18 + 0.45 * hash01(i * 13 + 77));
      dx[i] = math.cos(a) * far;
      dy[i] = math.sin(a) * far * 0.8;
    }
    disorder = reach;
  }

  void blowAway() {
    leaving = true;
    age = 0;
    for (var i = 0; i < count; i++) {
      final fx = homeX[i] - bounds.center.dx, fy = homeY[i] - bounds.center.dy;
      vx[i] += fx * 1.6 + (rand[i] - 0.5) * 260;
      vy[i] += fy * 2.6 + (hash01(i * 3 + 1) - 0.62) * 300;
    }
  }

  void step(double dt, {required double kick}) {
    age += dt;
    if (kick > 0 && !leaving) {
      // Where it lands: a different part of the words each time.
      final at = count == 0 ? 0 : (hash01(++_strikes * 37 + count) * (count - 1)).round();
      final cx = count == 0 ? 0.0 : homeX[at], cy = count == 0 ? 0.0 : homeY[at];
      final size = math.min(math.min(bounds.shortestSide, bounds.longestSide * 0.4), 260.0), reach = size * (0.25 + 0.75 * kick);
      for (var i = 0; i < count; i++) {
        final fx = homeX[i] - cx, fy = homeY[i] - cy;
        final d = math.sqrt(fx * fx + fy * fy) + 1;
        final hurt = math.exp(-(d * d) / (reach * reach));
        if (hurt < 0.02) continue;
        // Mostly outward, a little anywhere; a third of the tiles go far.
        final r = rand[i];
        final force = hurt * kick * size * (r > 0.66 ? 7.5 : 3.2) * (0.5 + r);
        vx[i] += (fx / d * 0.8 + (hash01(i * 5 + 2) - 0.5) * 1.2) * force;
        vy[i] += (fy / d * 0.8 + (hash01(i * 7 + 3) - 0.5) * 1.2) * force;
      }
    }
    var sum = 0.0;
    final drag = math.exp(-dt * (leaving ? 1.6 : 15));
    for (var i = 0; i < count; i++) {
      if (!leaving) {
        if (age < delay[i]) {
          sum += dx[i].abs() + dy[i].abs();
          continue;
        }
        vx[i] = (vx[i] - dx[i] * 130 * dt) * drag;
        vy[i] = (vy[i] - dy[i] * 130 * dt) * drag;
      } else {
        vx[i] *= drag;
        vy[i] *= drag;
      }
      dx[i] += vx[i] * dt;
      dy[i] += vy[i] * dt;
      sum += dx[i].abs() + dy[i].abs();
    }
    disorder = count == 0 ? 0 : sum / count;
    if (!leaving && disorder < 0.02) {
      dx.fillRange(0, count, 0);
      dy.fillRange(0, count, 0);
      disorder = 0;
    }
  }

  /// The letters themselves, faint, under the characters.
  void paintGhost(Canvas canvas) {
    final a = leaving ? smooth01(1 - age / 0.35) : smooth01((age - 0.35) / 0.6);
    if (a <= 0.01) return;
    final w = sheet.width.toDouble(), h = sheetRows.toDouble();
    canvas.drawImageRect(
      sheet,
      Rect.fromLTWH(0, h * variants, w, h),
      Rect.fromLTWH(bounds.left, bounds.top, w * unit, h * unit),
      Paint()
        ..filterQuality = FilterQuality.low
        ..color = Color.fromRGBO(255, 255, 255, 0.30 * a),
    );
  }

  void fill(GlyphBatch batch, AsciiPulse p) {
    final out = leaving ? smooth01(1 - age / _leaveTime) : 1.0;
    final near = bounds.shortestSide * 0.9;
    final tick = (p.time * 9).floor();
    final flicker = 0.10 * p.energy + p.treble * 0.5 * p.energy;
    final light = 0.80 + 0.20 * math.min(1.0, p.level + p.kick * 0.5) * p.energy;
    for (var i = 0; i < count; i++) {
      var alpha = out;
      if (!leaving && age < 1.4) alpha *= smooth01((age - delay[i]) / 0.22);
      if (alpha <= 0.01) continue;
      final ox = dx[i], oy = dy[i];
      final off = ox.abs() + oy.abs();
      // Tiles away from the letters are only loose characters: dimmer, turned.
      final loose = off / near;
      alpha *= light * (loose > 0.8 ? 0.36 : 1 - loose * 0.8);
      final turn = off < 0.5 ? 0.0 : (rand[i] - 0.5) * math.min(2.6, loose * 5);
      final cos = turn == 0 ? unit : math.cos(turn) * unit, sin = turn == 0 ? 0.0 : math.sin(turn) * unit;
      final v = rand[i] < flicker ? (tick + (rand[i] * 100).floor()) % variants : 0;
      batch.addRect(srcX[i], srcY[i] + v * sheetRows, tileW.toDouble(), tileH.toDouble(), homeX[i] + ox, homeY[i] + oy,
          cos, sin, inkOf(alpha));
    }
  }

  void dispose() => sheet.dispose();
}
