import 'dart:math' as math;
import 'dart:ui' show ClipOp;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/motion.dart';
import '../../player/fitting_title.dart';
import '../../utils/platform_utils.dart';
import '../../widgets/instruments/instrument_canvas.dart' show InstrumentTicker, hash01;
import '../../widgets/instruments/live_sonar.dart' show SonarFrame;
import 'ascii_glyphs.dart';
import 'ascii_view.dart';
import 'scenes/ascii_scene.dart' show smooth01;
import 'scenes/cover_scene.dart' show CoverEdges;
import 'surprise_state.dart';

/// Lays the surprise over [child], the playing song's cover. The cover keeps
/// its place, its gestures and its meaning to a screen reader; while there is
/// no surprise this adds nothing to paint.
class SurpriseCover extends ConsumerStatefulWidget {
  /// The song whose cover this is; null for none.
  final String? trackId;
  final Widget child;

  /// A thumbnail: fewer characters, still once they are there.
  final bool compact;
  final double radius;
  final CoverEdges edges;

  /// Leaves this much of the foot alone.
  final double bottomInset;

  /// When the song changes in place, let the old characters dissolve over the
  /// new cover. Off where the old cover slides away instead.
  final bool carry;

  const SurpriseCover({
    super.key,
    required this.trackId,
    required this.child,
    this.compact = false,
    this.radius = 0,
    this.edges = CoverEdges.none,
    this.bottomInset = 0,
    this.carry = true,
  });

  @override
  ConsumerState<SurpriseCover> createState() => _SurpriseCoverState();
}

class _SurpriseCoverState extends ConsumerState<SurpriseCover> {
  static final ValueListenable<SonarFrame> _silent = ValueNotifier(SonarFrame.silent);

  /// The song the characters here belong to.
  String? _showing;

  @override
  void didUpdateWidget(SurpriseCover old) {
    super.didUpdateWidget(old);
    if (old.trackId != widget.trackId && !widget.carry) _showing = null;
  }

  @override
  Widget build(BuildContext context) {
    // Not even looked for under reduced motion.
    final s = context.motionFull ? ref.watch(surpriseProvider) : null;
    final here = s != null &&
        (s.trackId == widget.trackId || (s.leaving && s.trackId == _showing));
    _showing = here ? s.trackId : null;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (here)
          Positioned.fill(
            bottom: widget.bottomInset,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(widget.radius),
                  child: AsciiStage(
                    key: ValueKey(s.trackId),
                    // It breathes calmly, on its own: following the sound
                    // would ask for the microphone or the song's tempo.
                    playing: s.running && s.shown && !widget.compact && !PlatformUtils.isConstrained,
                    feed: _silent,
                    cover: s.cover,
                    compact: widget.compact,
                    edges: widget.edges,
                    reveal: s,
                    onPainted: s.shown
                        ? null
                        : () {
                            if (mounted) ref.read(surpriseProvider.notifier).seen(s.trackId);
                          },
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Rebuilds [builder] at the instruments' pace while the surprise for
/// [trackId] is within its first [until], or leaving; otherwise only when the
/// surprise itself changes. Gives it null when there is none.
class SurpriseTicks extends ConsumerStatefulWidget {
  final String? trackId;
  final Duration until;
  final Widget Function(BuildContext context, SurpriseState? surprise, Widget? child) builder;
  final Widget? child;
  const SurpriseTicks({
    super.key,
    required this.trackId,
    this.until = SurpriseState.enter,
    required this.builder,
    this.child,
  });

  @override
  ConsumerState<SurpriseTicks> createState() => _SurpriseTicksState();
}

class _SurpriseTicksState extends ConsumerState<SurpriseTicks> with SingleTickerProviderStateMixin {
  SurpriseState? _now;
  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: null,
    runWhenInactive: true,
    onTick: (_) {
      if (!_moving) _clock.setEnabled(false);
    },
  );

  bool get _moving => _now?.movingUntil(widget.until) ?? false;

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.motionFull ? ref.watch(surpriseProvider) : null;
    _now = s != null && s.shown && s.trackId == widget.trackId ? s : null;
    _clock.syncDependencies(context, enabled: _moving);
    return AnimatedBuilder(
      animation: _clock,
      child: widget.child,
      builder: (context, child) => widget.builder(context, _now, child),
    );
  }
}

/// A title that scrambles once as the surprise begins and settles from the
/// left. It keeps its own letters' places throughout, and a screen reader
/// reads the real words.
class SurpriseTitle extends StatelessWidget {
  /// Null: never (the title in the Lyrics and Queue header).
  final String? trackId;
  final String text;
  final TextStyle style;

  /// Scroll a title that doesn't fit (see [FittingTitle]).
  final bool marquee;
  const SurpriseTitle({super.key, required this.trackId, required this.text, required this.style, this.marquee = true});

  static const int _from = 200, _for = 1000;

  @override
  Widget build(BuildContext context) {
    final steps = PlatformUtils.isConstrained ? 8 : 24;
    return SurpriseTicks(
      trackId: trackId,
      until: const Duration(milliseconds: _from + _for),
      child: marquee
          ? FittingTitle(text: text, style: style)
          : Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
      // Always the same widgets, so the title never loses its place (or its
      // scroll) when the surprise comes and goes.
      builder: (context, s, child) {
        final at = s == null || s.leaving ? 1.0 : (s.elapsed.inMilliseconds - _from) / _for;
        final live = at > 0 && at < 1;
        return CustomPaint(
          foregroundPainter: live
              ? _Scramble(text, style, Directionality.of(context), MediaQuery.textScalerOf(context), (at * steps).floor() / steps)
              : null,
          child: Opacity(opacity: live ? 0 : 1, alwaysIncludeSemantics: true, child: child),
        );
      },
    );
  }
}

class _Scramble extends CustomPainter {
  final String text;
  final TextStyle style;
  final TextDirection direction;
  final TextScaler scaler;
  final double phase;
  const _Scramble(this.text, this.style, this.direction, this.scaler, this.phase);

  static const _letters = '#X/+%=:S';

  @override
  void paint(Canvas canvas, Size size) {
    final title = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      ellipsis: '…',
      textDirection: direction,
      textScaler: scaler,
    )..layout(maxWidth: size.width);
    final letter = TextPainter(textDirection: direction, textScaler: scaler);
    // One front runs ahead scrambling, the other follows, settling.
    final reach = phase / 0.35, settled = (phase - 0.2) / 0.8;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    var at = 0;
    for (final cluster in text.characters) {
      final start = at;
      at += cluster.length;
      if (cluster.trim().isEmpty) continue;
      final boxes = title.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: at));
      if (boxes.length != 1) continue; // past the ellipsis, or split
      final box = boxes.single.toRect();
      final where = title.width <= 0 ? 0.0 : box.center.dx / title.width;
      if (where >= reach || where <= settled || box.width < 2) continue;
      final pick = (hash01(start * 31 + (phase * 96).round()) * _letters.length).floor() % _letters.length;
      letter
        ..text = TextSpan(text: _letters[pick], style: style)
        ..layout();
      final squeeze = math.min(1.0, box.width / letter.width);
      canvas
        ..save()
        ..translate(box.center.dx - letter.width * squeeze / 2, 0)
        ..scale(squeeze, 1);
      letter.paint(canvas, Offset.zero);
      canvas
        ..restore()
        ..clipRect(box, clipOp: ClipOp.difference);
    }
    title.paint(canvas, Offset.zero);
    canvas.restore();
    title.dispose();
    letter.dispose();
  }

  @override
  bool shouldRepaint(_Scramble old) => old.phase != phase || old.text != text || old.style != style;
}

/// A few faint characters rising behind Now Playing's title and controls
/// while the surprise begins. They are gone after [_life].
class SurpriseDrift extends StatefulWidget {
  final String? trackId;

  /// How far down they start, as a share of the height: under full-bleed art
  /// they would only be hidden by it.
  final double from;
  const SurpriseDrift({super.key, required this.trackId, this.from = 0});

  static const Duration _life = Duration(milliseconds: 6000);

  @override
  State<SurpriseDrift> createState() => _SurpriseDriftState();
}

class _SurpriseDriftState extends State<SurpriseDrift> {
  GlyphAtlas? _atlas;
  final GlyphBatch _batch = GlyphBatch(16);

  void _drop() {
    _atlas?.dispose();
    _atlas = null;
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return IgnorePointer(
      child: SurpriseTicks(
        trackId: widget.trackId,
        until: SurpriseDrift._life,
        builder: (context, s, _) {
          final at = s == null ? 1.0 : s.elapsed.inMicroseconds / SurpriseDrift._life.inMicroseconds;
          if (s == null || at >= 1) {
            _drop();
            return const SizedBox.expand();
          }
          final atlas = _atlas ??= GlyphAtlas((13 * dpr).round(), (22 * dpr).round());
          return RepaintBoundary(
            child: CustomPaint(
              size: Size.infinite,
              painter: _Drift(atlas, _batch, at, s.leaving ? s.amount : 1, s.cover.accents, widget.from, 1 / dpr),
            ),
          );
        },
      ),
    );
  }
}

class _Drift extends CustomPainter {
  final GlyphAtlas atlas;
  final GlyphBatch batch;
  final double at, strength, from, unit;
  final (int, int) inks;
  const _Drift(this.atlas, this.batch, this.at, this.strength, this.inks, this.from, this.unit);

  /// Light marks only: a loose letter beside a label reads as a mistake.
  static final List<int> _marks = [
    for (final dir in [EdgeDir.rising, EdgeDir.falling, EdgeDir.flat]) glyphForEdge(dir),
    for (final (step, v) in [(3, 0), (3, 1), (4, 0), (4, 1), (2, 0)]) glyphForTone(step / (kAsciiRamp.length - 1), v),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final count = PlatformUtils.isConstrained ? 6 : (size.width > 700 ? batch.capacity : 9);
    batch.clear();
    for (var i = 0; i < count; i++) {
      // Each comes and goes in its own time.
      final wait = 0.3 * hash01(i * 7 + 1);
      final life = ((at - wait) / 0.7).clamp(0.0, 1.0);
      final ink = 0.24 * smooth01(math.sin(life * math.pi)) * strength;
      if (ink < 0.01) continue;
      // Spread evenly, a little out of line.
      final x = (i + 0.2 + 0.6 * hash01(i * 13 + 2)) / count;
      final y = from + (1 - from) * (0.12 + 0.82 * hash01(i * 29 + 3));
      batch.add(
        atlas,
        _marks[(i * 3 + (life * 4).floor()) % _marks.length],
        x * size.width + 7 * math.sin(life * 3 + i),
        y * size.height - 46 * life,
        unit,
        inkOf(ink, i.isEven ? inks.$1 : inks.$2, 0.7),
      );
    }
    batch.draw(canvas, atlas.image);
  }

  @override
  bool shouldRepaint(_Drift old) => old.at != at || old.strength != strength;
}

/// Hides the picture under the characters where they end in a fade, so it
/// doesn't show through behind the title: full-bleed art only.
class SurpriseFade extends StatelessWidget {
  final String? trackId;
  final double Function(double hidden) opacity;
  final Widget child;

  /// [opacity] turns how far the characters have replaced the picture (0..1)
  /// into how much of the picture shows.
  const SurpriseFade({super.key, required this.trackId, required this.opacity, required this.child});

  @override
  Widget build(BuildContext context) => SurpriseTicks(
        trackId: trackId,
        child: child,
        builder: (context, s, child) => Opacity(
          opacity: opacity(s == null ? 0 : smooth01((s.amount - 0.8) / 0.2)).clamp(0.0, 1.0),
          alwaysIncludeSemantics: true,
          child: child,
        ),
      );
}
