import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../player/player_controls.dart' show GlassCircleButton, GlyphButton;
import '../../player/visual_choice.dart';
import '../../providers/player_provider.dart';
import '../../widgets/art/navi_icons.dart';
import '../live_sonar/live_sonar_feed.dart' show sonarMicProvider;
import 'ascii_view.dart';
import 'now_playing_visual.dart';

/// Opens the full-screen ASCII view over everything. On Android the live
/// sound is asked for first (once), as for the visuals on the art.
Future<void> openAsciiScreen(BuildContext context) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  await ProviderScope.containerOf(context, listen: false)
      .read(sonarMicProvider.notifier)
      .askIfNeeded(context, visual: 'characters');
  if (!navigator.mounted) return;
  await navigator.push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 320),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => const AsciiScreen(),
      transitionsBuilder: (_, a, _, child) =>
          FadeTransition(opacity: CurvedAnimation(parent: a, curve: Curves.easeOutCubic), child: child),
    ),
  );
}

/// The song in characters, filling the screen.
///
/// - Tap, move the mouse, or press a key on the remote: title, artist,
///   play/pause, the scenes and a close button; they leave after
///   [controlsStay].
/// - Swipe sideways: the next scene.
/// - Out: the close button, Back (gesture, button or remote), Esc, or a swipe
///   down.
class AsciiScreen extends ConsumerStatefulWidget {
  const AsciiScreen({super.key});

  static const Duration controlsStay = Duration(milliseconds: 3500);

  @override
  ConsumerState<AsciiScreen> createState() => _AsciiScreenState();
}

class _AsciiScreenState extends ConsumerState<AsciiScreen> {
  final FocusNode _keys = FocusNode(debugLabel: 'AsciiScreen');

  /// Around the play button; never focused itself.
  final FocusNode _play = FocusNode(debugLabel: 'AsciiPlay', canRequestFocus: false, skipTraversal: true);
  late final AsciiScreenOpen _openMark = ref.read(asciiScreenOpenProvider.notifier);
  Timer? _hide;

  /// Shown on arrival, so the way out is seen once.
  bool _shown = true;
  Offset? _mouse;
  double _dragX = 0, _dragY = 0;

  @override
  void initState() {
    super.initState();
    // Providers may not change while the tree is being built or torn down.
    Future.microtask(() => _openMark.set(mounted));
    _restart();
  }

  @override
  void dispose() {
    _hide?.cancel();
    final mark = _openMark;
    Future.microtask(() => mark.set(false));
    _keys.dispose();
    _play.dispose();
    super.dispose();
  }

  void _restart() {
    _hide?.cancel();
    _hide = Timer(AsciiScreen.controlsStay, () {
      // With a screen reader the controls are the page: they stay.
      if (!mounted || MediaQuery.accessibleNavigationOf(context)) return;
      _conceal();
    });
  }

  void _reveal() {
    _restart();
    if (!_shown) setState(() => _shown = true);
  }

  void _conceal() {
    _hide?.cancel();
    if (!_shown) return;
    setState(() => _shown = false);
    _keys.requestFocus();
  }

  void _focusPlay() {
    if (mounted && _shown) _play.traversalDescendants.firstOrNull?.requestFocus();
  }

  void _close() => Navigator.of(context).maybePop();

  void _scene(int by) {
    ref.read(asciiSceneProvider.notifier).move(by);
    _reveal();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _close();
      return KeyEventResult.handled;
    }
    final direction = switch (key) {
      LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
      LogicalKeyboardKey.arrowRight => TraversalDirection.right,
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      LogicalKeyboardKey.arrowDown => TraversalDirection.down,
      _ => null,
    };
    // The first press only brings the controls up; it never acts unseen.
    final activates = key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter;
    if (!_shown && (direction != null || activates || key == LogicalKeyboardKey.tab)) {
      _reveal();
      // Hidden controls can't take the focus; they can once they are built.
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusPlay());
      return KeyEventResult.handled;
    }
    _reveal();
    if (key == LogicalKeyboardKey.space && event is KeyDownEvent) {
      ref.read(playerProvider.notifier).togglePlay();
      return KeyEventResult.handled;
    }
    // The first arrow from the picture lands on the controls.
    if (direction != null && node.hasPrimaryFocus) {
      _focusPlay();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final playing = ref.watch(playerProvider.select((s) => s.isPlaying));
    final scene = ref.watch(asciiSceneProvider);
    final fade = context.motionFull ? const Duration(milliseconds: 420) : Duration.zero;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Focus(
        focusNode: _keys,
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          cursor: _shown ? MouseCursor.defer : SystemMouseCursors.none,
          onEnter: (e) => _mouse = e.position,
          onHover: (e) {
            // A window opening under a still mouse also reports a hover.
            final last = _mouse;
            _mouse = e.position;
            if (last != null && (e.position - last).distance > 1) _reveal();
          },
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: () => _shown ? _conceal() : _reveal(),
                  onHorizontalDragStart: (_) => _dragX = 0,
                  onHorizontalDragUpdate: (d) => _dragX += d.delta.dx,
                  onHorizontalDragEnd: (d) {
                    final v = d.primaryVelocity ?? 0;
                    if (_dragX.abs() > 60 || v.abs() > 500) _scene((v != 0 ? v : _dragX) < 0 ? 1 : -1);
                  },
                  onVerticalDragStart: (_) => _dragY = 0,
                  onVerticalDragUpdate: (d) => _dragY += d.delta.dy,
                  onVerticalDragEnd: (d) {
                    if (_dragY > 90 || (d.primaryVelocity ?? 0) > 900) _close();
                  },
                  child: AnimatedSwitcher(
                    duration: fade,
                    child: SizedBox.expand(
                      key: ValueKey(scene),
                      child: AsciiView(scene: scene, playing: playing),
                    ),
                  ),
                ),
                // The clock and icons stay readable over any scene.
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: MediaQuery.paddingOf(context).top * 1.6,
                  child: const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xE6000000), Color(0xD9000000), Color(0x00000000)],
                          stops: [0, 0.6, 1],
                        ),
                      ),
                    ),
                  ),
                ),
                IgnorePointer(
                  ignoring: !_shown,
                  child: ExcludeFocus(
                    excluding: !_shown,
                    child: ExcludeSemantics(
                      excluding: !_shown,
                      child: AnimatedOpacity(
                        opacity: _shown ? 1 : 0,
                        duration: fade,
                        child: _Controls(
                          playing: playing,
                          scene: scene,
                          playFocus: _play,
                          onClose: _close,
                          onTouch: _restart,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Controls extends ConsumerWidget {
  final bool playing;
  final AsciiSceneKind scene;
  final VoidCallback onClose;

  /// Any use of a control keeps them all up a while longer.
  final VoidCallback onTouch;
  final FocusNode playFocus;
  const _Controls({
    required this.playing,
    required this.scene,
    required this.playFocus,
    required this.onClose,
    required this.onTouch,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(playerProvider.select((s) => s.currentSong));
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          song?.title ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: naviText(wide ? 26 : 22, FontWeight.w700, Colors.white),
        ),
        const SizedBox(height: 2),
        Text(
          song?.artist ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: naviText(wide ? 17 : 16, FontWeight.w500, Colors.white.withValues(alpha: 0.72)),
        ),
      ],
    );
    final play = Focus(
      focusNode: playFocus,
      child: GlyphButton(
        size: 60,
        semanticLabel: playing ? 'Pause' : 'Play',
        onTap: () {
          onTouch();
          ref.read(playerProvider.notifier).togglePlay();
        },
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: NaviIcon(
            playing ? NaviGlyph.pause : NaviGlyph.play,
            key: ValueKey(playing),
            size: 34,
            color: Colors.white,
          ),
        ),
      ),
    );
    final scenes = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in AsciiSceneKind.values)
          VisualChoice(
            label: s.label,
            selected: s == scene,
            onTap: () {
              onTouch();
              ref.read(asciiSceneProvider.notifier).choose(s);
            },
          ),
      ],
    );

    return Stack(
      children: [
        // Black behind the text and buttons, so they read over any picture.
        const Positioned(left: 0, right: 0, top: 0, height: 130, child: _Shade(down: true)),
        Positioned(left: 0, right: 0, bottom: 0, height: wide ? 210 : 280, child: const _Shade(down: false)),
        SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(wide ? 24 : 10, 12, wide ? 24 : 10, wide ? 20 : 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: GlassCircleButton(icon: NaviGlyph.close, semanticLabel: 'Close full screen (Esc)', onTap: onClose),
                ),
                const Spacer(),
                if (wide)
                  Row(
                    children: [play, const SizedBox(width: 10), Expanded(child: text), const SizedBox(width: 16), scenes],
                  )
                else ...[
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: text),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      play,
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(fit: BoxFit.scaleDown, child: scenes),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Shade extends StatelessWidget {
  final bool down;
  const _Shade({required this.down});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: down ? Alignment.topCenter : Alignment.bottomCenter,
              end: down ? Alignment.bottomCenter : Alignment.topCenter,
              colors: const [Color(0xF0000000), Color(0xD0000000), Color(0x00000000)],
              stops: const [0, 0.5, 1],
            ),
          ),
        ),
      );
}
