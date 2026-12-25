import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/motion.dart';
import '../core/theme.dart';
import '../features/ascii_visuals/ascii_screen.dart';
import '../features/ascii_visuals/ascii_view.dart';
import '../features/ascii_visuals/now_playing_visual.dart';
import '../features/live_sonar/live_sonar_feed.dart';
import '../widgets/instruments/live_sonar.dart';
import 'artwork.dart';
import 'player_controls.dart' show GlyphButton;
import 'visual_choice.dart';

/// The layer over the art on Now Playing: nothing, the live sonar, or the
/// cover in characters. Fills the art; both player layouts use it.
class ArtVisuals extends ConsumerWidget {
  /// The music is playing and the art is what the listener is looking at.
  final bool running;

  /// Where the sonar's circle goes inside this layer.
  final Offset sonarCentre;
  final double sonarSide;

  /// Full-bleed art: the page colour the layer fades into at its foot, just
  /// above the title. Null for a square cover, which is covered whole.
  final Color? fadeInto;
  final double radius;

  /// How far the cover is being dragged sideways.
  final ValueListenable<double>? pull;

  const ArtVisuals({
    super.key,
    required this.running,
    required this.sonarCentre,
    required this.sonarSide,
    this.fadeInto,
    this.radius = 12,
    this.pull,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visual = ref.watch(nowPlayingVisualProvider);
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 360),
        reverseDuration: const Duration(milliseconds: 220),
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          // The sonar pops up; the characters form by themselves.
          child: child.key == const ValueKey(NowPlayingVisual.sonar)
              ? ScaleTransition(
                  scale: Tween(begin: 0.86, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutBack)),
                  child: child,
                )
              : child,
        ),
        child: switch (visual) {
          NowPlayingVisual.cover => SizedBox.expand(key: ValueKey(visual)),
          NowPlayingVisual.sonar => _sonar(ref),
          NowPlayingVisual.ascii => _ascii(),
        },
      ),
    );
  }

  Widget _sonar(WidgetRef ref) {
    final bleed = fadeInto != null;
    return Stack(
      key: const ValueKey(NowPlayingVisual.sonar),
      children: [
        // Dims the art so the sonar reads as its own layer, fading out just
        // above the title.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(bleed ? 0 : radius),
              color: bleed ? null : Colors.black.withValues(alpha: 0.56),
              gradient: bleed
                  ? LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.55),
                        Colors.black.withValues(alpha: 0.55),
                        Colors.black.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.82, 1.0],
                    )
                  : null,
            ),
          ),
        ),
        Positioned.fromRect(
          rect: Rect.fromCenter(center: sonarCentre, width: sonarSide, height: sonarSide),
          child: SoundFeed(
            builder: (context, feed) => LiveSonar(
              feed: feed,
              ink: Colors.white,
              tint: ref.watch(nowPlayingArtworkProvider)?.palette.vibrant,
              running: running,
            ),
          ),
        ),
      ],
    );
  }

  Widget _ascii() {
    final into = fadeInto;
    final view = AsciiView(playing: running, pull: pull);
    return ClipRRect(
      key: const ValueKey(NowPlayingVisual.ascii),
      borderRadius: BorderRadius.circular(into == null ? radius : 0),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          view,
          // The characters sink into the page where the title begins, so the
          // text sits on the same colour it does with the plain cover.
          if (into != null)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [into.withValues(alpha: 0), into.withValues(alpha: 0.55), into],
                  stops: const [0.70, 0.88, 1.0],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The round button on the art. It opens a small opaque bar beside itself to
/// pick what the art shows, with the way into the full-screen view at its end.
class ArtVisualPicker extends ConsumerStatefulWidget {
  final double size;

  /// The room there is for the open bar.
  final double maxWidth;
  const ArtVisualPicker({super.key, this.size = 44, this.maxWidth = 320});

  @override
  ConsumerState<ArtVisualPicker> createState() => _ArtVisualPickerState();
}

class _ArtVisualPickerState extends ConsumerState<ArtVisualPicker> {
  bool _open = false;

  Future<void> _pick(NowPlayingVisual v) async {
    final current = ref.read(nowPlayingVisualProvider);
    setState(() => _open = false);
    if (v == current) return;
    // On Android, explain and ask for the live sound first (once; after a no
    // the visual follows the beat).
    if (v != NowPlayingVisual.cover) {
      await ref.read(sonarMicProvider.notifier).askIfNeeded(context, visual: _spoken(v));
    }
    if (mounted) ref.read(nowPlayingVisualProvider.notifier).choose(v);
  }

  static String _spoken(NowPlayingVisual v) => v == NowPlayingVisual.sonar ? 'sonar' : 'characters';

  @override
  Widget build(BuildContext context) {
    final visual = ref.watch(nowPlayingVisualProvider);
    final on = visual != NowPlayingVisual.cover;
    final full = GlyphButton(
      size: widget.size,
      // Solid: over bright characters a faint disc hides nothing.
      restFill: _open ? null : AppThemeTokens.onArtworkBar,
      semanticLabel: 'Full-screen ASCII',
      onTap: () {
        setState(() => _open = false);
        openAsciiScreen(context);
      },
      child: const CustomPaint(size: Size.square(20), painter: _ExpandGlyph()),
    );

    // Back (and Esc, and the TV remote) closes the bar before the player.
    return PopScope(
      canPop: !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _open) setState(() => _open = false);
      },
      child: TapRegion(
        onTapOutside: _open ? (_) => setState(() => _open = false) : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.maxWidth),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: AnimatedSize(
              duration: context.motionFull ? const Duration(milliseconds: 240) : Duration.zero,
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerRight,
              child: _open
                  ? DecoratedBox(
                      decoration: ShapeDecoration(
                        color: AppThemeTokens.onArtworkBar,
                        shape: const StadiumBorder(),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(width: 4),
                          for (final v in NowPlayingVisual.values)
                            VisualChoice(
                              label: v.label,
                              height: widget.size,
                              selected: v == visual,
                              autofocus: v == visual,
                              onTap: () => _pick(v),
                            ),
                          full,
                        ],
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (visual == NowPlayingVisual.ascii) full,
                        GlyphButton(
                          size: widget.size,
                          restFill: on ? Colors.white : AppThemeTokens.onArtworkFaint,
                          selected: on,
                          selectedColor: Colors.white,
                          semanticLabel: 'Visuals: ${visual.label}',
                          onTap: () => setState(() => _open = true),
                          child: CustomPaint(
                            size: const Size.square(22),
                            painter: visual == NowPlayingVisual.ascii
                                ? const _AsciiGlyph(AppThemeTokens.onArtworkInk)
                                : _SonarGlyph(on ? AppThemeTokens.onArtworkInk : Colors.white),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A dot with two arcs either side: sound going out.
class _SonarGlyph extends CustomPainter {
  final Color color;
  _SonarGlyph(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.9;
    canvas.drawCircle(c, 2.4, Paint()..color = color);
    for (final r in [6.0, 10.0]) {
      final rect = Rect.fromCircle(center: c, radius: r);
      canvas.drawArc(rect, -math.pi / 4, math.pi / 2, false, p);
      canvas.drawArc(rect, math.pi * 3 / 4, math.pi / 2, false, p);
    }
  }

  @override
  bool shouldRepaint(_SonarGlyph old) => old.color != color;
}

/// Four characters in a square: `/ - + \`.
class _AsciiGlyph extends CustomPainter {
  final Color color;
  const _AsciiGlyph(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.9;
    final s = size.width;
    void line(double x0, double y0, double x1, double y1) =>
        canvas.drawLine(Offset(x0 * s, y0 * s), Offset(x1 * s, y1 * s), p);
    line(0.12, 0.42, 0.34, 0.06); // /
    line(0.60, 0.24, 0.92, 0.24); // -
    line(0.23, 0.60, 0.23, 0.94); // +
    line(0.06, 0.77, 0.40, 0.77);
    line(0.66, 0.58, 0.88, 0.94); // \
  }

  @override
  bool shouldRepaint(_AsciiGlyph old) => old.color != color;
}

/// Two corners pulling apart: fill the screen.
class _ExpandGlyph extends CustomPainter {
  const _ExpandGlyph();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.9;
    final s = size.width;
    canvas
      ..drawPath(Path()..moveTo(s * .56, s * .12)..lineTo(s * .88, s * .12)..lineTo(s * .88, s * .44), p)
      ..drawLine(Offset(s * .88, s * .12), Offset(s * .58, s * .42), p)
      ..drawPath(Path()..moveTo(s * .12, s * .56)..lineTo(s * .12, s * .88)..lineTo(s * .44, s * .88), p)
      ..drawLine(Offset(s * .12, s * .88), Offset(s * .42, s * .58), p);
  }

  @override
  bool shouldRepaint(_ExpandGlyph old) => false;
}
