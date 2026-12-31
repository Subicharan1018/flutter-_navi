// =============================================================================
// Smart Shuffle — the app's own "station": a mix tuned to the moment (time,
// season, weather, your habits) from the Smart Shuffle server, presented the
// way Apple Music presents a personal mix: a card in the mix's own colours

// =============================================================================

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme.dart';
import '../../../models/song.dart';
import '../../../providers/library_provider.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../screens/now_playing_screen.dart';
import '../../../widgets/art/navi_icons.dart';
import '../../../utils/platform_utils.dart';
import '../../../widgets/song_tile.dart';
import '../../../widgets/table/song_table.dart';
import '../../../widgets/ui/action_sheet.dart';
import '../../../widgets/ui/controls.dart';
import '../../../widgets/ui/large_title_page.dart';
import '../../../widgets/ui/media.dart';
import '../../../widgets/ui/collection_art/mix_flow.dart';
import '../../../widgets/ui/mosaic_art.dart' show coverSeed;
import '../../../widgets/ui/sliver_width_builder.dart';
import '../../../widgets/ui/states.dart';
import '../data/models/next_response.dart';
import '../data/models/predict_response.dart';
import '../logic/mix_intent_provider.dart';
import '../logic/recommendation_resolver.dart';
import '../logic/shuffle_providers.dart';
import 'widgets/describe_mix_field.dart';
import 'widgets/moment_line.dart';
import 'widgets/rise_in.dart';
import 'widgets/smart_shuffle_status.dart';
import 'widgets/taste_math.dart';
import 'widgets/taste_studio.dart';

class AiShuffleScreen extends ConsumerStatefulWidget {
  const AiShuffleScreen({super.key});

  @override
  ConsumerState<AiShuffleScreen> createState() => _AiShuffleScreenState();
}

class _AiShuffleScreenState extends ConsumerState<AiShuffleScreen> {
  bool _applying = false;

  /// The mix being played from this screen (see [pickShownMix]).
  ShownMix? _pinned;

  /// The recommendations behind [_pinned], for the taste field.
  Map<String, TastePoint> _pinnedPoints = const {};

  /// The mood map: null until touched; then the mix is ordered around it.
  Mood? _dial;
  // In one column, filtering the list moves the field under the finger.
  // Preview the density and count live, commit the new queue on release.
  bool _dragging = false;
  Mood? _beforeDrag;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _fetch());
  }

  /// Fresh /predict for [mode] (default: the current one). Drops any /next
  /// reshuffle preview first so a stale batch never shows over the new
  /// picks. Only the preview: a mix that's already playing keeps its session.
  void _fetch([PredictMode? mode]) {
    _pinned = null;
    _dial = null;
    ref.read(mixIntentProvider.notifier).reset(); // leaving a described mix
    ref.read(shuffleQueueProvider.notifier).clearPreview();
    ref.read(predictQueueProvider.notifier).fetchPredict(mode: mode ?? ref.read(predictQueueProvider).mode);
  }

  /// New songs for the same moment: everything on screen is banned.
  Future<void> _reshuffle(List<Song> visible) async {
    HapticFeedback.selectionClick();
    _pinned = null;
    // Keep a chosen mood when asking for fresh candidates.
    // A described mix reshuffles within the songs that fit the description.
    final described = ref.read(mixIntentProvider).result?.candidates;
    try {
      await ref.read(shuffleQueueProvider.notifier).reshuffle(
            source: described == null ? 'smart' : 'candidates',
            candidates: described ?? const [],
            visibleTitles: [for (final s in visible) s.title],
          );
    } catch (_) {
      if (mounted) showToast(context, 'Couldn’t get new picks. Check your connection and try again.');
    }
  }

  /// Plays the resolved mix from [start] and opens Now Playing.
  Future<void> _play(ShownMix shown, ShownMix original, {int start = 0, Map<String, TastePoint> points = const {}}) async {
    final mix = shown.songs;
    if (_applying || mix.isEmpty) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _applying = true;
      _pinned = original; // starting playback clears the preview batches; keep listing this mix
      _pinnedPoints = points;
    });
    try {
      final shuffle = ref.read(shuffleQueueProvider.notifier);
      shuffle.clearQueue(); // drop preview batches before real playback
      await ref.read(playerProvider.notifier).setQueue(mix, start, playlistName: 'Smart Shuffle');
      shuffle.initSession(); // fresh session for real playback
      if (mounted) openNowPlaying(context);
    } catch (_) {
      if (mounted) showToast(context, 'Couldn’t start the mix. Try again.');
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shuffleState = ref.watch(shuffleQueueProvider);
    final predict = ref.watch(predictQueueProvider);
    final libraryEmpty = ref.watch(allSongsProvider.select((a) => a.asData?.value.isEmpty ?? true));
    // Picks resolve against the library mirror; on a first launch it may
    // still be syncing, which is "not ready yet", not "no picks".
    final syncing = libraryEmpty && ref.watch(librarySyncProvider.select((s) => s.syncing));

    // After a reshuffle the /next batches are newest; otherwise /predict.
    final recs = shuffleState.batches.isNotEmpty ? shuffleState.allRecommendedSongs : predict.songs;
    final pairs = ref.watch(recommendationResolverProvider).resolvePairs(recs);
    final resolved = [for (final p in pairs) p.$1];
    final hasPreview = shuffleState.batches.isNotEmpty;
    final picked = pickShownMix(
      hasPreview: hasPreview,
      fresh: (songs: resolved, missing: recs.length - resolved.length),
      pinned: _pinned,
    );
    // The taste field's numbers for whichever mix is on screen.
    final points = (hasPreview || _pinned == null)
        ? {for (final p in pairs)
            if (p.$2.audio.energy.isFinite && p.$2.audio.valence.isFinite &&
                (p.$2.audio.complete || (p.$2.audio.energy > 0 && p.$2.audio.valence > 0)))
              p.$1.id: TastePoint.of(p.$1, p.$2)}
        : _pinnedPoints;
    // The mood map reshapes the order; untouched, it is the server's.
    final fieldPoints = points.values.toList();
    // A reshuffle may return a tight cluster or no measured tracks.
    // Never drop a selected filter and quietly play the opposite mood.
    final dial = _dial;
    final selection = _dragging ? _beforeDrag : dial;
    final shown = selection == null
        ? picked
        : (
            songs: moodMix(picked.songs, points, selection),
            missing: picked.missing,
          );
    final mix = shown.songs;
    final noMatch = selection != null && mix.isEmpty;
    final missing = shown.missing;
    final starter = dial != null ? null : shuffleState.batches.map((b) => b.sessionStarter).whereType<SessionStarter>().firstOrNull;
    final loading = shuffleState.isLoading || predict.isLoading || syncing;
    final error = shuffleState.error ?? (predict.hasError ? predict.errorMessage : null);

    final desk = PlatformUtils.isDesktop;
    final g = desk ? pageGutter(context) : Space.gutter;
    void playFrom(String id) {
      final index = mix.indexWhere((s) => s.id == id);
      if (index >= 0) _play(shown, picked, start: index, points: points);
    }

    final tabs = SliverPadding(
      padding: EdgeInsets.fromLTRB(g, Space.xs, g, Space.lg),
      sliver: SliverToBoxAdapter(
        // Windows: tabs are as wide as their words, at the left.
        child: Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: desk ? 360 : double.infinity),
            child: NaviSegmented<PredictMode>(
              segments: {for (final m in PredictMode.values) m: m.displayLabel},
              value: predict.mode,
              onChanged: _fetch,
            ),
          ),
        ),
      ),
    );
    final header = SliverPadding(
      padding: desk ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: Space.gutter),
      sliver: SliverToBoxAdapter(
        child: _MixCard(
          context: predict.context,
          mode: predict.mode,
          mix: mix,
          busy: _applying || loading,
          onPlay: mix.isEmpty ? null : () => _play(shown, picked, points: points),
          onReshuffle: loading ? null : () => _reshuffle(picked.songs),
        ),
      ),
    );
    final describe = SliverToBoxAdapter(child: DescribeMixField(onClear: _fetch));

    // Loading, error and empty states stand where the songs would be.
    final Widget? state = noMatch ? null : syncing
        ? const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: Space.xxl),
              child: LoadingState(label: 'Getting your library ready for Smart Shuffle…'),
            ),
          )
        : loading && mix.isEmpty
            ? const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.only(top: Space.lg), child: TrackListSkeleton()))
            : error != null && mix.isEmpty
                ? SliverToBoxAdapter(
                    child: MessageState.error(
                      title: 'Smart Shuffle isn’t reachable',
                      message: 'Check that your Smart Shuffle server is running, then try again.',
                      onRetry: _fetch,
                      illustration: 'ai',
                    ),
                  )
                : mix.isEmpty
                    ? SliverToBoxAdapter(
                        child: MessageState(
                          illustration: 'ai',
                          icon: NaviGlyph.signal,
                          title: 'No picks yet',
                          message: predict.mode.emptyMessage,
                        ),
                      )
                    : null;

    final songs = <Widget>[
      if (starter != null) SliverToBoxAdapter(child: _StarterRow(starter: starter)),
      if (noMatch)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(g),
            child: Text('No close matches in this mix. Move toward a cluster or reshuffle.',
                style: ThemeTokens.of(context).subheadline),
          ),
        )
      else if (state != null)
        state
      else ...[
        const SliverToBoxAdapter(child: SectionHeader(title: 'In This Mix')),
        if (desk)
          // Windows: the same song table as every other list.
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: g),
            sliver: SongTableSliver(
              songs: mix,
              whyLabel: (s) => points[s.id]?.why.short,
              onPlay: (song, _) => playFrom(song.id),
            ),
          )
        else
          SliverFixedExtentList(
            itemExtent: SongTile.extent,
            delegate: SliverChildBuilderDelegate(
              (context, i) => RiseIn(
                key: ValueKey(mix[i].id),
                index: i,
                child: SongTile(song: mix[i], onTap: () => _play(shown, picked, start: i, points: points)),
              ),
              childCount: mix.length,
            ),
          ),
        if (missing > 0)
          SliverToBoxAdapter(
            child: Builder(
              builder: (context) => Padding(
                padding: EdgeInsets.fromLTRB(g, Space.md, g, 0),
                child: Text(
                  missing == 1 ? '1 pick isn’t in your library yet.' : '$missing picks aren’t in your library yet.',
                  style: ThemeTokens.of(context).footnote,
                ),
              ),
            ),
          ),
      ],
    ];

    // Why These Songs: the mood map and the song shape, after the songs (or
    // beside them on a wide window). Left out when it would be empty.
    Widget? why({bool inline = true}) => state == null && (dial != null || (fieldPoints.length >= 3 && TasteStudio.hasContent(fieldPoints)))
        ? SliverToBoxAdapter(
            child: TasteStudio(
              points: fieldPoints,
              dial: dial,
              onDial: (v) => setState(() => _dial = v),
              onDragging: !inline ? null : (dragging) => setState(() {
                if (dragging) _beforeDrag = dial;
                _dragging = dragging;
              }),
              onResetDial: () => setState(() => _dial = null),
              onPlaySong: playFrom,
            ),
          )
        : null;

    return LargeTitlePage(
      title: 'Smart Shuffle',
      trailing: const SmartShuffleStatusButton(),
      onRefresh: () async => _fetch(),
      slivers: [
        tabs,
        if (desk)
          SliverWidthBuilder(
            builder: (context, width) => width >= wideFrom
                // Wide window: what to play on the left; how to change it and
                // why these songs on the right, from the top of the page.
                ? SliverCrossAxisGroup(slivers: [
                    SliverCrossAxisExpanded(
                      flex: 1,
                      sliver: SliverMainAxisGroup(slivers: [header, ...songs]),
                    ),
                    SliverConstrainedCrossAxis(
                      maxExtent: (width * 0.3).clamp(360.0, 440.0),
                      sliver: SliverMainAxisGroup(slivers: [
                        describe,
                        ?why(inline: false),
                      ]),
                    ),
                  ])
                : SliverMainAxisGroup(slivers: [
                    header,
                    const SliverToBoxAdapter(child: SizedBox(height: Space.xl)),
                    describe,
                    ...songs,
                    if (why() case final studio?) ...[
                      const SliverToBoxAdapter(child: SizedBox(height: Space.xl)),
                      studio,
                    ],
                  ]),
          )
        else ...[
          header,
          const SliverToBoxAdapter(child: SizedBox(height: Space.xl)),
          describe,
          ...songs,
          if (why() case final studio?) ...[
            const SliverToBoxAdapter(child: SizedBox(height: Space.xl)),
            studio,
          ],
        ],
      ],
    );
  }

  /// Page width from which Smart Shuffle uses two columns on desktop.
  static const double wideFrom = 1100;

}

/// The mix itself: cover mosaic, the moment it's tuned for, and the
/// transport.
class _MixCard extends ConsumerWidget {
  final PredictContext? context;
  final PredictMode mode;
  final List<Song> mix;
  final bool busy;
  final VoidCallback? onPlay;

  /// Swaps every pick on screen for new ones tuned to the same moment.
  final VoidCallback? onReshuffle;

  const _MixCard({
    required this.context,
    required this.mode,
    required this.mix,
    required this.busy,
    required this.onPlay,
    required this.onReshuffle,
  });

  static const double _buttonHeight = 50;

  static String _titleCase(String s) =>
      s.split('_').where((w) => w.isNotEmpty).map((w) => '${w[0].toUpperCase()}${w.substring(1)}').join(' ');

  /// "late_morning__summer__cloudy" → ("Late Morning", ["Summer", "Cloudy"]).
  static (String, List<String>) _moment(PredictContext? c) {
    if (c == null) return ('Right Now', const []);
    final parts = c.bucket.split('__').where((p) => p.isNotEmpty).map(_titleCase).toList();
    return (parts.isEmpty ? 'Right Now' : parts.first, parts.skip(1).toList());
  }

  static String _confidence(PredictContext c) => switch (c.fallbackLevel) {
        0 => 'Tuned from ${c.nInProfile} plays at moments like this',
        1 => 'Based on what you play this season',
        2 => 'Based on what you play at this time of day',
        _ => 'Still learning your taste. The more you listen, the closer it gets.',
      };

  @override
  Widget build(BuildContext buildContext, WidgetRef ref) {
    final t = ThemeTokens.of(buildContext);
    final svc = ref.read(subsonicServiceProvider);
    final (title, extras) = _moment(context);
    final c = context;
    final details = [
      ...extras,
      if (c?.temperatureC != null) '${c!.temperatureC!.round()}°',
    ].join(', ');

    final kind = mode == PredictMode.discovery ? 'Discoveries' : 'Your mix';
    final desk = PlatformUtils.isDesktop;
    final art = MixFlow(
      urls: [for (final s in mix.take(12)) svc.getCoverArtUrl(s.coverArt)],
      size: desk ? ArtSize.of(buildContext).header : _art,
      radius: Radii.hero,
      seed: coverSeed('Smart Shuffle', mix.map((s) => s.id)),
    );
    final hour = c == null ? null : hourOfTimestamp(c.timestampIst);

    // The moment is the hero: the time-of-day word, what it's made of, the
    // day with "now" marked, and how closely the mix is tuned. No card; the
    // page is the surface.
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: naviText(desk ? 56 : 38, FontWeight.w800, t.textPrimary, height: 1.04),
        ),
        const SizedBox(height: Space.xs),
        Text(
          details.isEmpty ? kind : '$kind · $details',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: t.title3.copyWith(color: t.accent, fontWeight: FontWeight.w500),
        ),
      ],
    );
    final gauge = <Widget>[
      if (hour != null) ...[
        const SizedBox(height: Space.xl),
        MomentLine(hour: hour),
      ],
      if (c != null) ...[
        const SizedBox(height: Space.md),
        Closeness(level: c.fallbackLevel, label: _confidence(c)),
      ],
    ];

    // Windows: the art at the left like an album page header, the moment and
    // compact buttons beside it.
    if (desk) {
      final g = pageGutter(buildContext);
      return Padding(
        padding: EdgeInsets.fromLTRB(g, 0, g, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            art,
            const SizedBox(width: Space.xl),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    words,
                    ...gauge,
                    const SizedBox(height: Space.lg),
                    Wrap(
                      spacing: Space.sm,
                      runSpacing: Space.sm,
                      children: [
                        TintedButton(filled: true, height: 36, glyph: NaviGlyph.play, label: 'Play', onTap: busy ? null : onPlay),
                        TintedButton(height: 36, glyph: NaviGlyph.shuffle, label: 'Reshuffle', onTap: onReshuffle),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Phone: the word leads, the cover is a stamp beside it.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Padding(padding: const EdgeInsets.only(top: Space.xs), child: words)),
            const SizedBox(width: Space.lg),
            art,
          ],
        ),
        ...gauge,
        const SizedBox(height: Space.xl),
        // Apple's paired capsules: play this mix, or reshuffle it into new
        // picks for the same moment.
        Row(
          children: [
            Expanded(
              child: TintedButton(
                filled: true,
                height: _buttonHeight,
                glyph: NaviGlyph.play,
                label: 'Play',
                onTap: busy ? null : onPlay,
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: TintedButton(
                height: _buttonHeight,
                glyph: NaviGlyph.shuffle,
                label: 'Reshuffle',
                onTap: onReshuffle,
              ),
            ),
          ],
        ),
      ],
    );
  }

  static const double _art = 112;
}

/// "Your evening opener" — the song you usually start this time of day with.
class _StarterRow extends StatelessWidget {
  final SessionStarter starter;
  const _StarterRow({required this.starter});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(pageGutter(context), Space.lg, pageGutter(context), 0),
      child: Row(
        children: [
          NaviIcon(NaviGlyph.sun, size: 18, color: t.accent),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: 'Your ${starter.timeArcLabel} opener: ', style: t.subheadline),
                TextSpan(text: starter.title, style: t.subheadline.copyWith(color: t.textPrimary)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text('${starter.sessionsStarted}×', style: t.footnote),
        ],
      ),
    );
  }
}
