import 'package:flutter/cupertino.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';

import '../../../../core/theme.dart';
import 'taste_math.dart';

/// Horizontal energy, vertical valence. Small dots show the actual mix.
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
    Widget labels(String left, String right) => Row(
      children: [
        Expanded(child: Text(left, style: t.footnote)),
        Expanded(
          child: Text(right, style: t.footnote, textAlign: TextAlign.end),
        ),
      ],
    );
    final count = points.where((p) => inMood(p, value)).length;
    final tone = y > .65
        ? 'Bright'
        : y < .35
        ? 'Moody'
        : 'Balanced';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  active ? '$tone · ${energyWord(x)}' : 'As picked',
                  style: t.subheadline.copyWith(color: t.textPrimary, fontWeight: FontWeight.w600),
                ),
              ),
              if (active)
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: onReset,
                  child: Text('Reset', style: t.footnote.copyWith(color: t.accent)),
                ),
            ],
          ),
        ),
        labels('Peaceful', 'Joyful'),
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
                        child: RepaintBoundary(
                          child: CustomPaint(
                            key: const ValueKey('mood-field'),
                            size: size,
                            painter: _MapPainter(value, points, t.accent, t.textPrimary, focus.hasFocus, active),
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
        labels('Melancholy', 'Intense'),
        const SizedBox(height: 6),
        Text(
          active
              ? (count == 0 ? 'No matches here · Move toward a cluster' :
                  '$count of ${points.length} songs nearby')
              : 'Brighter areas have more songs',
          style: t.footnote,
          textAlign: TextAlign.center,
        ),
      ],
    );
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
    // Accumulate overlapping soft kernels at the measured coordinates.
    // The target only changes emphasis, never the underlying positions.
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(area, const Radius.circular(14)));
    canvas.drawRect(area, brush..color = ink.withValues(alpha: .045));
    final radius = field.shortestSide * .32;
    for (final p in points) {
      final centre = at(p.energy, p.valence);
      final selected = !active || inMood(p, value);
      final alpha = selected ? .45 : .13;
      final cool = Color.lerp(const Color(0xff6b9ff5), const Color(0xff50c9b2), p.valence)!;
      final warm = Color.lerp(const Color(0xffed749b), const Color(0xffffc36b), p.valence)!;
      final tint = Color.lerp(cool, warm, p.energy)!;
      final bounds = Rect.fromCircle(center: centre, radius: radius);
      brush
        ..color = CupertinoColors.white
        ..shader = RadialGradient(colors: [
          tint.withValues(alpha: alpha),
          tint.withValues(alpha: alpha * .55),
          tint.withValues(alpha: 0),
        ], stops: const [0, .4, 1]).createShader(bounds);
      canvas.drawCircle(centre, radius, brush);
    }
    brush.shader = null;
    for (var row = 0; row <= 8; row++) {
      for (var col = 0; col <= 16; col++) {
        final axis = row == 4 || col == 8;
        canvas.drawCircle(at(col / 16, row / 8), axis ? 1 : .7, brush..color = ink.withValues(alpha: axis ? .38 : .14));
      }
    }
    for (final point in points) {
      final selected = active && inMood(point, value);
      canvas.drawCircle(at(point.energy, point.valence), selected ? 3.2 : 2,
          brush..color = ink.withValues(alpha: selected ? .95 : active ? .32 : .65));
    }
    canvas.restore();
    canvas.drawCircle(dot, 12, brush..color = accent.withValues(alpha: .22));
    canvas.drawCircle(dot, 8, brush..color = CupertinoColors.black);
    canvas.drawCircle(dot, 6.5, brush..color = accent);
    if (focused) {
      canvas.drawCircle(
        dot,
        12,
        brush
          ..style = PaintingStyle.stroke
          ..color = accent,
      );
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      active != old.active || value != old.value || points != old.points || accent != old.accent || ink != old.ink || focused != old.focused;
}
