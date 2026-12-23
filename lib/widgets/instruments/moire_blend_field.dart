import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

enum BlendFilterSide { all, yours, both, theirs }

/// Radius of each ring set. Height-bound on a wide strip; in a square (the
/// Blend page's cover spot) it shrinks just enough that both sets, however far
/// apart the match puts them, stay inside the square.
double blendRingRadius(Size size, int matchPct) {
  final sepFactor = 1.28 - (matchPct.clamp(0, 100) / 100.0) * 0.96;
  return math.min(size.height * 0.43, size.width * 0.47 / (1 + sepFactor / 2));
}

/// Counter-rotating monochrome Moiré interference lattices for Social Blends.
///
/// Two concentric particle/ring lattices overlap by `matchPct` (`0..100`).
/// Constructive intersections brighten in the middle; tapping left, center,
/// or right toggles `BlendFilterSide` (`yours`, `both`, `theirs`).
class MoireBlendField extends StatefulWidget {
  final int matchPct;
  final BlendFilterSide filter;
  final ValueChanged<BlendFilterSide>? onFilterChanged;
  final double height;

  const MoireBlendField({
    super.key,
    required this.matchPct,
    this.filter = BlendFilterSide.all,
    this.onFilterChanged,
    this.height = 180,
  });

  @override
  State<MoireBlendField> createState() => _MoireBlendFieldState();
}

class _MoireBlendFieldState extends State<MoireBlendField> with SingleTickerProviderStateMixin {
  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 5),
  );
  final PointBuckets _buckets = PointBuckets(1800);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments);
  }

  @override
  void didUpdateWidget(MoireBlendField old) {
    super.didUpdateWidget(old);
    if (old.matchPct != widget.matchPct || old.filter != widget.filter) {
      _clock.reduced ? _clock.bump() : _clock.wake();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  void _handleTap(TapUpDetails d, double width) {
    if (widget.onFilterChanged == null) return;
    final r = (d.localPosition.dx / width).clamp(0.0, 1.0);
    final tapped = r < 0.34
        ? BlendFilterSide.yours
        : (r > 0.66 ? BlendFilterSide.theirs : BlendFilterSide.both);
    HapticFeedback.selectionClick();
    widget.onFilterChanged!(widget.filter == tapped ? BlendFilterSide.all : tapped);
    _clock.wake();
  }

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    return instrumentSemantics(
      label: 'Social Blend overlap',
      value: '${widget.matchPct} percent match, ${widget.filter.name} songs selected',
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _handleTap(d, box.maxWidth),
          child: RepaintBoundary(
            child: SizedBox(
              height: widget.height,
              width: double.infinity,
              child: CustomPaint(
                painter: _MoirePainter(
                  clock: _clock,
                  buckets: _buckets,
                  matchPct: widget.matchPct,
                  filter: widget.filter,
                  ink: t.accent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MoirePainter extends CustomPainter {
  final InstrumentTicker clock;
  final PointBuckets buckets;
  final int matchPct;
  final BlendFilterSide filter;
  final Color ink;
  final Paint _ringPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.65;

  _MoirePainter({
    required this.clock,
    required this.buckets,
    required this.matchPct,
    required this.filter,
    required this.ink,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    paintEtchedPlate(canvas, size, ink, grainCount: 150);
    final angle = clock.elapsed * 0.16;
    final cy = size.height * 0.5;
    final radius = blendRingRadius(size, matchPct);
    final rSq = radius * radius;
    final sep = radius * (1.28 - (matchPct.clamp(0, 100) / 100.0) * 0.96);
    final cLeftX = size.width * 0.5 - sep * 0.5;
    final cRightX = size.width * 0.5 + sep * 0.5;
    final cLeft = Offset(cLeftX, cy);
    final cRight = Offset(cRightX, cy);

    final leftActive = filter == BlendFilterSide.all || filter == BlendFilterSide.yours || filter == BlendFilterSide.both;
    final rightActive = filter == BlendFilterSide.all || filter == BlendFilterSide.theirs || filter == BlendFilterSide.both;

    const rings = 9;
    final leftColor = ink.withValues(alpha: leftActive ? 0.17 : 0.06);
    final rightColor = ink.withValues(alpha: rightActive ? 0.17 : 0.06);
    for (var i = 1; i <= rings; i++) {
      final rr = radius * (i / rings);
      _ringPaint.color = leftColor;
      canvas.drawCircle(cLeft, rr, _ringPaint);
      _ringPaint.color = rightColor;
      canvas.drawCircle(cRight, rr, _ringPaint);
    }

    // Counter-rotating dot lattices via angle-addition rotation of cached unit rings
    // (18 trig calls per frame total instead of ~360).
    buckets.clear();
    final iLeftOverlap = filter == BlendFilterSide.yours ? 0.45 : 0.92;
    final iLeftOuter = leftActive && filter != BlendFilterSide.both ? 0.34 : 0.10;
    final iRightOverlap = filter == BlendFilterSide.theirs ? 0.45 : 0.92;
    final iRightOuter = rightActive && filter != BlendFilterSide.both ? 0.34 : 0.10;

    for (var ring = 1; ring <= rings; ring++) {
      final rr = radius * (ring / rings);
      final count = 14 + ring * 8;
      final dirs = unitRingDirs(count);
      final rotL = angle * (ring.isEven ? 1.0 : -0.6);
      final rotR = -angle * (ring.isEven ? 0.7 : -1.1);
      final cosL = math.cos(rotL);
      final sinL = math.sin(rotL);
      final cosR = math.cos(rotR);
      final sinR = math.sin(rotR);

      for (var k = 0; k < count; k++) {
        final ux = dirs[k * 2];
        final uy = dirs[k * 2 + 1];

        final lx = cLeftX + (ux * cosL - uy * sinL) * rr;
        final ly = cy + (ux * sinL + uy * cosL) * rr;
        final dlx = lx - cRightX;
        final dly = ly - cy;
        buckets.add(lx, ly, (dlx * dlx + dly * dly <= rSq) ? iLeftOverlap : iLeftOuter);

        final rx = cRightX + (ux * cosR - uy * sinR) * rr;
        final ry = cy + (ux * sinR + uy * cosR) * rr;
        final drx = rx - cLeftX;
        final dry = ry - cy;
        buckets.add(rx, ry, (drx * drx + dry * dry <= rSq) ? iRightOverlap : iRightOuter);
      }
    }
    buckets.paint(canvas, ink, baseStroke: 1.1, peakStroke: 1.85);
  }

  @override
  bool shouldRepaint(_MoirePainter old) =>
      old.matchPct != matchPct || old.filter != filter || old.ink != ink;
}
