import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce/hive.dart';

import '../../core/theme.dart';
import '../../player/player_controls.dart' show GlyphButton;
import 'live_sonar_feed.dart' show sonarMicProvider;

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
      onTap: () async {
        // Turning it on: on Android, explain and ask for the live sound first
        // (only the first time; after a no it follows the beat).
        if (!on) await ref.read(sonarMicProvider.notifier).askIfNeeded(context);
        ref.read(nowPlayingSonarProvider.notifier).toggle();
      },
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
