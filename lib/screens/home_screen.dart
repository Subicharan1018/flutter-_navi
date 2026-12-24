import '../widgets/ui/horizontal_shelf.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Colors;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/motion.dart';
import '../core/theme.dart';
import '../features/ai_shuffle/ui/ai_shuffle_screen.dart';
import '../features/peak_moments/data/peak_store.dart' show peakMarksProvider;
import '../features/peak_moments/ui/highlights_screen.dart';
import '../features/discover/logic/discover_providers.dart' show discoverProvider;
import '../features/discover/ui/discover_section.dart';
import '../features/social/ui/jam/jam_hero.dart';
import '../features/social/ui/people.dart' show ListeningNowStrip;
import '../features/social/logic/social_providers.dart' show recapProvider;
import '../features/social/ui/recap_screens.dart' show HomeRecapSection;
import '../features/updates/logic/update_providers.dart' show updatesSupported;
import '../features/updates/ui/update_banner.dart';
import '../features/flow/logic/flow_controller.dart' show flowMoodsProvider, flowProvider;
import '../features/flow/ui/flow_section.dart';
import '../features/trending/logic/trending_providers.dart' show trendingChartsProvider;
import '../features/rotation/logic/rotation_providers.dart' show backInRotationProvider;
import '../features/rotation/ui/back_in_rotation_section.dart';
import '../features/weekly_mix/logic/weekly_mix_providers.dart' show weeklyMixProvider;
import '../features/preview_feed/ui/preview_feed_entry.dart';
import '../features/weekly_exploration/logic/weekly_providers.dart' show weeklyExplorationProvider;
import '../features/weekly_exploration/ui/weekly_exploration_section.dart';
import '../features/weekly_mix/ui/weekly_mix_section.dart';
import '../features/trending/ui/trending_section.dart';
import '../models/album.dart';
import '../models/playlist.dart';
import '../models/playlist_access.dart' show splitByOwner;
import '../models/song.dart';
import '../player/artwork.dart' show coverPaletteProvider;
import '../providers/library_provider.dart';
import '../providers/pins_provider.dart';
import '../providers/player_provider.dart';
import '../providers/settings_provider.dart';
import '../utils/format.dart';
import '../utils/platform_utils.dart';
import '../features/everyday/albums_for_you_shelf.dart';
import '../features/everyday/history_screen.dart';
import '../widgets/app_scaffold.dart' show navigateInApp;
import '../widgets/collection_actions.dart';
import '../widgets/ui/action_sheet.dart' show showToast;
import '../widgets/ui/large_title_page.dart';
import '../widgets/art/navi_icons.dart';
import '../widgets/ui/media.dart';
import '../widgets/ui/collection_art/mix_flow.dart';
import '../widgets/ui/collection_art/favorites_stack.dart';
import '../widgets/ui/collection_art/peak_wave.dart';
import '../widgets/ui/collection_art/shuffle_trails.dart';
import '../widgets/ui/mosaic_art.dart';
import '../widgets/ui/playlist_cover.dart';
import '../widgets/ui/states.dart';
import '../widgets/cover_art.dart';
import '../utils/queue_actions.dart' show playCollection;
import 'album_details_screen.dart';
import 'favorites_screen.dart';
import 'library/albums_page.dart';
import '../utils/queue_actions.dart';
import 'library/playlists_page.dart';
import '../features/wrapped/ui/wrapped_entry.dart';
import '../features/wrapped/ui/wrapped_screen.dart';
import 'replay/replay_screen.dart';
import 'playlist_details_screen.dart';
import 'settings_screen.dart';

/// The date Home shows "Replay 2026" (the current year) for. A seam so a golden does not change on 1 January.
DateTime Function() homeClock = DateTime.now;

/// Apple Music's Home: Top Picks as tall feature cards, then shelves of what
/// you played, what you made and what just arrived on the server.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LargeTitlePage(
      title: 'Home',
      showTitleOnDesktop: false,
      trailing: PlatformUtils.isDesktop
          ? null
          : CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
              onPressed: () => navigateInApp(context, const SettingsScreen()),
              child: const NaviIcon(NaviGlyph.personCircle, size: 28, semanticLabel: 'Settings'),
            ),
      onRefresh: () async {
        ref.invalidate(playlistsProvider);
        ref.invalidate(recentlyPlayedAlbumsProvider);
        ref.invalidate(recentlyPlayedSongsProvider);
        ref.invalidate(recentlyAddedAlbumsProvider);
        ref.invalidate(favoritesProvider);
        ref.invalidate(trendingChartsProvider);
        ref.invalidate(discoverProvider);
        ref.invalidate(weeklyMixProvider);
        ref.invalidate(backInRotationProvider);
        ref.invalidate(weeklyExplorationProvider);
        ref.invalidate(flowMoodsProvider);
        ref.invalidate(recapProvider);
      },
      slivers: [
        // Desktop: updates are the bell in the top bar and Jam is in the rail.
        // No self-updater in a browser: the page itself updates (WebUpdatePrompt).
        if (!PlatformUtils.isDesktop && updatesSupported) const SliverToBoxAdapter(child: UpdateBanner()),
        // A live Jam or invitations waiting are news: they lead.
        if (!PlatformUtils.isDesktop) const SliverToBoxAdapter(child: JamHero(slot: JamHeroSlot.lead)),
        // Windows: who is listening now, with Join for open rooms.
        if (PlatformUtils.isDesktop) const SliverToBoxAdapter(child: ListeningNowStrip()),
        if (PlatformUtils.isDesktop) const SliverToBoxAdapter(child: _ContinueStrip()),
        // Phone, tablet and TV: something to play first, as on Apple Music's Home.
        // (Desktop leads with the Continue strip above, which holds the same.)
        if (!PlatformUtils.isDesktop) SliverToBoxAdapter(child: Entrance(group: 'home', index: 0, child: _TopPicks())),
        if (!PlatformUtils.isDesktop) SliverToBoxAdapter(child: Entrance(group: 'home', index: 1, child: _RecentlyPlayed())),
        // Everything from here on starts below the first screen, so each one is
        // built (and asks the server) only when scrolling gets near it.
        // Weekly: your week next to your Blend friends (hidden until there is one).
        const _WhenNear(child: HomeRecapSection()),
        // What's new leads; the charts it came from right below.
        _WhenNear(child: Entrance(group: 'home', index: 2, child: DiscoverSection())),
        _WhenNear(child: Entrance(group: 'home', index: 3, child: WeeklyMixSection())),
        // Songs you loved and stopped playing (hidden until there are some).
        const _WhenNear(child: BackInRotationSection()),
        // New songs picked for you this week, heard 30 s first (hidden unless this account can download).
        const _WhenNear(child: WeeklyExplorationSection()),
        const _WhenNear(child: PreviewFeedEntry()),
        if (!PlatformUtils.isDesktop) _WhenNear(child: Entrance(group: 'home', index: 4, child: FlowSection())),
        _WhenNear(child: Entrance(group: 'home', index: 5, child: TrendingSection())),
        // The way into Jam, once the music is in reach.
        if (!PlatformUtils.isDesktop) const _WhenNear(child: JamHero(slot: JamHeroSlot.invite)),
        if (PlatformUtils.isDesktop) _WhenNear(child: Entrance(group: 'home', index: 6, child: _RecentlyPlayed())),
        _WhenNear(child: Entrance(group: 'home', index: 7, child: _YourPlaylists())),
        const _WhenNear(child: AlbumsForYouShelf()),
        _WhenNear(child: _RecentlyAdded()),
        _WhenNear(child: _FirstRun()),
      ],
    );
  }
}

/// A Home section that is built only once it is near the screen, then stays.
/// Sections fetch as they are built, so this keeps launch to what is visible.
class _WhenNear extends StatefulWidget {
  const _WhenNear({required this.child});

  final Widget child;

  @override
  State<_WhenNear> createState() => _WhenNearState();
}

class _WhenNearState extends State<_WhenNear> {
  bool _near = false;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
        builder: (context, c) {
          _near = _near || c.remainingCacheExtent > 0;
          // The stand-in's height keeps the sections after it out of reach.
          return SliverToBoxAdapter(child: _near ? widget.child : const SizedBox(height: 240));
        },
      );
}

/// Cover size on Home's shelves: a step up from Library grids, as on
/// Apple Music's Home.

String? _art(WidgetRef ref, String? id) =>
    (id == null || id.isEmpty) ? null : ref.read(subsonicServiceProvider).getCoverArtUrl(id);

// ─────────────────────────────────────────────────────────────────────────────
// Top Picks
// ─────────────────────────────────────────────────────────────────────────────

class _TopPicks extends ConsumerWidget {
  const _TopPicks();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recentAsync = ref.watch(recentlyPlayedSongsProvider);
    final albumsAsync = ref.watch(recentlyPlayedAlbumsProvider);
    final recent = recentAsync.asData?.value ?? const <Song>[];
    final albums = albumsAsync.asData?.value ?? const <Album>[];
    final added = ref.watch(recentlyAddedAlbumsProvider).asData?.value ?? const <Album>[];
    final starred = ref.watch(favoritesProvider).asData?.value.songs ?? const <Song>[];

    // A listener with no history yet: lead with the one tap that plays music.
    final newListener = recentAsync.hasValue && albumsAsync.hasValue && recent.isEmpty && albums.isEmpty;

    final mixArt = [
      for (final a in albums.take(8)) _art(ref, a.coverArt),
      for (final s in recent.take(8)) _art(ref, s.coverArt),
    ];
    final favArt = [for (final s in starred.take(12)) _art(ref, s.coverArt)];
    final year = homeClock().year;

    final width = MediaQuery.sizeOf(context).width;
    // Desktop: feature cards on the tile scale, not a phone-width hero.
    final cardWidth = PlatformUtils.isDesktop ? 236.0 : (width * 0.7).clamp(220.0, 300.0);

    final cards = <Widget>[
      if (newListener)
        _FeatureCard(
          title: 'Start Listening',
          subtitle: 'A shuffle of everything in the library. Tap to play.',
          art: ShuffleTrails(urls: [for (final a in added.take(3)) _art(ref, a.coverArt)], size: cardWidth),
          paletteCoverId: added.isEmpty ? null : added.first.coverArt,
          width: cardWidth,
          onTap: () => _shuffleLibrary(context, ref),
          onPlay: () => _shuffleLibrary(context, ref),
        ),
      _FeatureCard(
        title: 'Smart Shuffle',
        subtitle: 'A mix tuned to the time of day and what you play most.',
        art: MixFlow(urls: mixArt, size: cardWidth, seed: coverSeed('Smart Shuffle')),
        paletteCoverId: albums.isNotEmpty ? albums.first.coverArt : (recent.isNotEmpty ? recent.first.coverArt : null),
        width: cardWidth,
        onTap: () => navigateInApp(context, const AiShuffleScreen()),
      ),
      _FeatureCard(
        title: 'Favorites',
        subtitle: starred.isEmpty ? 'Star songs to collect them here.' : songCount(starred.length),
        art: FavoritesStack(urls: favArt, size: cardWidth),
        paletteCoverId: starred.isEmpty ? null : starred.first.coverArt,
        width: cardWidth,
        onTap: () => navigateInApp(context, const FavoritesScreen()),
        onPlay: starred.isEmpty
            ? null
            : () => ref.read(playerProvider.notifier).playPlaylist(starred, shuffle: true, playlistName: 'Favorites'),
      ),
      _FeatureCard(
        title: 'Replay $year',
        subtitle: 'Your top songs, artists and listening time.',
        art: _ReplayArt(year: year, size: cardWidth),
        // Deep green, continuing the Replay art's accent.
        panel: Color.lerp(ThemeTokens.of(context).accent, ThemeTokens.of(context).bgBase, 0.76),
        width: cardWidth,
        onTap: () => navigateInApp(context, const ReplayScreen()),
      ),
      if (wrappedYearFor(homeClock()) case final wy?)
        _FeatureCard(
          title: 'Wrapped $wy',
          subtitle: 'Your year, played as a story you can share.',
          art: WrappedCardArt(year: wy, size: cardWidth),
          panel: const Color(0xFF111111),
          width: cardWidth,
          onTap: () => showWrapped(context, year: wy),
        ),
      _FeatureCard(
        title: 'Highlights',
        subtitle: ref.watch(peakMarksProvider.select((m) => m.liveCount)) == 0
            ? 'Save the best part of a song, then play only those.'
            : '${ref.watch(peakMarksProvider.select((m) => m.liveCount))} saved moments, played back to back.',
        art: PeakWave(size: cardWidth),
        width: cardWidth,
        onTap: () => navigateInApp(context, const HighlightsScreen()),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(title: 'Top Picks for You'),
        HorizontalShelf(
          height: cardWidth + _FeatureCard.chrome,
          itemCount: cards.length,
          itemBuilder: (_, i) => cards[i],
        ),
      ],
    );
  }

  /// First-run play: a server-side random mix, so it starts instantly even
  /// while the library mirror is still syncing.
  static Future<void> _shuffleLibrary(BuildContext context, WidgetRef ref) async {
    try {
      final songs = await ref.read(subsonicServiceProvider).getRandomSongs(size: 100);
      if (songs.isNotEmpty) {
        await ref.read(playerProvider.notifier).playPlaylist(songs, playlistName: 'Library Shuffle');
        return;
      }
    } catch (_) {}
    if (context.mounted) showToast(context, 'Couldn’t reach the library. Check your connection and try again.');
  }
}

/// Tall Top Picks card, as on Apple Music's Home: the artwork flowing into a
/// panel painted in the artwork's own colour, with the title and a line on
/// why it's here in white.
class _FeatureCard extends ConsumerWidget {
  /// Height added to the art: the text panel.
  static const double chrome = 92;

  final String title;
  final String subtitle;
  final Widget art;
  final double width;
  final VoidCallback onTap;

  /// Starts the music straight from Home, without opening the page.
  final VoidCallback? onPlay;

  /// Cover the panel colour is sampled from; [panel] overrides it.
  final String? paletteCoverId;
  final Color? panel;

  const _FeatureCard({
    required this.title,
    required this.subtitle,
    required this.art,
    required this.width,
    required this.onTap,
    this.onPlay,
    this.paletteCoverId,
    this.panel,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final sampled = paletteCoverId == null ? null : ref.watch(coverPaletteProvider(paletteCoverId!)).asData?.value;
    final ground = panel ?? sampled?.ground ?? t.bgSurface;
    return CupertinoClickable(
      onTap: onTap,
      scaleFactor: 0.98,
      semanticLabel: '$title. $subtitle',
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.hero),
                child: AnimatedContainer(
                  duration: Motion.slow,
                  color: ground,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Stack(
                        children: [
                          art,
                          // A short seam so the art melts into the panel.
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: width * 0.28,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [ground.withValues(alpha: 0), ground],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(Space.md + 2, Space.xs, Space.md, Space.md),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t.title3.copyWith(color: Colors.white),
                                    ),
                                    const SizedBox(height: Space.xxs),
                                    Text(
                                      subtitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: t.footnote.copyWith(color: Color.lerp(ground, Colors.white, 0.72)),
                                    ),
                                  ],
                                ),
                              ),
                              if (onPlay != null) ...[
                                const SizedBox(width: Space.sm),
                                _PlayDisc(onTap: onPlay!, label: 'Play $title'),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// White play disc on a Top Picks panel, inside a 44pt target.
class _PlayDisc extends StatelessWidget {
  static const double _disc = 34;
  final VoidCallback onTap;
  final String label;
  const _PlayDisc({required this.onTap, required this.label});

  @override
  Widget build(BuildContext context) {
    return CupertinoClickable(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      semanticLabel: label,
      child: const SizedBox.square(
        dimension: 44,
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            child: SizedBox.square(
              dimension: _disc,
              child: Padding(
                // Optical centre: the triangle's mass sits left of its box.
                padding: EdgeInsets.only(left: 2),
                child: NaviIcon(NaviGlyph.play, size: 16, color: Colors.black),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Replay's art is typographic: the year, set big, on the accent.
class _ReplayArt extends StatelessWidget {
  final int year;
  final double size;
  const _ReplayArt({required this.year, required this.size});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Container(
      width: size,
      height: size,
      color: t.accent,
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text('Replay', style: t.title3.copyWith(color: t.onAccent)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '$year',
              style: t.largeTitle.copyWith(color: t.onAccent, fontSize: size * 0.34, height: 1, letterSpacing: -2),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shelves
// ─────────────────────────────────────────────────────────────────────────────

/// Server's recently played albums; falls back to songs played on this device
/// when the server has none yet.
class _RecentlyPlayed extends ConsumerWidget {
  const _RecentlyPlayed();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albums = ref.watch(recentlyPlayedAlbumsProvider).asData?.value ?? const <Album>[];
    if (albums.isNotEmpty) {
      return MediaShelf(
        title: 'Recently Played',
        onSeeAll: () => navigateInApp(context, const HistoryScreen()),
        cardSize: ArtSize.of(context).tile,
        itemCount: albums.length.clamp(0, 15),
        itemBuilder: (context, i) => _AlbumCard(album: albums[i]),
      );
    }
    final songs = ref.watch(recentlyPlayedSongsProvider).asData?.value ?? const <Song>[];
    final shown = songs.take(15).toList();
    return MediaShelf(
      title: 'Recently Played',
      onSeeAll: () => navigateInApp(context, const HistoryScreen()),
      cardSize: ArtSize.of(context).tile,
      itemCount: shown.length,
      itemBuilder: (context, i) => MediaCard(
        title: shown[i].title,
        subtitle: shown[i].artist,
        artUrl: _art(ref, shown[i].coverArt),
        size: ArtSize.of(context).tile,
        onTap: () => ref.read(playerProvider.notifier).setQueue(shown, i, playlistName: 'Recently Played'),
        onPlay: () => ref.read(playerProvider.notifier).setQueue(shown, i, playlistName: 'Recently Played'),
      ),
    );
  }
}

class _YourPlaylists extends ConsumerWidget {
  const _YourPlaylists();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only your own: an admin is sent everyone's playlists, and other people's
    // live under "Shared with you" in the Library.
    final me = ref.watch(settingsProvider.select((s) => s.username));
    final all = ref.watch(playlistsProvider).asData?.value ?? const <Playlist>[];
    final playlists = splitByOwner(all, me).mine;
    return MediaShelf(
      title: 'Your Playlists',
      cardSize: ArtSize.of(context).tile,
      onSeeAll: () => navigateInApp(context, const PlaylistsPage()),
      itemCount: playlists.length.clamp(0, 15),
      itemBuilder: (context, i) {
        final p = playlists[i];
        return MediaCard(
          title: p.name,
          subtitle: songCount(p.songCount),
          artUrl: _art(ref, p.coverArt),
          // Your picture, or the mood cover drawn from its songs.
          art: PlaylistCover(playlist: p, size: ArtSize.of(context).tile),
          size: ArtSize.of(context).tile,
          placeholderIcon: NaviGlyph.playlist,
          onTap: () => navigateInApp(context, PlaylistDetailsScreen(playlist: p)),
          onPlay: () => playCollection(context, ref, () => ref.read(subsonicServiceProvider).getPlaylistSongs(p.id), p.name),
          onLongPress: () => showCollectionActions(
            context,
            title: p.name,
            subtitle: songCount(p.songCount),
            artUrl: _art(ref, p.coverArt),
            placeholderIcon: NaviGlyph.playlist,
            loadSongs: () => ref.read(subsonicServiceProvider).getPlaylistSongs(p.id),
            pin: Pin.playlist(p),
          ),
        );
      },
    );
  }
}

class _RecentlyAdded extends ConsumerWidget {
  const _RecentlyAdded();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albums = ref.watch(recentlyAddedAlbumsProvider).asData?.value ?? const <Album>[];
    return MediaShelf(
      title: 'Recently Added',
      cardSize: ArtSize.of(context).tile,
      onSeeAll: () => navigateInApp(context, const AlbumsPage()),
      itemCount: albums.length.clamp(0, 15),
      itemBuilder: (context, i) => _AlbumCard(album: albums[i]),
    );
  }
}

class _AlbumCard extends ConsumerWidget {
  final Album album;
  const _AlbumCard({required this.album});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final art = _art(ref, album.coverArt);
    return MediaCard(
      title: album.name,
      subtitle: album.artist,
      artUrl: art,
      size: ArtSize.of(context).tile,
      placeholderIcon: NaviGlyph.library,
      onTap: () => navigateInApp(context, AlbumDetailsScreen(album: album)),
      onPlay: () => playCollection(context, ref, () => ref.read(subsonicServiceProvider).getAlbum(album.id), album.name),
      onLongPress: () => showCollectionActions(
        context,
        title: album.name,
        subtitle: album.artist,
        artUrl: art,
        placeholderIcon: NaviGlyph.library,
        loadSongs: () => ref.read(subsonicServiceProvider).getAlbum(album.id),
        pin: Pin.album(album),
      ),
    );
  }
}

/// Shown only when every shelf is empty: a brand-new server or account.
class _FirstRun extends ConsumerWidget {
  const _FirstRun();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final played = ref.watch(recentlyPlayedAlbumsProvider);
    final playedSongs = ref.watch(recentlyPlayedSongsProvider);
    final playlists = ref.watch(playlistsProvider);
    final added = ref.watch(recentlyAddedAlbumsProvider);
    // Every shelf failed to load (offline, server down): say so once, with one way
    // out, instead of a page that just ends under the shortcuts.
    if (played.hasError && playedSongs.hasError && playlists.hasError && added.hasError) {
      return Padding(
        padding: const EdgeInsets.only(top: Space.huge),
        child: MessageState.error(
          title: 'Couldn’t load Home',
          onRetry: () {
            ref.invalidate(recentlyPlayedAlbumsProvider);
            ref.invalidate(recentlyPlayedSongsProvider);
            ref.invalidate(playlistsProvider);
            ref.invalidate(recentlyAddedAlbumsProvider);
          },
        ),
      );
    }
    final empty = (played.asData?.value.isEmpty ?? false) &&
        (playedSongs.asData?.value.isEmpty ?? false) &&
        (playlists.asData?.value.isEmpty ?? false) &&
        (added.asData?.value.isEmpty ?? false);
    if (!empty) return const SizedBox.shrink();
    return const Padding(
      padding: EdgeInsets.only(top: Space.huge),
      child: MessageState(
        icon: NaviGlyph.home,
        art: EmptyArtKind.record,
        title: 'Your music will show up here',
        message: 'Play an album or make a playlist and Home fills in with what you listen to.',
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Continue (desktop)
// ─────────────────────────────────────────────────────────────────────────────

/// Desktop's lead: small horizontal tiles (a 56 cover and a name) in as many
/// columns as fit. Flow is the first; tap it to start or stop, right-click to
/// choose a mood. Hover shows Play on the ones that play.
class _ContinueStrip extends ConsumerWidget {
  const _ContinueStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final flow = ref.watch(flowProvider);
    final flowCtl = ref.read(flowProvider.notifier);
    final albums = ref.watch(recentlyPlayedAlbumsProvider).asData?.value ?? const <Album>[];
    final starred = ref.watch(favoritesProvider).asData?.value.songs ?? const <Song>[];
    final year = homeClock().year;

    Widget glyphArt(NaviGlyph g) => ColoredBox(
          color: t.bgOverlay,
          child: Center(child: NaviIcon(g, size: 24, color: t.textPrimary)),
        );

    final tiles = <_ContinueTile>[
      _ContinueTile(
        title: flow.active ? 'Stop Flow' : (flow.starting ? 'Starting Flow…' : 'Start Flow'),
        subtitle: flow.mood ?? 'Endless mix',
        art: glyphArt(NaviGlyph.flow),
        onTap: flow.starting
            ? () {}
            : () async {
                if (flow.active) return flowCtl.stop();
                final ok = await flowCtl.start();
                if (!ok && context.mounted) showToast(context, ref.read(flowProvider).error ?? 'Flow could not start.');
              },
        onMenu: () => showFlowMoodSheet(context, ref),
      ),
      _ContinueTile(
        title: 'Smart Shuffle',
        art: glyphArt(NaviGlyph.smartShuffle),
        onTap: () => navigateInApp(context, const AiShuffleScreen()),
      ),
      _ContinueTile(
        title: 'Favorites',
        subtitle: starred.isEmpty ? null : songCount(starred.length),
        art: glyphArt(NaviGlyph.star), // desktop-only strip; the favourite mark is the star
        onTap: () => navigateInApp(context, const FavoritesScreen()),
        onPlay: starred.isEmpty
            ? null
            : () => ref.read(playerProvider.notifier).playPlaylist(starred, shuffle: true, playlistName: 'Favorites'),
      ),
      _ContinueTile(
        title: 'Replay $year',
        art: ColoredBox(
          color: t.bgOverlay,
          child: Center(child: Text('’${year % 100}', style: t.title2.copyWith(color: t.textPrimary, fontWeight: FontWeight.w800))),
        ),
        onTap: () => navigateInApp(context, const ReplayScreen()),
      ),
      for (final a in albums.take(2))
        _ContinueTile(
          title: a.name,
          subtitle: a.artist,
          art: CoverArt(url: _art(ref, a.coverArt), size: 56, radius: 0, placeholderIcon: NaviGlyph.library),
          coverId: a.coverArt,
          onTap: () => navigateInApp(context, AlbumDetailsScreen(album: a)),
          onPlay: () => playCollection(context, ref, () => ref.read(subsonicServiceProvider).getAlbum(a.id), a.name),
        ),
    ];

    final g = pageGutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(g, Space.lg, g, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, c) {
              const gap = Space.md;
              final cols = (((c.maxWidth + gap) / (260 + gap)).floor()).clamp(1, 4);
              final w = (c.maxWidth - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [for (final tile in tiles) SizedBox(width: w, child: tile)],
              );
            },
          ),
          // The mood, in view before Flow starts and while it runs (right-click on
          // the tile still opens the same choices).
          const SizedBox(height: Space.md),
          const FlowMoodChips(),
          if (flow.active && flow.blend.total > 0) ...[
            const SizedBox(height: Space.md),
            FlowBlendStrip(blend: flow.blend),
          ],
          if (flow.error != null) ...[
            const SizedBox(height: Space.sm),
            Text(flow.error!, style: t.footnote.copyWith(color: t.danger)),
          ],
        ],
      ),
    );
  }
}

/// A shortcut tile. The ones that carry an album take their identity from it: a
/// faint tint of the cover's own colour at rest, stronger while hovered or
/// focused. The tint comes from the user's art, so the chrome stays monochrome;
/// the glyph tiles (Flow, Shuffle, Favorites, Replay) keep the plain fill.
class _ContinueTile extends ConsumerStatefulWidget {
  final String title;
  final String? subtitle;
  final Widget art;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final VoidCallback? onMenu;

  /// The cover to take the tint from, if any.
  final String? coverId;
  const _ContinueTile({required this.title, this.subtitle, required this.art, required this.onTap, this.onPlay, this.onMenu, this.coverId});

  @override
  ConsumerState<_ContinueTile> createState() => _ContinueTileState();
}

/// [base] with [tint] over it at [alpha], eased back until [text] on it keeps a
/// 4.5:1 contrast, so a very bright cover (yellow, white) never makes the title
/// unreadable.
@visibleForTesting
Color continueTileTint(Color base, Color tint, double alpha, Color text) {
  var a = alpha;
  while (a > 0) {
    final c = Color.alphaBlend(tint.withValues(alpha: a), base);
    final l1 = text.computeLuminance(), l2 = c.computeLuminance();
    final ratio = (l1 > l2 ? l1 + 0.05 : l2 + 0.05) / (l1 > l2 ? l2 + 0.05 : l1 + 0.05);
    if (ratio >= 4.5) return c;
    a -= 0.03;
  }
  return base;
}

class _ContinueTileState extends ConsumerState<_ContinueTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final title = widget.title;
    final subtitle = widget.subtitle;
    final onPlay = widget.onPlay;
    final id = widget.coverId;
    final tint = id == null || id.isEmpty ? null : ref.watch(coverPaletteProvider(id)).asData?.value.vibrant;
    return HoverBuilder(
      builder: (context, hovered) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (f) => setState(() => _focused = f),
        child: CupertinoClickable(
          onTap: widget.onTap,
          onLongPress: widget.onMenu,
          focusRadius: 8,
          semanticLabel: subtitle == null ? title : '$title, $subtitle',
          child: AnimatedContainer(
            duration: Motion.fast,
            height: 56,
            decoration: BoxDecoration(
              color: tint == null ? t.fill : continueTileTint(t.fill, tint, hovered || _focused ? 0.30 : 0.12, t.textPrimary),
              borderRadius: BorderRadius.circular(8),
            ),
            clipBehavior: Clip.antiAlias,
            child: Row(
              children: [
                SizedBox(width: 56, height: 56, child: widget.art),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.subheadline.copyWith(color: t.textPrimary, fontWeight: FontWeight.w600)),
                      if (subtitle != null) Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption1),
                    ],
                  ),
                ),
                if (onPlay != null)
                  Padding(
                    padding: const EdgeInsets.only(right: Space.sm),
                    child: HoverPlayDisc(visible: hovered, onPlay: onPlay, label: 'Play $title', size: 32, glyph: 14),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
