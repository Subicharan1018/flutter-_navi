import 'dart:math' as math;

/// One point on the brain's outer surface, in the brain's own space:
/// +x is the front (frontal pole), +y the crown, +z the right hemisphere.
class BrainSurfacePoint {
  final double x;
  final double y;
  final double z;

  /// Outward surface normal, folds included.
  final double nx;
  final double ny;
  final double nz;

  /// 1 on top of a gyrus (a fold), 0 down in a sulcus (the groove between).
  final double gyrus;

  /// Signed fold field; its zero lines are the grooves drawn on the surface.
  final double fold;

  const BrainSurfacePoint(this.x, this.y, this.z, this.nx, this.ny, this.nz, this.gyrus, [this.fold = 1]);
}

/// The shape of a human brain, seen from the side: frontal dome, pointed
/// occipital pole, temporal lobe under a deep Sylvian fissure, a central
/// sulcus, a wide gap between the hemispheres, a folded surface, and the
/// cerebellum and brainstem tucked underneath.
///
/// Shared by the solid surface ([BrainSurface]) and the firing neurons
/// ([BrainSimulation]) so the neurons sit exactly on the folds you see.
abstract final class BrainAnatomy {
  /// Half the width of the longitudinal fissure between the hemispheres.
  static const double fissure = 0.042;

  // ---- signed distance helpers ----

  static double _ellipsoid(
    double x,
    double y,
    double z,
    double cx,
    double cy,
    double cz,
    double rx,
    double ry,
    double rz,
  ) {
    final dx = (x - cx) / rx;
    final dy = (y - cy) / ry;
    final dz = (z - cz) / rz;
    final k0 = math.sqrt(dx * dx + dy * dy + dz * dz);
    if (k0 < 1e-6) return -math.min(rx, math.min(ry, rz));
    final k1 = math.sqrt((dx / rx) * (dx / rx) + (dy / ry) * (dy / ry) + (dz / rz) * (dz / rz));
    return k0 * (k0 - 1.0) / k1;
  }

  static double _smin(double a, double b, double k) {
    final h = (0.5 + 0.5 * (b - a) / k).clamp(0.0, 1.0);
    return b + (a - b) * h - k * h * (1.0 - h);
  }

  static double _smax(double a, double b, double k) => -_smin(-a, -b, k);

  static double smoothstep(double e0, double e1, double x) {
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Distance from a groove's centre line, as a 0..1 bump (1 on the line).
  static double _groove(double d, double width) => math.exp(-(d / width) * (d / width));

  /// One cerebral hemisphere's smooth shape, before folds. [az] is |z|.
  static double hemisphereSdf(double x, double y, double az) {
    // Frontal and parietal dome: the long, high body of the hemisphere.
    final dBody = _ellipsoid(x, y, az, -0.02, 0.05, 0.12, 0.64, 0.38, 0.44);
    // Parietal swell at the back of the crown, where the brain is widest.
    final dParietal = _ellipsoid(x, y, az, -0.22, 0.10, 0.12, 0.42, 0.33, 0.45);
    // Frontal lobe, rounded in front, with a flat orbital floor.
    var dFrontal = _ellipsoid(x, y, az, 0.30, 0.04, 0.12, 0.42, 0.33, 0.38);
    dFrontal = _smax(dFrontal, (-0.13 - y) + (x - 0.2) * 0.12, 0.08);
    // Occipital lobe, tapering back to a pole.
    var dOccipital = _ellipsoid(x, y, az, -0.47, 0.03, 0.08, 0.28, 0.27, 0.34);
    // Temporal lobe: a thumb hanging under the side, pole pointing forward.
    const ca = 0.97, sa = 0.24; // tilted so the front dips a little
    final tx = x + 0.04;
    final ty = y + 0.20;
    final rtx = tx * ca - ty * sa;
    final rty = tx * sa + ty * ca;
    final dTemporal = _ellipsoid(rtx, rty, az, 0.0, 0.0, 0.36, 0.38, 0.17, 0.19);

    var d = _smin(dBody, dParietal, 0.12);
    d = _smin(d, dFrontal, 0.1);
    d = _smin(d, dOccipital, 0.12);
    // Small blend: keeps a notch between the temporal pole and the frontal lobe.
    d = _smin(d, dTemporal, 0.05);

    // Tentorium: flat floor under the occipital lobe, where the cerebellum sits.
    final tent = (-0.21 - y) - (x + 0.3) * 0.06;
    // Only under the back: elsewhere the plane is pushed far away.
    d = _smax(d, tent - (1 - smoothstep(-0.2, -0.38, x)), 0.05);
    // Nothing below the temporal floor.
    d = _smax(d, -0.40 - y, 0.04);

    // Longitudinal fissure: the two hemispheres don't touch.
    d = _smax(d, fissure - az, 0.075);
    return d + _majorSulci(x, y, az);
  }

  /// The big grooves every brain has: the Sylvian (lateral) fissure above the
  /// temporal lobe and the central sulcus over the crown.
  static double _majorSulci(double x, double y, double az) {
    final lateral = smoothstep(0.2, 0.42, az);
    // Sylvian fissure: from the temporal pole back and up.
    final syl = _groove(y - (-0.10 + (0.32 - x) * 0.30), 0.028) *
        smoothstep(-0.32, -0.12, x) *
        (1 - smoothstep(0.3, 0.42, x));
    // Central sulcus: from the top of the crown down and forward.
    final cen = _groove(x - (-0.06 + (0.42 - y) * 0.3), 0.022) * smoothstep(-0.02, 0.2, y);
    // Parieto-occipital notch at the top towards the back.
    final po = _groove(x + 0.48 - (0.3 - y) * 0.1, 0.03) * smoothstep(0.12, 0.26, y);
    return 0.07 * syl * lateral + 0.035 * cen * smoothstep(0.06, 0.2, az) + 0.03 * po;
  }

  // ---- folds ----

  static final List<int> _perm = () {
    final r = math.Random(7919);
    final p = List<int>.generate(256, (i) => i)..shuffle(r);
    return [...p, ...p];
  }();

  static double _fade(double t) => t * t * t * (t * (t * 6 - 15) + 10);

  static double _grad(int h, double x, double y, double z) {
    switch (h & 15) {
      case 0:
        return x + y;
      case 1:
        return -x + y;
      case 2:
        return x - y;
      case 3:
        return -x - y;
      case 4:
        return x + z;
      case 5:
        return -x + z;
      case 6:
        return x - z;
      case 7:
        return -x - z;
      case 8:
        return y + z;
      case 9:
        return -y + z;
      case 10:
        return y - z;
      case 11:
        return -y - z;
      case 12:
        return x + y;
      case 13:
        return -y + z;
      case 14:
        return -x + y;
      default:
        return -y - z;
    }
  }

  /// Smooth 3D gradient noise, roughly -1..1.
  static double noise(double x, double y, double z) {
    final fx = x.floorToDouble(), fy = y.floorToDouble(), fz = z.floorToDouble();
    final xi = fx.toInt() & 255, yi = fy.toInt() & 255, zi = fz.toInt() & 255;
    x -= fx;
    y -= fy;
    z -= fz;
    final u = _fade(x), v = _fade(y), w = _fade(z);
    final p = _perm;
    final a = p[xi] + yi, aa = p[a] + zi, ab = p[a + 1] + zi;
    final b = p[xi + 1] + yi, ba = p[b] + zi, bb = p[b + 1] + zi;
    double lerp(double t, double a, double b) => a + t * (b - a);
    return lerp(
      w,
      lerp(
        v,
        lerp(u, _grad(p[aa], x, y, z), _grad(p[ba], x - 1, y, z)),
        lerp(u, _grad(p[ab], x, y - 1, z), _grad(p[bb], x - 1, y - 1, z)),
      ),
      lerp(
        v,
        lerp(u, _grad(p[aa + 1], x, y, z - 1), _grad(p[ba + 1], x - 1, y, z - 1)),
        lerp(u, _grad(p[ab + 1], x, y - 1, z - 1), _grad(p[bb + 1], x - 1, y - 1, z - 1)),
      ),
    );
  }

  /// How far up a gyrus a point is: 1 on top of a fold, 0 in a sulcus.
  /// Sulci are thin winding lines; gyri are the wide rounded ridges between.
  static double gyrus(double x, double y, double z, double side) =>
      smoothstep(0.015, 0.2, folds(x, y, z, side).abs());

  /// The fold field: its zero lines are the sulci.
  static double folds(double x, double y, double z, double side) {
    // Mirror so both hemispheres fold alike but not identically.
    final o = side > 0 ? 0.0 : 17.3;
    // Warp the space so the grooves wind like a brain's rather than a grid.
    final wx = x + 0.05 * noise(x * 4.3 + o, y * 4.3, z * 4.3);
    final wy = y + 0.05 * noise(x * 4.3 + 5.2 + o, y * 4.3, z * 4.3);
    final wz = z + 0.05 * noise(x * 4.3 + o, y * 4.3 + 9.4, z * 4.3);
    return noise(wx * foldScale + o, wy * foldScale * 0.8, wz * foldScale);
  }

  /// How close together the folds are.
  static const double foldScale = 13.0;

  /// Depth of the grooves cut into the smooth shape.
  static const double foldDepth = 0.016;

  static double _cortexField(double x, double y, double z, double side) =>
      hemisphereSdf(x, y, z.abs()) + foldDepth * (1 - gyrus(x, y, z, side));

  /// The cortex point hit by a ray from inside [side]'s hemisphere along
  /// (dx, dy, dz), with its folded normal.
  // Where the rays start: inside the hemisphere, roughly at its middle.
  static const double _ox = -0.05, _oy = 0.02, _oz = 0.27;

  static BrainSurfacePoint cortex(double dx, double dy, double dz, double side) {
    const ox = _ox, oy = _oy, oz = _oz;
    final len = math.sqrt(dx * dx + dy * dy + dz * dz);
    if (len < 1e-9) return cortex(0, 1, 0, side);
    dx /= len;
    dy /= len;
    dz /= len;
    var t = 0.3;
    for (var step = 0; step < 32; step++) {
      final d = hemisphereSdf(ox + dx * t, oy + dy * t, (oz + dz * t).abs());
      t -= d * 0.8;
      if (d.abs() < 0.0015) break;
    }
    var px = ox + dx * t;
    var py = oy + dy * t;
    var pz = side * (oz + dz * t).abs();

    // Sink the sulci into the surface along the smooth normal.
    const eps = 0.004;
    final az = pz.abs();
    final d0 = hemisphereSdf(px, py, az);
    var nx = hemisphereSdf(px + eps, py, az) - d0;
    var ny = hemisphereSdf(px, py + eps, az) - d0;
    var nz = side * (hemisphereSdf(px, py, az + eps) - d0);
    var l = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (l > 1e-9) {
      nx /= l;
      ny /= l;
      nz /= l;
    }
    final fold = folds(px, py, pz, side);
    final g = smoothstep(0.015, 0.2, fold.abs());
    // Less folding along the flat midline wall.
    final sink = foldDepth * (1 - g) * smoothstep(fissure, fissure + 0.06, az);
    px -= nx * sink;
    py -= ny * sink;
    pz -= nz * sink;

    // Normal of the folded surface, so the light catches each gyrus.
    final f0 = _cortexField(px, py, pz, side);
    var fx = _cortexField(px + eps, py, pz, side) - f0;
    var fy = _cortexField(px, py + eps, pz, side) - f0;
    var fz = _cortexField(px, py, pz + eps, side) - f0;
    l = math.sqrt(fx * fx + fy * fy + fz * fz);
    if (l > 1e-9) {
      fx /= l;
      fy /= l;
      fz /= l;
    } else {
      fx = nx;
      fy = ny;
      fz = nz;
    }
    // No grooves drawn along the flat midline wall.
    final drawn = az < fissure + 0.025 ? 1.0 : fold;
    return BrainSurfacePoint(px, py, pz, fx, fy, fz, g, drawn);
  }

  /// The named grooves every brain shows from the side, as lines on [side]'s
  /// surface: Sylvian fissure, central sulcus, the frontal, temporal and
  /// intraparietal sulci, and the parieto-occipital notch.
  static List<List<BrainSurfacePoint>> landmarks(double side) {
    BrainSurfacePoint at(double x, double y, double zt) => towards(x, y, zt, side);
    List<BrainSurfacePoint> line(int n, (double, double, double) Function(double t) f) => [
          for (var i = 0; i <= n; i++)
            () {
              final (x, y, z) = f(i / n);
              return at(x, y, z);
            }(),
        ];
    double wob(double t, double k) => 0.012 * math.sin(t * k);
    return [
      // Sylvian (lateral) fissure.
      line(28, (t) {
        final x = 0.30 - t * 0.56;
        return (x, -0.10 + (0.32 - x) * 0.30 + wob(t, 17), 0.62);
      }),
      // Central sulcus, crown down towards the Sylvian fissure.
      line(28, (t) {
        final y = 0.42 - t * 0.36;
        return (-0.06 + (0.42 - y) * 0.3 + wob(t, 23), y, 0.2 + t * 0.42);
      }),
      // Precentral and postcentral sulci either side of it.
      line(22, (t) {
        final y = 0.38 - t * 0.30;
        return (0.06 + (0.42 - y) * 0.3 + wob(t, 19), y, 0.24 + t * 0.38);
      }),
      line(22, (t) {
        final y = 0.38 - t * 0.28;
        return (-0.19 + (0.42 - y) * 0.26 + wob(t, 21), y, 0.24 + t * 0.38);
      }),
      // Superior and inferior frontal sulci, running to the front.
      line(24, (t) => (0.08 + t * 0.44, 0.26 - t * 0.08 + wob(t, 15), 0.35 + t * 0.1)),
      line(24, (t) => (0.12 + t * 0.4, 0.10 - t * 0.04 + wob(t, 13), 0.5)),
      // Superior temporal sulcus, under and along the Sylvian fissure.
      line(26, (t) {
        final x = 0.22 - t * 0.56;
        return (x, -0.20 + (0.22 - x) * 0.26 + wob(t, 14), 0.62);
      }),
      // Intraparietal sulcus, back across the parietal lobe.
      line(22, (t) => (-0.20 - t * 0.32, 0.22 - t * 0.04 + wob(t, 16), 0.45)),
      // Parieto-occipital notch at the top towards the back.
      line(10, (t) => (-0.46 - t * 0.05, 0.30 - t * 0.12, 0.2 + t * 0.2)),
    ];
  }

  /// The cortex point seen from inside the hemisphere looking at (x, y, |z|).
  static BrainSurfacePoint towards(double x, double y, double z, double side) =>
      cortex(x - _ox, y - _oy, z - _oz, side);

  // ---- cerebellum and brainstem ----

  static const double _cbX = -0.36, _cbY = -0.32, _cbZ = 0.11;
  static const double _cbRx = 0.2, _cbRy = 0.115, _cbRz = 0.21;

  /// The cerebellum on [side]: [u] goes round (0..1), [v] from top to bottom.
  /// Its fine parallel folds (folia) show in [BrainSurfacePoint.gyrus].
  static BrainSurfacePoint cerebellum(double u, double v, double side) {
    final th = u * 2 * math.pi;
    final ph = v * math.pi;
    var ex = math.sin(ph) * math.cos(th);
    var ey = math.cos(ph);
    var ez = math.sin(ph) * math.sin(th);
    // Flatter on top, under the tentorium.
    if (ey > 0) ey *= 0.7;
    final x = _cbX + ex * _cbRx;
    final y = _cbY + ey * _cbRy;
    final z = side * (_cbZ + ez * _cbRz);
    var nx = ex / _cbRx, ny = ey / _cbRy, nz = side * ez / _cbRz;
    final l = math.sqrt(nx * nx + ny * ny + nz * nz);
    nx /= l;
    ny /= l;
    nz /= l;
    // Folia: fine, nearly level stripes that bow down towards the back.
    final bow = (x - _cbX - 0.1) * (x - _cbX - 0.1) * 0.8;
    final wave = math.sin((y + bow) * 130 + 0.5 * noise(x * 6, y * 6, z * 6));
    return BrainSurfacePoint(x, y, z, nx, ny, nz, smoothstep(0.0, 0.5, wave.abs()), wave);
  }

  /// Centre of the brainstem at [v] (0 top, 1 bottom), and its radius.
  static (double x, double y, double r) _stemAxis(double v) {
    final x = -0.10 - v * 0.13;
    final y = -0.14 - v * 0.42;
    // Pons: a rounded bulge a third of the way down, facing forward.
    final pons = math.exp(-math.pow((v - 0.32) / 0.15, 2).toDouble());
    return (x, y, 0.085 + 0.03 * pons - v * 0.03);
  }

  /// The brainstem: [u] goes round, [v] from top (0) to bottom (1).
  static BrainSurfacePoint brainstem(double u, double v) {
    final th = u * 2 * math.pi;
    final (cx, cy, r) = _stemAxis(v);
    final c = math.cos(th), s = math.sin(th);
    // The pons bulges forward more than back.
    final fwd = c > 0 ? 1.0 + 0.35 * math.exp(-math.pow((v - 0.3) / 0.14, 2).toDouble()) : 1.0;
    final x = cx + c * r * fwd;
    final z = s * r * 0.9;
    // Long fibre ridges running down it.
    final ridge = math.cos(th * 7 + v * 1.5);
    return BrainSurfacePoint(x, cy, z, c, 0.12, s, 0.6 + 0.4 * ridge.abs(), ridge);
  }
}
