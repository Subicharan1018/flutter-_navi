import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'instrument_adjust.dart';
import 'instrument_canvas.dart';

String _trim(double v) =>
    v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');

/// The speed in words for a screen reader: "Normal speed", "1.25 times".
String speedWords(double v) => (v - 1.0).abs() < 0.001 ? 'Normal speed' : '${_trim(v)} times';

/// Stroboscopic turntable flywheel for playback speed (`0.5×..2.0×`).
///
/// At `1.0×`, the primary strobe band locks optically stationary via
/// stroboscopic aliasing; slower speeds drift backward, faster speeds drift
/// forward. Drag tangentially around the rim to adjust speed.
class StrobeFlywheel extends StatefulWidget {
  final double speed;
  final ValueChanged<double> onChanged;
  final double size;

  const StrobeFlywheel({
    super.key,
    required this.speed,
    required this.onChanged,
    this.size = 180,
  });

  @override
  State<StrobeFlywheel> createState() => _StrobeFlywheelState();
}

class _StrobeFlywheelState extends State<StrobeFlywheel> with SingleTickerProviderStateMixin {
  static const List<double> _detents = [0.75, 1.0, 1.25, 1.5, 2.0];
  static const int _grainCount = 260;

  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 6),
    onTick: _onTick,
  );
  final PointBuckets _grain = PointBuckets(360);

  // [0] = platter angle, [1] = strobe phase (read live by painter without widget rebuilds).
  final Float64List _phases = Float64List(2);

  // Precomputed brushed platter polar grain unit dirs + normalized radius + intensity.
  late final Float32List _grainUx = Float32List(_grainCount);
  late final Float32List _grainUy = Float32List(_grainCount);
  late final Float32List _grainR = Float32List(_grainCount);
  late final Float32List _grainInt = Float32List(_grainCount);

  double? _lastAngle;

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _grainCount; i++) {
      final a = hash01(i * 19 + 3) * math.pi * 2;
      _grainUx[i] = math.cos(a);
      _grainUy[i] = math.sin(a);
      _grainR[i] = hash01(i * 31 + 7);
      _grainInt[i] = 0.22 + hash01(i * 11) * 0.35;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments);
  }

  @override
  void didUpdateWidget(StrobeFlywheel old) {
    super.didUpdateWidget(old);
    if ((old.speed - widget.speed).abs() > 0.001) {
      _clock.reduced ? _clock.bump() : _clock.wake();
    }
  }

  void _onTick(double dt) {
    _phases[0] += dt * widget.speed * 1.4;
    // Stroboscopic lock at 1.0x: stationary when speed == 1.0.
    _phases[1] += dt * (widget.speed - 1.0) * 3.2;
  }

  void _onPanStart(DragStartDetails d, Size s) {
    final c = s.center(Offset.zero);
    _lastAngle = math.atan2(d.localPosition.dy - c.dy, d.localPosition.dx - c.dx);
    _clock.wake();
  }

  void _onPanUpdate(DragUpdateDetails d, Size s) {
    final c = s.center(Offset.zero);
    final a = math.atan2(d.localPosition.dy - c.dy, d.localPosition.dx - c.dx);
    if (_lastAngle != null) {
      var delta = a - _lastAngle!;
      if (delta > math.pi) delta -= math.pi * 2;
      if (delta < -math.pi) delta += math.pi * 2;
      final next = (widget.speed + delta * 0.28).clamp(0.5, 2.0).toDouble();
      final snapped = ((next * 20).round() / 20.0).clamp(0.5, 2.0);
      if ((snapped - widget.speed).abs() >= 0.04) {
        for (final dt in _detents) {
          if ((snapped - dt).abs() < 0.025 && (widget.speed - dt).abs() >= 0.025) {
            HapticFeedback.selectionClick();
            break;
          }
        }
        widget.onChanged(snapped);
      }
    }
    _lastAngle = a;
  }

  /// Keyboard steps click at the same detents as a drag.
  void _keyChanged(double v) {
    if (_detents.any((d) => (v - d).abs() < 0.001)) HapticFeedback.selectionClick();
    widget.onChanged(v);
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
    return InstrumentAdjust(
      label: 'Playback speed',
      value: widget.speed,
      min: 0.5,
      max: 2.0,
      step: 0.05,
      valueText: speedWords,
      onChanged: _keyChanged,
      radius: widget.size / 2,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _onPanStart(d, Size.square(widget.size)),
        onPanUpdate: (d) => _onPanUpdate(d, Size.square(widget.size)),
        onPanEnd: (_) => _lastAngle = null,
        child: RepaintBoundary(
          child: SizedBox.square(
            dimension: widget.size,
            child: CustomPaint(
              painter: _FlywheelPainter(
                repaint: _clock,
                grain: _grain,
                grainUx: _grainUx,
                grainUy: _grainUy,
                grainR: _grainR,
                grainInt: _grainInt,
                phases: _phases,
                speed: widget.speed,
                ink: t.accent,
              ),
              child: Center(
                child: Text(
                  '${_trim(widget.speed)}×',
                  style: t.title3.copyWith(
                    color: t.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FlywheelPainter extends CustomPainter {
  final PointBuckets grain;
  final Float32List grainUx;
  final Float32List grainUy;
  final Float32List grainR;
  final Float32List grainInt;
  final Float64List phases;
  final double speed;
  final Color ink;

  final Paint _tickPaint = Paint()..strokeCap = StrokeCap.round;
  final Paint _ringPaint = Paint()..style = PaintingStyle.stroke;
  final Paint _dotPaint = Paint();

  _FlywheelPainter({
    required Listenable repaint,
    required this.grain,
    required this.grainUx,
    required this.grainUy,
    required this.grainR,
    required this.grainInt,
    required this.phases,
    required this.speed,
    required this.ink,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final cx = c.dx;
    final cy = c.dy;
    final outer = size.shortestSide * 0.46;
    final mid = size.shortestSide * 0.37;
    final hub = size.shortestSide * 0.24;
    final platterSpan = outer - hub;

    final angle = phases[0];
    final strobePhase = phases[1];

    // Machined brushed-platter grain rotated via 1 cos/sin pair.
    grain.clear();
    final cosA = math.cos(angle);
    final sinA = math.sin(angle);
    for (var i = 0; i < grainUx.length; i++) {
      final ux0 = grainUx[i];
      final uy0 = grainUy[i];
      final ux = ux0 * cosA - uy0 * sinA;
      final uy = ux0 * sinA + uy0 * cosA;
      final r = hub + grainR[i] * platterSpan;
      grain.add(cx + ux * r, cy + uy * r, grainInt[i]);
    }
    grain.paint(canvas, ink, baseStroke: 1.0, peakStroke: 1.4);

    // Outer stroboscopic lock band (48 cached unit dirs rotated via 1 cos/sin pair).
    const dots = 48;
    final dirs = unitRingDirs(dots);
    final cosS = math.cos(strobePhase);
    final sinS = math.sin(strobePhase);
    final majorColor = ink.withValues(alpha: 0.85);
    final minorColor = ink.withValues(alpha: 0.30);
    for (var i = 0; i < dots; i++) {
      final ux0 = dirs[i * 2];
      final uy0 = dirs[i * 2 + 1];
      final ux = ux0 * cosS - uy0 * sinS;
      final uy = ux0 * sinS + uy0 * cosS;
      final major = i % 4 == 0;
      final r0 = outer - (major ? 7.0 : 4.0);
      _tickPaint
        ..color = major ? majorColor : minorColor
        ..strokeWidth = major ? 2.1 : 1.1;
      canvas.drawLine(
        Offset(cx + ux * r0, cy + uy * r0),
        Offset(cx + ux * outer, cy + uy * outer),
        _tickPaint,
      );
    }

    _ringPaint
      ..strokeWidth = 0.75
      ..color = ink.withValues(alpha: 0.20);
    canvas.drawCircle(c, mid, _ringPaint);

    final frac = ((speed - 0.5) / 1.5).clamp(0.0, 1.0);
    final needleA = -math.pi * 0.75 + frac * math.pi * 1.5;
    _dotPaint.color = ink;
    canvas.drawCircle(c + Offset(math.cos(needleA), math.sin(needleA)) * mid, 4.0, _dotPaint);

    _ringPaint
      ..strokeWidth = 1.0
      ..color = ink.withValues(alpha: 0.32);
    canvas.drawCircle(c, hub, _ringPaint);
  }

  @override
  bool shouldRepaint(_FlywheelPainter old) => old.speed != speed || old.ink != ink;
}
