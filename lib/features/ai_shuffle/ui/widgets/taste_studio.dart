import 'package:flutter/cupertino.dart';

import '../../../../core/theme.dart';
import '../../../../utils/platform_utils.dart';
import '../../../../widgets/instruments/harmonograph_view.dart';
import '../../../../widgets/ui/media.dart';
import 'energy_dial.dart';
import 'taste_math.dart';

/// "Why these songs": the energy dial and the song shape. Drag the dial to
/// reshape the mix around an energy; the shape is drawn for the highest-ranked
/// pick whose every number the server measured.
class TasteStudio extends StatelessWidget {
  final List<TastePoint> points;

  /// Null until the listener touches the dial.
  final double? dial;
  final ValueChanged<double> onDial;
  final VoidCallback onResetDial;
  final ValueChanged<String> onPlaySong;

  const TasteStudio({
    super.key,
    required this.points,
    required this.dial,
    required this.onDial,
    required this.onResetDial,
    required this.onPlaySong,
  });

  /// Whether the section has anything to show: a dial needs picks that differ
  /// in energy, a shape needs one pick with every number measured.
  static bool hasContent(List<TastePoint> points) => hasEnergySpread(points) || points.any((p) => p.hasShape);

  @override
  Widget build(BuildContext context) {
    if (!hasContent(points)) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final g = pageGutter(context);
    final desk = PlatformUtils.isDesktop;
    final mean = meanEnergy(points);
    final shaped = points.where((p) => p.hasShape).firstOrNull;

    final energy = hasEnergySpread(points)
        ? EnergyDial(value: dial ?? mean, active: dial != null, onChanged: onDial, onReset: onResetDial)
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
              ?energy,
              if (energy != null && shape != null) const SizedBox(height: Space.md),
              ?shape,
            ]),
          ),
        ),
        const SizedBox(height: Space.md),
      ],
    );
  }
}
