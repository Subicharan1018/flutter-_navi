import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'instrument_adjust.dart';
import 'instrument_canvas.dart';

/// 1) **EclipseDial** — Sleep timer instrument.
///
/// Drag around the lunar rim, or use the arrow keys, to set minutes
/// (`5..maxMinutes`). [minutes] is null while no timer runs: the dial then
/// reads "Off" and the first key or drag starts it. The white lunar disc
/// eclipses toward black as [remainingFraction] approaches zero.
class EclipseDial extends StatelessWidget {
  final int? minutes;
  final int maxMinutes;
  final double remainingFraction;
  final ValueChanged<int> onChanged;
  final double size;

  /// What the dial reads while [minutes] is null ("Off", "End of song").
  final String idleText;

  const EclipseDial({
    super.key,
    required this.minutes,
    this.maxMinutes = 90,
    this.remainingFraction = 1.0,
    required this.onChanged,
    this.size = 168,
    this.idleText = 'Off',
  });

  static const int _min = 5;

  void _pick(Offset local, Size s) {
    final c = s.center(Offset.zero);
    final d = local - c;
    var a = math.atan2(d.dy, d.dx) + math.pi / 2;
    if (a < 0) a += math.pi * 2;
    final frac = (a / (math.pi * 2)).clamp(0.05, 1.0);
    final m = (frac * maxMinutes).round().clamp(_min, maxMinutes);
    if (m != minutes) {
      HapticFeedback.selectionClick();
      onChanged(m);
    }
  }

  static String words(int m) => m == 1 ? '1 minute' : '$m minutes';

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final m = minutes;
    return InstrumentAdjust(
      label: 'Sleep timer',
      // 0 while idle, so any key lands on the first real value. A running
      // timer can show less than the 5 minute minimum it can be set to.
      value: (m ?? 0).toDouble(),
      min: _min.toDouble(),
      max: maxMinutes.toDouble(),
      step: 1,
      valueText: (v) => v <= 0 ? idleText : words(v.round()),
      onChanged: (v) => onChanged(v.round()),
      radius: size / 2,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _pick(d.localPosition, Size.square(size)),
        onPanUpdate: (d) => _pick(d.localPosition, Size.square(size)),
        child: RepaintBoundary(
          child: SizedBox.square(
            dimension: size,
            child: CustomPaint(
              painter: _EclipsePainter(
                fraction: ((m ?? 0) / maxMinutes).clamp(0.0, 1.0),
                remaining: m == null ? 0.0 : remainingFraction.clamp(0.0, 1.0),
                ink: t.accent,
                ground: t.bgBase,
              ),
              child: Center(
                child: Text(
                  m == null ? idleText : '$m min',
                  style: t.headline.copyWith(
                    color: m == null ? t.textSecondary : t.textPrimary,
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

class _EclipsePainter extends CustomPainter {
  final double fraction;
  final double remaining;
  final Color ink;
  final Color ground;
  final Paint _stroke = Paint()..style = PaintingStyle.stroke;
  final Paint _fill = Paint();
  final Path _clip = Path();

  _EclipsePainter({
    required this.fraction,
    required this.remaining,
    required this.ink,
    required this.ground,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final rim = size.shortestSide * 0.44;
    final disc = size.shortestSide * 0.27;

    // 24 lunar rim ticks using cached unit ring vectors.
    final dirs = unitRingDirs(24, startAngle: -math.pi / 2);
    final majorColor = ink.withValues(alpha: 0.55);
    final minorColor = ink.withValues(alpha: 0.22);
    for (var i = 0; i < 24; i++) {
      final ux = dirs[i * 2];
      final uy = dirs[i * 2 + 1];
      final major = i % 6 == 0;
      final r0 = rim - (major ? 8 : 4);
      _stroke
        ..strokeWidth = major ? 1.4 : 0.9
        ..strokeCap = StrokeCap.butt
        ..color = major ? majorColor : minorColor;
      canvas.drawLine(
        Offset(c.dx + ux * r0, c.dy + uy * r0),
        Offset(c.dx + ux * rim, c.dy + uy * rim),
        _stroke,
      );
    }

    // Lit duration arc.
    _stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.5
      ..color = ink;
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: rim - 12),
      -math.pi / 2,
      math.pi * 2 * fraction,
      false,
      _stroke,
    );

    // Lunar core + eclipsing shadow disc.
    _stroke
      ..strokeCap = StrokeCap.butt
      ..strokeWidth = 1.0
      ..color = ink.withValues(alpha: 0.30);
    canvas.drawCircle(c, disc, _stroke);
    final offset = disc * 1.45 * remaining;
    _clip
      ..reset()
      ..addOval(Rect.fromCircle(center: c, radius: disc));
    canvas.save();
    canvas.clipPath(_clip);
    _fill.color = ink.withValues(alpha: 0.14);
    canvas.drawCircle(c, disc, _fill);
    _fill.color = ground.withValues(alpha: 0.92);
    canvas.drawCircle(c + Offset(offset, -offset * 0.2), disc * 0.96, _fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EclipsePainter old) =>
      old.fraction != fraction || old.remaining != remaining || old.ink != ink || old.ground != ground;
}

/// 2) **VernierSyncRing** — Precision phase-drift ticks for Jam sync (`driftMs`).
/// Hidden while there is no drift reading.
class VernierSyncRing extends StatelessWidget {
  final int? driftMs;
  final double size;
  const VernierSyncRing({super.key, required this.driftMs, this.size = 112});

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments || driftMs == null) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final inSync = driftMs!.abs() <= 1500;
    return instrumentSemantics(
      label: 'Jam sync',
      value: 'Clock drift $driftMs milliseconds, ${inSync ? 'in sync' : 'catching up'}',
      child: IgnorePointer(
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(painter: _VernierPainter(driftMs: driftMs, ink: t.accent)),
        ),
      ),
    );
  }
}

class _VernierPainter extends CustomPainter {
  final int? driftMs;
  final Color ink;
  final Paint _paint = Paint();

  _VernierPainter({required this.driftMs, required this.ink});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.47;
    final driftRad = ((driftMs ?? 0).clamp(-3000, 3000) / 3000.0) * 0.45;
    final locked = driftMs != null && driftMs!.abs() <= 1500;
    final dirs = unitRingDirs(36);
    _paint
      ..strokeWidth = 0.8
      ..strokeCap = StrokeCap.butt
      ..color = ink.withValues(alpha: 0.18);
    for (var i = 0; i < 36; i++) {
      final ux = dirs[i * 2];
      final uy = dirs[i * 2 + 1];
      canvas.drawLine(
        Offset(c.dx + ux * (r - 3), c.dy + uy * (r - 3)),
        Offset(c.dx + ux * r, c.dy + uy * r),
        _paint,
      );
    }
    _paint
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    for (final (a, alpha) in [(-math.pi / 2, 0.9), (-math.pi / 2 + driftRad, locked ? 0.9 : 0.45)]) {
      _paint.color = ink.withValues(alpha: alpha);
      final ca = math.cos(a);
      final sa = math.sin(a);
      canvas.drawLine(
        Offset(c.dx + ca * (r - 8), c.dy + sa * (r - 8)),
        Offset(c.dx + ca * (r + 2), c.dy + sa * (r + 2)),
        _paint,
      );
    }
  }

  @override
  bool shouldRepaint(_VernierPainter old) => old.driftMs != driftMs || old.ink != ink;
}

/// 3) **HalfLifeOrbit** — Orbital decay indicator for rested songs (`until`).
class HalfLifeOrbit extends StatelessWidget {
  final DateTime until;
  final double size;

  const HalfLifeOrbit({super.key, required this.until, this.size = 34});

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final daysLeft = until.difference(DateTime.now()).inHours / 24.0;
    final progress = (1.0 - (daysLeft / 90.0).clamp(0.0, 1.0));
    return instrumentSemantics(
      label: 'Song rest period',
      value: '${daysLeft.ceil()} days remaining, until ${until.toLocal().toString().split(' ').first}',
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _OrbitPainter(progress: progress, ink: t.accent)),
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  final double progress;
  final Color ink;
  final Paint _stroke = Paint()..style = PaintingStyle.stroke;
  final Paint _fill = Paint();

  _OrbitPainter({required this.progress, required this.ink});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.4;
    paintEtchedPlate(canvas, size, ink, grainCount: 16);
    _stroke
      ..strokeCap = StrokeCap.butt
      ..strokeWidth = 0.9
      ..color = ink.withValues(alpha: 0.2);
    canvas.drawCircle(c, r, _stroke);
    _stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.8
      ..color = ink.withValues(alpha: 0.8);
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.08, 1.0),
      false,
      _stroke,
    );
    final a = -math.pi / 2 + math.pi * 2 * progress;
    _fill.color = ink;
    canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * r, 2.3, _fill);
  }

  @override
  bool shouldRepaint(_OrbitPainter old) => old.progress != progress || old.ink != ink;
}
