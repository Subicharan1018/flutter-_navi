import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/motion.dart';
import '../../utils/platform_utils.dart';
import '../../widgets/instruments/instrument_canvas.dart' show InstrumentTicker, instrumentSemantics;
import '../../widgets/instruments/live_sonar.dart' show SonarFrame;
import '../live_sonar/live_sonar_feed.dart' show SoundFeed;
import 'ascii_cover.dart';
import 'ascii_pulse.dart';
import 'ascii_sources.dart';
import 'now_playing_visual.dart';
import 'scenes/ascii_scene.dart';
import 'scenes/cover_scene.dart';
import 'scenes/relief_scene.dart';
import 'scenes/tunnel_scene.dart';
import 'scenes/words_scene.dart';

/// How many characters a scene may draw here: fewer on a TV or a weak phone,
/// more on a desktop's bigger window. [scene] null: the cover on the art.
int asciiCellBudget(AsciiSceneKind? scene) {
  if (PlatformUtils.isConstrained) return scene == null ? 1700 : 2400;
  final desktop = PlatformUtils.isDesktop;
  return switch (scene) {
    null => desktop ? 5000 : 4400,
    AsciiSceneKind.relief => desktop ? 9000 : 6500,
    AsciiSceneKind.tunnel => desktop ? 8000 : 5000,
    AsciiSceneKind.words => desktop ? 5000 : 3600,
  };
}

/// Draws one ASCII scene of the playing song, moving with it at 30 fps.
///
/// Pausing lets it come to rest and then stops the clock: a paused, covered,
/// off-screen or hidden view draws nothing. Under reduced motion it is one
/// still picture. Nothing is rebuilt while it moves.
class AsciiView extends ConsumerWidget {
  /// Null: the flat cover for the art on Now Playing.
  final AsciiSceneKind? scene;
  final bool playing;

  /// How far a finger has pulled the cover sideways (see [CoverScene.pull]).
  final ValueListenable<double>? pull;

  const AsciiView({super.key, this.scene, required this.playing, this.pull});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = scene == AsciiSceneKind.words ? ref.watch(asciiWordsProvider) : null;
    final cover = ref.watch(asciiCoverProvider).value;
    return SoundFeed(
      builder: (context, feed) => AsciiStage(
        key: ValueKey(scene),
        scene: scene,
        playing: playing,
        feed: feed,
        cover: cover,
        words: words,
        pull: pull,
      ),
    );
  }
}

/// [AsciiView] without the providers.
@visibleForTesting
class AsciiStage extends StatefulWidget {
  final AsciiSceneKind? scene;
  final bool playing;
  final ValueListenable<SonarFrame> feed;
  final AsciiCover? cover;
  final String? words;
  final ValueListenable<double>? pull;

  const AsciiStage({
    super.key,
    this.scene,
    required this.playing,
    required this.feed,
    required this.cover,
    this.words,
    this.pull,
  });

  @override
  State<AsciiStage> createState() => AsciiStageState();
}

class AsciiStageState extends State<AsciiStage> with SingleTickerProviderStateMixin {
  late final InstrumentTicker _clock =
      InstrumentTicker(vsync: this, awakeFor: null, runWhenInactive: true, onTick: _step);
  late final AsciiScene scene = _create();
  final AsciiPulse pulse = AsciiPulse();
  bool _reduced = false;

  @visibleForTesting
  // ignore: invalid_use_of_visible_for_testing_member, only tests ask this too
  bool get moving => _clock.isRunning;

  AsciiScene _create() {
    final cells = asciiCellBudget(widget.scene);
    return switch (widget.scene) {
      null => CoverScene(maxCells: cells),
      AsciiSceneKind.relief => ReliefScene(maxCells: cells),
      AsciiSceneKind.tunnel => TunnelScene(maxCells: cells),
      AsciiSceneKind.words => WordsScene(maxCells: cells),
    };
  }

  /// Something still has to move: the song, the settling after a pause, or a
  /// change of cover or words.
  bool get _wanted => widget.playing || !pulse.settled || scene.busy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = !context.motionFull;
    if (_reduced) pulse.rest();
    // The first picture forms out of nothing while the music plays; opened
    // on a paused song (or with reduced motion) it is simply there.
    _show();
    _clock.syncDependencies(context, enabled: _wanted);
  }

  @override
  void didUpdateWidget(AsciiStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pull != widget.pull) {
      oldWidget.pull?.removeListener(_pulled);
      widget.pull?.addListener(_pulled);
    }
    _show();
    _clock.setEnabled(_wanted);
  }

  void _show() {
    scene.setCover(widget.cover, animate: !_reduced && (widget.playing || _shown));
    if (widget.words != null) scene.setWords(widget.words!, animate: !_reduced && (widget.playing || _shown));
    if (widget.cover != null) _shown = true;
  }

  bool _shown = false;

  @override
  void initState() {
    super.initState();
    widget.pull?.addListener(_pulled);
  }

  void _pulled() {
    final s = scene;
    if (s is! CoverScene || _reduced) return;
    s.pull = widget.pull!.value;
    _clock.setEnabled(_wanted);
  }

  void _step(double dt) {
    pulse.step(widget.feed.value, dt, playing: widget.playing);
    scene.step(pulse, dt);
    if (!_wanted) _clock.setEnabled(false);
  }

  @override
  void dispose() {
    widget.pull?.removeListener(_pulled);
    _clock.dispose();
    scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return instrumentSemantics(
      label: switch (widget.scene) {
        null => 'Cover in characters',
        AsciiSceneKind.relief => 'Cover landscape in characters',
        AsciiSceneKind.tunnel => 'Tunnel of the song’s sound in characters',
        AsciiSceneKind.words => widget.words ?? '',
      },
      value: widget.playing ? 'Moving with the song' : 'Resting',
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _AsciiPainter(_clock, scene, pulse, MediaQuery.devicePixelRatioOf(context)),
        ),
      ),
    );
  }
}

class _AsciiPainter extends CustomPainter {
  final AsciiScene scene;
  final AsciiPulse pulse;
  final double dpr;
  _AsciiPainter(Listenable clock, this.scene, this.pulse, this.dpr) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    scene
      ..resize(size, dpr)
      ..paint(canvas, pulse);
  }

  // Rebuilt only when the song, the cover or the words change.
  @override
  bool shouldRepaint(_AsciiPainter old) => true;
}
