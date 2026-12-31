import 'package:flutter/cupertino.dart';

import '../../../../core/theme.dart';
import '../../../../utils/platform_utils.dart';
import '../../../../widgets/instruments/harmonograph_view.dart';
import '../../../../widgets/ui/media.dart';
import 'energy_dial.dart';
import 'taste_math.dart';

/// "Why these songs": the mood map and the song shape. Drag the dot to
/// reshape the mix around a mood; the shape is drawn for the highest-ranked
/// pick whose every number the server measured.
class TasteStudio extends StatelessWidget {
  final List<TastePoint> points;

  /// Null until the listener moves the dot.
  final Mood? dial;
  final ValueChanged<Mood> onDial;
  final ValueChanged<bool>? onDragging;
  final VoidCallback onResetDial;
  final ValueChanged<String> onPlaySong;

  const TasteStudio({
    super.key,
    required this.points,
    required this.dial,
    required this.onDial,
    this.onDragging,
    required this.onResetDial,
    required this.onPlaySong,
  });

  /// The map needs variation on at least one axis. The song shape needs
  /// one pick with every number measured.
  static bool hasContent(List<TastePoint> points) => hasMoodSpread(points) || points.any((p) => p.hasShape);

  @override
  Widget build(BuildContext context) {
    if (dial == null && !hasContent(points)) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final g = pageGutter(context);
    final desk = PlatformUtils.isDesktop;

    final shapes = points.where((p) => p.hasShape && (dial == null || inMood(p, dial!))).toList();
    if (dial != null) {
      double distance(TastePoint p) {
        final dx = p.energy - dial!.energy, dy = p.valence - dial!.valence;
        return dx * dx + dy * dy;
      }
      shapes.sort((a, b) => distance(a).compareTo(distance(b)));
    }
    final shaped = shapes.firstOrNull;

    final map = dial != null || hasMoodSpread(points)
        ? EnergyDial(points: points, value: dial ?? meanMood(points), active: dial != null, onChanged: onDial, onReset: onResetDial, onDragging: onDragging)
        : null;

    // The top pick's shape, drawn only from numbers the server measured.
    final shape = shaped == null
        ? null
        : Column(
            key: ValueKey('song-shape-${shaped.id}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HarmonographView(
                energy: shaped.energy,
                valence: shaped.valence,
                acousticness: shaped.acousticness!,
                danceability: shaped.dance,
                tempo: shaped.tempo!,
                height: desk ? 200 : 168,
              ),
              const SizedBox(height: Space.xs),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                onPressed: () => onPlaySong(shaped.id),
                child: Text(
                  '${shaped.title} · ${shaped.tempo!.round()} BPM · energy ${(shaped.energy * 100).round()} · '
                  'mood ${(shaped.valence * 100).round()} · acoustic ${(shaped.acousticness! * 100).round()} · '
                  'dance ${(shaped.dance * 100).round()}',
                  style: t.footnote,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(title: 'Why These Songs'),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: g),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: desk ? 480 : double.infinity),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ?map,
              if (map != null && shape != null) const SizedBox(height: Space.md),
              ?shape,
            ]),
          ),
        ),
        const SizedBox(height: Space.md),
      ],
    );
  }
}
