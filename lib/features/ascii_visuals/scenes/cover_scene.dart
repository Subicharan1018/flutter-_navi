import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../../../widgets/instruments/instrument_canvas.dart' show hash01;
import '../ascii_cover.dart';
import '../ascii_glyphs.dart';
import '../ascii_pulse.dart';
import 'ascii_scene.dart';

/// The cover on Now Playing, flat and in place, redrawn in characters.
///
/// - A kick drops a stone in it: a ring of characters is pushed outward,
///   thickens, and for that moment shows the cover's own colour.
/// - Loud passages thicken every character; quiet ones thin them out.
/// - Treble makes characters in the fine detail swap for others of the same ink.
/// - The next song's cover spreads from the middle, each cell tumbling
///   through other characters on its way.
class CoverScene extends AsciiScene {
  CoverScene({required super.maxCells, this.cellWidth = 5});

  final double cellWidth;

  /// How far a finger has pulled the cover sideways, in logical pixels.
  double pull = 0;
  double _pull = 0;

  static const double _morphTime = 1.15;

  AsciiGrid _grid = const AsciiGrid(1, 1, 1, 1);
  GlyphBatch _batch = GlyphBatch(1);
  Float32List _rand = Float32List(1);
  Float32List _far = Float32List(1);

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
    _rand = Float32List(n);
    _far = Float32List(n);
    for (var r = 0; r < _grid.rows; r++) {
      for (var c = 0; c < _grid.cols; c++) {
        final i = r * _grid.cols + c;
        _rand[i] = hash01(i * 13 + 5);
        final dx = (c + 0.5) / _grid.cols - 0.5, dy = (r + 0.5) / _grid.rows - 0.5;
        _far[i] = math.sqrt(dx * dx + dy * dy) / 0.7072;
      }
    }
    _from = null;
    _to = _read(_cover);
    _morph = 1;
  }

  /// The cover fills the area the way the picture does (`BoxFit.cover`).
  CoverCells? _read(AsciiCover? cover) {
    if (cover == null || size.isEmpty) return null;
    // Measured over the grid, whose last cells may reach past the area.
    final gw = _grid.cols * _grid.cellW, gh = _grid.rows * _grid.cellH;
    final side = math.max(size.width, size.height);
    return CoverCells.read(
      cover,
      _grid.cols,
      _grid.rows,
      left: (side - size.width) / 2 / side,
      top: (side - size.height) / 2 / side,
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
    final to = _to, atlas = this.atlas;
    if (to == null || atlas == null) return;
    final from = _from;
    final cols = _grid.cols, rows = _grid.rows, cw = _grid.cellW, ch = _grid.cellH;
    final w = size.width, h = size.height, side = math.max(w, h);
    final e = p.energy, time = p.time;
    final lift = e * (p.level - 0.34) * 0.34;
    final beat = p.kick * 0.16;
    final flicker = e * p.treble * 0.42;
    final tick = (time * 11).floor();
    final morphing = _morph < 1;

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

    _batch.clear();
    for (var r = 0; r < rows; r++) {
      final cy = (r + 0.5) * ch;
      // Bass moves the foot of the picture, treble the head: a slow sway, a
      // fraction of a cell, so the whole sheet looks alive between kicks.
      final band = p.bandAt(1 - (r + 0.5) / rows);
      final sway = e * (0.10 + band * 0.42) * cw * math.sin(time * 2.1 + r * 0.42);
      final lag = _pull == 0 ? 0.0 : _pull * (0.55 + 0.45 * math.sin(r * 1.7));
      final rowLift = lift + e * (band - 0.35) * 0.14;
      for (var c = 0; c < cols; c++) {
        final i = r * cols + c;
        final cx = (c + 0.5) * cw;
        var tone = to.tone[i];
        var edge = to.edge[i];
        var rgb = to.rgb[i];
        var swap = 0;
        var tumbling = false;
        if (morphing) {
          final start = _far[i] * 0.55 + _rand[i] * 0.2;
          final k = ((_morph - start) / 0.25).clamp(0.0, 1.0);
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

        var x = cx + sway + lag, y = cy;
        var crest = 0.0;
        for (var k = 0; k < waves; k++) {
          final dx = cx - _wx[k], dy = cy - _wy[k];
          final d2 = dx * dx + dy * dy;
          if (d2 > _out[k] || d2 < _in[k]) continue;
          final d = math.sqrt(d2) + 0.001;
          var q = 1 - (d - _wr[k]).abs() / _ww[k];
          if (q <= 0) continue;
          q = q * q * (3 - 2 * q) * _wf[k];
          crest += q;
          final push = q * cw * 2.1 / d;
          x += dx * push;
          y += dy * push;
        }
        if (crest > 1) crest = 1;

        final shape = tone;
        tone += (rowLift + beat * shape) * (0.35 + 0.65 * shape) + crest * (0.16 + 0.5 * shape);
        // A slow swell drifting over it, there even in a song with no beat.
        tone += e * 0.045 * math.sin(cx * 0.031 + cy * 0.019 - time * 1.3 + _rand[i] * 1.2);
        if (tone < 0.045) continue;
        if (tone > 1) tone = 1;

        if (tumbling) {
          swap = (_rand[i] * 97 + _morph * 60).floor();
          tone = tone < 0.12 ? 0.12 : tone;
        } else if (flicker > 0.01 && _rand[i] < flicker * 1.6 && hash01(i + tick * 7919) < 0.5) {
          swap = 1 + ((tick + i) & 1);
        }
        final int glyph;
        if (edge != EdgeDir.none && !tumbling && crest < 0.3) {
          glyph = glyphForEdge(edge);
          if (tone < 0.5) tone = 0.5; // an outline is always legible
        } else {
          glyph = glyphForTone(tone, swap);
        }
        _batch.add(atlas, glyph, x, y, unit, inkOf(0.24 + tone * 0.76, rgb, crest * 1.15));
      }
    }
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    _batch.draw(canvas, atlas.image);
    canvas.restore();
  }

  static const int _maxWaves = 8;
  final Float64List _wx = Float64List(_maxWaves), _wy = Float64List(_maxWaves), _wr = Float64List(_maxWaves);
  final Float64List _ww = Float64List(_maxWaves), _wf = Float64List(_maxWaves);
  final Float64List _in = Float64List(_maxWaves), _out = Float64List(_maxWaves);
}
