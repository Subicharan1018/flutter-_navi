import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce/hive.dart';

import '../../core/theme.dart';
import '../../player/player_controls.dart' show GlyphButton;
import '../../widgets/art/navi_icons.dart';
import '../../widgets/instruments/live_sonar.dart';

/// Where the on/off choice is kept between launches.
abstract class SonarStore {
  bool read();
  void write(bool on);
}

/// The app's prefs box; quietly off where it isn't open (tests, first frame).
class HiveSonarStore implements SonarStore {
  static const key = 'now_playing_sonar';
  static const _box = 'prefs_v2';

  @override
  bool read() => Hive.isBoxOpen(_box) && Hive.box(_box).get(key, defaultValue: false) == true;

  @override
  void write(bool on) {
    if (Hive.isBoxOpen(_box)) Hive.box(_box).put(key, on);
  }
}

class MapSonarStore implements SonarStore {
  final Map<String, Object?> map;
  MapSonarStore(this.map);
  @override
  bool read() => map[HiveSonarStore.key] == true;
  @override
  void write(bool on) => map[HiveSonarStore.key] = on;
}

final sonarStoreProvider = Provider<SonarStore>((ref) => HiveSonarStore());

/// Whether Now Playing shows the live sonar. Off until the listener turns it
/// on; the choice is remembered on this device.
class NowPlayingSonar extends Notifier<bool> {
  @override
  bool build() => ref.read(sonarStoreProvider).read();

  void toggle() {
    state = !state;
    ref.read(sonarStoreProvider).write(state);
  }
}

final nowPlayingSonarProvider = NotifierProvider<NowPlayingSonar, bool>(NowPlayingSonar.new);

/// Round button on the art that pops the sonar up, or puts it away.
class SonarToggleButton extends ConsumerWidget {
  final double size;
  const SonarToggleButton({super.key, this.size = 44});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(nowPlayingSonarProvider);
    return GlyphButton(
      size: size,
      restFill: on ? Colors.white : AppThemeTokens.onArtworkFaint,
      selected: on,
      selectedColor: Colors.white,
      semanticLabel: on ? 'Live sonar on' : 'Live sonar off',
      onTap: () => ref.read(nowPlayingSonarProvider.notifier).toggle(),
      child: CustomPaint(
        size: const Size.square(22),
        painter: _SonarGlyph(on ? const Color(0xFF101418) : Colors.white),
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

/// The pop-up that holds the sonar: an opaque card on the album's own
/// elevated colour, a header naming it with a close button, and the sonar
/// centred inside with room on every side so nothing touches the edge.
class SonarPanel extends ConsumerWidget {
  final ValueListenable<SonarFrame> feed;
  final bool running;
  const SonarPanel({super.key, required this.feed, required this.running});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      label: 'Live sonar',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.bgElevated,
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [BoxShadow(color: Color(0x73000000), blurRadius: 36, offset: Offset(0, 14))],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 8, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Live sonar',
                            style: TextStyle(color: t.textPrimary, fontSize: 16, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        ValueListenableBuilder<SonarFrame>(
                          valueListenable: feed,
                          builder: (_, f, _) => Text(
                            f.live ? 'Moving with the song' : 'Waiting for sound',
                            style: TextStyle(color: t.textSecondary, fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlyphButton(
                    size: 44,
                    semanticLabel: 'Close live sonar',
                    onTap: () => ref.read(nowPlayingSonarProvider.notifier).toggle(),
                    child: NaviIcon(NaviGlyph.close, size: 20, color: t.textPrimary),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: LiveSonar(feed: feed, ink: t.textPrimary, running: running),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
