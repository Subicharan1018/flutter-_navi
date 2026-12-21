import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/physical_instruments.dart' show physicalInstruments;
import '../core/theme.dart';
import '../features/equalizer/ui/equalizer_screen.dart';
import '../providers/player_provider.dart';
import '../providers/settings_provider.dart';
import '../services/playback_tuning.dart';
import '../utils/platform_utils.dart';
import '../widgets/art/navi_icons.dart';
import '../widgets/desktop_dialogs.dart';
import '../widgets/instruments/phase_bridge_ribbon.dart';
import '../widgets/instruments/strobe_flywheel.dart';

String formatSpeed(double speed) {
  final s = speed.toStringAsFixed(2);
  return '${s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')}×';
}

/// On desktop, where an instrument leads, the standard slider stays as a
/// smaller fallback in the same tile (32 px tall, thin track). On a touch
/// screen it keeps its full size, so a finger can still use it.
Widget fallbackSlider(Widget slider) => !physicalInstruments || !PlatformUtils.isDesktop
    ? slider
    : Builder(
        builder: (context) => SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          ),
          child: SizedBox(height: 32, child: slider),
        ),
      );

/// Opens the next sheet in place of the sheet [context] sits in (the Now
/// Playing ⋯ sheet), so two sheets never stack. Outside a sheet it just opens.
void replaceSheet(BuildContext context, void Function(BuildContext host) open) {
  final nav = Navigator.of(context);
  final route = ModalRoute.of(context);
  if (route is PopupRoute && route.isCurrent) {
    nav.pop();
    // The navigator's own context outlives the closed sheet.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (nav.mounted) open(nav.context);
    });
  } else {
    open(context);
  }
}

/// Settings › Playback "Crossfade" tile. The crossfade ribbon sits under [row]
/// in the same tile; [row] still opens the 0–12 s list. On a low-memory device
/// this is just [row].
class CrossfadeInstrumentTile extends ConsumerWidget {
  const CrossfadeInstrumentTile({super.key, required this.row});
  final Widget row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!physicalInstruments) return row;
    final seconds = ref.watch(settingsProvider.select((s) => s.crossfadeSeconds));
    // Phone: a slim ribbon inside the row, under its title; the row's value
    // ("3 s") already says the length, so there is no second caption.
    // Desktop keeps the full ribbon with its caption.
    final desk = PlatformUtils.isDesktop;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Padding(
          padding: desk
              ? const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.md)
              : const EdgeInsets.fromLTRB(Space.lg + 44, 0, Space.lg, Space.md),
          child: PhaseBridgeRibbon.crossfade(
            seconds: seconds,
            height: desk ? 72 : 48, // phone: one touch target tall
            compact: !desk,
            onChanged: ref.read(settingsProvider.notifier).setCrossfadeSeconds,
          ),
        ),
      ],
    );
  }
}

/// Now Playing "more" row: playback speed (0.5–2×).
class PlaybackSpeedTile extends ConsumerWidget {
  const PlaybackSpeedTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final speed = ref.watch(settingsProvider.select((s) => s.playbackSpeed));
    return ListTile(
      leading: NaviIcon(
        NaviGlyph.gauge,
        color: speed == 1.0 ? t.textSecondary : t.accent,
      ),
      title: const Text('Playback speed'),
      subtitle: Text(speed == 1.0 ? 'Normal' : formatSpeed(speed)),
      trailing: NaviIcon(NaviGlyph.chevron, color: t.textMuted),
      onTap: () => replaceSheet(
        context,
        (host) => showModalBottomSheet<void>(context: host, builder: (_) => const _SpeedSheet()),
      ),
    );
  }
}

class _SpeedSheet extends ConsumerWidget {
  const _SpeedSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final speed = ref.watch(settingsProvider.select((s) => s.playbackSpeed));
    final notifier = ref.read(settingsProvider.notifier);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Playback speed',
              style: naviText(20, FontWeight.w700, t.textPrimary),
            ),
            const SizedBox(height: 16),
            if (physicalInstruments)
              Center(
                child: StrobeFlywheel(
                  speed: speed,
                  onChanged: notifier.setPlaybackSpeed,
                  size: 164,
                ),
              ),
            if (!physicalInstruments)
              Center(
                child: Text(
                  formatSpeed(speed),
                  style: naviText(34, FontWeight.w700, t.textPrimary),
                ),
              ),
            fallbackSlider(
              Slider(
                value: speed,
                min: kMinPlaybackSpeed,
                max: kMaxPlaybackSpeed,
                divisions: 30,
                activeColor: t.accent,
                onChanged: notifier.setPlaybackSpeed,
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                for (final p in const [0.75, 1.0, 1.25, 1.5, 2.0])
                  ChoiceChip(
                    label: Text(formatSpeed(p)),
                    selected: (speed - p).abs() < 0.001,
                    onSelected: (_) => notifier.setPlaybackSpeed(p),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Now Playing "more" row: the equalizer. Renders nothing where there is none.
class EqualizerTile extends ConsumerWidget {
  const EqualizerTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eq = ref.watch(audioHandlerProvider).equalizer;
    if (!eq.isSupported) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    return ListTile(
      leading: NaviIcon(NaviGlyph.sliders, color: t.textSecondary),
      title: const Text('Equalizer'),
      trailing: NaviIcon(NaviGlyph.chevron, color: t.textMuted),
      onTap: () => replaceSheet(
        context,
        (host) => showPlatformSheet<void>(
          context: host,
          title: 'Equalizer',
          maxWidth: 760,
          builder: (_) => EqualizerPanel(equalizer: eq),
        ),
      ),
    );
  }
}
