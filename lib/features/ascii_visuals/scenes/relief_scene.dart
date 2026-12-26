import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../../../widgets/instruments/instrument_canvas.dart' show hash01;
import '../ascii_cover.dart';
import '../ascii_glyphs.dart';
import '../ascii_pulse.dart';
import 'ascii_scene.dart';

/// Full screen, scene one: the cover as a landscape.
///
/// Every character stands as high as its spot on the cover is bright. In a
/// quiet passage the sheet lies flat and faces you, so it is simply the
/// cover; as the song gets loud it tips back, turns, and its peaks rise with
/// the bass. A kick travels through it as a swell in the ground. Past the
/// cover's edge the characters thin out into the dark.
class ReliefScene extends AsciiScene {
  ReliefScene({required super.maxCells});

  static const double _morphTime = 1.5;

  /// How far past the cover the loose characters reach, in cover sides.
  double _padX = 0, _padY = 0;
  int _cols = 1, _rows = 1;
  GlyphBatch _batch = GlyphBatch(1);
  Float32List _rand = Float32List(1);

  /// Per column: how high full brightness stands, with the spectrum's share
  /// (low notes left, high notes right).
  Float32List _lift = Float32List(1);

  /// The waves still running, read once per frame.
  static const int _maxWaves = 8;
  final Float64List _wx = Float64List(_maxWaves), _wy = Float64List(_maxWaves), _wr = Float64List(_maxWaves);
  final Float64List _wf = Float64List(_maxWaves), _in = Float64List(_maxWaves), _out = Float64List(_maxWaves);
  AsciiCover? _cover;
  CoverCells? _from, _to;
  double _morph = 1;
  double _tip = 0; // 0 facing you .. 1 tipped back
  double _cellW = 8;

  double get tip => _tip;
  double get morph => _morph;
  int get cells => _cols * _rows;

  @override
  bool get busy => _morph < 1 || _tip > 0.02;

  @override
  void layout() {
    if (size.isEmpty) return;
    final side = _side;
    _padX = math.max(0.12, (size.width / side - 1) / 2 * 0.85);
    _padY = math.max(0.12, (size.height / side - 1) / 2 * 0.8);
    final area = Size(side * (1 + 2 * _padX), side * (1 + 2 * _padY));
    final grid = AsciiGrid.fit(area, cellW: (side / 112).clamp(3.4, 8.5), maxCells: maxCells, dpr: dpr);
    _cols = grid.cols;
    _rows = grid.rows;
    _cellW = grid.cellW;
    // Characters near you are drawn larger than their cell.
    useAtlas(grid.cellW * 1.25, grid.cellH * 1.25);
    _batch = GlyphBatch(grid.length);
    _lift = Float32List(_cols);
    _rand = Float32List(grid.length);
    for (var i = 0; i < grid.length; i++) {
      _rand[i] = hash01(i * 19 + 7);
    }
    _from = null;
    _to = _read(_cover);
    _morph = 1;
  }

  double get _side => math.min(size.width * 0.94, size.height * 0.86);

  CoverCells? _read(AsciiCover? cover) {
    if (cover == null || size.isEmpty) return null;
    final cells = CoverCells.read(cover, _cols, _rows,
        left: -_padX, top: -_padY, width: 1 + 2 * _padX, height: 1 + 2 * _padY);
    for (var r = 0; r < _rows; r++) {
      final v = (r + 0.5) / _rows * (1 + 2 * _padY) - _padY;
      for (var c = 0; c < _cols; c++) {
        final u = (c + 0.5) / _cols * (1 + 2 * _padX) - _padX;
        final out = math.max(math.max(-u, u - 1), math.max(-v, v - 1));
        if (out <= 0) continue;
        final i = r * _cols + c;
        cells.edge[i] = EdgeDir.none;
        // Fewer and fainter the further out.
        final keep = math.exp(-out * 9);
        cells.tone[i] = _rand[i] < keep ? cells.tone[i] * (0.25 + 0.5 * keep) : 0;
      }
    }
    return cells;
  }

  @override
  void setCover(AsciiCover? cover, {required bool animate}) {
    if (cover == null || cover.key == _cover?.key) return;
    _cover = cover;
    final next = _read(cover);
    _from = animate ? _to : null;
    _morph = animate && next != null ? 0 : 1;
    _to = next;
  }

  @override
  void step(AsciiPulse pulse, double dt) {
    if (_morph < 1) {
      _morph = math.min(1, _morph + dt / _morphTime);
      if (_morph == 1) _from = null;
    }
    final want = pulse.energy * smooth01((pulse.swell - 0.16) / 0.42);
    _tip += (want - _tip) * (1 - math.exp(-dt * 1.7));
    if (pulse.settled && _tip < 0.02) _tip = 0;
  }

  @override
  void paint(Canvas canvas, AsciiPulse p) {
    final to = _to, atlas = this.atlas;
    if (to == null || atlas == null) return;
    final from = _from;
    final side = _side, e = p.energy, time = p.time;
    final spanX = 1 + 2 * _padX, spanY = 1 + 2 * _padY;

    final pitch = _tip * 0.68 + e * 0.05 * math.sin(time * 0.5);
    final yaw = math.sin(time * 0.31) * (0.10 * e + 0.30 * _tip);
    final cp = math.cos(pitch), sp = math.sin(pitch), cy = math.cos(yaw), sy = math.sin(yaw);
    const eye = 2.3;
    final height = 0.05 * e + _tip * (0.10 + 0.14 * p.bass) + p.kick * 0.04;
    final midX = size.width / 2, midY = size.height / 2 + _tip * side * 0.05;
    final flicker = e * p.treble * 0.5;
    final tick = (time * 10).floor();
    final base = _cellW * dpr / atlas.cellW * unit * 1.12;

    final hue = 1 - 0.2 * p.kick;
    const breadth = 0.12;
    var waves = 0;
    for (final w in p.ripples) {
      final fade = w.fade;
      if (fade < 0.02) continue;
      final inner = w.radius - breadth, outer = w.radius + breadth;
      _wx[waves] = w.x;
      _wy[waves] = w.y;
      _wr[waves] = w.radius;
      _in[waves] = inner <= 0 ? -1 : inner * inner;
      _out[waves] = outer * outer;
      _wf[waves++] = fade;
    }
    for (var c = 0; c < _cols; c++) {
      final u = (c + 0.5) / _cols * spanX - _padX;
      _lift[c] = height + p.bandAt(u.clamp(0.0, 1.0)) * _tip * 0.09;
    }
    _batch.clear();
    for (var r = 0; r < _rows; r++) {
      final v0 = (r + 0.5) / _rows * spanY - _padY;
      for (var c = 0; c < _cols; c++) {
        final i = r * _cols + c;
        var tone = to.tone[i];
        var edge = to.edge[i];
        var toss = 0.0;
        if (_morph < 1) {
          // The old sheet is thrown up and comes down as the new one, in a
          // sweep from left to right.
          final start = (c / _cols) * 0.5 + _rand[i] * 0.14;
          final k = ((_morph - start) / 0.36).clamp(0.0, 1.0);
          final old = from == null ? 0.0 : from.tone[i];
          tone = old + (tone - old) * k;
          if (k < 0.5) edge = from == null ? 0 : from.edge[i];
          toss = math.sin(k * math.pi) * (0.18 + 0.3 * _rand[i]);
        }
        if (tone < 0.03 && toss == 0) continue;
        final u0 = (c + 0.5) / _cols * spanX - _padX;

        var swell = 0.0, crest = 0.0;
        for (var j = 0; j < waves; j++) {
          final dx = u0 - _wx[j], dy = v0 - _wy[j];
          final d2 = dx * dx + dy * dy;
          if (d2 > _out[j] || d2 < _in[j]) continue;
          final q = smooth01(1 - (math.sqrt(d2) - _wr[j]).abs() / breadth) * _wf[j];
          swell += q * 0.13;
          crest += q;
        }
        final x = u0 - 0.5, y = v0 - 0.5;
        final z = tone * _lift[c] + swell + toss;

        final x1 = x * cy + z * sy, z1 = z * cy - x * sy;
        final y2 = y * cp - z1 * sp, z2 = y * sp + z1 * cp;
        final k = eye / (eye - z2);
        if (k <= 0 || k > 6) continue;
        final px = midX + x1 * k * side, py = midY + y2 * k * side;
        if (px < -20 || py < -20 || px > size.width + 20 || py > size.height + 20) continue;

        var shade = tone + e * (p.level - 0.3) * 0.22 * tone + crest * 0.4 + toss * 0.4;
        if (shade > 1) shade = 1;
        var swap = 0;
        if (toss > 0.05 || (_rand[i] < flicker && hash01(i + tick * 6151) < 0.5)) swap = 1 + ((tick + i) & 1);
        final glyph = edge != EdgeDir.none && toss < 0.05 && _tip < 0.35 && crest < 0.3
            ? glyphForEdge(edge)
            : glyphForTone(shade, swap);
        // Far characters are dimmer; a wave's crest flashes towards white.
        final far = (0.92 + (k - 1) * 2.2).clamp(0.3, 1.0);
        final colour = hue - crest * 0.6;
        _batch.add(atlas, glyph, px, py, base * k,
            inkOf((0.2 + shade * 0.8) * far, to.rgb[i], colour));
      }
    }
    _batch.draw(canvas, atlas.image);
  }
}
