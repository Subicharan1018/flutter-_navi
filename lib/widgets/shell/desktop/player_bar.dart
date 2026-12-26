import 'dart:async';

import '../../../player/audio_quality_provider.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../../core/focus/navi_focus.dart';
import '../../../core/theme.dart';
import '../../../features/ascii_visuals/surprise_widgets.dart';
import '../../../models/song.dart';
import '../../../player/artwork.dart';
import '../../../player/playback_progress.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../screens/now_playing_screen.dart';
import '../../../player/player_controls.dart' show formatClock;
import '../../../services/mini_player.dart';
import '../../../services/player_volume.dart';
import '../../art/navi_icons.dart';
import '../shortcuts_help.dart';
import 'now_playing_panel.dart';

// =============================================================================
// player_bar.dart — the Windows player bar: three zones, desktop-sized.
//
// Left: the song (cover, title, artist, favorite). Middle: transport (shuffle,
// previous, play, next, repeat) with the time on either side of the seek bar,
// which previews the time under the pointer. Right: Lyrics, Queue, About, a
// volume control (mute button, wheel to change) and the full-screen player.
// =============================================================================

class DesktopPlayerBar extends ConsumerWidget {
  final PanelKind? panel;
  final ValueChanged<PanelKind> onTogglePanel;

  /// A very narrow window: no panel buttons, a shorter volume bar.
  final bool compact;

  /// The panel opens over the page (the window is too narrow to dock it), so
  /// Esc closes it and the buttons' tooltips say so.
  final bool overlayPanel;
  const DesktopPlayerBar({
    super.key,
    required this.panel,
    required this.onTogglePanel,
    this.compact = false,
    this.overlayPanel = false,
  });

  static const double height = 72;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final song = ref.watch(playerProvider.select((s) => s.currentSong));
    if (song == null) return const SizedBox.shrink();
    final playing = ref.watch(playerProvider.select((s) => s.isPlaying));
    final starred = ref.watch(playerProvider.select((s) => s.starredIds.contains(song.id)));
    final shuffle = ref.watch(playerProvider.select((s) => s.shuffleMode));
    final repeat = ref.watch(playerProvider.select((s) => s.repeatMode));
    final quality = ref.watch(currentAudioQualityProvider);
    final n = ref.read(playerProvider.notifier);
    final queueOpen = panel == PanelKind.queue;
    // Esc closes the panel only when it opens over the page (a narrow window).
    final esc = overlayPanel ? ' (Esc)' : '';
    final url = ref.read(subsonicServiceProvider).getCoverArtUrl(song.coverArt);

    // No ground of its own: the window's one tint (the playing cover) shows through,
    // with no edge between the bar and the page above it.
    return SizedBox(
      height: height,
      child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.md),
      child: Row(
        children: [
          // ── Left: the song ──────────────────────────────────────────────
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Tooltip(
                  message: 'Open the full-screen player',
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => openNowPlaying(context),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(Radii.thumb),
                        child: SurpriseCover(
                          trackId: song.id,
                          compact: true,
                          child: CoverImage(
                            url: url,
                            cacheKey: coverCacheKey(song),
                            width: 48,
                            height: 48,
                            cacheWidth: 144,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: Space.md),
                Flexible(
                  child: _QualityTip(
                    message: quality,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SurpriseTitle(
                          trackId: song.id,
                          text: song.title,
                          marquee: false,
                          style: t.subheadline.copyWith(color: t.textPrimary, fontWeight: FontWeight.w600),
                        ),
                        Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption1),
                      ],
                    ),
                  ),
                ),
                BarIconButton(
                  icon: NaviGlyph.star,
                  filled: starred,
                  tooltip: starred ? 'Remove from Favorites (L)' : 'Favorite (L)',
                  active: starred,
                  onTap: () => n.toggleStar(song.id),
                ),
              ],
            ),
          ),
          // ── Middle: transport and seek ──────────────────────────────────
          Expanded(
            flex: 5,
            child: Center(
              child: ConstrainedBox(
                // The seek bar grows with the window, up to about 720.
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Shuffle and repeat are queue controls: while the Queue is open they
                        // live in its control band, so the bar shows transport only.
                        if (!queueOpen)
                          BarIconButton(icon: NaviGlyph.shuffle, tooltip: 'Shuffle (S)', active: shuffle, onTap: n.toggleShuffle),
                        BarIconButton(icon: NaviGlyph.previous, tooltip: 'Previous (Ctrl+←)', size: 20, onTap: n.playPrev),
                        const SizedBox(width: Space.xs),
                        BarPlayButton(playing: playing, onTap: n.togglePlay),
                        const SizedBox(width: Space.xs),
                        BarIconButton(icon: NaviGlyph.next, tooltip: 'Next (Ctrl+→)', size: 20, onTap: n.playNext),
                        if (!queueOpen)
                          BarIconButton(
                          icon: repeat == LoopMode.one ? NaviGlyph.repeatOne : NaviGlyph.repeat,
                          tooltip: switch (repeat) {
                            LoopMode.off => 'Repeat (R)',
                            LoopMode.all => 'Repeat queue (R)',
                            LoopMode.one => 'Repeat this song (R)',
                          },
                          active: repeat != LoopMode.off,
                          onTap: n.cycleRepeat,
                        ),
                      ],
                    ),
                    DesktopSeekBar(song: song),
                  ],
                ),
              ),
            ),
          ),
          // ── Right: panels, volume ───────────────────────────────────────
          Expanded(
            flex: 3,
            child: LayoutBuilder(
              builder: (context, c) {
                final narrow = c.maxWidth < 300;
                return Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!compact) ...[
                      BarIconButton(
                        icon: NaviGlyph.lyrics,
                        tooltip: panel == PanelKind.lyrics ? 'Hide lyrics$esc' : 'Lyrics',
                        active: panel == PanelKind.lyrics,
                        onTap: () => onTogglePanel(PanelKind.lyrics),
                      ),
                      BarIconButton(
                        icon: NaviGlyph.queue,
                        tooltip: queueOpen ? 'Hide the queue$esc' : 'Queue',
                        active: panel == PanelKind.queue,
                        onTap: () => onTogglePanel(PanelKind.queue),
                      ),
                      if (!narrow)
                        BarIconButton(
                          icon: NaviGlyph.info,
                          tooltip: panel == PanelKind.about ? 'Hide About this song$esc' : 'About this song',
                          active: panel == PanelKind.about,
                          onTap: () => onTogglePanel(PanelKind.about),
                        ),
                    ],
                    if (!compact) const _GroupGap(),
                    if (c.maxWidth >= 200)
                      Flexible(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: compact || narrow ? 110 : 140),
                          child: DesktopVolume(player: n.player),
                        ),
                      ),
                    const _GroupGap(),
                    if (!narrow) const KeyboardHelpButton(),
                    if (!narrow && MiniPlayer.supported)
                      BarIconButton(
                        icon: NaviGlyph.miniPlayer,
                        tooltip: 'Mini player',
                        onTap: MiniPlayer.instance.enter,
                      ),
                    BarIconButton(
                      icon: NaviGlyph.expand,
                      tooltip: 'Full-screen player',
                      onTap: () => openNowPlaying(context),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      ),
    );
  }
}

/// A bar glyph: 32 wide, a wash on hover, a tooltip, white when [active].
class BarIconButton extends StatefulWidget {
  final NaviGlyph icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final bool filled;
  final double size;
  const BarIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.filled = false,
    this.size = 18, // 18: the bar's glyphs were 12-16 and read small at arm's length
  });

  @override
  State<BarIconButton> createState() => _BarIconButtonState();
}

class _BarIconButtonState extends State<BarIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final color = widget.active ? t.accent : (_hover ? t.textPrimary : t.textSecondary);
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: NaviPressable(
            onTap: widget.onTap,
            child: SizedBox(
              width: 32,
              height: 32,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  NaviIcon(widget.icon, size: widget.size, color: color, filled: widget.filled),
                  // A dot under an active toggle, so on/off is not colour alone.
                  if (widget.active && widget.icon != NaviGlyph.star)
                    Positioned(
                      bottom: 1,
                      child: Container(width: 3, height: 3, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class BarPlayButton extends StatefulWidget {
  final bool playing;
  final VoidCallback onTap;
  const BarPlayButton({super.key, required this.playing, required this.onTap});

  @override
  State<BarPlayButton> createState() => _BarPlayButtonState();
}

class _BarPlayButtonState extends State<BarPlayButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Semantics(
      button: true,
      label: widget.playing ? 'Pause' : 'Play',
      child: Tooltip(
        message: widget.playing ? 'Pause (Space)' : 'Play (Space)',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: NaviPressable(
            onTap: widget.onTap,
            radius: 17,
            child: AnimatedScale(
              scale: _hover ? 1.06 : 1,
              duration: const Duration(milliseconds: 100),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: t.accentFill, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: NaviIcon(widget.playing ? NaviGlyph.pause : NaviGlyph.play, size: 18, filled: true, color: t.onAccent),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Seek ─────────────────────────────────────────────────────────────────────

/// Elapsed · bar · total. The bar thickens on hover and a bubble above it names
/// the time under the pointer; click or drag to seek.
class DesktopSeekBar extends ConsumerStatefulWidget {
  final Song song;

  /// Elapsed and total beside the bar. The mini player turns them off where
  /// it draws the time somewhere else.
  final bool showLabels;

  /// The bar's resting height (it grows by 2 under the pointer).
  final double thickness;
  const DesktopSeekBar({super.key, required this.song, this.showLabels = true, this.thickness = 6});

  @override
  ConsumerState<DesktopSeekBar> createState() => _DesktopSeekBarState();
}

class _DesktopSeekBarState extends ConsumerState<DesktopSeekBar> {
  double? _drag;
  double? _hover; // 0..1 along the bar

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final player = ref.read(playerProvider.notifier).player;
    final label = t.footnote.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return RepaintBoundary(
      child: PlaybackProgressBuilder(
        player: player,
        song: widget.song,
        builder: (context, progress) {
          final total = progress.total.inMilliseconds;
          final f = (_drag ?? progress.fraction).clamp(0.0, 1.0);
          final shown = _hover ?? _drag;
          return Row(
            children: [
              if (widget.showLabels) ...[
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 40),
                  child: Text(formatClock(Duration(milliseconds: (f * total).round())), textAlign: TextAlign.right, softWrap: false, style: label),
                ),
                const SizedBox(width: Space.sm),
              ],
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    double at(Offset local) => (local.dx / c.maxWidth).clamp(0.0, 1.0);
                    final hovering = _hover != null || _drag != null;
                    return Semantics(
                      slider: true,
                      label: 'Playback position',
                      value: formatClock(Duration(milliseconds: (f * total).round())),
                      increasedValue: formatClock(Duration(milliseconds: (total * (f + 0.02).clamp(0.0, 1.0)).round())),
                      decreasedValue: formatClock(Duration(milliseconds: (total * (f - 0.02).clamp(0.0, 1.0)).round())),
                      onIncrease: () => progress.seekTo(player, Duration(milliseconds: (total * (f + 0.02)).round().clamp(0, total))),
                      onDecrease: () => progress.seekTo(player, Duration(milliseconds: (total * (f - 0.02)).round().clamp(0, total))),
                      child: _RingedRegion(
                        cursor: SystemMouseCursors.click,
                        onHover: (e) => setState(() => _hover = at(e.localPosition)),
                        onExit: (_) => setState(() => _hover = null),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (d) => progress.seekTo(player, Duration(milliseconds: (at(d.localPosition) * total).round())),
                          onHorizontalDragStart: (d) => setState(() => _drag = at(d.localPosition)),
                          onHorizontalDragUpdate: (d) => setState(() => _drag = at(d.localPosition)),
                          onHorizontalDragCancel: () => setState(() => _drag = null),
                          onHorizontalDragEnd: (_) {
                            final v = _drag;
                            if (v != null) progress.seekTo(player, Duration(milliseconds: (v * total).round()));
                            setState(() => _drag = null);
                          },
                          child: SizedBox(
                            height: 28,
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.centerLeft,
                              children: [
                                Container(
                                  height: hovering ? widget.thickness + 2 : widget.thickness,
                                  decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(4)),
                                ),
                                FractionallySizedBox(
                                  widthFactor: f,
                                  child: Container(
                                    height: hovering ? widget.thickness + 2 : widget.thickness,
                                    decoration: BoxDecoration(color: hovering ? t.textPrimary : t.textSecondary, borderRadius: BorderRadius.circular(4)),
                                  ),
                                ),
                                if (hovering)
                                  Positioned(
                                    left: (f * c.maxWidth) - 6,
                                    child: Container(width: 12, height: 12, decoration: BoxDecoration(color: t.textPrimary, shape: BoxShape.circle)),
                                  ),
                                if (shown != null)
                                  Positioned(
                                    key: const Key('seek-preview'),
                                    left: (shown * c.maxWidth - 24).clamp(0.0, (c.maxWidth - 48).clamp(0.0, double.infinity)),
                                    top: -30,
                                    child: IgnorePointer(
                                      child: Container(
                                        width: 48,
                                        padding: const EdgeInsets.symmetric(vertical: 3),
                                        decoration: BoxDecoration(
                                          color: t.bgElevated,
                                          borderRadius: BorderRadius.circular(5),
                                          border: Border.all(color: t.outline, width: 0.5),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          formatClock(Duration(milliseconds: (shown * total).round())),
                                          style: label.copyWith(color: t.textPrimary),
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
                  },
                ),
              ),
              if (widget.showLabels) ...[
                const SizedBox(width: Space.sm),
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 40),
                  child: Text(formatClock(progress.total), softWrap: false, style: label),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

// ── Volume ───────────────────────────────────────────────────────────────────

/// A mute button and a slider. The wheel over either changes the volume by 5%
/// a notch; the button remembers the level it muted from.
class DesktopVolume extends StatefulWidget {
  final AudioPlayer player;
  const DesktopVolume({super.key, required this.player});

  @override
  State<DesktopVolume> createState() => _DesktopVolumeState();
}

class _DesktopVolumeState extends State<DesktopVolume> {
  late double _v = widget.player.userVolume;
  StreamSubscription<double>? _sub;
  double _beforeMute = 0.7;
  bool _hover = false;
  bool _drag = false;

  @override
  void initState() {
    super.initState();
    _sub = widget.player.userVolumeStream.listen((v) {
      if (mounted && (v - _v).abs() > 0.004) setState(() => _v = v);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _set(double v) {
    v = v.clamp(0.0, 1.0);
    setState(() => _v = v);
    widget.player.setUserVolume(v);
  }

  void _toggleMute() {
    if (_v > 0) {
      _beforeMute = _v;
      _set(0);
    } else {
      _set(_beforeMute);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final muted = _v <= 0.001;
    return Listener(
      onPointerSignal: (e) {
        if (e is PointerScrollEvent && e.scrollDelta.dy != 0) {
          _set(_v + (e.scrollDelta.dy < 0 ? 0.05 : -0.05));
        }
      },
      child: Row(
        children: [
          BarIconButton(
            icon: muted ? NaviGlyph.speakerOff : (_v < 0.5 ? NaviGlyph.speakerLow : NaviGlyph.speaker),
            tooltip: muted ? 'Unmute (M)' : 'Mute (M)',
            onTap: _toggleMute,
            size: 18,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                double at(Offset p) => (p.dx / c.maxWidth).clamp(0.0, 1.0);
                final lit = _hover || _drag;
                return Semantics(
                  slider: true,
                  label: 'Volume',
                  value: '${(_v * 100).round()}%',
                  increasedValue: '${((_v + 0.05).clamp(0.0, 1.0) * 100).round()}%',
                  decreasedValue: '${((_v - 0.05).clamp(0.0, 1.0) * 100).round()}%',
                  onIncrease: () => _set(_v + 0.05),
                  onDecrease: () => _set(_v - 0.05),
                  child: _RingedRegion(
                    cursor: SystemMouseCursors.click,
                    onEnter: (_) => setState(() => _hover = true),
                    onExit: (_) => setState(() => _hover = false),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) => _set(at(d.localPosition)),
                      onHorizontalDragStart: (_) => setState(() => _drag = true),
                      onHorizontalDragUpdate: (d) => _set(at(d.localPosition)),
                      onHorizontalDragCancel: () => setState(() => _drag = false),
                      onHorizontalDragEnd: (_) => setState(() => _drag = false),
                      child: SizedBox(
                        height: 28,
                        child: Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.centerLeft,
                          children: [
                            Container(height: 4, decoration: BoxDecoration(color: t.fill, borderRadius: BorderRadius.circular(2))),
                            FractionallySizedBox(
                              widthFactor: _v,
                              child: Container(
                                height: 4,
                                decoration: BoxDecoration(color: lit ? t.textPrimary : t.textSecondary, borderRadius: BorderRadius.circular(2)),
                              ),
                            ),
                            if (lit)
                              Positioned(
                                left: _v * c.maxWidth - 6,
                                child: Container(width: 12, height: 12, decoration: BoxDecoration(color: t.textPrimary, shape: BoxShape.circle)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// A slider's pointer region that is also a keyboard stop: the focus ring draws
/// around it, and the arrow keys (the app's seek and volume shortcuts) reach it.
class _RingedRegion extends StatelessWidget {
  final MouseCursor cursor;
  final void Function(PointerHoverEvent)? onHover;
  final void Function(PointerEnterEvent)? onEnter;
  final void Function(PointerExitEvent)? onExit;
  final Widget child;
  const _RingedRegion({required this.cursor, this.onHover, this.onEnter, this.onExit, required this.child});

  @override
  Widget build(BuildContext context) => NaviFocusRing(
        onTap: () {},
        radius: 4,
        child: MouseRegion(cursor: cursor, onHover: onHover, onEnter: onEnter, onExit: onExit, child: child),
      );
}

/// A hairline between the bar's right-hand groups (panels | volume | window), so
/// seven icons read as three things.
class _GroupGap extends StatelessWidget {
  const _GroupGap();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.sm),
        child: Container(width: 1, height: 18, color: ThemeTokens.of(context).separatorOpaque),
      );
}

/// Hover text with what is playing: format, depth and rate (or bitrate).
/// Without a known quality the child is returned as it is, with no tooltip.
class _QualityTip extends StatelessWidget {
  final String? message;
  final Widget child;
  const _QualityTip({required this.message, required this.child});

  @override
  Widget build(BuildContext context) => message == null
      ? child
      : Tooltip(message: message!, excludeFromSemantics: true, waitDuration: const Duration(milliseconds: 500), child: child);
}
