import 'dart:async';
import '../player/audio_quality_provider.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/film_credits/logic/credit_index.dart' show CreditRole;
import '../features/film_credits/ui/credit_widgets.dart' show openPersonFromPlayer;
import '../features/flow/logic/flow_controller.dart' show flowProvider;
import '../features/flow/ui/flow_pill.dart';
import '../features/ascii_visuals/now_playing_visual.dart';
import '../features/ascii_visuals/scenes/cover_scene.dart' show CoverEdges;
import '../features/ascii_visuals/surprise_state.dart';
import '../features/ascii_visuals/surprise_widgets.dart';
import '../player/art_visuals.dart';
import '../features/peak_moments/ui/peak_mark_button.dart';
import '../features/peak_moments/ui/peak_scrubber.dart';

import '../core/motion.dart';
import '../core/theme.dart';
import '../widgets/art/smart_context.dart';
import '../widgets/ui/heart_burst.dart';
import '../widgets/art/navi_icons.dart';
import '../models/composer.dart';
import '../models/song.dart';
import '../player/artwork.dart';
import '../player/artwork_field.dart';
import '../player/cover_quality.dart';
import '../player/full_bleed_art.dart';
import '../player/lyrics_pane.dart';
import '../player/now_playing_style.dart';
import '../player/output_button.dart';
import '../player/pane_flight.dart';
import '../player/mode_buttons.dart';
import '../player/player_controls.dart';
import '../player/queue_pane.dart';
import '../player/sleep_timer.dart';
import '../player/playback_tuning_tiles.dart';
import '../providers/player_provider.dart';
import '../providers/settings_provider.dart';
import '../core/layout/window_size.dart';
import '../utils/platform_utils.dart';
import '../widgets/desktop_dialogs.dart';
import '../widgets/mascot/microduck_strip.dart';
import '../widgets/options_menu.dart';
import '../player/play_notices.dart';
import '../player/remote_queue_sheet.dart' show RemoteQueueNotices;
import '../player/remote_view.dart';

// =============================================================================
// Opening the player
// =============================================================================

/// Opens Now Playing: an interactive sheet on phones, a full-window fade on
/// desktop.
void openNowPlaying(BuildContext context) {
  final wide = ShellKind.ofContext(context) != ShellKind.phone;
  Navigator.of(context, rootNavigator: true).push(
    wide
        ? PageRouteBuilder<void>(
            transitionDuration: const Duration(milliseconds: 320),
            reverseTransitionDuration: const Duration(milliseconds: 220),
            pageBuilder: (_, _, _) => const NowPlayingScreen(),
            transitionsBuilder: (_, a, _, child) => FadeTransition(
              opacity: CurvedAnimation(parent: a, curve: Curves.easeOutCubic),
              child: ScaleTransition(
                scale: Tween(begin: 1.03, end: 1.0)
                    .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
                child: child,
              ),
            ),
          )
        : NowPlayingRoute(),
  );
}

/// A full-screen sheet that the listener can drag down from anywhere on the
/// player. The drag drives the route's own controller, so letting go
/// continues from exactly where the finger left it — no jump between the
/// gesture and the dismiss animation.
class NowPlayingRoute extends PageRoute<void> {
  NowPlayingRoute() : super(fullscreenDialog: true);

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get opaque => true;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 440);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 320);

  bool _dragging = false;

  /// If the finger is lost mid-drag (another gesture took over, a second touch,
  /// the system cancelled it) no end event arrives and the sheet would sit
  /// half open. This settles it fully open or closed instead.
  Timer? _lostFinger;

  void dragStart() {
    if (_dragging || controller == null) return;
    _dragging = true;
    navigator?.didStartUserGesture();
  }

  void dragUpdate(double dy, double height) {
    if (!_dragging) return;
    controller!.value = (controller!.value - dy / height).clamp(0.0, 1.0);
    _lostFinger?.cancel();
    _lostFinger = Timer(const Duration(milliseconds: 1500), () => dragEnd(0, height));
  }

  void dragEnd(double velocity, double height) {
    _lostFinger?.cancel();
    if (!_dragging) return;
    _dragging = false;
    final offset = (1 - controller!.value) * height;
    // Apple's momentum projection: where would this flick come to rest?
    const d = 0.998;
    final projected = offset + (velocity / 1000) * d / (1 - d);
    final dismiss = projected > height * 0.42 || velocity > 1100;
    if (dismiss) {
      navigator?.pop();
    } else {
      controller!.forward();
    }
    void finish(AnimationStatus s) {
      if (s == AnimationStatus.completed || s == AnimationStatus.dismissed) {
        navigator?.didStopUserGesture();
        controller?.removeStatusListener(finish);
      }
    }

    if (controller!.isAnimating) {
      controller!.addStatusListener(finish);
    } else {
      navigator?.didStopUserGesture();
    }
  }

  @override
  void dispose() {
    _lostFinger?.cancel();
    super.dispose();
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> a, Animation<double> b) =>
      const NowPlayingScreen();

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final linear = navigator?.userGestureInProgress ?? false;
    final curved = linear
        ? animation
        : CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(curved),
      child: child,
    );
  }
}

// =============================================================================
// Screen
// =============================================================================

enum _Pane { none, lyrics, queue }

/// Full-bleed art needs a tall screen: height over width at least this (every
/// phone in portrait; landscape and tablets keep the square cover).
const double _bleedMinAspect = 1.7;

class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key, this.initialImageUrl});

  /// Kept for call-site compatibility; artwork now comes from the repository.
  final String? initialImageUrl;

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> with TickerProviderStateMixin {
  _Pane _pane = _Pane.none;
  _Pane _shownPane = _Pane.lyrics; // what the pane slot renders (kept during close)
  /// Phone: 0 = player, 1 = Lyrics/Queue open.
  late final PaneFlight _flight = PaneFlight(this);

  @override
  void dispose() {
    _flight.dispose();
    super.dispose();
  }

  void _togglePane(_Pane p) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_pane == p) {
        _pane = _Pane.none;
        _flyTo(0);
      } else {
        _pane = p;
        _shownPane = p;
        _flyTo(1);
      }
    });
  }

  void _closePane() {
    if (_pane == _Pane.none) return;
    setState(() => _pane = _Pane.none);
    _flyTo(0);
  }

  void _flyTo(double target) => _flight.to(context, target);

  @override
  Widget build(BuildContext context) {
    final song = ref.watch(playerProvider.select((s) => s.currentSong));
    final remote = ref.watch(playerProvider.select((s) => s.syncMode == SyncMode.passive));
    if (song == null && !remote) {
      return const Scaffold(backgroundColor: Colors.black, body: SizedBox.expand());
    }
    if (remote) {
      return Scaffold(
        backgroundColor: const Color(0xFF111111),
        body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: const PlayNotices(child: RemoteQueueNotices(child: RemoteControlView()))))),
      );
    }
    final playing = ref.watch(playerProvider.select((s) => s.isPlaying));
    final art = ref.watch(nowPlayingArtworkProvider);
    final living = ref.watch(settingsProvider.select((s) => s.fluidBgEnabled)) && context.motionFull;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= PlatformUtils.kNowPlayingSplitBreakpoint && size.width > size.height;
    // A queue the server chose says so (see SmartContext).
    final smart = SmartContext.of(ref.read(playerProvider.notifier).currentPlaylistName);
    // Full-bleed art: a tall phone and a cover sharp enough to fill it.
    // Anything else keeps the square cover on the living field.
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final coverRequest = nowPlayingCoverRequest(ref.read(subsonicServiceProvider), song!, size.width, dpr);
    final bleed = !wide &&
        ShellKind.ofContext(context) == ShellKind.phone &&
        size.height / size.width >= _bleedMinAspect &&
        coverFitsFullBleed(ref.watch(coverSourcePxProvider(coverRequest)), coverRequest);
    final palette = art?.palette ?? AlbumPalette.fallback;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
      child: PopScope(
        canPop: _pane == _Pane.none || wide,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _closePane();
        },
        child: CallbackShortcuts(
          bindings: {
            if (kDebugMode)
              const SingleActivator(LogicalKeyboardKey.keyG, control: true, shift: true): () =>
                  ref.read(surpriseProvider.notifier).debugTrigger(),
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                _pane != _Pane.none && !wide ? _closePane() : Navigator.maybePop(context),
          },
          child: Focus(
            autofocus: true,
            child: NowPlayingStyleScope(
              style: NowPlayingStyle.onArtwork,
              child: Scaffold(
                backgroundColor: palette.deep,
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (bleed)
                      // An opaque tint; the living field only comes in while
                      // Lyrics or Queue are open, as the art leaves.
                      AnimatedBuilder(
                        animation: _flight.position,
                        builder: (context, _) {
                          final t = _flight.position.value.clamp(0.0, 1.0);
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              NowPlayingBackdrop(palette: palette),
                              if (t > 0)
                                Opacity(
                                  opacity: t,
                                  child: ArtworkField(art: art, playing: playing && living, lit: playing, dim: 1),
                                ),
                            ],
                          );
                        },
                      )
                    else
                      ArtworkField(
                        art: art,
                        playing: playing && living,
                        lit: playing,
                        dim: wide ? 0.55 : (_pane == _Pane.none ? 0 : 1),
                      ),
                    if (smart != null) SmartBackdrop(context: smart, songId: song.id),
                    if (_pane == _Pane.none || wide) SurpriseDrift(trackId: song.id, from: bleed ? 0.72 : 0),
                    if (smart != null && wide)
                      SafeArea(
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Padding(
                            padding: EdgeInsets.only(top: wide ? 18 : 30),
                            child: SmartContextPill(context: smart),
                          ),
                        ),
                      ),
                    if (wide)
                      _WideLayout(song: song, playing: playing)
                    else
                      SafeArea(
                        child: _PhoneLayout(
                          song: song,
                          playing: playing,
                          bleedTop: bleed ? MediaQuery.paddingOf(context).top : null,
                          pane: _pane,
                          shownPane: _shownPane,
                          flight: _flight,
                          onTogglePane: _togglePane,
                          onClosePane: _closePane,
                        ),
                      ),
                    // Microduck: a layer on top, standing on the scrubber; it
                    // takes no room from the layout above.
                    if (_pane == _Pane.none || wide)
                      MicroduckScrubberOverlay(player: ref.read(playerProvider.notifier).player, song: song),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Phone layout
// =============================================================================

class _PhoneLayout extends ConsumerWidget {
  final Song song;
  final bool playing;

  /// Non-null when the art is full-bleed: the status bar's height, which the
  /// art reaches up through (it sits behind the grabber and chips).
  final double? bleedTop;
  final _Pane pane;
  final _Pane shownPane;
  final PaneFlight flight;
  final ValueChanged<_Pane> onTogglePane;
  final VoidCallback onClosePane;

  const _PhoneLayout({
    required this.song,
    required this.playing,
    required this.bleedTop,
    required this.pane,
    required this.shownPane,
    required this.flight,
    required this.onTogglePane,
    required this.onClosePane,
  });

  NowPlayingRoute? _route(BuildContext context) {
    final r = ModalRoute.of(context);
    return r is NowPlayingRoute ? r : null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(playerProvider.notifier);
    final route = _route(context);
    final flowActive = ref.watch(flowProvider.select((s) => s.active));
    final smart = SmartContext.of(notifier.currentPlaylistName);
    final height = MediaQuery.sizeOf(context).height;
    // The covers either side of this one, for the swipe carousel.
    final index = ref.watch(playerProvider.select((s) => s.currentIndex));
    final previous = ref.watch(playerProvider.select((s) => index > 0 && index - 1 < s.queue.length ? s.queue[index - 1] : null));
    final next = ref.watch(playerProvider.select((s) => index + 1 < s.queue.length ? s.queue[index + 1] : null));

    // Vertical drag anywhere outside the scrolling panes dismisses the sheet.
    Widget dismissible(Widget child) => GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: route == null ? null : (_) => route.dragStart(),
          onVerticalDragUpdate: route == null ? null : (d) => route.dragUpdate(d.delta.dy, height),
          onVerticalDragEnd: route == null ? null : (d) => route.dragEnd(d.velocity.pixelsPerSecond.dy, height),
          onVerticalDragCancel: route == null ? null : () => route.dragEnd(0, height),
          child: child,
        );

    // Listed bottom-up (verticalDirection: up lays it out the same way) so the
    // grabber and chips paint last, on top of full-bleed art reaching under them.
    return Column(
      verticalDirection: VerticalDirection.up,
      children: [
        dismissible(
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 4, 28, 0),
            child: Column(
              children: [
                PeakScrubber(
                  scrubberKey: microduckTrackKey,
                  player: notifier.player,
                  song: song,
                  stream: ref.watch(streamQualityProvider),
                ),
                const SizedBox(height: 6),
                // Apple Music's three: shuffle and repeat live at the foot of
                // the queue, just above the scrubber.
                TransportControls(
                  playing: playing,
                  onPlayPause: notifier.togglePlay,
                  onPrevious: notifier.playPrev,
                  onNext: notifier.playNext,
                ),
                const SizedBox(height: 10),
                VolumeBar(player: notifier.player),
                const SizedBox(height: 10),
                _BottomRow(pane: pane, onTogglePane: onTogglePane, rounded: true),
                const SizedBox(height: 2),
              ],
            ),
          ),
        ),
        Expanded(
          child: FadeTransition(
            opacity: flight.settle,
            child: _Stage(
              visual: ref.watch(nowPlayingVisualProvider),
              song: song,
              playing: playing,
              // Status bar + grabber + the chip row (Flow's 44 dp targets, or
              // the smaller "Playing from" pill) above the stage.
              statusBar: bleedTop ?? 0,
              bleedTop: bleedTop == null ? null : bleedTop! + _Grabber.height + (flowActive ? 50 : smart != null ? 42 : 0),
              pane: pane,
              shownPane: shownPane,
              paneAnim: flight.position,
              onClosePane: onClosePane,
              dismissible: dismissible,
              previous: previous,
              next: next,
              onNext: notifier.playNext,
              // The swipe shows the queue's previous cover, so it plays exactly
              // that song (the ⏮ button keeps "restart, then previous").
              onPrevious: () => notifier.jumpTo(index - 1),
            ),
          ),
        ),
        // Its own slot between the grabber and the stage, so it never lands on the
        // title: where this queue came from, and Flow's mood and Stop.
        if (flowActive || smart != null)
          dismissible(
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: flowActive ? const FlowPill() : SmartContextPill(context: smart!),
            ),
          ),
        dismissible(_Grabber(onTap: () => Navigator.maybePop(context))),
      ],
    );
  }
}

/// The region above the controls. In player mode it holds the big cover and
/// the title; when Lyrics or Queue open, cover and title fly into a header
/// row and the pane rises into the space they left — one continuous motion.
class _Stage extends StatefulWidget {
  final Song song;
  final bool playing;

  /// Full-bleed art: how far the stage sits below the top of the screen
  /// (status bar, grabber, chips). Null keeps the square cover.
  final double? bleedTop;

  /// The status bar's own share of [bleedTop].
  final double statusBar;
  final _Pane pane;
  final _Pane shownPane;
  final AnimationController paneAnim;
  final VoidCallback onClosePane;
  final Widget Function(Widget) dismissible;

  /// Neighbouring songs in the queue, shown as the carousel's side covers.
  final Song? previous;
  final Song? next;
  final VoidCallback onNext;
  final VoidCallback onPrevious;

  /// What the art shows.
  final NowPlayingVisual visual;

  const _Stage({
    required this.visual,
    required this.song,
    required this.playing,
    required this.bleedTop,
    required this.statusBar,
    required this.pane,
    required this.shownPane,
    required this.paneAnim,
    required this.onClosePane,
    required this.dismissible,
    required this.previous,
    required this.next,
    required this.onNext,
    required this.onPrevious,
  });

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> with SingleTickerProviderStateMixin {
  static const double _headerArt = 60;
  static const double _headerTop = 6;
  static const double _titleH = 80; // title + composer + artist
  static const double _titleGap = 26;

  /// Space between covers in the carousel.
  static const double _coverGap = 28;

  /// Full-bleed art reaches this far above the estimated top of the screen.
  static const double _bleedSlack = 12;

  /// Where the art really ends on the screen (0 top .. 1 bottom), measured after
  /// layout. The estimate from the chip row and status bar is off whenever a
  /// row above or below the stage changes height (the host line, Flow's chips,
  /// large text), and then the art fades into a colour that differs from the
  /// page just under it: a visible line. Null until the first measurement.
  double? _measuredTintY;
  final GlobalKey _stageKey = GlobalKey();

  void _measureTint() {
    if (!mounted) return;
    final box = _stageKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final screenH = MediaQuery.sizeOf(context).height;
    if (screenH <= 0) return;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
    final frac = (bottom / screenH).clamp(0.3, 1.0);
    final prev = _measuredTintY;
    if (prev == null || (frac - prev).abs() > 0.0015) setState(() => _measuredTintY = frac);
  }

  /// Pull past a missing neighbour: Apple's asymptotic resistance, never
  /// travelling further than this fraction of a stride however far you drag.
  static const double _rubberBandReach = 0.35;

  /// A flick at least this fast decides the direction on its own.
  static const double _flingVelocity = 700;

  /// How long a committed swipe waits for the song to change before giving
  /// up and coming home (end of queue, a failed load).
  static const Duration _commitTimeout = Duration(seconds: 4);

  static final SpringDescription _spring = Motion.deck;

  /// How far the cover recedes while paused.
  static const double _pausedScale = 0.84;

  // The carousel: the cover follows the finger 1:1 with the next and previous
  // covers riding alongside. Past the threshold it carries on to the
  // neighbour, which then becomes the song; otherwise it springs home.
  late final AnimationController _swipe = AnimationController.unbounded(vsync: this);

  /// True between a committed swipe and the song actually changing; the
  /// cover then swaps without a cross-fade, since the neighbour already
  /// slid into place showing the new art.
  bool _committed = false;

  /// Where a committed swipe is heading (± one stride).
  double _commitTarget = 0;
  Timer? _settle;

  /// The finger's own travel this drag; [_swipe] shows it, resisted where
  /// there's no neighbour to reveal.
  double _finger = 0;

  /// How far the characters lean with a swipe: the finger's pull, stiffening
  /// early, and back to nothing by the time a neighbour has arrived.
  final ValueNotifier<double> _pull = ValueNotifier(0);

  void _lean() {
    final x = _swipe.value;
    _pull.value = x * 0.32 * (1 - (x.abs() / _stride).clamp(0.0, 1.0));
  }

  @override
  void initState() {
    super.initState();
    _swipe.addListener(_lean);
  }

  /// Cover width plus gap, from the last layout.
  double _stride = 1;

  /// True while a song change made elsewhere (skip buttons, the
  /// notification, the song ending) glides the covers across, so the cover
  /// swaps without its cross-fade.
  bool _gliding = false;

  @override
  void didUpdateWidget(_Stage old) {
    super.didUpdateWidget(old);
    if (old.song.id == widget.song.id) return;
    if (_committed) {
      // The neighbour has become the song. Rebase the offset so the new
      // centre cover continues from exactly where the neighbour was, and
      // finish the glide home with the velocity it already had.
      _settle?.cancel();
      final velocity = _swipe.velocity;
      _swipe.value = _swipe.value - _commitTarget;
      _swipe.animateWith(SpringSimulation(_spring, _swipe.value, 0, velocity));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _committed = false);
      });
      return;
    }
    // Same spatial model as the swipe for every other change: when the old
    // song is now a neighbour, the new cover arrives from that side. A jump
    // to an unrelated song keeps the cross-fade.
    final reduce = !context.motionFullNow;
    final forward = widget.previous?.id == old.song.id;
    final back = widget.next?.id == old.song.id;
    if (reduce || widget.pane != _Pane.none || !(forward || back)) return;
    _gliding = true;
    _swipe.value = forward ? _stride : -_stride;
    _swipe.animateWith(SpringSimulation(_spring, _swipe.value, 0, 0)).whenCompleteOrCancel(() {
      if (mounted && _gliding) setState(() => _gliding = false);
    });
  }

  @override
  void dispose() {
    _settle?.cancel();
    _swipe.dispose();
    _pull.dispose();
    super.dispose();
  }

  void _swipeStart(DragStartDetails _) {
    if (_committed) return;
    // Catching a glide mid-flight hands it to the finger.
    _swipe.stop();
    _gliding = false;
    _finger = _swipe.value;
  }

  void _swipeUpdate(DragUpdateDetails d) {
    if (_committed) return;
    _finger += d.delta.dx;
    final missing = (_finger < 0 && widget.next == null) || (_finger > 0 && widget.previous == null);
    _swipe.value = missing ? _resist(_finger) : _finger;
  }

  /// x·s/(|x|+s): follows the finger at first, then stiffens toward a limit.
  double _resist(double x) {
    final limit = _stride * _rubberBandReach;
    return x * limit / (x.abs() + limit);
  }

  void _home([double velocity = 0]) =>
      _swipe.animateWith(SpringSimulation(_spring, _swipe.value, 0, velocity));

  void _swipeEnd(DragEndDetails d) {
    if (_committed) return;
    final v = d.velocity.pixelsPerSecond.dx;
    final dx = _swipe.value;
    // A real flick decides by its own direction; otherwise where it was let go.
    final flick = v.abs() > _flingVelocity;
    final forward = flick ? v < 0 : dx < 0;
    final neighbour = forward ? widget.next : widget.previous;
    // A flick back against the drag means "never mind".
    final opposes = flick && dx != 0 && (v < 0) != (dx < 0);
    final go = neighbour != null && !opposes && (flick || dx.abs() > _stride * 0.28);
    if (!go) {
      _home(v);
      return;
    }
    HapticFeedback.lightImpact();
    final target = forward ? -_stride : _stride;
    setState(() {
      _committed = true;
      _commitTarget = target;
    });
    _swipe.animateWith(SpringSimulation(_spring, dx, target, v));
    forward ? widget.onNext() : widget.onPrevious();
    // If playback refuses the change (end of queue, an error), come home.
    _settle = Timer(_commitTimeout, () {
      if (!mounted || !_committed) return;
      setState(() => _committed = false);
      _home();
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduce = !context.motionFull;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureTint());
    return LayoutBuilder(
      key: _stageKey,
      builder: (context, c) {
        final w = c.maxWidth, h = c.maxHeight;
        // Apple's arrangement: the title sits right above the scrubber, and
        // the cover takes the space above it, a little above centre.
        final titleTop0 = h - _titleH - 6;
        final room = titleTop0 - _titleGap;
        final artSize = math.min(w - 56, room - 8).clamp(140.0, 520.0);
        final top0 = math.max(4.0, (room - artSize) * 0.42);
        // Full bleed: the cover runs edge to edge from the top of the screen
        // down to where the controls begin (a little past the top so a
        // mis-estimated chip row never shows a gap).
        final bleedTop = widget.bleedTop;
        final bleed = bleedTop != null;
        final big = bleedTop != null
            ? Rect.fromLTRB(0, -(bleedTop + _bleedSlack), w, h)
            : Rect.fromLTWH((w - artSize) / 2, top0, artSize, artSize);
        const small = Rect.fromLTWH(20, _headerTop, _headerArt, _headerArt);
        final stride = bleed ? w : artSize + _coverGap;
        // The sonar fills the width above the title, centred where the
        // square cover would sit, so it frames the art in either layout.
        final sonarSide = bleed ? math.min(w - 12, room + 12) : artSize - 8;
        // Its layer covers the art: the whole full-bleed art down to the
        // title (reaching up under the status bar so it has no top edge),
        // or exactly the square cover.
        final sonarLayer = bleedTop != null
            ? Rect.fromLTRB(0, -(bleedTop + _bleedSlack), w, titleTop0 + 8)
            : Rect.fromLTWH((w - artSize) / 2, top0, artSize, artSize);
        // The sonar's centre inside that layer.
        final sonarCentre = bleedTop != null
            ? Offset(w / 2, (bleedTop + _bleedSlack) + (titleTop0 - 4) / 2)
            : Offset(artSize / 2, artSize / 2);
        _stride = stride;
        // Where on the page the art ends, for the colour it fades into.
        final tintY = bleedTop != null
            ? (_measuredTintY ?? ((bleedTop + h) / MediaQuery.sizeOf(context).height).clamp(0.3, 1.0))
            : 1.0;

        // Built once per stage build and only positioned on each animation
        // frame: the same widget instances let Flutter skip rebuilding them
        // while the covers swipe or the pane flies (the title measures
        // itself for the marquee, and the queue is a whole list).
        final title = AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topLeft,
            children: [
              for (final row in previous) _LeavingTitle(key: row.key, leaving: true, child: row),
              if (current != null) _LeavingTitle(key: current.key, leaving: false, child: current),
            ],
          ),
          child: KeyedSubtree(
            key: ValueKey(widget.song.id),
            child: _TitleRow(song: widget.song, onArt: bleed, inPlayer: widget.pane == _Pane.none),
          ),
        );
        final pane = AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          child: widget.shownPane == _Pane.queue
              ? QueuePane(key: const ValueKey('queue'), style: NowPlayingStyle.onArtwork, footerArrival: widget.paneAnim)
              : const LyricsPane(key: ValueKey('lyrics'), style: NowPlayingStyle.onArtwork),
        );

        final ascii = widget.visual == NowPlayingVisual.ascii;
        final plain = widget.visual == NowPlayingVisual.cover;
        final settled = widget.pane == _Pane.none && widget.paneAnim.value == 0;
        final visuals = _SpringScale(
          // Characters on a square cover recede with it when paused.
          target: ascii && !bleed && !reduce && !widget.playing ? _pausedScale : 1,
          flatten: 0,
          child: ArtVisuals(
            running: widget.playing && settled,
            sonarCentre: sonarCentre,
            sonarSide: sonarSide,
            bleed: bleed,
            statusBar: _bleedSlack + widget.statusBar,
            overhang: big.bottom - sonarLayer.bottom,
            pull: _pull,
          ),
        );

        return AnimatedBuilder(
          animation: Listenable.merge([widget.paneAnim, _swipe]),
          builder: (context, _) {
            // The spring is already eased: reading it directly keeps the motion
            // continuous (in speed too) when a tap turns it around.
            final t = widget.paneAnim.value.clamp(0.0, 1.0);
            final artRect = Rect.lerp(big, small, t)!;
            final titleLeft = _lerp(28, small.right + 14, t);
            final titleTop = _lerp(titleTop0, _headerTop + 4, t);
            final titleScale = _lerp(1, 0.8, t);
            final paneTop = small.bottom + 12;
            final paneT = paneArrival(t);
            final inPlayer = widget.pane == _Pane.none && widget.paneAnim.value == 0;
            final dx = _swipe.value * (1 - t);
            // Covers shrink a touch as they leave the centre, like a deck.
            // (Full-bleed covers slide edge to edge at full size.)
            double depth(double offset) => bleed ? 1 : 1 - 0.08 * (offset.abs() / stride).clamp(0.0, 1.0);
            // Apple's signature: the cover recedes while paused. The centre
            // cover reaches it on a spring; side covers (seen only mid-swipe)
            // simply match the resting size. Full-bleed art has no edge to
            // recede from, so it stays put.
            final restScale = reduce || widget.playing || bleed ? 1.0 : _pausedScale;
            final pausedScale = _lerp(restScale, 1, t);
            // Null when there's nothing to show: a non-positioned placeholder
            // would collapse the Stack's width and shift the whole stage. A
            // neighbour wholly off screen is skipped too, so it isn't decoded
            // and painted for nothing.
            // The surprise on a favourite song, over that song's cover wherever
            // it is on the deck. Only over the plain cover: a visual the
            // listener chose is left alone.
            Widget surprise(Song s, double offset, {required Key key, bool carry = false}) =>
                Positioned.fromRect(
                  key: key,
                  rect: sonarLayer.shift(Offset(offset, 0)),
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: (1 - t * 2.5).clamp(0.0, 1.0),
                      child: _SpringScale(
                        target: restScale,
                        flatten: t,
                        child: Transform.scale(
                          scale: depth(offset),
                          child: SurpriseCover(
                            trackId: s.id,
                            carry: carry,
                            radius: bleed ? 0 : 12,
                            edges: bleed
                                ? ArtVisuals.bleedEdges(
                                    statusBar: _bleedSlack + widget.statusBar, overhang: big.bottom - sonarLayer.bottom)
                                : CoverEdges.none,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                  ),
                );

            // Full-bleed art runs on behind the title, where the characters
            // have already dissolved into the page: the picture goes while they
            // are up, and is back by the time the cover reaches a pane's header.
            Widget picture(Song s, Widget cover) => !bleed
                ? cover
                : TweenAnimationBuilder<double>(
                    tween: Tween(end: ascii ? 1 : 0),
                    duration: reduce ? Duration.zero : const Duration(milliseconds: 360),
                    curve: Curves.easeOut,
                    child: cover,
                    builder: (context, chosen, cover) => SurpriseFade(
                      trackId: plain ? s.id : null,
                      opacity: (hidden) => math.max(1 - math.max(chosen, hidden), t * 2.5),
                      child: cover!,
                    ),
                  );

            Widget? side(Song? s, double offset) {
              final rect = artRect.shift(Offset(offset, 0));
              if (ascii || s == null || dx.abs() < 0.5 || rect.right <= 0 || rect.left >= w) return null;
              return Positioned.fromRect(
                rect: rect,
                child: IgnorePointer(
                  child: Transform.scale(
                    scale: depth(offset) * pausedScale,
                    child: picture(
                      s,
                      _SideCover(
                        song: s,
                        size: artRect.width,
                        height: bleed ? artRect.height : null,
                        radius: bleed ? 0 : 12,
                        tintY: tintY,
                        scrim: (bleedTop ?? 0) + 90,
                      ),
                    ),
                  ),
                ),
              );
            }

            return Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                // Pane — under the header, rising as the cover leaves.
                if (widget.paneAnim.value > 0)
                  Positioned.fill(
                    top: paneTop,
                    child: Opacity(
                      opacity: paneT,
                      child: Transform.translate(
                        offset: Offset(0, (1 - paneT) * 28),
                        child: pane,
                      ),
                    ),
                  ),

                // Background drag target in player mode (dismiss gesture).
                if (inPlayer) Positioned.fill(child: widget.dismissible(const SizedBox.expand())),

                // Carousel neighbours.
                ?side(widget.previous, dx - stride),
                ?side(widget.next, dx + stride),

                // Cover.
                Positioned.fromRect(
                  rect: artRect.shift(Offset(ascii ? 0 : dx, 0)),
                  child: GestureDetector(
                    onTap: widget.pane != _Pane.none ? widget.onClosePane : null,
                    onHorizontalDragStart: inPlayer ? _swipeStart : null,
                    onHorizontalDragUpdate: inPlayer ? _swipeUpdate : null,
                    onHorizontalDragEnd: inPlayer ? _swipeEnd : null,
                    onHorizontalDragCancel: inPlayer
                        ? () {
                            if (!_committed) _home();
                          }
                        : null,
                    child: widget.dismissible(
                      Transform.scale(
                        scale: ascii ? 1 : depth(dx),
                        child: picture(
                          widget.song,
                          _Cover(
                            song: widget.song,
                            size: artRect.width,
                            height: bleed ? artRect.height : null,
                            radius: _lerp(bleed ? 0 : 12, 7, t),
                            scale: restScale,
                            flatten: t,
                            instantSwap: _committed || _gliding,
                            tintY: tintY,
                            scrim: (bleedTop ?? 0) + 90,
                            fade: 1 - t,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

                if (plain && t < 1) ...[
                  if (dx.abs() >= 0.5)
                    for (final (s, offset) in [(widget.previous, dx - stride), (widget.next, dx + stride)])
                      if (s != null && s.id != widget.song.id)
                        surprise(s, offset, key: ValueKey('surprise ${s.id}')),
                  surprise(widget.song, dx, carry: !_committed && !_gliding, key: const ValueKey('surprise')),
                ],

                // What the listener chose to see over the art (the live sonar
                // or the cover in characters), in its own layer. The sonar
                // rides along with the cover; the characters stay put, lean
                // with the finger, and turn into the next cover.
                if (t < 1)
                  Positioned.fromRect(
                    rect: sonarLayer.shift(Offset(ascii ? 0 : dx, 0)),
                    child: Opacity(
                      opacity: (1 - t * 2.5).clamp(0.0, 1.0),
                      child: visuals,
                    ),
                  ),

                // The button that picks it, top right of the art.
                if (t < 0.4)
                  Positioned(
                    right: bleed ? 14 : (w - artRect.right) + 10,
                    top: bleed ? 6 : artRect.top + 10,
                    child: Opacity(
                      opacity: (1 - t * 2.5).clamp(0.0, 1.0),
                      child: ArtVisualPicker(maxWidth: (bleed ? w : artSize) - 28),
                    ),
                  ),

                // Title block.
                Positioned(
                  left: titleLeft,
                  top: titleTop,
                  width: (w - titleLeft - 12) / titleScale,
                  child: Transform.scale(
                    scale: titleScale,
                    alignment: Alignment.topLeft,
                    child: title,
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;
}

class _Grabber extends StatelessWidget {
  static const double height = 30;
  final VoidCallback onTap;
  const _Grabber({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Close player',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Center(
            child: Container(
              width: 38,
              height: 5,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Cover
// =============================================================================

class _Cover extends ConsumerWidget {
  final Song song;
  final double size;
  final double radius;

  /// Resting scale: 1 while playing, smaller while paused. Reached on a
  /// spring (see [_SpringScale]).
  final double scale;

  /// 0..1: how far the cover has flown into the pane header, where it sits
  /// at full size whatever the play state.
  final double flatten;

  /// Swap art without the cross-fade (the carousel already slid it in).
  final bool instantSwap;

  /// Full-bleed art: the cover's height (null keeps the square cover, with
  /// its shadow and its paused recede).
  final double? height;

  /// Full bleed: where down the page the art ends (0..1), how far the scrim
  /// behind the status bar reaches, and 1..0 as the art leaves for the header.
  final double tintY;
  final double scrim;
  final double fade;

  const _Cover({
    required this.song,
    required this.size,
    required this.radius,
    required this.scale,
    this.flatten = 0,
    this.instantSwap = false,
    this.height,
    this.tintY = 1,
    this.scrim = 0,
    this.fade = 1,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = height;
    if (h != null) {
      // Full bleed. Its own repaint layer: the picture is painted once and the
      // carousel only moves it; it is rebuilt when the track (or its tint) changes.
      final palette = ref.watch(albumPaletteProvider);
      final request = nowPlayingCoverRequest(
        ref.read(subsonicServiceProvider),
        song,
        MediaQuery.sizeOf(context).width,
        MediaQuery.devicePixelRatioOf(context),
      );
      return RepaintBoundary(
        child: Hero(
          tag: 'np_cover',
          flightShuttleBuilder: _coverFlight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: AnimatedSwitcher(
              duration: instantSwap ? Duration.zero : const Duration(milliseconds: 320),
              child: FullBleedCover(
                key: ValueKey(song.id),
                request: request,
                width: size,
                height: h,
                tint: nowPlayingTintAt(palette, tintY),
                scrimHeight: scrim,
                fade: fade,
              ),
            ),
          ),
        ),
      );
    }
    final url = ref.read(subsonicServiceProvider).getCoverArtUrl(song.coverArt);
    final deep = ref.watch(albumPaletteProvider).deep;
    return _SpringScale(
      target: scale,
      flatten: flatten,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [_coverShadow(deep, size)],
        ),
        child: Hero(
          tag: 'np_cover',
          flightShuttleBuilder: _coverFlight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: AnimatedSwitcher(
              duration: instantSwap ? Duration.zero : const Duration(milliseconds: 320),
              child: CoverImage(
                key: ValueKey(song.id),
                url: url,
                cacheKey: coverCacheKey(song),
                width: size,
                height: size,
                cacheWidth: 1000,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// While characters stand in for the cover, the picture that flies between the
/// mini player and here fades as it arrives (and in as it leaves), instead of
/// landing on top of them and vanishing.
Widget _coverFlight(BuildContext context, Animation<double> route, HeroFlightDirection direction,
    BuildContext from, BuildContext to) {
  final picture = (to.widget as Hero).child;
  return Consumer(
    child: picture,
    builder: (context, ref, picture) {
      final covered = ref.watch(nowPlayingVisualProvider) == NowPlayingVisual.ascii ||
          ref.watch(surpriseProvider.select((s) => s != null && s.shown));
      if (!covered) return picture!;
      return FadeTransition(
        opacity: route.drive(CurveTween(curve: const Interval(0.35, 1))).drive(Tween(begin: 1.0, end: 0.0)),
        child: picture,
      );
    },
  );
}

/// Scales its child to [target] on Apple's spring ([Motion.cover]). A new
/// target mid-flight (pause → play → pause in quick taps) carries the
/// current velocity into the next spring, so the cover never jerks; the
/// growth lands with a slight bounce, as Apple Music's cover does when music
/// starts. [flatten] blends the result toward 1 for the pane header.
class _SpringScale extends StatefulWidget {
  final double target;
  final double flatten;
  final Widget child;
  const _SpringScale({required this.target, required this.flatten, required this.child});

  @override
  State<_SpringScale> createState() => _SpringScaleState();
}

class _SpringScaleState extends State<_SpringScale> with SingleTickerProviderStateMixin {
  late final AnimationController _scale = AnimationController.unbounded(vsync: this, value: widget.target);

  @override
  void didUpdateWidget(_SpringScale old) {
    super.didUpdateWidget(old);
    if (widget.target == old.target) return;
    if (!context.motionFullNow) {
      _scale.value = widget.target;
    } else {
      _scale.animateWith(SpringSimulation(Motion.cover, _scale.value, widget.target, _scale.velocity));
    }
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _scale,
      builder: (context, child) => Transform.scale(
        scale: _scale.value + (1 - _scale.value) * widget.flatten,
        child: child,
      ),
      child: widget.child,
    );
  }
}

/// A neighbouring cover in the swipe carousel. Same art, same shadow; the
/// image decode is shared with the real cover through the cache key.
class _SideCover extends ConsumerWidget {
  final Song song;
  final double size;
  final double radius;

  /// Full bleed: the cover's height and the fade's target (see [_Cover]).
  final double? height;
  final double tintY;
  final double scrim;
  const _SideCover({
    required this.song,
    required this.size,
    required this.radius,
    this.height,
    this.tintY = 1,
    this.scrim = 0,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = height;
    if (h != null) {
      final palette = ref.watch(albumPaletteProvider);
      return FullBleedCover(
        request: nowPlayingCoverRequest(
          ref.read(subsonicServiceProvider),
          song,
          MediaQuery.sizeOf(context).width,
          MediaQuery.devicePixelRatioOf(context),
        ),
        width: size,
        height: h,
        tint: nowPlayingTintAt(palette, tintY),
        scrimHeight: scrim,
      );
    }
    final url = ref.read(subsonicServiceProvider).getCoverArtUrl(song.coverArt);
    final deep = ref.watch(albumPaletteProvider.select((p) => p.deep));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [_coverShadow(deep, size)],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: CoverImage(url: url, cacheKey: coverCacheKey(song), width: size, height: size, cacheWidth: 1000),
      ),
    );
  }
}

/// The cover's lift off the artwork field: offset and soft, in the album's
/// own darkest tone.
BoxShadow _coverShadow(Color deep, double size) => BoxShadow(
      color: Color.lerp(deep, Colors.black, 0.4)!.withValues(alpha: 0.55),
      blurRadius: size * 0.12,
      offset: Offset(0, size * 0.05),
    );

/// The cover on the wide layout (Windows, Linux, TV, tablets on their side)
/// with the same choice of visuals over it as on the phone.
class _WideArt extends ConsumerWidget {
  final Song song;
  final double size;
  final bool playing;
  const _WideArt({required this.song, required this.size, required this.playing});

  static const double _radius = 14;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = playing ? 1.0 : 0.9;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _Cover(song: song, size: size, radius: _radius, scale: scale),
          Positioned.fill(
            child: _SpringScale(
              target: scale,
              flatten: 0,
              child: SurpriseCover(
                trackId: ref.watch(nowPlayingVisualProvider) == NowPlayingVisual.cover ? song.id : null,
                radius: _radius,
                child: ArtVisuals(
                  running: playing,
                  sonarCentre: Offset(size / 2, size / 2),
                  sonarSide: size - 8,
                  radius: _radius,
                ),
              ),
            ),
          ),
          Positioned(right: 10, top: 10, child: ArtVisualPicker(maxWidth: size - 20)),
        ],
      ),
    );
  }
}

// =============================================================================
// Title row — title, artist, favourite, more
// =============================================================================

/// Tells a title row that it is fading out while the next song's fades in.
class _LeavingTitle extends InheritedWidget {
  final bool leaving;
  const _LeavingTitle({super.key, required this.leaving, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LeavingTitle>()?.leaving ?? false;

  @override
  bool updateShouldNotify(_LeavingTitle old) => old.leaving != leaving;
}

class _TitleRow extends ConsumerWidget {
  final Song song;
  /// On full-bleed art: larger title and a soft shadow, a second line of
  /// defence behind the fade for a bright cover.
  final bool onArt;

  /// Beside the big cover, not in a pane's header.
  final bool inPlayer;
  const _TitleRow({required this.song, this.onArt = false, this.inPlayer = true});

  static const _shadow = [Shadow(color: AppThemeTokens.textShadow, blurRadius: 14, offset: Offset(0, 1))];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final starred = ref.watch(playerProvider.select((s) => s.starredIds.contains(song.id)));
    final shadows = onArt ? _shadow : null;
    final titleStyle = naviText(onArt ? 26 : 22, FontWeight.w700, Colors.white).copyWith(shadows: shadows);
    final composer = composerLineFor(song);
    // The composer leads; singers sit quieter beneath it.
    final composerStyle = naviText(18, FontWeight.w500, Colors.white.withValues(alpha: 0.82)).copyWith(shadows: shadows);
    final artistStyle = (composer == null
            ? naviText(19, FontWeight.w500, Colors.white.withValues(alpha: 0.68))
            : naviText(15, FontWeight.w400, Colors.white.withValues(alpha: 0.58)))
        .copyWith(shadows: shadows);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: onArt ? 32 : 28,
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    SurpriseTitle(trackId: inPlayer ? song.id : null, text: song.title, style: titleStyle),
                    // Marks the title's place for the scrubber's duck. Only the
                    // arriving title has it: a global key can't be in two rows.
                    if (!_LeavingTitle.of(context)) Positioned.fill(key: const ValueKey('place'), child: SizedBox(key: microduckTitleKey)),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              if (composer != null)
                // The credits line opens the music director's page (their films, by film).
                CupertinoClickable(
                  onTap: () => openPersonFromPlayer(context, splitComposers(song.composer).first, role: CreditRole.musicDirector),
                  semanticLabel: 'Open ${splitComposers(song.composer).first}',
                  child: Text(composer, maxLines: 1, overflow: TextOverflow.ellipsis, style: composerStyle),
                ),
              Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: artistStyle),
            ],
          ),
        ),
        const SizedBox(width: 8),
        HeartBurst(
          active: starred,
          color: Colors.white,
          child: GlassCircleButton(
            icon: NaviGlyph.star,
            filled: starred,
            semanticLabel: starred ? 'Remove from favourites' : 'Add to favourites',
            onTap: () {
              HapticFeedback.mediumImpact();
              ref.read(playerProvider.notifier).toggleStar(song.id);
            },
          ),
        ),
        PeakMarkButton(song: song),
        GlassCircleButton(
          icon: NaviGlyph.more,
          semanticLabel: 'More options',
          onTap: () => _showMore(context, song),
        ),
      ],
    );
  }
}

void _showMore(BuildContext context, Song song) {
  showPlatformSheet(
    context: context,
    title: song.title,
    builder: (_) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const PlaybackSpeedTile(),
        const EqualizerTile(),
        const SleepTimerTile(),
        OptionsMenu(song: song),
      ],
    ),
  );
}

// =============================================================================
// Bottom row — Lyrics · Devices · Queue
// =============================================================================

class _BottomRow extends ConsumerWidget {
  final _Pane pane;
  final ValueChanged<_Pane> onTogglePane;

  /// Phone: each control sits on a faint round disc (a 56 dp target), so
  /// the three read as buttons and the open pane's one stands out. Windows
  /// and TV keep the bare glyphs.
  final bool rounded;
  const _BottomRow({required this.pane, required this.onTogglePane, this.rounded = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sleeping = ref.watch(sleepTimerProvider.select((s) => s.active));
    Color c(bool on) => on ? Colors.white : Colors.white.withValues(alpha: 0.72);
    final double size = rounded ? 56 : 48;
    final Color? rest = rounded ? AppThemeTokens.onArtworkFaint : null;
    // Equal thirds, tops aligned: the output's name under the middle button
    // never moves the other two.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Center(
            child: GlyphButton(
              size: size,
              restFill: rest,
              semanticLabel: 'Lyrics',
              selected: pane == _Pane.lyrics,
              onTap: () => onTogglePane(_Pane.lyrics),
              child: NaviIcon(NaviGlyph.lyrics, size: 24, color: c(pane == _Pane.lyrics)),
            ),
          ),
        ),
        Expanded(
          child: OutputButton(
            size: size,
            restFill: rest,
            reserveCaption: rounded,
            mark: sleeping
                ? const Positioned(right: -5, top: -3, child: NaviIcon(NaviGlyph.moon, size: 11, color: Colors.white))
                : null,
          ),
        ),
        Expanded(
          child: Center(
            child: GlyphButton(
              size: size,
              restFill: rest,
              semanticLabel: 'Queue',
              selected: pane == _Pane.queue,
              onTap: () => onTogglePane(_Pane.queue),
              child: NaviIcon(NaviGlyph.queue, size: 24, color: c(pane == _Pane.queue)),
            ),
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// Wide layout (desktop window / tablet landscape)
// =============================================================================

class _WideLayout extends ConsumerStatefulWidget {
  final Song song;
  final bool playing;
  const _WideLayout({required this.song, required this.playing});

  @override
  ConsumerState<_WideLayout> createState() => _WideLayoutState();
}

class _WideLayoutState extends ConsumerState<_WideLayout> with TickerProviderStateMixin {
  _Pane _pane = _Pane.lyrics;
  _Pane _shownPane = _Pane.lyrics; // what the pane column renders (kept during close)
  late final PaneFlight _flight = PaneFlight(this, initial: 1);

  @override
  void dispose() {
    _flight.dispose();
    super.dispose();
  }

  void _toggle(_Pane p) {
    setState(() {
      _pane = _pane == p ? _Pane.none : p;
      if (_pane != _Pane.none) _shownPane = _pane;
    });
    _flight.to(context, _pane == _Pane.none ? 0 : 1);
  }

  @override
  Widget build(BuildContext context) {
    final notifier = ref.read(playerProvider.notifier);
    final maxPlayer = PlatformUtils.isTv ? 520.0 : 440.0;
    // Built once per layout build and only moved on each animation frame.
    final player = Center(
      child: LayoutBuilder(builder: (context, c) {
        // Cover takes what the controls below leave (they need ~356dp with the composer line).
        final art = math.max(160.0, math.min(c.maxWidth, c.maxHeight - 356));
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _WideArt(song: widget.song, size: art, playing: widget.playing),
            const SizedBox(height: 28),
            _TitleRow(song: widget.song),
            const SizedBox(height: 14),
            PeakScrubber(
              scrubberKey: microduckTrackKey,
              player: notifier.player,
              song: widget.song,
              stream: ref.watch(streamQualityProvider),
            ),
            const SizedBox(height: 4),
            TransportControls(
              playing: widget.playing,
              onPlayPause: notifier.togglePlay,
              onPrevious: notifier.playPrev,
              onNext: notifier.playNext,
              scale: PlatformUtils.isTv ? 1.0 : 0.86,
              leading: const ShuffleModeButton(scale: 0.9),
              trailing: const RepeatModeButton(scale: 0.9),
            ),
            const SizedBox(height: 8),
            VolumeBar(player: notifier.player),
            const SizedBox(height: 12),
            _BottomRow(pane: _pane, onTogglePane: _toggle),
          ],
        );
      }),
    );
    final pane = AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      child: _shownPane == _Pane.queue
          ? const QueuePane(
              key: ValueKey('wq'),
              style: NowPlayingStyle.onArtwork,
              showCurrent: true,
            )
          : LyricsPane(
              key: const ValueKey('wl'),
              style: NowPlayingStyle.onArtwork,
              fontSize: PlatformUtils.isTv ? 46 : 38,
              padding: const EdgeInsets.fromLTRB(8, 120, 8, 0),
            ),
    );
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Row(
              children: [
                GlassCircleButton(
                  icon: NaviGlyph.chevronDown,
                  semanticLabel: 'Close player (Esc)',
                  onTap: () => Navigator.maybePop(context),
                ),
                const Spacer(),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 28),
              // With nothing open beside it, the player stands alone in the
              // middle; opening a pane slides it left in one motion.
              child: FadeTransition(
                opacity: _flight.settle,
                child: LayoutBuilder(builder: (context, c) {
                  return AnimatedBuilder(
                    animation: _flight.position,
                    builder: (context, _) {
                      final t = _flight.position.value.clamp(0.0, 1.0);
                      final g = WideGeometry.at(c.biggest, t, maxPlayer: maxPlayer);
                      final open = paneArrival(t);
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fromRect(
                            key: const ValueKey('np_wide_player'),
                            rect: g.player,
                            child: player,
                          ),
                          if (_pane != _Pane.none || t > 0)
                            Positioned.fromRect(
                              key: const ValueKey('np_wide_pane'),
                              rect: g.pane,
                              child: IgnorePointer(
                                ignoring: _pane == _Pane.none,
                                child: Opacity(opacity: open, child: pane),
                              ),
                            ),
                        ],
                      );
                    },
                  );
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
