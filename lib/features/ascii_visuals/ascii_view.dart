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
import 'ascii_words.dart';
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

/// Draws one ASCII scene of the playing song, moving with it at 24 fps on Android and 30 elsewhere.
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

  /// How the cover ends at its head and foot (see [CoverEdges]).
  final CoverEdges edges;

  const AsciiView({super.key, this.scene, required this.playing, this.pull, this.edges = CoverEdges.none});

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
        edges: edges,
      ),
    );
  }
}

/// How far a cover has turned into characters, for a stage that shows the
/// change itself (see [CoverScene.reveal]).
abstract interface class AsciiReveal {
  /// 0 the plain cover .. 1 all characters.
  double get amount;

  /// [amount] is still changing.
  bool get turning;
}

/// [AsciiView] without the providers.
class AsciiStage extends StatefulWidget {
  final AsciiSceneKind? scene;
  final bool playing;
  final ValueListenable<SonarFrame> feed;
  final AsciiCover? cover;
  final AsciiWords? words;
  final ValueListenable<double>? pull;
  final CoverEdges edges;

  /// A thumbnail (mini player, player bar): few, small characters.
  final bool compact;

  /// Null: characters from the start.
  final AsciiReveal? reveal;

  /// Called after each frame in which this was really painted.
  final VoidCallback? onPainted;

  const AsciiStage({
    super.key,
    this.scene,
    required this.playing,
    required this.feed,
    required this.cover,
    this.words,
    this.pull,
    this.edges = CoverEdges.none,
    this.compact = false,
    this.reveal,
    this.onPainted,
  });

  @override
  State<AsciiStage> createState() => AsciiStageState();
}

class AsciiStageState extends State<AsciiStage> {
  late final InstrumentTicker _clock = InstrumentTicker(
    timerFps: PlatformUtils.isAndroid ? 24 : 30,
    awakeFor: null,
    runWhenInactive: true,
    onTick: _step,
  );
  late final AsciiScene scene = _create();
  final AsciiPulse pulse = AsciiPulse();
  bool _reduced = false;

  @visibleForTesting
  // ignore: invalid_use_of_visible_for_testing_member, only tests ask this too
  bool get moving => _clock.isRunning;

  AsciiScene _create() {
    final cells = asciiCellBudget(widget.scene);
    return switch (widget.scene) {
      null => widget.compact ? CoverScene(maxCells: 520, cellWidth: 3) : CoverScene(maxCells: cells),
      AsciiSceneKind.relief => ReliefScene(maxCells: cells),
      AsciiSceneKind.tunnel => TunnelScene(maxCells: cells),
      AsciiSceneKind.words => WordsScene(maxCells: cells),
    };
  }

  /// Something still has to move: the song, the settling after a pause, a
  /// change of cover or words, or the cover turning into characters.
  bool get _wanted => widget.playing || !pulse.settled || scene.busy || (widget.reveal?.turning ?? false);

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
    final s = scene;
    if (s is CoverScene) {
      s
        ..edges = widget.edges
        ..reveal = widget.reveal?.amount ?? 1;
    }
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
    final s = scene;
    if (s is CoverScene && widget.reveal != null) s.reveal = widget.reveal!.amount;
    if (!_wanted) _clock.setEnabled(false);
  }

  /// From where this lands on the screen to the nearest whole device pixel.
  /// Layouts put it on fractions of one, and half a pixel off every letter is
  /// smeared over two.
  Offset _snap() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached) return Offset.zero;
    final m = box.getTransformTo(null).storage; // logical pixels
    if ((m[0] - 1).abs() > 1e-4 || (m[5] - 1).abs() > 1e-4) return Offset.zero; // mid-scale: nothing to line up with
    double off(double at) => ((at * scene.dpr).roundToDouble() / scene.dpr) - at;
    return Offset(off(m[12]), off(m[13]));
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
        AsciiSceneKind.words => widget.words?.sung ?? '',
      },
      value: widget.playing ? 'Moving with the song' : 'Resting',
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _AsciiPainter(_clock, scene, pulse, MediaQuery.devicePixelRatioOf(context), _snap, widget.onPainted),
        ),
      ),
    );
  }
}

class _AsciiPainter extends CustomPainter {
  final AsciiScene scene;
  final AsciiPulse pulse;
  final double dpr;
  final Offset Function() snap;
  final VoidCallback? onPainted;
  _AsciiPainter(Listenable clock, this.scene, this.pulse, this.dpr, this.snap, this.onPainted) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final done = onPainted;
    if (done != null) WidgetsBinding.instance.addPostFrameCallback((_) => done());
    scene.resize(size, dpr);
    final by = snap();
    canvas
      ..save()
      ..translate(by.dx, by.dy);
    scene.paint(canvas, pulse);
    canvas.restore();
  }

  // Rebuilt only when the song, the cover or the words change.
  @override
  bool shouldRepaint(_AsciiPainter old) => true;
}
