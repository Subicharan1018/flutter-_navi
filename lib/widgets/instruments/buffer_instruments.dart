import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// 1) **NocturnalHorizonArc** — Clean Braun/astrolabe 24h chronograph dial for
///    `AlbumOvernightScreen`.
///
/// Renders graduated 24-hour compass ticks, a luminous radial sectoral wedge for
/// the `nightFrom..nightTo` fetch window, a rotating chronograph hand, and
/// queued albums on a concentric inner track (zero random speckling).
class NocturnalHorizonArc extends StatefulWidget {
  final int nightFrom;
  final int nightTo;
  final int queuedCount;
  final double size;

  /// What a screen reader calls the dial. Overnight fetch by default; quiet
  /// hours pass their own.
  final String label;

  /// The reading in words. Null reads the overnight window and the tracks
  /// waiting.
  final String? value;

  const NocturnalHorizonArc({
    super.key,
    required this.nightFrom,
    required this.nightTo,
    required this.queuedCount,
    this.size = 112,
    this.label = 'Overnight fetch',
    this.value,
  });

  @override
  State<NocturnalHorizonArc> createState() => _NocturnalHorizonArcState();
}

class _NocturnalHorizonArcState extends State<NocturnalHorizonArc> with SingleTickerProviderStateMixin {
  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 5),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments);
  }

  @override
  void didUpdateWidget(NocturnalHorizonArc old) {
    super.didUpdateWidget(old);
    if (old.nightFrom != widget.nightFrom || old.nightTo != widget.nightTo || old.queuedCount != widget.queuedCount) {
      _clock.reduced ? _clock.bump() : _clock.wake();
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
      label: widget.label,
      value: widget.value ??
          'Between ${_hour(widget.nightFrom)} and ${_hour(widget.nightTo)}, '
              '${widget.queuedCount} ${widget.queuedCount == 1 ? 'track' : 'tracks'} waiting',
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(
            painter: _HorizonPainter(
              clock: _clock,
              nightFrom: widget.nightFrom,
              nightTo: widget.nightTo,
              queuedCount: widget.queuedCount,
              ink: t.accent,
              ground: t.bgBase,
            ),
          ),
        ),
      ),
    );
  }
}

class _HorizonPainter extends CustomPainter {
  final InstrumentTicker clock;
  final int nightFrom;
  final int nightTo;
  final int queuedCount;
  final Color ink;
  final Color ground;

  final Paint _ringPaint = Paint()..style = PaintingStyle.stroke;
  final Paint _tickPaint = Paint()..strokeCap = StrokeCap.round;
  final Paint _wedgePaint = Paint();
  final Paint _arcPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 2.8;
  final Paint _handPaint = Paint()
    ..strokeWidth = 1.0
    ..strokeCap = StrokeCap.round;
  final Paint _dotPaint = Paint();

  ui.Shader? _cachedRadial;
  Size? _cachedSize;
  Color? _cachedInk;

  _HorizonPainter({
    required this.clock,
    required this.nightFrom,
    required this.nightTo,
    required this.queuedCount,
    required this.ink,
    required this.ground,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final cx = c.dx;
    final cy = c.dy;
    final outer = size.shortestSide * 0.44;
    final innerTrack = size.shortestSide * 0.30;
    final drift = clock.elapsed * 0.25;

    if (_cachedRadial == null || _cachedSize != size || _cachedInk != ink) {
      _cachedSize = size;
      _cachedInk = ink;
      _cachedRadial = ui.Gradient.radial(
        c,
        outer,
        [ink.withValues(alpha: 0.0), ink.withValues(alpha: 0.16)],
      );
    }

    _ringPaint
      ..strokeWidth = 0.8
      ..color = ink.withValues(alpha: 0.16);
    canvas.drawCircle(c, outer, _ringPaint);
    _ringPaint
      ..strokeWidth = 0.65
      ..color = ink.withValues(alpha: 0.14);
    canvas.drawCircle(c, innerTrack, _ringPaint);

    // 24-hour graduated compass ticks from cached unit ring vectors.
    final dirs = unitRingDirs(24, startAngle: -math.pi / 2);
    final majorColor = ink.withValues(alpha: 0.58);
    final minorColor = ink.withValues(alpha: 0.20);
    for (var h = 0; h < 24; h++) {
      final ux = dirs[h * 2];
      final uy = dirs[h * 2 + 1];
      final major = h % 6 == 0;
      final r0 = outer - (major ? 7.0 : 3.5);
      _tickPaint
        ..strokeWidth = major ? 1.4 : 0.75
        ..color = major ? majorColor : minorColor;
      canvas.drawLine(Offset(cx + ux * r0, cy + uy * r0), Offset(cx + ux * outer, cy + uy * outer), _tickPaint);
    }

    final startA = (nightFrom / 24.0) * math.pi * 2 - math.pi / 2;
    final spanHours = ((nightTo - nightFrom) % 24).clamp(1, 12);
    final sweepA = (spanHours / 24.0) * math.pi * 2;
    final outerRect = Rect.fromCircle(center: c, radius: outer);

    _wedgePaint.shader = _cachedRadial;
    canvas.drawArc(outerRect, startA, sweepA, true, _wedgePaint);

    _arcPaint.color = ink;
    canvas.drawArc(outerRect, startA, sweepA, false, _arcPaint);

    // Slow sweeping chronograph hand inside the window.
    final handA = startA + sweepA * (0.5 + 0.45 * math.sin(drift * 1.4));
    _handPaint.color = ink.withValues(alpha: 0.45);
    canvas.drawLine(c, Offset(cx + math.cos(handA) * (outer - 4), cy + math.sin(handA) * (outer - 4)), _handPaint);

    final ticks = queuedCount.clamp(0, 16);
    for (var i = 0; i < ticks; i++) {
      final a = startA + sweepA + 0.18 + i * ((math.pi * 2 - sweepA - 0.36) / math.max(1, ticks));
      final pt = Offset(cx + math.cos(a) * innerTrack, cy + math.sin(a) * innerTrack);
      _dotPaint.color = ground;
      canvas.drawCircle(pt, 2.8, _dotPaint);
      _dotPaint.color = ink.withValues(alpha: 0.88);
      canvas.drawCircle(pt, 2.0, _dotPaint);
    }

    _dotPaint.color = ink;
    canvas.drawCircle(c, 2.5, _dotPaint);
  }

  @override
  bool shouldRepaint(_HorizonPainter old) =>
      old.nightFrom != nightFrom || old.nightTo != nightTo || old.queuedCount != queuedCount || old.ink != ink;
}

/// "1 am", "12 pm", "11 pm" for an hour of the day.
String _hour(int h) {
  final x = h % 24;
  final twelve = x % 12 == 0 ? 12 : x % 12;
  return '$twelve ${x < 12 ? 'am' : 'pm'}';
}

/// 2) **CacheSedimentStrip** — Precision solid-sector storage memory bar for
///    `PlayCacheSection`.
class CacheSedimentStrip extends StatelessWidget {
  final double usedRatio;
  final double height;

  /// The amount in words for a screen reader, such as "600 MB of 1 GB used".
  final String? usedText;

  const CacheSedimentStrip({
    super.key,
    required this.usedRatio,
    this.height = 30,
    this.usedText,
  });

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final percent = (usedRatio.clamp(0.0, 1.0) * 100).round();
    return instrumentSemantics(
      label: 'Cached songs',
      value: usedText == null ? '$percent percent used' : '$usedText, $percent percent',
      child: RepaintBoundary(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(painter: _SedimentPainter(usedRatio: usedRatio.clamp(0.0, 1.0), ink: t.accent)),
        ),
      ),
    );
  }
}

class _SedimentPainter extends CustomPainter {
  final double usedRatio;
  final Color ink;
  final Paint _stroke = Paint()..style = PaintingStyle.stroke;
  final Paint _fill = Paint();
  final Paint _head = Paint()
    ..strokeWidth = 1.6
    ..strokeCap = StrokeCap.round;

  _SedimentPainter({required this.usedRatio, required this.ink});

  @override
  void paint(Canvas canvas, Size size) {
    final frame = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6));
    _stroke
      ..strokeWidth = 0.8
      ..color = ink.withValues(alpha: 0.18);
    canvas.drawRRect(frame, _stroke);

    const sectors = 24;
    const gap = 2.5;
    final innerW = size.width - 8.0;
    final step = innerW / sectors;
    final active = (sectors * usedRatio).round();
    final emptyColor = ink.withValues(alpha: 0.10);
    final w = math.max(2.0, step - gap);
    final h = size.height - 10.0;

    _stroke.strokeWidth = 0.7;
    for (var i = 0; i < sectors; i++) {
      final x = 4.0 + i * step;
      final rect = RRect.fromRectAndRadius(Rect.fromLTWH(x, 5.0, w, h), const Radius.circular(2.5));
      if (i < active) {
        final ageRatio = i / math.max(1, active);
        _fill.color = ink.withValues(alpha: 0.18 + ageRatio * 0.78);
        canvas.drawRRect(rect, _fill);
      } else {
        _stroke.color = emptyColor;
        canvas.drawRRect(rect, _stroke);
      }
    }

    if (active > 0 && active < sectors) {
      final hx = 4.0 + active * step - gap * 0.5;
      _head.color = ink;
      canvas.drawLine(Offset(hx, 2.0), Offset(hx, size.height - 2.0), _head);
    }
  }

  @override
  bool shouldRepaint(_SedimentPainter old) => old.usedRatio != usedRatio || old.ink != ink;
}
