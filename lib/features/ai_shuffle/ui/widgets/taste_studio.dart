import 'package:flutter/cupertino.dart';

import '../../../../core/theme.dart';
import '../../../../utils/platform_utils.dart';
import '../../../../widgets/art/navi_icons.dart';
import '../../../../widgets/instruments/harmonograph_view.dart';
import '../../../../widgets/ui/media.dart';
import 'brain_field.dart';
import 'energy_dial.dart';
import 'taste_math.dart';

/// "Why these songs": the brain of picks and the energy dial together. Tap a
/// song's neuron to see the song; drag the dial to reshape the mix around an
/// energy.
class TasteStudio extends StatefulWidget {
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

  @override
  State<TasteStudio> createState() => _TasteStudioState();
}

class _TasteStudioState extends State<TasteStudio> {
  String? _selected;

  @override
  void didUpdateWidget(TasteStudio old) {
    super.didUpdateWidget(old);
    if (_selected != null && !widget.points.any((p) => p.id == _selected)) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final g = pageGutter(context);
    final desk = PlatformUtils.isDesktop;
    final picked = widget.points.where((p) => p.id == _selected).firstOrNull;
    final spread = hasEnergySpread(widget.points);
    final mean = meanEnergy(widget.points);

    final field = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BrainField(
          points: widget.points,
          dial: widget.dial,
          selectedId: _selected,
          onSelect: (id) => setState(() => _selected = id),
          // Phone: compact, so the energy dial shows with it on one screen.
          height: desk ? 320 : 200,
        ),
        // Reserved height so a tap never moves the page.
        SizedBox(
          height: desk ? 64 : 48,
          child: picked == null
              ? Center(
                  child: Text(
                    // What the picture is for, in one line.
                    widget.dial == null
                        ? 'Drag to orbit the 3D brain. Tap a firing neuron to inspect its song.'
                        : 'Firing activity tuned to that energy. Drag to orbit or tap a neuron.',
                    style: t.footnote,
                    textAlign: TextAlign.center,
                  ),
                )
              : CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => widget.onPlaySong(picked.id),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          NaviIcon(NaviGlyph.play, size: 14, color: t.textPrimary),
                          const SizedBox(width: Space.sm),
                          Flexible(
                            child: Text.rich(
                              TextSpan(children: [
                                TextSpan(text: picked.title, style: t.subheadline.copyWith(color: t.textPrimary, fontWeight: FontWeight.w600)),
                                TextSpan(text: '  ${picked.artist}', style: t.subheadline),
                              ]),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(picked.why.reasons.first, style: t.footnote, maxLines: desk ? 2 : 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                    ],
                  ),
                ),
        ),
      ],
    );

    final dial = spread
        ? EnergyDial(
            value: widget.dial ?? mean,
            active: widget.dial != null,
            onChanged: widget.onDial,
            onReset: widget.onResetDial,
          )
        : null;

    // The picked song's shape, drawn only from numbers the server measured.
    final shape = picked != null && picked.hasShape
        ? Column(
            key: ValueKey('song-shape-${picked.id}'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: Space.md),
              HarmonographView(
                energy: picked.energy,
                valence: picked.valence,
                acousticness: picked.acousticness!,
                danceability: picked.dance,
                tempo: picked.tempo!,
                height: desk ? 200 : 168,
              ),
              const SizedBox(height: Space.xs),
              Text(
                'Song shape · ${picked.tempo!.round()} BPM · energy ${(picked.energy * 100).round()} · '
                'mood ${(picked.valence * 100).round()} · acoustic ${(picked.acousticness! * 100).round()} · '
                'dance ${(picked.dance * 100).round()}',
                style: t.footnote,
                textAlign: TextAlign.center,
              ),
            ],
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(title: 'Why These Songs'),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: g),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: desk ? 480 : double.infinity),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              field,
              if (dial != null) ...[const SizedBox(height: Space.sm), dial],
              // Last, so picking a song never moves the brain or the dial.
              ?shape,
            ]),
          ),
        ),
        const SizedBox(height: Space.md),
      ],
    );
  }
}
