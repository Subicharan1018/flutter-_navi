import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'brain_anatomy.dart';

/// The parts of the solid brain surface.
enum BrainPart { leftHemisphere, rightHemisphere, cerebellum, brainstem }

/// A turn of the brain and where it lands on screen.
class BrainView {
  final double cosY, sinY, cosP, sinP, scale, cx, cy;

  /// Perspective strength: the eye sits this far in front of the centre.
  static const double fov = 3.2;

  BrainView({
    required double yaw,
    required double pitch,
    required this.scale,
    required this.cx,
    required this.cy,
  })  : cosY = math.cos(yaw),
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

  /// The mesh for this device, built on first use.
  static BrainSurface shared({bool constrained = false}) =>
      constrained ? (_small ??= build(constrained: true)) : (_full ??= build());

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
    final f = _Frame(this, BrainView(yaw: yaw, pitch: pitch, scale: 100, cx: 0, cy: 0));
    return [for (final p in _pieces) f.visible(p).length].fold(0, (a, b) => a + b);
  }

  /// Paints the surface: lit tissue in [tissue] over [background], grooves dark.
  void paint(ui.Canvas canvas, BrainView view, {required ui.Color tissue, required ui.Color background}) {
    final f = _Frame(this, view);
    final colors = Int32List(vertexCount);
    // Light from upper left, a little in front.
    const lx = -0.48, ly = 0.66, lz = 0.58;
    for (var i = 0; i < vertexCount; i++) {
      final (nx, ny, nz) = view.turn(normals[i * 3], normals[i * 3 + 1], normals[i * 3 + 2]);
      final diffuse = math.max(0.0, nx * lx + ny * ly + nz * lz);
      // A soft rim so the outline reads against the dark page.
      final rim = math.pow(1 - nz.abs().clamp(0.0, 1.0), 3).toDouble() * 0.16;
      final g = gyri[i];
      final light = (0.14 + 0.72 * diffuse + rim) * (0.5 + 0.5 * g);
      final depth = ((f.depth[i] + 0.8) / 1.6).clamp(0.0, 1.0);
      final k = (0.04 + 0.56 * light) * (0.78 + 0.22 * depth);
      colors[i] = ui.Color.lerp(background, tissue, k.clamp(0.0, 1.0))!.toARGB32();
    }
    final grooveWidth = math.max(0.6, view.scale * 0.0042);
    final groovePaint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..strokeWidth = grooveWidth
      ..color = background.withValues(alpha: 0.62);
    final landmarkPaint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..strokeWidth = grooveWidth * 1.5
      ..color = background.withValues(alpha: 0.72);

    // Far pieces first, so near ones cover them.
    final order = [..._pieces]..sort((a, b) => f.meanDepth(a).compareTo(f.meanDepth(b)));
    final shown = Uint8List(vertexCount);
    final screen = f.screen;
    for (final piece in order) {
      final tris = f.visible(piece);
      if (tris.isEmpty) continue;
      final idx = Uint16List(tris.length * 3);
      for (var k = 0; k < tris.length; k++) {
        final t = tris[k] % 1048576;
        for (var c = 0; c < 3; c++) {
          final v = triangles[t * 3 + c];
          idx[k * 3 + c] = v;
          shown[v] = 1;
        }
      }
      canvas.drawVertices(
        ui.Vertices.raw(ui.VertexMode.triangles, screen, colors: colors, indices: idx),
        ui.BlendMode.dst,
        ui.Paint(),
      );

      // Grooves between the folds, where the surface faces you.
      final groove = ui.Path();
      for (var g = piece.grooveStart; g < piece.grooveEnd; g++) {
        final a0 = grooveEdges[g * 4], b0 = grooveEdges[g * 4 + 1];
        final a1 = grooveEdges[g * 4 + 2], b1 = grooveEdges[g * 4 + 3];
        if (shown[a0] + shown[b0] + shown[a1] + shown[b1] < 4) continue;
        final t0 = grooveT[g * 2], t1 = grooveT[g * 2 + 1];
        groove
          ..moveTo(screen[a0 * 2] + (screen[b0 * 2] - screen[a0 * 2]) * t0,
              screen[a0 * 2 + 1] + (screen[b0 * 2 + 1] - screen[a0 * 2 + 1]) * t0)
          ..lineTo(screen[a1 * 2] + (screen[b1 * 2] - screen[a1 * 2]) * t1,
              screen[a1 * 2 + 1] + (screen[b1 * 2 + 1] - screen[a1 * 2 + 1]) * t1);
      }
      canvas.drawPath(groove, groovePaint);

      // The big named grooves, a little bolder.
      final big = ui.Path();
      for (final line in piece.landmarks) {
        var pen = false;
        for (var i = 0; i < line.length; i++) {
          final p = line[i];
          final facing = view.turn(p.nx, p.ny, p.nz).$3;
          if (facing < 0.08) {
            pen = false;
            continue;
          }
          final (sx, sy, _, _) = view.project(p.x, p.y, p.z);
          if (pen) {
            big.lineTo(sx, sy);
          } else {
            big.moveTo(sx, sy);
            pen = true;
          }
        }
      }
      canvas.drawPath(big, landmarkPaint);
    }
  }
}

class _Piece {
  final int vertexStart, vertexEnd, triangleStart, triangleEnd, grooveStart, grooveEnd;
  final List<List<BrainSurfacePoint>> landmarks;

  _Piece(this.vertexStart, this.vertexEnd, this.triangleStart, this.triangleEnd, this.grooveStart,
      this.grooveEnd, this.landmarks);
}

/// One frame's projection of the mesh.
class _Frame {
  final BrainSurface s;
  final Float32List screen;
  final Float32List depth;
  final Float32List facing;

  _Frame(this.s, BrainView view)
      : screen = Float32List(s.vertexCount * 2),
        depth = Float32List(s.vertexCount),
        facing = Float32List(s.vertexCount) {
    final p = s.positions, n = s.normals;
    for (var i = 0; i < s.vertexCount; i++) {
      final (sx, sy, d, _) = view.project(p[i * 3], p[i * 3 + 1], p[i * 3 + 2]);
      screen[i * 2] = sx;
      screen[i * 2 + 1] = sy;
      depth[i] = d;
      facing[i] = view.turn(n[i * 3], n[i * 3 + 1], n[i * 3 + 2]).$3;
    }
  }

  double meanDepth(_Piece p) {
    var sum = 0.0;
    for (var i = p.vertexStart; i < p.vertexEnd; i++) {
      sum += depth[i];
    }
    return sum / math.max(1, p.vertexEnd - p.vertexStart);
  }

  /// [piece]'s triangles facing you, farthest first, each as
  /// `depthKey * 2^20 + index`.
  List<int> visible(_Piece piece) {
    final t = s.triangles;
    final out = <int>[];
    for (var k = piece.triangleStart; k < piece.triangleEnd; k++) {
      final a = t[k * 3], b = t[k * 3 + 1], c = t[k * 3 + 2];
      final ax = screen[a * 2], ay = screen[a * 2 + 1];
      final area = (screen[b * 2] - ax) * (screen[c * 2 + 1] - ay) - (screen[b * 2 + 1] - ay) * (screen[c * 2] - ax);
      if (area >= 0) continue;
      final d = depth[a] + depth[b] + depth[c];
      final key = ((d + 6) * 4000).round().clamp(0, 0x7FFFFFF);
      out.add(key * 1048576 + k); // not <<: the web has 32-bit shifts
    }
    out.sort();
    return out;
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
