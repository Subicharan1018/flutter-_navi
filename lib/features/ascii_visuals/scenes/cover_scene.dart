import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../../../widgets/instruments/instrument_canvas.dart' show hash01;
import '../ascii_cover.dart';
import '../ascii_glyphs.dart';
import '../ascii_pulse.dart';
import 'ascii_scene.dart';

/// How the flat cover ends at the head and foot of full-bleed art.
class CoverEdges {
  /// This many logical pixels at the top lie under the phone's status bar:
  /// the characters are nearly still and faint there, so the clock reads.
  final double calmTop;

  /// Where the foot starts dissolving into whatever is behind it (0..1 of the
  /// height); 1 keeps it whole. At the very bottom nothing is left, so there
  /// is no edge and no colour to match.
  final double fadeFrom;

  /// How much further down than the characters the picture they stand for
  /// goes, so that the two line up.
  final double overhang;

  const CoverEdges({this.calmTop = 0, this.fadeFrom = 1, this.overhang = 0});

  static const none = CoverEdges();

  /// Ink left under the status bar.
  static const double calmInk = 0.12;

  /// How far below the status bar the characters are at full strength.
  static const double calmRamp = 52;

  double foot(double y, double height) =>
      fadeFrom >= 1 ? 1 : 1 - smooth01((y / height - fadeFrom) / (1 - fadeFrom));

  double ink(double y, double height) =>
      foot(y, height) * (calmTop <= 0 ? 1 : calmInk + (1 - calmInk) * smooth01((y - calmTop) / calmRamp));

  @override
  bool operator ==(Object other) =>
      other is CoverEdges && other.calmTop == calmTop && other.fadeFrom == fadeFrom && other.overhang == overhang;
  @override
  int get hashCode => Object.hash(calmTop, fadeFrom, overhang);
}

/// The cover on Now Playing, flat and in place, redrawn in characters in its
/// own colours, on a black ground this scene paints itself.
///
/// - A kick drops a stone in it: a ring of characters is pushed outward,
///   thickens, and flashes towards white. The whole cover brightens a touch.
/// - Loud passages thicken every character; quiet ones thin them out.
/// - Treble makes characters in the fine detail swap for others of the same ink.
/// - The next song's cover spreads from the middle, each cell tumbling
///   through other characters on its way.
///
/// Characters only ever move by whole device pixels, so they stay sharp.
class CoverScene extends AsciiScene {
  CoverScene({required super.maxCells, this.cellWidth = 5});

  final double cellWidth;

  CoverEdges _edges = CoverEdges.none;
  CoverEdges get edges => _edges;
  set edges(CoverEdges v) {
    if (v == _edges) return;
    final moved = v.overhang != _edges.overhang;
    _edges = v;
    if (size.isEmpty) return;
    _layEdges();
    if (moved) _to = _read(_cover);
  }

  /// 0..1: how much of whatever is underneath has turned into characters,
  /// cell by cell from the middle out. Below 1 the ground is painted under
  /// the turned cells only.
  double reveal = 1;

  /// How far a finger has pulled the cover sideways, in logical pixels.
  double pull = 0;
  double _pull = 0;

  static const double _morphTime = 1.15;

  AsciiGrid _grid = const AsciiGrid(1, 1, 1, 1);
  GlyphBatch _batch = GlyphBatch(1);
  GlyphBatch? _cellsUnder;
  Float32List _rand = Float32List(1);

  /// When each cell turns during a change of cover (0..0.75).
  Float32List _turn = Float32List(1);

  /// The slow swell over the picture, split so a frame needs no sine per cell.
  Float32List _swellSin = Float32List(1), _swellCos = Float32List(1);

  /// Per row: strength of the characters, and of the ground under them.
  Float32List _rowInk = Float32List(1), _rowGround = Float32List(1);
  Paint _ground = Paint();

  AsciiCover? _cover;
  CoverCells? _from, _to;
  double _morph = 1;

  AsciiGrid get grid => _grid;
  double get morph => _morph;
  AsciiCover? get cover => _cover;

  @override
  bool get busy => _morph < 1 || (_pull - pull).abs() > 0.3;

  @override
  void layout() {
    if (size.isEmpty) return;
    _grid = AsciiGrid.fit(size, cellW: cellWidth, maxCells: maxCells, dpr: dpr);
    useAtlas(_grid.cellW, _grid.cellH);
    final n = _grid.length;
    _batch = GlyphBatch(n);
    _cellsUnder = null;
    _rand = Float32List(n);
    _turn = Float32List(n);
    _swellSin = Float32List(n);
    _swellCos = Float32List(n);
    for (var r = 0; r < _grid.rows; r++) {
      for (var c = 0; c < _grid.cols; c++) {
        final i = r * _grid.cols + c;
        _rand[i] = hash01(i * 13 + 5);
        final dx = (c + 0.5) / _grid.cols - 0.5, dy = (r + 0.5) / _grid.rows - 0.5;
        _turn[i] = math.sqrt(dx * dx + dy * dy) / 0.7072 * 0.55 + _rand[i] * 0.2;
        final phase = (c + 0.5) * _grid.cellW * 0.031 + (r + 0.5) * _grid.cellH * 0.019 + _rand[i] * 1.2;
        _swellSin[i] = math.sin(phase);
        _swellCos[i] = math.cos(phase);
      }
    }
    _layEdges();
    _from = null;
    _to = _read(_cover);
    _morph = 1;
  }

  void _layEdges() {
    final rows = _grid.rows, h = size.height;
    _rowInk = Float32List(rows);
    _rowGround = Float32List(rows);
    for (var r = 0; r < rows; r++) {
      final y = (r + 0.5) * _grid.cellH;
      _rowInk[r] = _edges.ink(y, h);
      _rowGround[r] = _edges.foot(y, h);
    }
    _ground = Paint()..color = const Color(0xFF000000);
    if (_edges.fadeFrom < 1) {
      const steps = 8;
      final stops = [for (var i = 0; i <= steps; i++) _edges.fadeFrom + (1 - _edges.fadeFrom) * i / steps];
      _ground.shader = Gradient.linear(Offset.zero, Offset(0, h),
          [for (final s in stops) Color.fromRGBO(0, 0, 0, _edges.foot(s * h, h))], stops);
    }
  }

  /// The cover fills the area the way the picture does (`BoxFit.cover`).
  CoverCells? _read(AsciiCover? cover) {
    if (cover == null || size.isEmpty) return null;
    // Measured over the grid, whose last cells may reach past the area.
    final gw = _grid.cols * _grid.cellW, gh = _grid.rows * _grid.cellH;
    final height = size.height + _edges.overhang;
    final side = math.max(size.width, height);
    return CoverCells.read(
      cover,
      _grid.cols,
      _grid.rows,
      left: (side - size.width) / 2 / side,
      top: (side - height) / 2 / side,
      width: gw / side,
      height: gh / side,
    );
  }

  @override
  void setCover(AsciiCover? cover, {required bool animate}) {
    if (cover == null || cover.key == _cover?.key) return;
    _cover = cover;
    final next = _read(cover);
    if (animate && next != null) {
      _from = _to;
      _morph = 0;
    } else {
      _from = null;
      _morph = 1;
    }
    _to = next;
  }

  @override
  void step(AsciiPulse pulse, double dt) {
    if (_morph < 1) {
      _morph = math.min(1, _morph + dt / _morphTime);
      if (_morph == 1) _from = null;
    }
    _pull += (pull - _pull) * (1 - math.exp(-dt * 14));
  }

  @override
  void paint(Canvas canvas, AsciiPulse p) {
    final whole = reveal >= 1;
    if (reveal <= 0) return;
    if (whole) {
      canvas.drawRect(Offset.zero & size, _ground);
      _cellsUnder = null;
    }
    final to = _to, atlas = this.atlas;
    if (to == null || atlas == null) return;
    final under = whole ? null : _cellsUnder ??= GlyphBatch(_grid.length);
    under?.clear();

    final from = _from;
    final cols = _grid.cols, rows = _grid.rows, cw = _grid.cellW, ch = _grid.cellH, px = unit;
    final w = size.width, h = size.height, side = math.max(w, h);
    final e = p.energy, time = p.time;
    final lift = e * (p.level - 0.34) * 0.34;
    final beat = p.kick * 0.16;
    final flicker = e * p.treble * 0.42 * 1.6;
    final tick = (time * 11).floor();
    final morphing = _morph < 1;
    final swellS = e * 0.045 * math.cos(time * 1.3), swellC = e * 0.045 * math.sin(time * 1.3);
    final colour = p.kick < 0.05 ? 1.0 : 1 - 0.2 * p.kick;

    // The waves still running, as squared inner and outer edges so most cells
    // are ruled out without a square root.
    var waves = 0;
    for (final r in p.ripples) {
      if (!r.alive || r.fade < 0.02) continue;
      final radius = r.radius * side, width = side * (0.055 + 0.05 * r.strength);
      _wx[waves] = r.x * w;
      _wy[waves] = r.y * h;
      _wr[waves] = radius;
      _ww[waves] = width;
      final inner = radius - width;
      _in[waves] = inner <= 0 ? -1 : inner * inner;
      _out[waves] = (radius + width) * (radius + width);
      _wf[waves++] = r.fade;
    }

    final toTone = to.tone, toEdge = to.edge, toRgb = to.rgb;
    _batch.clear();
    for (var r = 0; r < rows; r++) {
      final ink = _rowInk[r];
      if (ink < 0.02) continue; // dissolved: nothing left to see here
      final cy = (r + 0.5) * ch;
      // Bass moves the foot of the picture, treble the head: a slow sway of up
      // to half a cell, so the whole sheet looks alive between kicks.
      final band = p.bandAt(1 - (r + 0.5) / rows);
      final sway = e * (0.10 + band * 0.42) * cw * math.sin(time * 2.1 + r * 0.42);
      final lag = _pull == 0 ? 0.0 : _pull * (0.55 + 0.45 * math.sin(r * 1.7));
      final shift = ((sway + lag) * dpr).roundToDouble() * px;
      final rowLift = lift + e * (band - 0.35) * 0.14;
      final ground = (_rowGround[r] * 255).toInt();
      for (var c = 0; c < cols; c++) {
        final i = r * cols + c;
        final cx = (c + 0.5) * cw;
        final rand = _rand[i];
        var tone = toTone[i];
        var edge = toEdge[i];
        var rgb = toRgb[i];
        var swap = 0;
        var tumbling = false;
        var crest = 0.0;
        if (!whole) {
          // Each cell turns over quickly; which ones have, spreads outward.
          final k = (reveal * 0.87 - _turn[i]) / 0.12;
          if (k <= 0) continue;
          under!.add(atlas, GlyphAtlas.solid, cx, cy, px, (k >= 1 ? ground : (ground * k).toInt()) << 24);
          if (k < 1) {
            tumbling = true;
            crest = 1 - k;
            tone += (1 - k) * 0.4;
          }
        }
        if (morphing) {
          final k = ((_morph - _turn[i]) / 0.25).clamp(0.0, 1.0);
          if (k < 1) {
            final old = from == null ? 0.0 : from.tone[i];
            if (k <= 0) {
              tone = old;
              edge = from == null ? 0 : from.edge[i];
              rgb = from == null ? rgb : from.rgb[i];
            } else {
              tumbling = true;
              tone = old + (tone - old) * k + math.sin(k * math.pi) * 0.3;
            }
          }
        }

        var x = cx + shift, y = cy;
        for (var k = 0; k < waves; k++) {
          final dx = cx - _wx[k], dy = cy - _wy[k];
          final d2 = dx * dx + dy * dy;
          if (d2 > _out[k] || d2 < _in[k]) continue;
          final d = math.sqrt(d2) + 0.001;
          var q = 1 - (d - _wr[k]).abs() / _ww[k];
          if (q <= 0) continue;
          q = q * q * (3 - 2 * q) * _wf[k];
          crest += q;
          final push = q * cw * 2.1 / d * dpr;
          // Rounding, without the cost of `round` on a double.
          x += ((dx * push + 4096.5).toInt() - 4096) * px;
          y += ((dy * push + 4096.5).toInt() - 4096) * px;
        }
        if (crest > 1) crest = 1;

        final shape = tone;
        tone += (rowLift + beat * shape) * (0.35 + 0.65 * shape) + crest * (0.16 + 0.5 * shape);
        // A slow swell drifting over it, there even in a song with no beat.
        tone += _swellSin[i] * swellS - _swellCos[i] * swellC;
        if (tone < 0.045) continue;
        if (tone > 1) tone = 1;

        if (tumbling) {
          swap = (rand * 97 + (_morph + reveal) * 60).floor();
          tone = tone < 0.12 ? 0.12 : tone;
        } else if (rand < flicker && hash01(i + tick * 7919) < 0.5) {
          swap = 1 + ((tick + i) & 1);
        }
        final int glyph;
        if (edge != EdgeDir.none && !tumbling && crest < 0.3) {
          glyph = glyphForEdge(edge);
          if (tone < 0.5) tone = 0.5; // an outline is always legible
        } else {
          glyph = glyphForTone(tone, swap);
        }
        _batch.add(atlas, glyph, x, y, px, inkOf((0.3 + tone * 0.7) * ink, rgb, colour - crest * 0.7));
      }
    }
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    under?.draw(canvas, atlas.image);
    _batch.draw(canvas, atlas.image);
    canvas.restore();
  }

  static const int _maxWaves = 8;
  final Float64List _wx = Float64List(_maxWaves), _wy = Float64List(_maxWaves), _wr = Float64List(_maxWaves);
  final Float64List _ww = Float64List(_maxWaves), _wf = Float64List(_maxWaves);
  final Float64List _in = Float64List(_maxWaves), _out = Float64List(_maxWaves);
}
