import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../../utils/platform_utils.dart';
import 'brain_anatomy.dart';

BrainSurface _buildSurface(bool constrained) => BrainSurface.build(constrained: constrained);

/// The parts of the solid brain surface.
enum BrainPart { leftHemisphere, rightHemisphere, cerebellum, brainstem }

/// A turn of the brain and where it lands on screen.
class BrainView {
  final double cosY, sinY, cosP, sinP, scale, cx, cy;

  /// Perspective strength: the eye sits this far in front of the centre.
  static const double fov = 3.2;

  BrainView({required double yaw, required double pitch, required this.scale, required this.cx, required this.cy})
    : cosY = math.cos(yaw),
      sinY = math.sin(yaw),
      cosP = math.cos(pitch),
      sinP = math.sin(pitch);

  /// Screen x, screen y, depth (+ toward you) and perspective factor.
  (double sx, double sy, double depth, double persp) project(double x, double y, double z) {
    final rx = x * cosY - z * sinY;
    final rz0 = x * sinY + z * cosY;
    final ry = y * cosP - rz0 * sinP;
    final rz = y * sinP + rz0 * cosP;
    final persp = fov / (fov - rz);
    return (cx + rx * scale * persp, cy - ry * scale * persp, rz, persp);
  }

  /// A direction turned into view space: (x right, y up, z toward you).
  (double x, double y, double z) turn(double x, double y, double z) {
    final rx = x * cosY - z * sinY;
    final rz0 = x * sinY + z * cosY;
    return (rx, y * cosP - rz0 * sinP, y * sinP + rz0 * cosP);
  }
}

/// The brain's solid, folded outer surface: both hemispheres, the cerebellum
/// and the brainstem, as one triangle mesh plus the groove lines (sulci and
/// folia) drawn on it.
///
/// Building it takes a moment, so it is built once per app run and shared.
/// TV and low-memory devices get a coarser mesh.
class BrainSurface {
  /// x, y, z per vertex.
  final Float32List positions;

  /// Outward normal per vertex.
  final Float32List normals;

  /// 0 in a groove .. 1 on top of a fold, per vertex.
  final Float32List gyri;

  /// Three vertex indices per triangle, wound so a triangle facing you turns
  /// clockwise on screen.
  final Uint16List triangles;

  /// Groove lines: per segment, two grid edges (a, b) and where on each the
  /// line crosses (t), as `a0 b0 a1 b1` in [grooveEdges] and `t0 t1` in [grooveT].
  final Uint16List grooveEdges;
  final Float32List grooveT;

  final Map<BrainPart, int> _partTriangles;

  /// Separately drawn pieces (each hemisphere, each half of the cerebellum,
  /// the brainstem), painted far to near.
  final List<_Piece> _pieces;

  BrainSurface._(
    this.positions,
    this.normals,
    this.gyri,
    this.triangles,
    this.grooveEdges,
    this.grooveT,
    this._partTriangles,
    this._pieces,
  );

  int get vertexCount => positions.length ~/ 3;
  int get triangleCount => triangles.length ~/ 3;
  int trianglesOf(BrainPart part) => _partTriangles[part] ?? 0;

  static BrainSurface? _full;
  static BrainSurface? _small;
  static Future<BrainSurface>? _fullLoad;
  static Future<BrainSurface>? _smallLoad;

  /// The mesh for this device, built on first use (here, on this thread).
  static BrainSurface shared({bool constrained = false}) =>
      constrained ? (_small ??= build(constrained: true)) : (_full ??= build());

  /// The mesh for this device, built once on a background isolate where there
  /// is one (a phone would otherwise stall for a moment as Smart Shuffle opens).
  static Future<BrainSurface> load({bool constrained = false}) {
    final ready = constrained ? _small : _full;
    if (ready != null) return SynchronousFuture(ready);
    if (kIsWeb || PlatformUtils.inFlutterTest) return SynchronousFuture(shared(constrained: constrained));
    Future<BrainSurface> start() => compute(_buildSurface, constrained).then((s) {
          if (constrained) {
            return _small ??= s;
          }
          return _full ??= s;
        });
    return constrained ? (_smallLoad ??= start()) : (_fullLoad ??= start());
  }

  static BrainSurface build({bool constrained = false}) {
    final b = _Builder();
    final lon = constrained ? 72 : 140;
    final lat = constrained ? 36 : 70;
    for (final (part, side) in const [(BrainPart.leftHemisphere, -1.0), (BrainPart.rightHemisphere, 1.0)]) {
      b.grid(part, lat, lon, (i, j) {
        final ph = (i / lat) * math.pi;
        final th = (j / lon) * 2 * math.pi;
        return BrainAnatomy.cortex(math.sin(ph) * math.cos(th), math.cos(ph), math.sin(ph) * math.sin(th), side);
      });
      b.landmarks(BrainAnatomy.landmarks(side));
    }
    final cl = constrained ? 30 : 48;
    final cr = constrained ? 14 : 24;
    for (final side in const [-1.0, 1.0]) {
      b.grid(BrainPart.cerebellum, cr, cl, (i, j) => BrainAnatomy.cerebellum(j / cl, i / cr, side));
    }
    final sl = constrained ? 10 : 16;
    final sr = constrained ? 8 : 14;
    b.grid(BrainPart.brainstem, sr, sl, (i, j) => BrainAnatomy.brainstem(j / sl, i / sr));
    return b.done();
  }

  /// How many triangles face you at this turn (for tests).
  int visibleTriangles({required double yaw, required double pitch}) {
    final f = _frame(BrainView(yaw: yaw, pitch: pitch, scale: 100, cx: 0, cy: 0));
    var n = 0;
    for (final p in _pieces) {
      n += f.sortVisible(p);
    }
    return n;
  }

  /// Per piece, the mean depth of each triangle in the order it is drawn.
  @visibleForTesting
  List<List<double>> debugDrawOrder({required double yaw, required double pitch}) {
    final f = _frame(BrainView(yaw: yaw, pitch: pitch, scale: 100, cx: 0, cy: 0));
    return [
      for (final p in _pieces)
        () {
          final n = f.sortVisible(p);
          return [
            for (var k = 0; k < n; k++)
              () {
                final t = f.order[k];
                return (f.depth[triangles[t * 3]] + f.depth[triangles[t * 3 + 1]] + f.depth[triangles[t * 3 + 2]]) / 3;
              }(),
          ];
        }(),
    ];
  }

  /// Reused from frame to frame, so a turn allocates almost nothing.
  _Frame? _scratch;
  _Frame _frame(BrainView view) => (_scratch ??= _Frame(this))..project(view);

  Int32List? _ramp;
  int _rampFrom = 0, _rampTo = 0;

  /// 256 shades from [background] (0) to [tissue] (255).
  Int32List _shades(ui.Color background, ui.Color tissue) {
    final from = background.toARGB32(), to = tissue.toARGB32();
    if (_ramp == null || from != _rampFrom || to != _rampTo) {
      _rampFrom = from;
      _rampTo = to;
      _ramp = Int32List.fromList([
        for (var i = 0; i < 256; i++) ui.Color.lerp(background, tissue, i / 255)!.toARGB32(),
      ]);
    }
    return _ramp!;
  }

  /// Paints the surface: lit tissue in [tissue] over [background], grooves dark.
  ///
  /// Runs every frame while the brain turns, so it works in flat typed
  /// buffers: no per-vertex objects, a bucket sort instead of a full sort,
  /// and grooves as batches of plain lines rather than stroked paths.
  void paint(ui.Canvas canvas, BrainView view, {required ui.Color tissue, required ui.Color background}) {
    final f = _frame(view);
    final shades = _shades(background, tissue);
    final colors = f.colors;
    final n = normals;
    final cY = view.cosY, sY = view.sinY, cP = view.cosP, sP = view.sinP;
    // Light from upper left, a little in front.
    const lx = -0.48, ly = 0.66, lz = 0.58;
    for (var i = 0; i < vertexCount; i++) {
      final x = n[i * 3], y = n[i * 3 + 1], z = n[i * 3 + 2];
      final rx = x * cY - z * sY;
      final rz0 = x * sY + z * cY;
      final ry = y * cP - rz0 * sP;
      final rz = y * sP + rz0 * cP;
      final dot = rx * lx + ry * ly + rz * lz;
      final diffuse = dot > 0 ? dot : 0.0;
      // A soft rim so the outline reads against the dark page.
      var edge = 1 - (rz < 0 ? -rz : rz);
      if (edge < 0) edge = 0;
      final rim = edge * edge * edge * 0.16;
      final light = (0.14 + 0.72 * diffuse + rim) * (0.5 + 0.5 * gyri[i]);
      var depth = (f.depth[i] + 0.8) / 1.6;
      if (depth < 0) depth = 0;
      if (depth > 1) depth = 1;
      final k = (0.04 + 0.56 * light) * (0.78 + 0.22 * depth);
      var s = (k * 255 + 0.5).toInt();
      if (s < 0) s = 0;
      if (s > 255) s = 255;
      colors[i] = shades[s];
    }
    final grooveWidth = math.max(0.6, view.scale * 0.0042);
    final groovePaint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.round
      ..strokeWidth = grooveWidth
      ..color = background.withValues(alpha: 0.62);
    final landmarkPaint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.round
      ..strokeWidth = grooveWidth * 1.5
      ..color = background.withValues(alpha: 0.72);

    // Far pieces first, so near ones cover them.
    final pieces = [..._pieces]..sort((a, b) => f.meanDepth(a).compareTo(f.meanDepth(b)));
    final shown = f.shown..fillRange(0, vertexCount, 0);
    final screen = f.screen;
    final lines = f.lines;
    final tissuePaint = ui.Paint();
    for (final piece in pieces) {
      final count = f.sortVisible(piece);
      if (count == 0) continue;
      final idx = Uint16List(count * 3);
      for (var k = 0; k < count; k++) {
        final t = f.order[k] * 3;
        final a = triangles[t], b = triangles[t + 1], c = triangles[t + 2];
        idx[k * 3] = a;
        idx[k * 3 + 1] = b;
        idx[k * 3 + 2] = c;
        shown[a] = 1;
        shown[b] = 1;
        shown[c] = 1;
      }
      canvas.drawVertices(
        ui.Vertices.raw(ui.VertexMode.triangles, screen, colors: colors, indices: idx),
        ui.BlendMode.dst,
        tissuePaint,
      );

      // Grooves between the folds, where the surface faces you.
      var m = 0;
      for (var g = piece.grooveStart; g < piece.grooveEnd; g++) {
        final a0 = grooveEdges[g * 4], b0 = grooveEdges[g * 4 + 1];
        final a1 = grooveEdges[g * 4 + 2], b1 = grooveEdges[g * 4 + 3];
        if (shown[a0] + shown[b0] + shown[a1] + shown[b1] < 4) continue;
        final t0 = grooveT[g * 2], t1 = grooveT[g * 2 + 1];
        lines[m++] = screen[a0 * 2] + (screen[b0 * 2] - screen[a0 * 2]) * t0;
        lines[m++] = screen[a0 * 2 + 1] + (screen[b0 * 2 + 1] - screen[a0 * 2 + 1]) * t0;
        lines[m++] = screen[a1 * 2] + (screen[b1 * 2] - screen[a1 * 2]) * t1;
        lines[m++] = screen[a1 * 2 + 1] + (screen[b1 * 2 + 1] - screen[a1 * 2 + 1]) * t1;
      }
      if (m > 0) canvas.drawRawPoints(ui.PointMode.lines, Float32List.sublistView(lines, 0, m), groovePaint);

      // The big named grooves, a little bolder.
      m = 0;
      for (final line in piece.landmarks) {
        var hasPen = false;
        var px = 0.0, py = 0.0;
        for (final p in line) {
          final facing = view.turn(p.nx, p.ny, p.nz).$3;
          if (facing < 0.08) {
            hasPen = false;
            continue;
          }
          final (sx, sy, _, _) = view.project(p.x, p.y, p.z);
          if (hasPen && m + 4 <= lines.length) {
            lines[m++] = px;
            lines[m++] = py;
            lines[m++] = sx;
            lines[m++] = sy;
          }
          px = sx;
          py = sy;
          hasPen = true;
        }
      }
      if (m > 0) canvas.drawRawPoints(ui.PointMode.lines, Float32List.sublistView(lines, 0, m), landmarkPaint);
    }
  }
}

class _Piece {
  final int vertexStart, vertexEnd, triangleStart, triangleEnd, grooveStart, grooveEnd;
  final List<List<BrainSurfacePoint>> landmarks;

  _Piece(
    this.vertexStart,
    this.vertexEnd,
    this.triangleStart,
    this.triangleEnd,
    this.grooveStart,
    this.grooveEnd,
    this.landmarks,
  );
}

/// One frame's projection of the mesh, in buffers kept between frames.
class _Frame {
  final BrainSurface s;
  final Float32List screen;
  final Float32List depth;
  final Int32List colors;
  final Uint8List shown;

  /// Visible triangles of the piece last sorted, far to near.
  final Int32List order;

  /// Scratch for [sortVisible]: each candidate's bucket and triangle.
  final Int32List _bucketOf;
  final Int32List _candidate;
  final Int32List _starts = Int32List(_buckets + 1);

  /// Line segments (x0, y0, x1, y1) for one batch of grooves.
  final Float32List lines;

  static const int _buckets = 2048;

  _Frame(this.s)
    : screen = Float32List(s.vertexCount * 2),
      depth = Float32List(s.vertexCount),
      colors = Int32List(s.vertexCount),
      shown = Uint8List(s.vertexCount),
      order = Int32List(s.triangleCount),
      _bucketOf = Int32List(s.triangleCount),
      _candidate = Int32List(s.triangleCount),
      lines = Float32List(math.max(s.grooveT.length * 2, 4096));

  void project(BrainView view) {
    final p = s.positions;
    final cY = view.cosY, sY = view.sinY, cP = view.cosP, sP = view.sinP;
    final scale = view.scale, cx = view.cx, cy = view.cy;
    for (var i = 0; i < s.vertexCount; i++) {
      final x = p[i * 3], y = p[i * 3 + 1], z = p[i * 3 + 2];
      final rx = x * cY - z * sY;
      final rz0 = x * sY + z * cY;
      final ry = y * cP - rz0 * sP;
      final rz = y * sP + rz0 * cP;
      final k = scale * BrainView.fov / (BrainView.fov - rz);
      screen[i * 2] = cx + rx * k;
      screen[i * 2 + 1] = cy - ry * k;
      depth[i] = rz;
    }
  }

  double meanDepth(_Piece p) {
    var sum = 0.0;
    for (var i = p.vertexStart; i < p.vertexEnd; i++) {
      sum += depth[i];
    }
    return sum / math.max(1, p.vertexEnd - p.vertexStart);
  }

  /// Puts [piece]'s triangles that face you into [order], farthest first,
  /// with a bucket sort on depth (linear time), and returns how many.
  int sortVisible(_Piece piece) {
    final t = s.triangles;
    var n = 0;
    var lo = double.infinity, hi = -double.infinity;
    for (var k = piece.triangleStart; k < piece.triangleEnd; k++) {
      final a = t[k * 3], b = t[k * 3 + 1], c = t[k * 3 + 2];
      final ax = screen[a * 2], ay = screen[a * 2 + 1];
      final area = (screen[b * 2] - ax) * (screen[c * 2 + 1] - ay) - (screen[b * 2 + 1] - ay) * (screen[c * 2] - ax);
      if (area >= 0) continue;
      final d = depth[a] + depth[b] + depth[c];
      if (d < lo) lo = d;
      if (d > hi) hi = d;
      _candidate[n++] = k;
    }
    if (n == 0) return 0;
    final span = hi - lo;
    final per = span > 0 ? (_buckets - 1) / span : 0.0;
    _starts.fillRange(0, _buckets + 1, 0);
    for (var i = 0; i < n; i++) {
      final k = _candidate[i];
      final d = depth[t[k * 3]] + depth[t[k * 3 + 1]] + depth[t[k * 3 + 2]];
      final b = ((d - lo) * per).toInt();
      _bucketOf[i] = b;
      _starts[b + 1]++;
    }
    for (var b = 0; b < _buckets; b++) {
      _starts[b + 1] += _starts[b];
    }
    for (var i = 0; i < n; i++) {
      order[_starts[_bucketOf[i]]++] = _candidate[i];
    }
    return n;
  }
}

class _Builder {
  final pos = <double>[];
  final nrm = <double>[];
  final gyr = <double>[];
  final tri = <int>[];
  final grooves = <int>[];
  final grooveT = <double>[];
  final parts = <BrainPart, int>{};
  final pieces = <_Piece>[];

  /// A closed-round grid: [rows] + 1 rings of [cols] points, wrapping in cols.
  void grid(BrainPart part, int rows, int cols, BrainSurfacePoint Function(int i, int j) at) {
    final base = pos.length ~/ 3;
    final triBase = tri.length ~/ 3;
    final grooveBase = grooveT.length ~/ 2;
    final fold = <double>[];
    for (var i = 0; i <= rows; i++) {
      for (var j = 0; j < cols; j++) {
        final p = at(i, j);
        pos.addAll([p.x, p.y, p.z]);
        nrm.addAll([p.nx, p.ny, p.nz]);
        gyr.add(p.gyrus);
        fold.add(p.fold);
      }
    }
    int v(int i, int j) => base + i * cols + (j % cols);
    var count = 0;
    for (var i = 0; i < rows; i++) {
      for (var j = 0; j < cols; j++) {
        _tri(v(i, j), v(i + 1, j), v(i + 1, j + 1));
        _tri(v(i, j), v(i + 1, j + 1), v(i, j + 1));
        count += 2;
        _grooveCell(fold, base, cols, i, j, v);
      }
    }
    parts[part] = (parts[part] ?? 0) + count;
    pieces.add(_Piece(base, pos.length ~/ 3, triBase, tri.length ~/ 3, grooveBase, grooveT.length ~/ 2, []));
  }

  /// Named grooves drawn with the piece just added.
  void landmarks(List<List<BrainSurfacePoint>> lines) => pieces.last.landmarks.addAll(lines);

  /// Marching squares on one grid cell: where the fold field crosses zero.
  void _grooveCell(List<double> fold, int base, int cols, int i, int j, int Function(int, int) v) {
    final corners = [v(i, j), v(i, j + 1), v(i + 1, j + 1), v(i + 1, j)];
    double f(int vi) => fold[vi - base];
    final hits = <(int a, int b, double t)>[];
    for (var e = 0; e < 4; e++) {
      final a = corners[e], b = corners[(e + 1) % 4];
      final fa = f(a), fb = f(b);
      if ((fa < 0) != (fb < 0)) hits.add((a, b, fa / (fa - fb)));
    }
    for (var h = 0; h + 1 < hits.length; h += 2) {
      grooves.addAll([hits[h].$1, hits[h].$2, hits[h + 1].$1, hits[h + 1].$2]);
      grooveT.addAll([hits[h].$3, hits[h + 1].$3]);
    }
  }

  /// Adds a triangle wound so its face points the way its normals do.
  void _tri(int a, int b, int c) {
    double p(int v, int k) => pos[v * 3 + k];
    final ux = p(b, 0) - p(a, 0), uy = p(b, 1) - p(a, 1), uz = p(b, 2) - p(a, 2);
    final wx = p(c, 0) - p(a, 0), wy = p(c, 1) - p(a, 1), wz = p(c, 2) - p(a, 2);
    final fx = uy * wz - uz * wy, fy = uz * wx - ux * wz, fz = ux * wy - uy * wx;
    double n(int k) => nrm[a * 3 + k] + nrm[b * 3 + k] + nrm[c * 3 + k];
    if (fx * n(0) + fy * n(1) + fz * n(2) < 0) {
      tri.addAll([a, c, b]);
    } else {
      tri.addAll([a, b, c]);
    }
  }

  BrainSurface done() => BrainSurface._(
    Float32List.fromList(pos),
    Float32List.fromList(nrm),
    Float32List.fromList(gyr),
    Uint16List.fromList(tri),
    Uint16List.fromList(grooves),
    Float32List.fromList(grooveT),
    parts,
    pieces,
  );
}
