import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../../../widgets/instruments/instrument_canvas.dart' show hash01;
import '../../../widgets/instruments/live_sonar.dart' show SonarFrame;
import '../ascii_cover.dart';
import '../ascii_glyphs.dart';
import '../ascii_pulse.dart';
import 'ascii_scene.dart';

/// Full screen, scene two: flying down the inside of the song.
///
/// The wall is the sound itself. Each moment's spectrum is born at the far
/// end, bass on the floor and treble on the ceiling, and rushes past you, so
/// the whole tunnel is the last few seconds you heard, lit by what plays now.
/// A kick flashes the ribs and sends a bright ring at you; loud passages fly
/// faster and the tunnel bends.
class TunnelScene extends AsciiScene {
  TunnelScene({required super.maxCells});

  /// Moments kept along the tunnel.
  static const int _depth = 128;

  /// Slices of tunnel per unit of depth.
  static const double _slices = 9;
  static const double _reach = _depth / _slices; // how deep you can see

  AsciiGrid _grid = const AsciiGrid(1, 1, 1, 1);
  GlyphBatch _batch = GlyphBatch(1);
  final Float32List _wall = Float32List(_depth * SonarFrame.bandCount);
  final Float32List _rings = Float32List(_depth);
  int _head = 0;
  double _travel = 0; // slices flown
  double _speed = 0;
  double _bendX = 0, _bendY = 0;
  int _kicks = 0;

  /// The cover's own colours: the floor's, where the bass is, turning into the
  /// ceiling's, where the treble is. One ink per band.
  final Int32List _tints = Int32List(SonarFrame.bandCount)..fillRange(0, SonarFrame.bandCount, 0xFFFFFF);

  /// How much light is left at each depth (see [_airAt]).
  static final Float32List _air = Float32List.fromList(
      [for (var i = 0; i <= (_reach * _airSteps).ceil(); i++) math.exp(-(i / _airSteps - 1) * 0.17)]);
  static const int _airSteps = 16;

  double get travel => _travel;
  int get cells => _grid.length;

  @override
  void layout() {
    if (size.isEmpty) return;
    final cw = (size.shortestSide / 62).clamp(6.0, 11.0);
    _grid = AsciiGrid.fit(size, cellW: cw, maxCells: maxCells, dpr: dpr);
    useAtlas(_grid.cellW, _grid.cellH);
    _batch = GlyphBatch(_grid.length);
    if (_travel == 0) _quietWall();
  }

  /// Something to see before the first sound arrives, and under reduced
  /// motion: a calm, evenly ribbed tunnel.
  void _quietWall() {
    for (var d = 0; d < _depth; d++) {
      for (var b = 0; b < SonarFrame.bandCount; b++) {
        _wall[d * SonarFrame.bandCount + b] = 0.24 + 0.14 * math.sin(d * 0.22 + b * 0.28) + 0.06 * math.sin(d * 0.09);
      }
      _rings[d] = 0;
    }
  }

  @override
  void setCover(AsciiCover? cover, {required bool animate}) {
    if (cover == null) return;
    final (floor, ceiling) = cover.accents;
    for (var b = 0; b < _tints.length; b++) {
      _tints[b] = blendInk(floor, ceiling, smooth01((b / (_tints.length - 1) - 0.15) / 0.7));
    }
  }

  @override
  void step(AsciiPulse p, double dt) {
    final want = p.energy * (7 + 38 * p.swell + 16 * p.kick);
    _speed += (want - _speed) * (1 - math.exp(-dt * 4));
    final before = _travel.floor();
    _travel += _speed * dt;
    for (var s = before; s < _travel.floor(); s++) {
      _head = (_head + 1) % _depth;
      final row = _head * SonarFrame.bandCount;
      for (var b = 0; b < SonarFrame.bandCount; b++) {
        _wall[row + b] = p.bands[b];
      }
      final hit = p.kicks != _kicks;
      _rings[_head] = hit ? p.kickStrength : 0;
      _kicks = p.kicks;
    }
    final t = p.time;
    final bend = p.energy * (0.10 + 0.34 * p.swell);
    _bendX += (math.sin(t * 0.43) * bend - _bendX) * (1 - math.exp(-dt * 1.5));
    _bendY += (math.cos(t * 0.31) * bend * 0.7 - _bendY) * (1 - math.exp(-dt * 1.5));
  }

  @override
  bool get busy => _speed > 0.15;

  @override
  void paint(Canvas canvas, AsciiPulse p) {
    final atlas = this.atlas;
    if (atlas == null) return;
    final cols = _grid.cols, rows = _grid.rows, cw = _grid.cellW, ch = _grid.cellH;
    final half = math.sqrt(size.width * size.height) * 0.5;
    final whole = _travel.floor();
    final part = _travel - whole;
    final colour = 1 - 0.25 * p.kick;
    final spin = p.time * 0.10 + _bendX * 0.6;
    final flicker = p.energy * p.treble * 0.4;
    final tick = (p.time * 12).floor();
    const bands = SonarFrame.bandCount;
    final wall = _wall, rings = _rings, tints = _tints, air = _air;
    final live = p.bands;
    final squeeze = size.width > size.height ? 0.82 : 1.0; // fill a wide screen

    _batch.clear();
    for (var r = 0; r < rows; r++) {
      final y0 = ((r + 0.5) * ch - size.height / 2) / half;
      for (var c = 0; c < cols; c++) {
        final x0 = ((c + 0.5) * cw - size.width / 2) / half * squeeze;
        // The far end swings away from the middle: the tunnel bends.
        final pull = 1 / (1 + 5.5 * (x0 * x0 + y0 * y0));
        final x = x0 - _bendX * pull, y = y0 - _bendY * pull;
        // A rounded square: flat walls with soft corners.
        final x2 = x * x, y2 = y * y;
        final radius = math.sqrt(math.sqrt(x2 * x2 + y2 * y2 + 1.2 * x2 * y2)) + 1e-4;
        final depth = 1.15 / radius; // near the screen edge ~1, far in the middle
        if (depth > _reach) continue;
        // Slice 0 is the newest, at the far end.
        final slice = (_reach - depth) * _slices - part + 1;
        final s0 = slice.floor();
        if (s0 < 0 || s0 >= _depth - 1) continue;
        final mix = slice - s0;
        final near = (_head - s0) & (_depth - 1); // _depth is a power of two
        final next = (near - 1) & (_depth - 1);

        // Around the wall: bass at the floor, treble at the ceiling, the two
        // sides alike.
        final angle = _angle(x, y); // 0 at the floor
        final turned = angle + spin * 0.25;
        var f = angle.abs() / math.pi;
        final bandAt = f * (bands - 1);
        final b0 = bandAt.toInt(), b1 = b0 < bands - 1 ? b0 + 1 : b0;
        f = bandAt - b0;
        final rowA = near * bands, rowB = next * bands;
        final a = wall[rowA + b0] + (wall[rowA + b1] - wall[rowA + b0]) * f;
        final b = wall[rowB + b0] + (wall[rowB + b1] - wall[rowB + b0]) * f;
        final sound = a + (b - a) * mix;
        final ringA = rings[near] * (1 - mix), ringB = rings[next] * mix;
        final ring = ringA > ringB ? ringA : ringB;

        // Seams run the length of the tunnel, ribs run round it: they are what
        // makes the speed and the bend visible.
        final seam = _tri(turned * 12 / (2 * math.pi));
        final rib = _tri((whole - s0) / 6.0);
        final light = air[(depth * _airSteps).toInt()];
        var tone = sound * (0.80 + 0.30 * sound) * (0.62 + 0.38 * rib) + 0.10 * rib + (seam > 0.86 ? 0.16 : 0);
        // The wall near you is seconds old: what plays now lights all of it,
        // each note where it lives on the wall, and a kick lights the ribs.
        final now = live[b0] + (live[b1] - live[b0]) * f;
        tone = tone * (1 + p.energy * (1.1 * now - 0.15)) + p.kick * 0.24 * rib;
        tone = tone * (0.35 + 0.65 * light) + ring * (0.45 + 0.35 * light);
        if (tone < 0.05) continue;
        if (tone > 1) tone = 1;

        final i = r * cols + c;
        final int glyph;
        if (ring < 0.2 && tone < 0.42) {
          // Quiet wall: lines that follow it round, or run into the distance.
          glyph = seam > 0.86 ? _slope(x, y) : _slope(-y, x);
        } else {
          final swap = flicker > 0 && hash01(i + tick * 5003) < flicker ? 1 + (i & 1) : 0;
          glyph = glyphForTone(tone, swap);
        }
        _batch.add(atlas, glyph, (c + 0.5) * cw, (r + 0.5) * ch, unit,
            inkOf((0.14 + tone * 0.86) * (0.3 + 0.7 * light), tints[b0], colour - ring * 0.6));
      }
    }
    _batch.draw(canvas, atlas.image);
  }

  /// `atan2(x, y)` to within a third of a degree, for a fraction of its cost.
  @pragma('vm:prefer-inline')
  static double _angle(double x, double y) {
    final ax = x < 0 ? -x : x, ay = y < 0 ? -y : y;
    final flat = ax > ay;
    final q = flat ? ay / ax : (ay == 0 ? 0.0 : ax / ay);
    var a = q * (math.pi / 4 + 0.273 * (1 - q));
    if (flat) a = math.pi / 2 - a;
    if (y < 0) a = math.pi - a;
    return x < 0 ? -a : a;
  }

  /// 0..1..0 over each whole number.
  static double _tri(double v) {
    final f = v - v.floorToDouble();
    return f < 0.5 ? f * 2 : 2 - f * 2;
  }

  /// The line character that runs along (dx, dy).
  static int _slope(double dx, double dy) {
    final ax = dx.abs(), ay = dy.abs();
    if (ax > ay * 2.2) return glyphForEdge(EdgeDir.flat);
    if (ay > ax * 2.2) return glyphForEdge(EdgeDir.vertical);
    return glyphForEdge((dx > 0) == (dy > 0) ? EdgeDir.falling : EdgeDir.rising);
  }
}
