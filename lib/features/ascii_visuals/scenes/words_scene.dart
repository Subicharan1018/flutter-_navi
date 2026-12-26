import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';

import '../../../core/theme.dart' show trackingFor;
import '../../../widgets/instruments/instrument_canvas.dart' show hash01;
import '../ascii_cover.dart';
import '../ascii_glyphs.dart';
import '../ascii_pulse.dart';
import '../ascii_words.dart';
import 'ascii_scene.dart';

/// Full screen, scene three: the words of the song.
///
/// The lyric lines being sung (the title when there are none) are set in
/// characters and can be read at once: they are in their places within a fifth
/// of a second and never leave them. The movement is laid over that: more
/// characters fly in and lock onto the words, and a kick knocks the ones at one
/// spot loose, wider the louder the song, until they spring back.
///
/// Lines that go by quickly are shown together and stand still, the sung one
/// brightest (see [LyricBlocks]). The next line waits below, faint.
class WordsScene extends AsciiScene {
  WordsScene({required super.maxCells});

  /// The cover's two colours: the words run from one into the other.
  int _tint = 0xFFFFFF, _tint2 = 0xFFFFFF;
  static const int _shades = 16;
  final Int32List _inks = Int32List(_shades);

  @override
  void setCover(AsciiCover? cover, {required bool animate}) {
    if (cover == null) return;
    _tint = cover.accents.$1;
    _tint2 = cover.accents.$2;
  }

  AsciiWords _words = const AsciiWords(['']);
  _Line? _now, _gone;
  int _kicks = 0;
  GlyphBatch _batch = GlyphBatch(1);
  AsciiGrid _dust = const AsciiGrid(1, 1, 1, 1);
  GlyphBatch _dustBatch = GlyphBatch(1);

  AsciiWords get words => _words;

  /// How many rows of type the words take, the next line counted as one.
  @visibleForTesting
  int get rows => _now?.textLines.length ?? 0;

  /// How much of the words can be read where they belong (0..1), whatever
  /// flies about.
  double get legible => _now?.settled ?? 0;

  /// How far the letters are from their places, on average (logical px).
  double get disorder => _now?.disorder ?? 0;

  @override
  bool get busy => _gone != null || _hushing || (_now?.busy ?? false);

  @override
  void layout() {
    if (size.isEmpty) return;
    _dust = AsciiGrid.fit(size, cellW: (size.shortestSide / 48).clamp(8.0, 14.0), maxCells: maxCells ~/ 2, dpr: dpr);
    useAtlas(_dust.cellW, _dust.cellH);
    _dustBatch = GlyphBatch(_dust.length);
    _hush = Float32List(_dust.length)..fillRange(0, _dust.length, 1);
    _hushTo = Float32List(_dust.length);
    _grain = Float32List.fromList([for (var i = 0; i < _dust.length; i++) hash01(i * 31 + 1)]);
    _gone?.dispose();
    _gone = null;
    _now?.dispose();
    _now = _words.sung.isEmpty ? null : _make(_words);
    _hushAround(_now, at: 1);
  }

  _Line _make(AsciiWords words) {
    final line = _Line.set(words, size, dpr, maxCells);
    // Each character may be in two places: at home, and knocked loose.
    if (_batch.capacity < line.count * 2) _batch = GlyphBatch(line.count * 2);
    return line;
  }

  @override
  void setWords(AsciiWords words, {required bool animate}) {
    if (words == _words) return;
    final same = words.sameBlock(_words);
    _words = words;
    if (size.isEmpty) return;
    if (same && _now != null) {
      _now!.sing(words, animate: animate);
      return;
    }
    _gone?.dispose();
    _gone = null;
    final old = _now;
    if (animate) {
      _gone = old?..leave();
    } else {
      old?.dispose();
    }
    _now = words.sung.isEmpty ? null : _make(words);
    if (animate) _now?.arrive();
    _hushAround(_now, at: animate ? null : 1);
  }

  /// How strong the characters behind are, cell by cell: fainter close to the
  /// words, along the lines of text themselves, and full a little way off.
  Float32List _hush = Float32List(1), _hushTo = Float32List(1);
  bool _hushing = false;

  /// Per cell behind: how much ink it may hold. Over [_bare] it stays empty.
  Float32List _grain = Float32List(1);
  static const double _bare = 0.6;

  /// The background's strength round the words, row by row.
  @visibleForTesting
  (int cols, Float32List strength) get hush => (_dust.cols, _hushTo);

  void _hushAround(_Line? line, {double? at}) {
    final cols = _dust.cols, reach = _dust.cellH * 3.2;
    for (var i = 0; i < _hushTo.length; i++) {
      final x = (i % cols + 0.5) * _dust.cellW, y = (i ~/ cols + 0.5) * _dust.cellH;
      var nearest = double.infinity;
      for (final r in line?.textLines ?? const <Rect>[]) {
        final dx = math.max(0.0, math.max(r.left - x, x - r.right)), dy = math.max(0.0, math.max(r.top - y, y - r.bottom));
        nearest = math.min(nearest, dx * dx + dy * dy);
      }
      _hushTo[i] = 0.4 + 0.6 * smooth01(math.sqrt(nearest) / reach);
    }
    _hushing = at == null;
    if (at != null) _hush.setAll(0, _hushTo);
  }

  @override
  void step(AsciiPulse p, double dt) {
    final hit = p.kicks != _kicks;
    _kicks = p.kicks;
    if (_hushing) {
      final k = 1 - math.exp(-dt * 8);
      var far = 0.0;
      for (var i = 0; i < _hush.length; i++) {
        final d = _hushTo[i] - _hush[i];
        _hush[i] += d * k;
        if (d.abs() > far) far = d.abs();
      }
      _hushing = far > 0.004;
    }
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
    // The words keep some white, so they stay the brightest thing here.
    for (var i = 0; i < _shades; i++) {
      _inks[i] = blendInk(0xFFFFFF, blendInk(_tint, _tint2, smooth01(i / (_shades - 1))), 0.78 - 0.3 * p.kick);
    }
    for (var i = 0; i < 2; i++) {
      final line = i == 0 ? _gone : _now;
      if (line == null) continue;
      line
        ..paintNext(canvas)
        ..paintOutline(canvas, _inks[_shades ~/ 2]);
      _batch.clear();
      line.fill(_batch, p, _inks);
      _batch.draw(canvas, line.sheet);
    }
  }

  /// Loose characters drifting behind the words and between them: slow clouds,
  /// thicker where the sound is (low notes at the bottom, high notes at the
  /// top), and a ring of light running out through them on every kick.
  void _paintDust(Canvas canvas, AsciiPulse p) {
    final atlas = this.atlas;
    if (atlas == null) return;
    final cols = _dust.cols, rows = _dust.rows;
    final t = p.time, side = size.longestSide;
    final colour = p.kick < 0.05 ? 1.0 : 1 - 0.3 * p.kick, narrow = 1 / (side * 0.07);
    var waves = 0;
    for (final r in p.ripples) {
      if (!r.alive || r.fade < 0.03 || waves == _waveX.length) continue;
      final radius = r.radius * side, width = side * 0.07;
      _waveX[waves] = r.x * size.width;
      _waveY[waves] = r.y * size.height;
      _waveR[waves] = radius;
      _waveIn[waves] = radius <= width ? -1 : (radius - width) * (radius - width);
      _waveOut[waves] = (radius + width) * (radius + width);
      _waveInk[waves++] = r.fade;
    }
    _dustBatch.clear();
    for (var r = 0; r < rows; r++) {
      final y = (r + 0.5) * _dust.cellH;
      final band = p.bandAt(1 - (r + 0.5) / rows);
      final cut = 0.10 - band * 0.45;
      // The rings that cross this row at all.
      var near = 0;
      for (var k = 0; k < waves; k++) {
        final dy = y - _waveY[k];
        if (dy * dy > _waveOut[k]) continue;
        _rowWave[near] = k;
        _rowDy[near++] = dy * dy;
      }
      // `noise2d` along a row, reading its corners once per nine or so cells.
      final ny = r * 0.21 - t * 0.12, iy = ny.floor(), fy = ny - iy, uy = fy * fy * (3 - 2 * fy);
      double corner(int ix) {
        final a = hash01(ix * 73856093 ^ iy * 19349663);
        return a + (hash01(ix * 73856093 ^ (iy + 1) * 19349663) - a) * uy;
      }

      var ix = (t * 0.35).floor();
      var left = corner(ix), right = corner(ix + 1);
      for (var c = 0; c < cols; c++) {
        final nx = c * 0.11 + t * 0.35;
        if (nx >= ix + 1) {
          ix++;
          left = right;
          right = corner(ix + 1);
        }
        final i = r * cols + c;
        final grain = _grain[i];
        if (grain > _bare) continue;
        final x = (c + 0.5) * _dust.cellW;
        final fx = nx - ix;
        final v = (left + (right - left) * fx * fx * (3 - 2 * fx)) * 2 - 1;
        var wave = 0.0;
        for (var k = 0; k < near; k++) {
          final w = _rowWave[k];
          final dx = x - _waveX[w], d2 = dx * dx + _rowDy[k];
          if (d2 > _waveOut[w] || d2 < _waveIn[w]) continue;
          final q = 1 - (math.sqrt(d2) - _waveR[w]).abs() * narrow;
          if (q > 0) wave += q * _waveInk[w];
        }
        if (v < cut - wave * 0.5) continue;
        var tone = (v - cut) * 0.5 * (0.5 + grain) + wave * 0.32;
        if (tone < 0.05) continue;
        if (tone > 0.62) tone = 0.62;
        _dustBatch.add(atlas, glyphForTone(tone, i), x, y, unit, inkOf((0.14 + tone * 0.5) * _hush[i], _tint, colour));
      }
    }
    _dustBatch.draw(canvas, atlas.image);
  }

  final Float64List _waveX = Float64List(5), _waveY = Float64List(5), _waveR = Float64List(5);
  final Float64List _waveIn = Float64List(5), _waveOut = Float64List(5), _waveInk = Float64List(5);
  final Int32List _rowWave = Int32List(5);
  final Float64List _rowDy = Float64List(5);

  @override
  void dispose() {
    _now?.dispose();
    _gone?.dispose();
    _now = _gone = null;
    super.dispose();
  }
}

/// One block of words cut into small tiles, each a character of the texture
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

  /// Where the lines of text run on the screen, without the space around them.
  final List<Rect> textLines;

  /// Which of the block's lines each tile belongs to, how bright each of those
  /// is, and which are being sung.
  final Uint8List _of;
  final List<double> _foot;
  final Float32List _light;
  int _from, _to;

  /// The line after this block, and where it goes.
  final TextPainter? _next;
  final Offset _nextAt;

  /// Gone too soon for a show: it only fades in, and out.
  final bool calm;

  /// How long the entrance may take, as a share of the full one.
  final double _pace;

  /// Which of the inks across the line each tile takes.
  late final Uint8List _shade = Uint8List.fromList([
    for (final x in homeX)
      bounds.width <= 0
          ? 0
          : ((x - bounds.left) / bounds.width * (WordsScene._shades - 1)).toInt().clamp(0, WordsScene._shades - 1),
  ]);
  double age = 9;
  double disorder = 0;
  bool _shifting = false;
  bool leaving = false;
  int _strikes = 0;

  double get _leaveTime => calm ? 0.18 : 0.45;

  /// Strength of a line that is not being sung, and of the characters that
  /// stay in place while others are loose.
  static const double _waiting = 0.42, _home = 0.8;

  /// The share of the characters that fly in and blow away: enough to be
  /// seen, too few to hide the words.
  static const double _flyers = 0.34;

  /// How far the words are there to be read.
  double get settled => leaving ? 0 : smooth01(age / 0.2);

  bool get busy => age < 0.25 || disorder > 0.25 || _shifting;
  static const int _variants = 2;
  static const double _tight = 0.76;

  _Line._(this.sheet, this.count, this.bounds, this.tileW, this.tileH, this.unit, this.homeX, this.homeY, this.srcX,
      this.srcY, this.rand, this.delay, this.sheetRows, this.textLines, this._of, this._foot, AsciiWords words, this._next, this._nextAt)
      : variants = _variants,
        calm = words.seconds < LyricBlocks.quick,
        _pace = (words.seconds / 4).clamp(0.4, 1.0),
        _from = words.from,
        _to = words.to,
        _light = Float32List.fromList([
          for (var i = 0; i < words.lines.length; i++) i >= words.from && i <= words.to ? 1 : _waiting,
        ]),
        dx = Float32List(count),
        dy = Float32List(count),
        vx = Float32List(count),
        vy = Float32List(count);

  bool get spent => leaving && age > _leaveTime;

  factory _Line.set(AsciiWords block, Size size, double dpr, int maxTiles) {
    // The largest type that keeps the words in the middle of the screen.
    final words = block.lines.join('\n');
    // Indic and other tall scripts stack marks where Latin has none.
    final tall = words.contains(RegExp(r'[\u0900-\u0DFF\u0E00-\u0FFF]'));
    final height = tall ? 1.28 : 1.08;
    // How far ink reaches from the baseline: no tiles beyond it.
    final up = tall ? 1.2 : 0.96, down = tall ? 0.5 : 0.26;
    final maxW = size.width * 0.88, maxH = size.height * (block.next == null ? 0.62 : 0.54);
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
            height: height,
            letterSpacing: trackingFor(font),
            color: const Color(0xFFFFFFFF),
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: 6,
      )..layout(maxWidth: maxW);
      if ((!tp.didExceedMaxLines && tp.height <= maxH && _keepsWords(tp, words)) || font < 18) break;
      tp.dispose();
      font *= 0.9;
    }

    // Marks above and below the letters reach out of the line's own box.
    final pad = font * 0.3;
    final box = Size(tp.width, tp.height + pad * 2);
    var cell = (font * 0.08).clamp(3.2, 12.0);
    // Rows closer than a line of type, as capitals need no room below: the
    // letters' thin strokes would fall into the gaps.
    final loose = AsciiGrid.fit(box, cellW: cell, maxCells: (maxTiles * _tight).floor(), dpr: dpr);
    cell = loose.cellW;
    final tw = (cell * dpr).round(), th = (loose.cellH * dpr * _tight).round();
    final grid = AsciiGrid(loose.cols, (box.height * dpr / th).ceil(), cell, th / dpr);
    final atlas = GlyphAtlas(tw, (loose.cellH * dpr).round());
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
      tp.paint(canvas, Offset(0, pad));
      canvas
        ..restore()
        ..restore()
        ..restore();
    }
    // Last, the letters' outline, a hair wide: their shape, with nothing in it.
    final outline = TextPainter(
      text: TextSpan(
        text: words,
        style: TextStyle(
          fontFamily: 'InterDisplay',
          fontWeight: FontWeight.w800,
          fontSize: font,
          height: height,
          letterSpacing: trackingFor(font),
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = (font * 0.018).clamp(0.7, 1.6)
            ..color = const Color(0xFFFFFFFF),
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 6,
    )..layout(maxWidth: maxW);
    canvas
      ..translate(0, (_variants * h).toDouble())
      ..scale(dpr);
    outline.paint(canvas, Offset((box.width - outline.width) / 2, pad));
    outline.dispose();
    final picture = rec.endRecording();
    final sheet = picture.toImageSync(w, h * (_variants + 1));
    picture.dispose();
    atlas.dispose();

    // Only the tiles that a line of text passes through.
    final lines = tp.computeLineMetrics();
    TextPainter? next;
    if (block.next != null) {
      next = TextPainter(
        text: TextSpan(
          text: block.next,
          style: TextStyle(
            fontFamily: 'InterDisplay',
            fontWeight: FontWeight.w600,
            fontSize: math.min(font * 0.32, size.width * 0.05).clamp(15.0, 28.0),
            height: 1.25,
            color: const Color(0x73FFFFFF),
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: size.width * 0.8);
    }
    final gap = next == null ? 0.0 : math.max(14.0, font * 0.3) - pad, under = next == null ? 0.0 : next.height + gap;
    // In the middle, or as far up as keeps the next line clear of the controls.
    final top = math.min((size.height - box.height - under) / 2, size.height - 184 - box.height - under);
    final origin = Offset((size.width - box.width) / 2, next == null ? (size.height - box.height) / 2 : math.max(0, top));
    // Which rows of the page each line of the block takes.
    final foot = <double>[];
    for (var k = 0, at = 0; k < block.lines.length; k++) {
      final boxes = tp.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at += block.lines[k].length),
          boxHeightStyle: ui.BoxHeightStyle.max);
      foot.add(boxes.isEmpty ? (foot.isEmpty ? 0 : foot.last) : boxes.map((b) => b.bottom).reduce(math.max) + pad);
      at++;
    }
    final keep = <int>[];
    for (var i = 0; i < grid.length; i++) {
      final x = (i % grid.cols) * grid.cellW, y = (i ~/ grid.cols) * grid.cellH;
      for (final l in lines) {
        final slack = font * 0.05;
        if (x + grid.cellW < l.left - slack || x > l.left + l.width + slack) continue;
        if (y + grid.cellH < pad + l.baseline - font * up || y > pad + l.baseline + font * down) continue;
        keep.add(i);
        break;
      }
    }
    final n = keep.length;
    final hx = Float32List(n), hy = Float32List(n), sx = Float32List(n), sy = Float32List(n);
    final rand = Float32List(n), delay = Float32List(n);
    final of = Uint8List(n);
    for (var k = 0; k < n; k++) {
      final c = keep[k] % grid.cols, r = keep[k] ~/ grid.cols;
      hx[k] = origin.dx + (c + 0.5) * grid.cellW;
      hy[k] = origin.dy + (r + 0.5) * grid.cellH;
      sx[k] = (c * tw).toDouble();
      sy[k] = (r * th).toDouble();
      var line = 0;
      while (line < foot.length - 1 && (r + 0.5) * grid.cellH > foot[line]) {
        line++;
      }
      of[k] = line;
      rand[k] = hash01(keep[k] * 41 + 9);
      delay[k] = (c / grid.cols) * 0.30 + (r / grid.rows) * 0.12 + rand[k] * 0.10;
    }
    final textLines = [
      for (final l in lines)
        Rect.fromLTRB(l.left, pad + l.baseline - font * 0.76, l.left + l.width, pad + l.baseline + font * 0.2).shift(origin),
      if (next != null)
        Rect.fromCenter(
            center: Offset(size.width / 2, origin.dy + box.height + gap + next.height / 2), width: next.width, height: next.height),
    ];
    final nextAt = next == null ? Offset.zero : Offset((size.width - next.width) / 2, origin.dy + box.height + gap);
    tp.dispose();
    return _Line._(sheet, n, origin & box, tw, th, 1 / dpr, hx, hy, sx, sy, rand, delay, h, textLines, of, foot, block, next, nextAt);
  }

  /// Whether every word stands whole on one line. Asked of the layout itself: a
  /// word measured alone can seem to fit and still be broken, as in Tamil.
  static bool _keepsWords(TextPainter tp, String words) {
    for (final w in RegExp(r'\S+').allMatches(words)) {
      if (tp.getLineBoundary(TextPosition(offset: w.start)).end < w.end) return false;
    }
    return true;
  }

  /// The sung line moves on within the block.
  void sing(AsciiWords words, {required bool animate}) {
    _from = words.from;
    _to = words.to;
    _shifting = animate;
    if (!animate) {
      for (var i = 0; i < _light.length; i++) {
        _light[i] = i >= _from && i <= _to ? 1 : _waiting;
      }
    }
  }

  /// Fades the words in at once; unless it is [calm], sends out the tiles
  /// that will fly in and lock onto them.
  void arrive() {
    age = 0;
    if (calm) return;
    final reach = math.max(bounds.width, bounds.height);
    for (var i = 0; i < count; i++) {
      if (rand[i] > _flyers) continue;
      final a = rand[i] / _flyers * math.pi * 2, far = reach * _pace * (0.12 + 0.36 * hash01(i * 13 + 77));
      dx[i] = math.cos(a) * far;
      dy[i] = math.sin(a) * far * 0.8;
      delay[i] *= _pace;
    }
    disorder = reach;
  }

  /// Makes way: the words go at once, a few of their characters blow off.
  void leave() {
    leaving = true;
    age = 0;
    if (calm) return;
    for (var i = 0; i < count; i++) {
      if (rand[i] > _flyers) continue;
      final fx = homeX[i] - bounds.center.dx, fy = homeY[i] - bounds.center.dy;
      vx[i] += fx * 1.6 + (rand[i] / _flyers - 0.5) * 260;
      vy[i] += fy * 2.6 + (hash01(i * 3 + 1) - 0.62) * 300;
    }
  }

  void step(double dt, {required double kick}) {
    age += dt;
    if (_shifting) {
      _shifting = false;
      final k = 1 - math.exp(-dt * 18);
      for (var i = 0; i < _light.length; i++) {
        final d = (i >= _from && i <= _to ? 1 : _waiting) - _light[i];
        _light[i] += d * k;
        if (d.abs() > 0.01) _shifting = true;
      }
    }
    if (calm) kick *= 0.25;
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
    if (disorder == 0 && kick <= 0 && !leaving) return;
    var sum = 0.0;
    final drag = math.exp(-dt * (leaving ? 1.6 : 15));
    for (var i = 0; i < count; i++) {
      if (dx[i] == 0 && dy[i] == 0 && vx[i] == 0 && vy[i] == 0) continue;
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
      vx.fillRange(0, count, 0);
      vy.fillRange(0, count, 0);
      disorder = 0;
    }
  }

  /// The next line, plain and faint.
  void paintNext(Canvas canvas) {
    final next = _next, a = settled;
    if (next == null || a <= 0) return;
    if (a < 1) {
      canvas.saveLayer(_nextAt & next.size, Paint()..color = Color.fromRGBO(255, 255, 255, a));
    }
    next.paint(canvas, _nextAt);
    if (a < 1) canvas.restore();
  }

  late final Int32List _still = Int32List(_light.length * WordsScene._shades);

  /// The letters' outline, in place whatever the characters do.
  void paintOutline(Canvas canvas, int ink) {
    final a = leaving ? 1 - smooth01(age / 0.14) : settled;
    if (a <= 0.01) return;
    final w = sheet.width.toDouble();
    for (var k = 0; k < _light.length; k++) {
      final top = k == 0 ? 0.0 : _foot[k - 1] / unit, bottom = k == _light.length - 1 ? sheetRows.toDouble() : _foot[k] / unit;
      if (bottom <= top) continue;
      canvas.drawImageRect(
        sheet,
        Rect.fromLTRB(0, sheetRows * variants + top, w, sheetRows * variants + bottom),
        Rect.fromLTRB(bounds.left, bounds.top + top * unit, bounds.left + w * unit, bounds.top + bottom * unit),
        Paint()
          ..filterQuality = FilterQuality.low
          ..colorFilter = ColorFilter.mode(Color(inkOf(0.6 * a * _light[k], ink, 1)), BlendMode.modulate),
      );
    }
  }

  void fill(GlyphBatch batch, AsciiPulse p, Int32List inks) {
    final gone = leaving ? 1 - smooth01(age / _leaveTime) : 1.0;
    // Out of the way before the next words are there.
    final home = leaving ? 1 - smooth01(age / 0.14) : settled;
    final near = bounds.shortestSide * 0.9;
    final tick = (p.time * 9).floor();
    final flicker = 0.10 * p.energy + p.treble * 0.5 * p.energy;
    final light = 0.80 + 0.20 * math.min(1.0, p.level + p.kick * 0.5) * p.energy;
    final w = tileW.toDouble(), h = tileH.toDouble();
    // What a character in its place is drawn with, per line and shade.
    final shades = inks.length;
    for (var k = 0; k < _light.length; k++) {
      for (var j = 0; j < shades; j++) {
        _still[k * shades + j] = inkOf(light * _light[k] * home, inks[j], 1);
      }
    }
    final stillThere = home > 0.01;
    for (var i = 0; i < count; i++) {
      final v = rand[i] < flicker ? (tick + (rand[i] * 100).floor()) % variants : 0;
      final top = srcY[i] + v * sheetRows;
      final ox = dx[i], oy = dy[i], off = ox.abs() + oy.abs();
      if (off < 0.5) {
        if (stillThere) batch.addRect(srcX[i], top, w, h, homeX[i], homeY[i], unit, 0, _still[_of[i] * shades + _shade[i]]);
        continue;
      }
      final ink = inks[_shade[i]], strength = light * _light[_of[i]];
      // Away from its place: one stays there to be read, and gives up its
      // strength to the loose one as that comes home.
      final loose = off / near, back = off < 6 ? 1 - off / 6 : 0.0;
      final stays = strength * home * (_home + (1 - _home) * back);
      if (stays > 0.01) batch.addRect(srcX[i], top, w, h, homeX[i], homeY[i], unit, 0, inkOf(stays, ink, 1));
      var alpha = strength * gone * (1 - back) * (leaving ? 0.5 : 1) * (loose > 0.6 ? 0.3 : 0.75 - loose * 0.75);
      if (!leaving && age < 1.4) alpha *= smooth01((age - delay[i]) / 0.15);
      if (alpha <= 0.01) continue;
      final turn = (rand[i] - 0.5) * math.min(2.6, loose * 5);
      batch.addRect(srcX[i], top, w, h, homeX[i] + ox, homeY[i] + oy, math.cos(turn) * unit, math.sin(turn) * unit,
          inkOf(alpha, ink, 1));
    }
  }

  void dispose() {
    sheet.dispose();
    _next?.dispose();
  }
}
