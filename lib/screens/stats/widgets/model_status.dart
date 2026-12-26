import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../core/theme.dart';
import '../../../features/ai_shuffle/data/models/model_status_response.dart';
import '../../../utils/format.dart';
import 'stat_card.dart';

/// Progress refers to the next mix refresh, not overall recommendation quality.
class ModelStatusCard extends StatelessWidget {
  final ModelStatusResponse status;
  const ModelStatusCard({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final pending = math.max(0, status.unprocessedEvents);
    final target = status.rebuildThreshold;
    final pairs = status.songsWithPairings;
    final remaining = target - pending;
    final (headline, caption) = switch (pending) {
      0 when status.totalPlaysProcessed == 0 => ('Getting started', 'Play music to shape your mixes.'),
      0 => ('Up to date', 'Your mixes include your latest plays.'),
      _ when target <= 0 => ('Learning', 'from your latest plays'),
      _ when remaining <= 0 => ('Update ready', 'Your next mix update is due.'),
      _ => ('Learning', '$remaining more ${remaining == 1 ? "play" : "plays"} until your mixes update'),
    };

    return StatSection(
      title: 'Smart Shuffle',
      emphasis: StatEmphasis.quiet,
      readout: headline,
      readoutCaption: caption,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (target > 0 && pending > 0) ...[
            _Progress(pending: pending, target: target),
            const SizedBox(height: Space.xl),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              final metrics = [
                (status.totalPlaysProcessed, 'plays learned'),
                (status.songsInLibrary, 'library songs'),
                (status.contextBuckets, 'listening moments'),
              ];
              final narrow = constraints.maxWidth < MediaQuery.textScalerOf(context).scale(300);
              if (narrow) {
                return Column(
                  children: [
                    for (final (count, label) in metrics)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: Space.xs),
                        child: Row(
                          children: [
                            Expanded(child: Text(label, style: t.subheadline)),
                            Text(compactCount(count), style: figureStyle(t, 19)),
                          ],
                        ),
                      ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (count, label) in metrics)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(compactCount(count), style: figureStyle(t, 22)),
                          ),
                          const SizedBox(height: Space.xs),
                          Text(label, style: t.footnote),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
          if (pairs > 0) ...[
            const SizedBox(height: Space.lg),
            Text(
              'Smart Shuffle has learned what you play next for ${compactCount(pairs)} ${pairs == 1 ? "song" : "songs"}.',
              style: t.subheadline,
            ),
          ],
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  final int pending;
  final int target;
  const _Progress({required this.pending, required this.target});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final done = math.min(pending, target);
    final label = '$done of $target new ${target == 1 ? "play" : "plays"}';
    final percent = '${done * 100 ~/ target}%';
    return Semantics(
      label: 'Next Smart Shuffle update',
      value: '$label, $percent',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CustomPaint(
            size: const Size.fromHeight(Space.xl),
            painter: _PlayMarks(
              done: done,
              target: target,
              color: t.accent,
              rtl: Directionality.of(context) == TextDirection.rtl,
            ),
          ),
          const SizedBox(height: Space.sm),
          Row(
            children: [
              Expanded(child: Text(label, style: t.subheadline)),
              const SizedBox(width: Space.sm),
              Text(percent, style: figureStyle(t, 16)),
            ],
          ),
        ],
      ),
    );
  }
}

/// One mark per play when they fit, otherwise show proportional groups.
class _PlayMarks extends CustomPainter {
  final int done;
  final int target;
  final Color color;
  final bool rtl;
  const _PlayMarks({required this.done, required this.target, required this.color, required this.rtl});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final count = target.clamp(1, math.max(1, size.width ~/ 5));
    final stride = (size.width + Space.xxs) / count;
    final ink = Paint()..color = color;
    final unfilled = Paint()..color = color.withValues(alpha: .22);
    final fraction = done * count / target;
    canvas.save();
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    for (var i = 0; i < count; i++) {
      final box = Rect.fromLTWH(i * stride, 0, stride - Space.xxs, size.height);
      final mark = RRect.fromRectAndRadius(box, const Radius.circular(Space.xxs));
      if (i + 1 <= fraction) {
        canvas.drawRRect(mark, ink);
      } else {
        canvas.drawRRect(mark, unfilled);
        if (i < fraction) {
          canvas.save();
          canvas.clipRect(Rect.fromLTWH(box.left, box.top, box.width * (fraction - i), box.height));
          canvas.drawRRect(mark, ink);
          canvas.restore();
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlayMarks old) =>
      old.done != done || old.target != target || old.color != color || old.rtl != rtl;
}
