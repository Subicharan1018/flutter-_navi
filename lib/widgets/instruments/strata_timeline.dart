import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// Precision architectural core-ribbon & mirrored spline timeline for
/// `HistoryScreen`.
///
/// Plots day density counts as calibrated rounded bars + a continuous smoothed
/// upper density envelope + clean horizontal strata contour bands sliced
/// across bars — crisp, layered geometry with zero random speckling.
///
/// [dayCounts] runs oldest to newest, one entry per day that has plays; the
/// total is written under the plot. Hidden when there are no days.
class StrataTimeline extends StatelessWidget {
  final List<int> dayCounts;
  final int? selectedDay;
  final ValueChanged<int>? onSelectDay;
  final double height;

  const StrataTimeline({
    super.key,
    required this.dayCounts,
    this.selectedDay,
    this.onSelectDay,
    this.height = 56,
  });

  void _pick(Offset local, double width) {
    if (dayCounts.isEmpty || onSelectDay == null) return;
    final idx = ((local.dx / width).clamp(0.0, 0.999) * dayCounts.length).floor();
    if (idx != selectedDay) {
      HapticFeedback.selectionClick();
      onSelectDay!(idx);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments || dayCounts.isEmpty) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final days = dayCounts.length;
    final total = dayCounts.fold<int>(0, (sum, count) => sum + count);
    final busiest = dayCounts.reduce(math.max);
    String n(int v, String one) => '$v ${v == 1 ? one : '${one}s'}';
    return instrumentSemantics(
      label: 'Plays by day',
      value: '${n(days, 'listening day')}, ${n(total, 'play')}, busiest day ${n(busiest, 'play')}',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _pick(d.localPosition, box.maxWidth),
              onHorizontalDragUpdate: (d) => _pick(d.localPosition, box.maxWidth),
              child: RepaintBoundary(
                child: SizedBox(
                  height: height,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _StrataPainter(
                      counts: dayCounts,
                      selected: selectedDay,
                      ink: t.accent,
                      ground: t.bgBase,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: Space.xs),
          ExcludeSemantics(
            child: Text(
              '${n(total, 'play')} over ${n(days, 'listening day')}',
              style: t.caption1.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ],
      ),
    );
  }
}

class _StrataPainter extends CustomPainter {
  final List<int> counts;
  final int? selected;
  final Color ink;
  final Color ground;

  final Path _env = Path();
  final Path _area = Path();
  final Paint _areaPaint = Paint();
  final Paint _envStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0;
  final Paint _barPaint = Paint();
  final Paint _slicePaint = Paint()..strokeWidth = 1.0;

  _StrataPainter({
    required this.counts,
    required this.selected,
    required this.ink,
    required this.ground,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (counts.isEmpty) return;

    final maxC = counts.fold<int>(1, (m, c) => math.max(m, c));
    final slot = size.width / counts.length;
    final barW = math.max(2.0, slot * 0.56);
    final base = size.height - 6.0;
    final maxH = size.height - 16.0;

    // 1. Continuous upper smoothed horizon ribbon behind the bars (reused Path instances).
    if (counts.length >= 2) {
      _env.reset();
      var prevX = slot * 0.5;
      var prevY = base - 4.0 - (counts[0] / maxC) * maxH;
      final firstX = prevX;
      _env.moveTo(prevX, prevY);
      for (var i = 1; i < counts.length; i++) {
        final nx = i * slot + slot * 0.5;
        final ny = base - 4.0 - (counts[i] / maxC) * maxH;
        _env.quadraticBezierTo(prevX, prevY, (prevX + nx) * 0.5, (prevY + ny) * 0.5);
        prevX = nx;
        prevY = ny;
      }
      _env.lineTo(prevX, prevY);

      _area
        ..reset()
        ..addPath(_env, Offset.zero)
        ..lineTo(prevX, base)
        ..lineTo(firstX, base)
        ..close();
      _areaPaint.shader = ui.Gradient.linear(
        const Offset(0, 6),
        Offset(0, base),
        [ink.withValues(alpha: 0.16), ink.withValues(alpha: 0.0)],
      );
      canvas.drawPath(_area, _areaPaint);

      _envStroke.color = ink.withValues(alpha: 0.34);
      canvas.drawPath(_env, _envStroke);
    }

    // 2. Crisp rounded density columns using a single reused Paint.
    final rRadius = Radius.circular(math.min(2.5, barW * 0.45));
    for (var i = 0; i < counts.length; i++) {
      final frac = counts[i] / maxC;
      final isSel = selected == i;
      final cx = i * slot + slot * 0.5;
      final h = 4.0 + frac * maxH;
      _barPaint.color = ink.withValues(alpha: isSel ? 0.96 : (0.20 + frac * 0.58));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(cx - barW * 0.5, base - h, barW, h), rRadius),
        _barPaint,
      );
      if (isSel) {
        _barPaint.color = ink;
        canvas.drawCircle(Offset(cx, base - h - 5.0), 2.5, _barPaint);
      }
    }

    // 3. Precision horizontal strata slicing lines across the bars.
    _slicePaint.color = ground.withValues(alpha: 0.65);
    for (var k = 1; k <= 3; k++) {
      final y = base - (maxH * k / 4.0);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), _slicePaint);
    }
  }

  @override
  bool shouldRepaint(_StrataPainter old) =>
      old.selected != selected || old.ink != ink || old.counts.length != counts.length;
}
