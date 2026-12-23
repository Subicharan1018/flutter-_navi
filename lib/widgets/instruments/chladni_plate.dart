import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import '../../features/equalizer/logic/eq_model.dart' show kEqFrequencyLabels;
import 'instrument_canvas.dart';

/// The curve in words: its biggest change (a boost or a cut), else "No boost
/// or cut". (Not "Flat": the preset name above it can already say that.)
String chladniSummary(List<double> gains, {required bool enabled}) {
  if (!enabled) return 'Equalizer off';
  var peak = 0;
  var dip = 0;
  for (var i = 1; i < gains.length; i++) {
    if (gains[i] > gains[peak]) peak = i;
    if (gains[i] < gains[dip]) dip = i;
  }
  String db(double v) {
    final r = (v * 10).round() / 10;
    final s = r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(1);
    return r > 0 ? '+$s' : s;
  }
  String at(int i) => i < kEqFrequencyLabels.length ? kEqFrequencyLabels[i] : 'band ${i + 1}';
  if (gains.isEmpty) return 'No boost or cut';
  final up = gains[peak];
  final down = gains[dip];
  if (up < 0.05 && down > -0.05) return 'No boost or cut';
  return up >= -down ? 'Peak ${db(up)} dB at ${at(peak)}' : 'Deepest cut ${db(down)} dB at ${at(dip)}';
}

/// Monochrome Chladni standing-wave sand plate driven by the 6 EQ band gains
/// (`[60, 150, 400, 1000, 2400, 15000] Hz`).
///
/// ~2,400 sand grains bounce away from anti-nodes and settle onto crisp nodal
/// lines (`|F(x, y)| ≈ 0`). Modal potential and finite-difference gradients are
/// precomputed on a 49×49 bilinear lookup grid whenever gains change so
/// stepping physics performs zero trigonometric calls per frame.
class ChladniPlate extends StatefulWidget {
  final List<double> gains;
  final bool enabled;
  final int? activeBand;

  /// Peak boost in dB above 0 (from `bankPeakDb`), compressing plate headroom.
  final double peakBoostDb;

  /// Writes [chladniSummary] under the plate. Off when the plate is only a
  /// backdrop and the host already shows the values.
  final bool showSummary;

  const ChladniPlate({
    super.key,
    required this.gains,
    required this.enabled,
    this.activeBand,
    this.peakBoostDb = 0,
    this.showSummary = false,
  });

  @override
  State<ChladniPlate> createState() => _ChladniPlateState();
}

class _ChladniPlateState extends State<ChladniPlate> with SingleTickerProviderStateMixin {
  static const int _grainCount = 2400;
  static const int _lutN = 49;

  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 4),
    onTick: _onTick,
  );
  final PointBuckets _buckets = PointBuckets(_grainCount);

  // Preallocated particle state: x, y in -1..1, vx, vy, and per-grain energy.
  final Float32List _px = Float32List(_grainCount);
  final Float32List _py = Float32List(_grainCount);
  final Float32List _vx = Float32List(_grainCount);
  final Float32List _vy = Float32List(_grainCount);
  final Float32List _energy = Float32List(_grainCount);

  // Precomputed 2D modal potential |F| and gradient tables (rebuilt only on gain/enable change).
  final Float32List _lutAbs = Float32List(_lutN * _lutN);
  final Float32List _lutGx = Float32List(_lutN * _lutN);
  final Float32List _lutGy = Float32List(_lutN * _lutN);

  int _stepSeed = 1;
  int _activeSteps = 0;

  // Standing-wave modal pairs (m, n) mapped to the 6 EQ bands (bass -> treble).
  static const List<(int, int)> _modes = [
    (1, 2), // 60 Hz
    (2, 3), // 150 Hz
    (3, 4), // 400 Hz
    (3, 5), // 1 kHz
    (4, 7), // 2.4 kHz
    (5, 8), // 15 kHz
  ];

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _grainCount; i++) {
      _px[i] = hash01(i * 17 + 3) * 2 - 1;
      _py[i] = hash01(i * 31 + 11) * 2 - 1;
    }
    _rebuildLut();
    _preSettleStatic(36);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments);
    if (_clock.reduced) {
      _preSettleStatic(24);
      _clock.bump();
    }
  }

  @override
  void didUpdateWidget(ChladniPlate old) {
    super.didUpdateWidget(old);
    final modalChanged = !listEquals(old.gains, widget.gains) || old.enabled != widget.enabled;
    final bandChanged = old.activeBand != widget.activeBand;
    if (!modalChanged && !bandChanged) return;
    if (modalChanged) _rebuildLut();
    _activeSteps = 0;
    if (_clock.reduced) {
      _preSettleStatic(28);
      _clock.bump();
    } else {
      _agitate(0.35);
      _clock.wake();
    }
  }

  void _agitate(double kick) {
    for (var i = 0; i < _grainCount; i++) {
      _stepSeed = (_stepSeed * 1664525 + 1013904223) & 0x7fffffff;
      final a = hash01(_stepSeed) * math.pi * 2;
      _vx[i] += math.cos(a) * kick * 0.12;
      _vy[i] += math.sin(a) * kick * 0.12;
    }
  }

  void _preSettleStatic(int steps) {
    for (var s = 0; s < steps; s++) {
      _stepPhysics(0.032);
    }
  }

  @pragma('vm:prefer-inline')
  double _fieldAt(double x, double y) {
    if (!widget.enabled) {
      return 0.4 *
          (math.cos(2 * math.pi * x) * math.cos(1 * math.pi * y) -
              math.cos(1 * math.pi * x) * math.cos(2 * math.pi * y));
    }
    var sum = 0.0;
    var norm = 0.0;
    for (var b = 0; b < _modes.length && b < widget.gains.length; b++) {
      final g = widget.gains[b];
      final w = 0.18 + (g.abs() / 12.0) * 1.15;
      final sign = g < -0.5 ? -1.0 : 1.0;
      final (m, n) = _modes[b];
      final term = math.cos(n * math.pi * x) * math.cos(m * math.pi * y) -
          math.cos(m * math.pi * x) * math.cos(n * math.pi * y);
      sum += sign * w * term;
      norm += w;
    }
    return norm > 0 ? sum / norm : 0;
  }

  void _rebuildLut() {
    const span = _lutN - 1;
    const h = 2.0 / span;
    const inv2h = 0.5 / h;
    for (var iy = 0; iy < _lutN; iy++) {
      final y = -1.0 + iy * h;
      final row = iy * _lutN;
      for (var ix = 0; ix < _lutN; ix++) {
        final x = -1.0 + ix * h;
        _lutAbs[row + ix] = _fieldAt(x, y).abs();
      }
    }
    for (var iy = 0; iy < _lutN; iy++) {
      final row = iy * _lutN;
      final yPrev = iy > 0 ? (iy - 1) * _lutN : row;
      final yNext = iy < span ? (iy + 1) * _lutN : row;
      final dyScale = (iy == 0 || iy == span) ? (1.0 / h) : inv2h;
      for (var ix = 0; ix < _lutN; ix++) {
        final xPrev = ix > 0 ? ix - 1 : ix;
        final xNext = ix < span ? ix + 1 : ix;
        final dxScale = (ix == 0 || ix == span) ? (1.0 / h) : inv2h;
        _lutGx[row + ix] = (_lutAbs[row + xNext] - _lutAbs[row + xPrev]) * dxScale;
        _lutGy[row + ix] = (_lutAbs[yNext + ix] - _lutAbs[yPrev + ix]) * dyScale;
      }
    }
  }

  double _stepPhysics(double dt) {
    const span = _lutN - 1;
    final agitateScale = widget.enabled ? 0.42 : 0.15;
    final gradStep = 0.055 * dt * 30;
    var velSqSum = 0.0;

    for (var i = 0; i < _grainCount; i++) {
      var x = _px[i];
      var y = _py[i];

      // Bilinear interpolation of |F| and gradient (zero trig calls).
      final fx = ((x + 1.0) * 0.5 * span).clamp(0.0, span - 0.0001);
      final fy = ((y + 1.0) * 0.5 * span).clamp(0.0, span - 0.0001);
      final ix = fx.toInt();
      final iy = fy.toInt();
      final tx = fx - ix;
      final ty = fy - iy;
      final otx = 1.0 - tx;
      final oty = 1.0 - ty;

      final i00 = iy * _lutN + ix;
      final i10 = i00 + 1;
      final i01 = i00 + _lutN;
      final i11 = i01 + 1;
      final w00 = otx * oty;
      final w10 = tx * oty;
      final w01 = otx * ty;
      final w11 = tx * ty;

      final af = _lutAbs[i00] * w00 + _lutAbs[i10] * w10 + _lutAbs[i01] * w01 + _lutAbs[i11] * w11;
      final gx = _lutGx[i00] * w00 + _lutGx[i10] * w10 + _lutGx[i01] * w01 + _lutGx[i11] * w11;
      final gy = _lutGy[i00] * w00 + _lutGy[i10] * w10 + _lutGy[i01] * w01 + _lutGy[i11] * w11;
      _energy[i] = af;

      _stepSeed = (_stepSeed * 1664525 + 1013904223) & 0x7fffffff;
      final jx = ((_stepSeed / 0x7fffffff) - 0.5) * 2.0;
      _stepSeed = (_stepSeed * 1664525 + 1013904223) & 0x7fffffff;
      final jy = ((_stepSeed / 0x7fffffff) - 0.5) * 2.0;

      final kick = af * agitateScale * 0.045;
      final vx = _vx[i] * 0.72 - gx * gradStep + jx * kick;
      final vy = _vy[i] * 0.72 - gy * gradStep + jy * kick;
      velSqSum += vx * vx + vy * vy;

      x += vx;
      y += vy;
      var nvx = vx;
      var nvy = vy;

      if (x < -1.0) {
        x = -1.0 + (-1.0 - x) * 0.4;
        nvx = nvx.abs() * 0.5;
      } else if (x > 1.0) {
        x = 1.0 - (x - 1.0) * 0.4;
        nvx = -nvx.abs() * 0.5;
      }
      if (y < -1.0) {
        y = -1.0 + (-1.0 - y) * 0.4;
        nvy = nvy.abs() * 0.5;
      } else if (y > 1.0) {
        y = 1.0 - (y - 1.0) * 0.4;
        nvy = -nvy.abs() * 0.5;
      }
      _px[i] = x;
      _py[i] = y;
      _vx[i] = nvx;
      _vy[i] = nvy;
    }
    return velSqSum / _grainCount;
  }

  void _onTick(double dt) {
    final avgVelSq = _stepPhysics(dt);
    _activeSteps++;
    if (_activeSteps > 14 && avgVelSq < 8e-7) {
      _clock.sleep();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final summary = chladniSummary(widget.gains, enabled: widget.enabled);
    final plate = IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _ChladniPainter(
            repaint: _clock,
            buckets: _buckets,
            px: _px,
            py: _py,
            energy: _energy,
            enabled: widget.enabled,
            activeBand: widget.activeBand,
            peakBoostDb: widget.peakBoostDb,
            ink: t.accent,
          ),
        ),
      ),
    );
    return instrumentSemantics(
      label: 'Equalizer plate',
      value: summary,
      child: !widget.showSummary
          ? plate
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: plate),
                const SizedBox(height: Space.xs),
                ExcludeSemantics(
                  child: Text(
                    summary,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: t.footnote.copyWith(color: t.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
              ],
            ),
    );
  }
}

class _ChladniPainter extends CustomPainter {
  final PointBuckets buckets;
  final Float32List px;
  final Float32List py;
  final Float32List energy;
  final bool enabled;
  final int? activeBand;
  final double peakBoostDb;
  final Color ink;
  final Paint _borderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.75;

  _ChladniPainter({
    required Listenable repaint,
    required this.buckets,
    required this.px,
    required this.py,
    required this.energy,
    required this.enabled,
    required this.activeBand,
    required this.peakBoostDb,
    required this.ink,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    paintEtchedPlate(canvas, size, ink, grainCount: 180);

    // Headroom compression inset: boosting bands shrinks the dynamic envelope.
    final compression = (peakBoostDb / 14.0).clamp(0.0, 0.22);
    final insetX = size.width * compression * 0.35;
    final insetY = size.height * compression * 0.35;
    final w = size.width - insetX * 2;
    final h = size.height - insetY * 2;

    if (compression > 0.01 && enabled) {
      _borderPaint.color = ink.withValues(alpha: 0.16);
      canvas.drawRect(Rect.fromLTWH(insetX, insetY, w, h), _borderPaint);
    }

    buckets.clear();
    final n = px.length;
    // Off: the resting figure, quieter but still readable (not loose specks).
    final dim = enabled ? 1.0 : 0.6;
    final bandScale = activeBand != null ? 0.96 : 0.80;
    for (var i = 0; i < n; i++) {
      final sx = insetX + (px[i] * 0.5 + 0.5) * w;
      final sy = insetY + (py[i] * 0.5 + 0.5) * h;
      final settle = (1.0 - energy[i] * 1.45).clamp(0.06, 1.0) * dim;
      buckets.add(sx, sy, settle * bandScale);
    }
    buckets.paint(canvas, ink, baseStroke: 1.15, peakStroke: 1.75);
  }

  @override
  bool shouldRepaint(_ChladniPainter old) =>
      old.enabled != enabled ||
      old.activeBand != activeBand ||
      old.peakBoostDb != peakBoostDb ||
      old.ink != ink;
}
