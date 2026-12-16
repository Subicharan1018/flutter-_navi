import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// Radial acoustic sonar membrane for song recognition (`RecognizeSheet`).
///
/// Deforms a 120-vertex perimeter + concentric echo rings + ambient sonar dust
/// using live `amplitude` (`0..1`) plus smooth internal breathing while
/// `listening`, then tightens into a vernier crosshair during `identifying`.
class SonarMembrane extends StatefulWidget {
  final bool listening;
  final bool identifying;
  final double amplitude;
  final double size;
  final Widget? center;

  const SonarMembrane({
    super.key,
    required this.listening,
    this.identifying = false,
    this.amplitude = 0.35,
    this.size = 184,
    this.center,
  });

  @override
  State<SonarMembrane> createState() => _SonarMembraneState();
}

class _SonarMembraneState extends State<SonarMembrane> with SingleTickerProviderStateMixin {
  static const int _dustCount = 240;

  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: null,
  );
  final PointBuckets _dust = PointBuckets(420);

  late final Float32List _dustUx = Float32List(_dustCount);
  late final Float32List _dustUy = Float32List(_dustCount);
  late final Float32List _dustR = Float32List(_dustCount);
  late final Float32List _dustInt = Float32List(_dustCount);

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _dustCount; i++) {
      final a = hash01(i * 11 + 3) * math.pi * 2;
      _dustUx[i] = math.cos(a);
      _dustUy[i] = math.sin(a);
      _dustR[i] = hash01(i * 23 + 7);
      _dustInt[i] = 0.2 + hash01(i * 31) * 0.65;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments && (widget.listening || widget.identifying));
  }

  @override
  void didUpdateWidget(SonarMembrane old) {
    super.didUpdateWidget(old);
    if (old.listening != widget.listening || old.identifying != widget.identifying) {
      _clock.setEnabled(widget.listening || widget.identifying);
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
    return instrumentSemantics(
      label: 'Song recognition sonar',
      value: widget.listening
          ? 'Listening for music'
          : widget.identifying
              ? 'Identifying a song'
              : 'Waiting for a recording',
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(
            painter: _SonarPainter(
              clock: _clock,
              dust: _dust,
              dustUx: _dustUx,
              dustUy: _dustUy,
              dustR: _dustR,
              dustInt: _dustInt,
              listening: widget.listening,
              identifying: widget.identifying,
              amplitude: widget.amplitude.clamp(0.0, 1.0),
              ink: t.accent,
            ),
            child: Center(child: widget.center),
          ),
        ),
      ),
    );
  }
}

class _SonarPainter extends CustomPainter {
  final InstrumentTicker clock;
  final PointBuckets dust;
  final Float32List dustUx;
  final Float32List dustUy;
  final Float32List dustR;
  final Float32List dustInt;
  final bool listening;
  final bool identifying;
  final double amplitude;
  final Color ink;

  final Path _membrane = Path();
  final Paint _tickPaint = Paint()
    ..strokeWidth = 1.0
    ..strokeCap = StrokeCap.round;
  final Paint _ringPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.1;
  final Paint _membranePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.6;

  _SonarPainter({
    required this.clock,
    required this.dust,
    required this.dustUx,
    required this.dustUy,
    required this.dustR,
    required this.dustInt,
    required this.listening,
    required this.identifying,
    required this.amplitude,
    required this.ink,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    final time = clock.elapsed;
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final c = Offset(cx, cy);
    final baseR = size.shortestSide * 0.28;
    final maxR = size.shortestSide * 0.48;
    final radialSpan = maxR - baseR;
    final effAmp = listening ? (amplitude + 0.14 * math.sin(time * 2.8)).clamp(0.0, 1.0) : amplitude;

    // 36 radial vernier degree ticks via cached unit dirs + optional rotation.
    final tickDirs = unitRingDirs(36);
    final rotT = identifying ? time * 0.6 : 0.0;
    final cosT = math.cos(rotT);
    final sinT = math.sin(rotT);
    final majorColor = ink.withValues(alpha: 0.34);
    final minorColor = ink.withValues(alpha: 0.14);
    for (var i = 0; i < 36; i++) {
      final ux0 = tickDirs[i * 2];
      final uy0 = tickDirs[i * 2 + 1];
      final ux = ux0 * cosT - uy0 * sinT;
      final uy = ux0 * sinT + uy0 * cosT;
      final major = i % 3 == 0;
      final r0 = maxR - (major ? 7.0 : 3.0);
      _tickPaint.color = major ? majorColor : minorColor;
      canvas.drawLine(
        Offset(cx + ux * r0, cy + uy * r0),
        Offset(cx + ux * maxR, cy + uy * maxR),
        _tickPaint,
      );
    }

    // Echo ripples.
    final ringSpeed = identifying ? 0.9 : 0.45;
    final ringBaseAlpha = listening ? 0.35 + effAmp * 0.25 : 0.28;
    for (var r = 0; r < 3; r++) {
      final p = ((time * ringSpeed + r / 3.0) % 1.0);
      final rad = baseR + radialSpan * p;
      _ringPaint.color = ink.withValues(alpha: (1.0 - p) * ringBaseAlpha);
      canvas.drawCircle(c, rad, _ringPaint);
    }

    // Deformed acoustic membrane perimeter (using cached 120-vertex ring dirs & angle addition).
    const segs = 120;
    final dirs120 = unitRingDirs(segs);
    final ampScale = listening ? (2.5 + effAmp * 14.0) : (identifying ? 2.0 : 1.0);
    final sinP1 = math.sin(time * 4.5);
    final cosP1 = math.cos(time * 4.5);
    final cosP2 = math.cos(-time * 3.1);
    final sinP2 = math.sin(-time * 3.1);

    _membrane.reset();
    for (var i = 0; i < segs; i++) {
      final ux = dirs120[i * 2];
      final uy = dirs120[i * 2 + 1];
      final idx6 = (i * 6) % segs;
      final idx11 = (i * 11) % segs;
      final s6 = dirs120[idx6 * 2 + 1];
      final c6 = dirs120[idx6 * 2];
      final c11 = dirs120[idx11 * 2];
      final s11 = dirs120[idx11 * 2 + 1];
      final sin6 = s6 * cosP1 + c6 * sinP1;
      final cos11 = c11 * cosP2 - s11 * sinP2;
      final rr = baseR + 10.0 + (sin6 * 0.55 + cos11 * 0.45) * ampScale;
      final x = cx + ux * rr;
      final y = cy + uy * rr;
      if (i == 0) {
        _membrane.moveTo(x, y);
      } else {
        _membrane.lineTo(x, y);
      }
    }
    _membrane.close();
    _membranePaint.color = ink.withValues(alpha: 0.85);
    canvas.drawPath(_membrane, _membranePaint);

    // Ambient sonar dust grains rotated cleanly without trig per dot.
    dust.clear();
    final dRot = time * 0.12;
    final dCos = math.cos(dRot);
    final dSin = math.sin(dRot);
    for (var i = 0; i < dustUx.length; i++) {
      final ux0 = dustUx[i];
      final uy0 = dustUy[i];
      final ux = ux0 * dCos - uy0 * dSin;
      final uy = ux0 * dSin + uy0 * dCos;
      final rr = baseR + dustR[i] * radialSpan;
      dust.add(cx + ux * rr, cy + uy * rr, dustInt[i]);
    }
    dust.paint(canvas, ink, baseStroke: 1.0, peakStroke: 1.5);
  }

  @override
  bool shouldRepaint(_SonarPainter old) =>
      old.listening != listening ||
      old.identifying != identifying ||
      old.amplitude != amplitude ||
      old.ink != ink;
}
