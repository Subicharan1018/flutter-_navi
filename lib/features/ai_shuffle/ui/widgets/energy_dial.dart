import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';

import '../../../../core/theme.dart';
import 'taste_math.dart';

/// Horizontal energy, vertical valence. Density comes from the measured picks.
class EnergyDial extends StatelessWidget {
  final Mood value;
  final List<TastePoint> points;
  final bool active;
  final ValueChanged<Mood> onChanged;
  final VoidCallback onReset;
  final ValueChanged<bool>? onDragging;

  const EnergyDial({
    super.key,
    required this.value,
    required this.points,
    required this.active,
    required this.onChanged,
    required this.onReset,
    this.onDragging,
  });

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final x = value.energy, y = value.valence;
    String describe(double energy) => '${(energy * 100).round().clamp(0, 100)}%, mood ${(y * 100).round()}%';
    void move(double dx, double dy) => onChanged((energy: (x + dx).clamp(0.0, 1.0), valence: (y + dy).clamp(0.0, 1.0)));
    final count = points.where((p) => inMood(p, value)).length;
    const names = [
      ['Peaceful', 'Bright', 'Joyful'],
      ['Calm', 'Balanced', 'Lively'],
      ['Melancholy', 'Moody', 'Intense'],
    ];
    int band(double v) => v <= .45
        ? 0
        : v >= .55
        ? 2
        : 1;
    final mood = names[2 - band(y)][band(x)];
    Widget labels(List<String> words, double v) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          for (final (i, word) in words.indexed)
            Expanded(
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                alignment: [Alignment.centerLeft, Alignment.center, Alignment.centerRight][i],
                onPressed: () => onChanged(clusterTarget(points, (energy: i / 2, valence: v))),
                child: Text(
                  word,
                  style: t.footnote.copyWith(
                    fontWeight: active && word == mood ? FontWeight.w700 : FontWeight.w500,
                    color: active && word == mood ? t.textPrimary : t.textSecondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(active ? mood : 'As picked', style: t.title3),
                    if (active) Text('$count of ${points.length} songs', style: t.footnote),
                  ],
                ),
              ),
              if (active)
                CupertinoButton(
                  padding: const EdgeInsets.only(left: 10),
                  onPressed: onReset,
                  child: Text('Reset', style: t.subheadline.copyWith(color: t.accent)),
                ),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: t.textPrimary.withValues(alpha: .055),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            children: [
              labels(names.first, 1),
              Semantics(
                slider: true,
                label: 'Energy',
                value: describe(x),
                increasedValue: describe(x + .05),
                decreasedValue: describe(x - .05),
                onIncrease: () => move(.05, 0),
                onDecrease: () => move(-.05, 0),
                customSemanticsActions: {
                  const CustomSemanticsAction(label: 'Brighter'): () => move(0, .05),
                  const CustomSemanticsAction(label: 'Moodier'): () => move(0, -.05),
                },
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowLeft): () => move(-.05, 0),
                    const SingleActivator(LogicalKeyboardKey.arrowRight): () => move(.05, 0),
                    const SingleActivator(LogicalKeyboardKey.arrowUp): () => move(0, .05),
                    const SingleActivator(LogicalKeyboardKey.arrowDown): () => move(0, -.05),
                    const SingleActivator(LogicalKeyboardKey.home): onReset,
                  },
                  child: Focus(
                    child: Builder(
                      builder: (context) => LayoutBuilder(
                        builder: (context, box) {
                          final focus = Focus.of(context);
                          final size = Size(box.maxWidth, (box.maxWidth * .58).clamp(144.0, 212.0));
                          final field = (Offset.zero & size).deflate(15);
                          void select(Offset local) {
                            focus.requestFocus();
                            onChanged((
                              energy: ((local.dx - field.left) / field.width).clamp(0.0, 1.0),
                              valence: ((field.bottom - local.dy) / field.height).clamp(0.0, 1.0),
                            ));
                          }

                          return MouseRegion(
                            cursor: SystemMouseCursors.precise,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: (d) => select(d.localPosition),
                              onPanStart: (d) {
                                onDragging?.call(true);
                                select(d.localPosition);
                              },
                              onPanEnd: (_) => onDragging?.call(false),
                              onPanCancel: () => onDragging?.call(false),
                              onPanUpdate: (d) => select(d.localPosition),
                              child: CustomPaint(
                                key: const ValueKey('mood-field'),
                                foregroundPainter: _MapPainter(
                                  value,
                                  points,
                                  t.accent,
                                  t.textPrimary,
                                  focus.hasFocus,
                                  active,
                                ),
                                child: RepaintBoundary(
                                  child: CustomPaint(size: size, painter: _Density(points, t.textPrimary)),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              labels(names.last, 0),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          points.isEmpty
              ? 'No mood data in this mix. Reset or reshuffle.'
              : active && count == 0
              ? 'No matches here. Drag toward a cluster.'
              : active
              ? 'Only the highlighted songs will play'
              : 'Tap a mood or drag the dot to build a mix',
          style: t.footnote,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// Contours join places of equal song density. Repaint this layer only
/// when the measurements change, independently of the moving selection.
class _Density extends CustomPainter {
  final List<TastePoint> points;
  final Color ink;
  const _Density(this.points, this.ink);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final field = (Offset.zero & size).deflate(15);
    final dx = size.width / 80;
    final dy = size.height / 44;
    final samples = List.filled(81 * 45, 0.0);
    final brush = Paint();
    final radius = field.height * .40;
    for (final p in points) {
      final center = Offset(field.left + p.energy * field.width, field.bottom - p.valence * field.height);
      brush.shader = RadialGradient(
        colors: [ink.withValues(alpha: .115), ink.withValues(alpha: 0)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, brush);
      for (var row = 0; row <= 44; row++) {
        final y = (row * dy - center.dy) / radius;
        if (y.abs() >= 1) continue;
        for (var col = 0; col <= 80; col++) {
          final x = (col * dx - center.dx) / radius;
          final weight = 1 - x * x - y * y;
          if (weight > 0) samples[row * 81 + col] += weight * weight * weight;
        }
      }
    }

    final peak = samples.reduce(math.max);
    if (peak == 0) return;
    // Interpolate crossings along cell edges instead of rounding to pixels.
    for (final level in [.06, .16, .32, .54, .78]) {
      final threshold = peak * level;
      final segments = <Offset>[];
      for (var row = 0; row < 44; row++) {
        for (var col = 0; col < 80; col++) {
          final i = row * 81 + col;
          final a = samples[i], b = samples[i + 1], c = samples[i + 82], d = samples[i + 81];
          final x = col * dx, y = row * dy;
          if ((a < threshold) != (b < threshold)) segments.add(Offset(x + dx * (threshold - a) / (b - a), y));
          if ((b < threshold) != (c < threshold)) segments.add(Offset(x + dx, y + dy * (threshold - b) / (c - b)));
          if ((c < threshold) != (d < threshold)) segments.add(Offset(x + dx * (threshold - d) / (c - d), y + dy));
          if ((d < threshold) != (a < threshold)) segments.add(Offset(x, y + dy * (threshold - a) / (d - a)));
        }
      }
      canvas.drawPoints(
        ui.PointMode.lines,
        segments,
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = .9
          ..color = ink.withValues(alpha: .13 + level * .24),
      );
    }
  }

  @override
  bool shouldRepaint(_Density old) {
    if (ink != old.ink || points.length != old.points.length) return true;
    for (var i = 0; i < points.length; i++) {
      if (points[i].energy != old.points[i].energy || points[i].valence != old.points[i].valence) return true;
    }
    return false;
  }
}

class _MapPainter extends CustomPainter {
  final Mood value;
  final List<TastePoint> points;
  final Color accent, ink;
  final bool focused, active;
  const _MapPainter(this.value, this.points, this.accent, this.ink, this.focused, this.active);

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    final field = area.deflate(15);
    Offset at(double x, double y) => Offset(field.left + field.width * x, field.bottom - field.height * y);
    final dot = at(value.energy, value.valence);
    final brush = Paint();
    for (var row = 0; row <= 8; row++) {
      for (var col = 0; col <= 16; col++) {
        final axis = row == 4 || col == 8;
        canvas.drawCircle(at(col / 16, row / 8), axis ? 1 : .7, brush..color = ink.withValues(alpha: axis ? .32 : .11));
      }
    }
    for (final point in points) {
      final selected = active && inMood(point, value);
      final center = at(point.energy, point.valence);
      if (selected) canvas.drawCircle(center, 4.1, brush..color = CupertinoColors.black.withValues(alpha: .63));
      canvas.drawCircle(
        center,
        selected ? 3 : 2.2,
        brush
          ..color = ink.withValues(
            alpha: selected
                ? 1
                : active
                ? .38
                : .85,
          ),
      );
    }
    canvas.drawCircle(dot, 13, brush..color = CupertinoColors.black.withValues(alpha: .76));
    canvas.drawCircle(dot, 11.5, brush..color = accent);
    canvas.drawCircle(dot, 10, brush..color = CupertinoColors.black);
    canvas.drawCircle(dot, 6.5, brush..color = accent);
    if (focused) {
      canvas.drawCircle(
        dot,
        14,
        brush
          ..style = PaintingStyle.stroke
          ..color = accent,
      );
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      active != old.active ||
      value != old.value ||
      points != old.points ||
      accent != old.accent ||
      ink != old.ink ||
      focused != old.focused;
}
