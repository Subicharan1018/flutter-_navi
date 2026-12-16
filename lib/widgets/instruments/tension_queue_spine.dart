import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// Mechanical tape-tension spine for `QueuePane`.
///
/// Shows played `historyCount` as dim wound ticks on the left, the active
/// playhead in the center, and `upNextCount` as bright taut ticks on the right
/// with a bracket marking `handoverWindow` (`first 10` preloaded tracks).
class TensionQueueSpine extends StatelessWidget {
  final int historyCount;
  final int upNextCount;
  final int handoverWindow;
  final double height;

  const TensionQueueSpine({
    super.key,
    required this.historyCount,
    required this.upNextCount,
    this.handoverWindow = 10,
    this.height = 38,
  });

  @override
  Widget build(BuildContext context) {
    if (!desktopInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    return instrumentSemantics(
      label: 'Queue handover window',
      value: '$historyCount played songs, $upNextCount up next, first $handoverWindow prepared',
      child: RepaintBoundary(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(
            painter: _SpinePainter(
              history: historyCount,
              upNext: upNextCount,
              handover: handoverWindow,
              ink: t.accent,
              dim: t.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SpinePainter extends CustomPainter {
  final int history;
  final int upNext;
  final int handover;
  final Color ink;
  final Color dim;
  final Paint _linePaint = Paint();

  _SpinePainter({
    required this.history,
    required this.upNext,
    required this.handover,
    required this.ink,
    required this.dim,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintEtchedPlate(canvas, size, ink, grainCount: 40);
    final midX = size.width * 0.34;
    final cy = size.height * 0.56;

    // Baseline tape.
    _linePaint
      ..color = dim.withValues(alpha: 0.25)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(0, cy), Offset(size.width, cy), _linePaint);

    // History ticks (left, compressed).
    final hShown = math.min(history, 16);
    _linePaint
      ..color = dim.withValues(alpha: 0.38)
      ..strokeWidth = 1.1;
    final histStep = (midX - 8) / 16;
    for (var i = 0; i < hShown; i++) {
      final x = midX - (i + 1) * histStep;
      canvas.drawLine(Offset(x, cy - 5), Offset(x, cy + 5), _linePaint);
    }

    // Playhead capstan.
    _linePaint
      ..color = ink
      ..strokeWidth = 2.2;
    canvas.drawLine(Offset(midX, 6), Offset(midX, size.height - 6), _linePaint);

    // Up-next ticks (right, bright inside handover window).
    final uShown = math.min(upNext, 28);
    final step = (size.width - midX - 10) / 28;
    final hotColor = ink.withValues(alpha: 0.85);
    final coolColor = ink.withValues(alpha: 0.35);
    for (var i = 0; i < uShown; i++) {
      final x = midX + (i + 1) * step;
      final inHandover = i < handover;
      _linePaint
        ..color = inHandover ? hotColor : coolColor
        ..strokeWidth = inHandover ? 1.5 : 1.0;
      canvas.drawLine(Offset(x, cy - (inHandover ? 9 : 6)), Offset(x, cy + (inHandover ? 9 : 6)), _linePaint);
    }

    // Handover window collar.
    if (uShown > 0) {
      final end = midX + math.min(uShown, handover) * step;
      _linePaint
        ..color = ink.withValues(alpha: 0.50)
        ..strokeWidth = 1.2;
      canvas.drawLine(Offset(midX + 4, 8), Offset(end, 8), _linePaint);
    }
  }

  @override
  bool shouldRepaint(_SpinePainter old) =>
      old.history != history || old.upNext != upNext || old.handover != handover || old.ink != ink;
}
