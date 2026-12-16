import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// Monochrome barometric wind-field & streamline canvas for Flow and weather
/// context.
///
/// `familiarShare` keeps streamlines laminar and calm; `freshShare` adds gentle
/// cross-currents; `exploreShare` introduces curling atmospheric eddies.
class IsobarWindField extends StatefulWidget {
  final double familiarShare;
  final double freshShare;
  final double exploreShare;
  final double temperatureC;
  final double humidityPct;
  final bool active;
  final double height;

  const IsobarWindField({
    super.key,
    this.familiarShare = 0.5,
    this.freshShare = 0.3,
    this.exploreShare = 0.2,
    this.temperatureC = 26,
    this.humidityPct = 60,
    this.active = true,
    this.height = 116,
  });

  @override
  State<IsobarWindField> createState() => _IsobarWindFieldState();
}

class _IsobarWindFieldState extends State<IsobarWindField> with SingleTickerProviderStateMixin {
  static const int _count = 360;

  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 7),
    onTick: _stepField,
  );
  final PointBuckets _buckets = PointBuckets(_count * 3);

  final Float32List _px = Float32List(_count);
  final Float32List _py = Float32List(_count);
  final Float32List _vx = Float32List(_count);
  final Float32List _vy = Float32List(_count);

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _count; i++) {
      _px[i] = hash01(i * 19 + 5);
      _py[i] = hash01(i * 37 + 13);
    }
    _stepField(0.03);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: desktopInstruments && widget.active);
  }

  @override
  void didUpdateWidget(IsobarWindField old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active ||
        old.familiarShare != widget.familiarShare ||
        old.exploreShare != widget.exploreShare) {
      _clock.setEnabled(widget.active);
      if (widget.active && !_clock.reduced) _clock.wake();
    }
  }

  void _stepField(double dt) {
    final t = _clock.elapsed;
    final turbulence = 0.25 + widget.exploreShare * 2.2 + widget.freshShare * 0.7;
    final baseSpeed = 0.14 + (widget.temperatureC.clamp(10, 42) - 10) / 140.0;
    final tx = t * 0.35;
    final ty = -t * 0.2;
    for (var i = 0; i < _count; i++) {
      var x = _px[i];
      var y = _py[i];
      final n = noise2d(x * 3.4 + tx, y * 3.4 + ty);
      final angle = n * math.pi * turbulence;
      final vx = math.cos(angle) * baseSpeed;
      final vy = math.sin(angle) * baseSpeed * 0.55;
      _vx[i] = vx;
      _vy[i] = vy;
      x += vx * dt;
      y += vy * dt;
      if (x > 1.0) x -= 1.0;
      if (x < 0.0) x += 1.0;
      if (y > 1.0) y -= 1.0;
      if (y < 0.0) y += 1.0;
      _px[i] = x;
      _py[i] = y;
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!desktopInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    return instrumentSemantics(
      label: 'Flow mix balance wind field',
      value:
          '${(widget.familiarShare * 100).round()} percent familiar, ${(widget.freshShare * 100).round()} percent fresh, ${(widget.exploreShare * 100).round()} percent explore',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _clock.wake,
        child: RepaintBoundary(
          child: SizedBox(
            height: widget.height,
            width: double.infinity,
            child: CustomPaint(
              painter: _IsobarPainter(
                repaint: _clock,
                buckets: _buckets,
                px: _px,
                py: _py,
                vx: _vx,
                vy: _vy,
                humidityPct: widget.humidityPct,
                active: widget.active,
                ink: t.accent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IsobarPainter extends CustomPainter {
  final PointBuckets buckets;
  final Float32List px;
  final Float32List py;
  final Float32List vx;
  final Float32List vy;
  final double humidityPct;
  final bool active;
  final Color ink;

  final Paint _contourPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.65;
  List<Path>? _cachedContours;
  Size? _cachedSize;
  int _cachedContourCount = -1;

  _IsobarPainter({
    required Listenable repaint,
    required this.buckets,
    required this.px,
    required this.py,
    required this.vx,
    required this.vy,
    required this.humidityPct,
    required this.active,
    required this.ink,
  }) : super(repaint: repaint);

  void _ensureContours(Size size) {
    final count = 3 + (humidityPct / 30).round().clamp(1, 3);
    if (_cachedContours != null && _cachedSize == size && _cachedContourCount == count) return;
    _cachedSize = size;
    _cachedContourCount = count;
    final list = <Path>[];
    for (var c = 0; c < count; c++) {
      final path = Path();
      final baseY = size.height * (0.2 + 0.6 * (c / count));
      for (var s = 0; s <= 32; s++) {
        final u = s / 32.0;
        final dy = noise2d(u * 2.5 + c * 1.7, c * 0.9) * 14.0;
        final x = u * size.width;
        final y = baseY + dy;
        if (s == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      list.add(path);
    }
    _cachedContours = list;
  }

  @override
  void paint(Canvas canvas, Size size) {
    paintEtchedPlate(canvas, size, ink, grainCount: 120);
    _ensureContours(size);
    _contourPaint.color = ink.withValues(alpha: 0.11);
    for (final path in _cachedContours!) {
      canvas.drawPath(path, _contourPaint);
    }

    buckets.clear();
    final dim = active ? 1.0 : 0.42;
    for (var i = 0; i < px.length; i++) {
      final x = px[i] * size.width;
      final y = py[i] * size.height;
      buckets.add(x, y, 0.88 * dim);
      buckets.add(x - vx[i] * 26, y - vy[i] * 26, 0.45 * dim);
      buckets.add(x - vx[i] * 52, y - vy[i] * 52, 0.20 * dim);
    }
    buckets.paint(canvas, ink, baseStroke: 1.05, peakStroke: 1.7);
  }

  @override
  bool shouldRepaint(_IsobarPainter old) =>
      old.active != active || old.humidityPct != humidityPct || old.ink != ink;
}
