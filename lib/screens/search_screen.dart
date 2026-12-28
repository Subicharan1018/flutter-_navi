import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/motion.dart';
import '../core/theme.dart';
import '../features/local_library/logic/local_library_providers.dart' show localSearchProvider;
import '../features/local_library/ui/local_search_section.dart';
import '../features/online_fetch/data/fetch_models.dart' show isVideoLink, looksLikeLink;
import '../features/online_fetch/logic/online_fetch_providers.dart';
import '../features/online_fetch/ui/search_online_row.dart';
import '../features/online_fetch/ui/send_playlist_sheet.dart';
import '../features/recognize/ui/recognize_sheet.dart';
import '../lyrics/controllers/lyrics_search_provider.dart';
import '../lyrics/models/lyric_translation.dart';
import '../features/smart_playlists/ui/smart_widgets.dart' show GlyphTile;
import '../models/album.dart';
import '../models/artist.dart';
import '../models/catalog.dart';
import '../models/playlist.dart';
import '../models/search_results.dart';
import '../providers/library_provider.dart' show playlistsProvider;
import '../utils/format.dart' show songCount;
import 'library/playlists_page.dart' show showPlaylistMenu;
import 'playlist_details_screen.dart';
import '../models/song.dart';
import '../player/artwork.dart' show coverPaletteProvider;
import '../providers/catalog_provider.dart';
import '../providers/composer_provider.dart';
import '../providers/pins_provider.dart';
import '../providers/player_provider.dart';
import '../providers/search_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/app_scaffold.dart' show navigateInApp;
import '../widgets/art/navi_icons.dart';
import '../widgets/collection_actions.dart';
import '../widgets/cover_art.dart';
import '../widgets/shell/nav_stack.dart' show searchFieldRequest;
import '../widgets/song_tile.dart';
import '../widgets/table/song_table.dart';
import '../utils/platform_utils.dart';
import '../widgets/ui/controls.dart';
import '../widgets/ui/large_title_page.dart';
import '../widgets/ui/media.dart';
import '../widgets/ui/sliver_width_builder.dart';
import '../widgets/ui/states.dart';
import 'album_details_screen.dart';
import 'artist_screen.dart';
import 'category_screen.dart';
import 'library/composers_page.dart' show ComposerRow;
import '../features/film_credits/ui/credits_browse.dart';
import '../widgets/ui/playlist_cover.dart';

/// Apple Music's Search: recent searches and Browse by genre while idle;
/// Artists, Albums and Songs once you type.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  static const _debounce = Duration(milliseconds: 300);

  late final TextEditingController _controller;
  final _fieldFocus = FocusNode(debugLabel: 'search-field');
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Here, not lazily: Windows never builds the field, so a lazy one was
    // first made inside dispose(), where reading `ref` throws.
    _controller = TextEditingController(text: ref.read(searchQueryProvider));
    searchFieldRequest.addListener(_onFieldRequest);
    _onFieldRequest();
  }

  @override
  void dispose() {
    searchFieldRequest.removeListener(_onFieldRequest);
    _timer?.cancel();
    _controller.dispose();
    _fieldFocus.dispose();
    super.dispose();
  }

  /// The shell asked for the caret (Search tapped again, Ctrl+F). Focus after
  /// this frame: a tab switch lifts the hidden tab's ExcludeFocus only then.
  void _onFieldRequest() {
    if (!searchFieldRequest.value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !searchFieldRequest.value) return;
      searchFieldRequest.value = false;
      _fieldFocus.requestFocus();
    });
  }

  void _onChanged(String text) {
    _timer?.cancel();
    _timer = Timer(_debounce, () => ref.read(searchQueryProvider.notifier).state = text.trim());
  }

  void _searchFor(String text) {
    _timer?.cancel();
    _controller.text = text;
    ref.read(searchQueryProvider.notifier).state = text;
  }

  /// A result was used: remember the query that found it.
  void _remember() => ref.read(searchHistoryProvider.notifier).addQuery(ref.read(searchQueryProvider));

  @override
  Widget build(BuildContext context) {
    // The desktop sidebar can start a search too; mirror it into the field.
    ref.listen(searchQueryProvider, (_, next) {
      if (_controller.text.trim() != next) _controller.text = next;
    });
    final query = ref.watch(searchQueryProvider);

    return LargeTitlePage(
      title: 'Search',
      // Desktop: the field is in the top bar, so the page is just its results.
      // In the desktop browser there is no Identify either: no empty band.
      header: PlatformUtils.isDesktop
          ? (PlatformUtils.supportsSongRecognition
              ? Align(alignment: Alignment.centerRight, child: _IdentifyButton(onTap: () => showRecognizeSheet(context)))
              : null)
          : Row(
        children: [
          Expanded(
            child: NaviSearchField(
              controller: _controller,
              focusNode: _fieldFocus,
              placeholder: 'Artists, Albums, Songs, Lyrics',
              listenForVoiceKey: true,
              onChanged: _onChanged,
              onSubmitted: (q) {
                _searchFor(q.trim());
                _remember();
              },
            ),
          ),
          _IdentifyButton(onTap: () => showRecognizeSheet(context)),
        ],
      ),
      onRefresh: query.isEmpty ? () => ref.read(catalogProvider.notifier).refresh() : null,
      slivers: query.isEmpty
          ? [_RecentSearches(onTap: _searchFor), const CreditsBrowseSection(), const _BrowseCategories()]
          : [_Results(query: query, onUsed: _remember)],
    );
  }
}

/// Next to the search field: listen to what's playing and name the song.
class _IdentifyButton extends StatelessWidget {
  final VoidCallback onTap;
  const _IdentifyButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    // Not in the browser build (see showRecognizeSheet).
    if (!PlatformUtils.supportsSongRecognition) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    return Semantics(
      button: true,
      label: 'Identify a song',
      child: CupertinoClickable(
        onTap: onTap,
        scaleFactor: 0.92,
        child: SizedBox(
          width: 44,
          height: 44,
          // The field's own microphone is voice typing; this one listens to music.
          child: Center(child: NaviIcon(NaviGlyph.radio, size: 24, color: t.accent)),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Idle state
// ─────────────────────────────────────────────────────────────────────────────

class _RecentSearches extends ConsumerWidget {
  final ValueChanged<String> onTap;
  const _RecentSearches({required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final history = ref.watch(searchHistoryProvider);
    if (history.isEmpty) return const SliverToBoxAdapter(child: SizedBox.shrink());
    return SliverList.list(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.gutter, Space.lg, Space.sm, 0),
        child: Row(
          children: [
            Expanded(child: Text('Recently Searched', style: t.title3)),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: Space.sm),
              onPressed: () => ref.read(searchHistoryProvider.notifier).clearHistory(),
              child: Text('Clear', style: t.body.copyWith(color: t.accent)),
            ),
          ],
        ),
      ),
      for (final (i, q) in history.indexed)
        Dismissible(
          key: ValueKey('recent_$q'),
          direction: DismissDirection.endToStart,
          background: Container(
            color: t.danger,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: Space.xl),
            child: Text('Delete', style: t.headline.copyWith(color: Colors.white)),
          ),
          onDismissed: (_) => ref.read(searchHistoryProvider.notifier).removeQuery(q),
          child: CollectionRow(
            title: q,
            leading: NaviIcon(NaviGlyph.search, size: 18, color: t.textMuted),
            showChevron: false,
            showSeparator: i < history.length - 1,
            onTap: () => onTap(q),
          ),
        ),
    ]);
  }
}

/// Browse the library by what the songs are: their language (Tamil, English,
/// songs in more than one, then every other language) and their genre. Built
/// from the shuffle server's catalog, which detects language from lyrics,
/// vocals and sources and cleans up genre tags.
class _BrowseCategories extends ConsumerWidget {
  const _BrowseCategories();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final doc = ref.watch(catalogProvider).asData?.value;
    if (doc == null) return const SliverToBoxAdapter(child: SizedBox.shrink());
    final languages = [
      ...doc.languages.take(2),
      ?doc.multilingual,
      ...doc.languages.skip(2),
    ];
    return SliverMainAxisGroup(slivers: [
      if (languages.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SectionHeader(title: 'Languages')),
        _CategoryGrid(categories: languages),
      ],
      if (doc.genres.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SectionHeader(title: 'Genres')),
        _CategoryGrid(categories: doc.genres),
      ],
    ]);
  }
}

class _CategoryGrid extends StatelessWidget {
  final List<CatalogCategory> categories;
  const _CategoryGrid({required this.categories});

  @override
  Widget build(BuildContext context) {
    final tile = ArtSize.of(context).tile * 1.3;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(Space.gutter, 0, Space.gutter, Space.lg),
      sliver: SliverWidthBuilder(
        builder: (context, width) => SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: gridColumns(width, tile),
            crossAxisSpacing: Space.md,
            mainAxisSpacing: Space.md,
            mainAxisExtent: 108,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) => _CategoryTile(category: categories[i]),
            childCount: categories.length,
          ),
        ),
      ),
    );
  }
}

/// Apple Music's Browse tile: a block of colour sampled from one of the
/// category's covers, the name in bold white, and that cover tipped into the
/// bottom-right corner.
class _CategoryTile extends ConsumerWidget {
  final CatalogCategory category;
  const _CategoryTile({required this.category});

  /// Luminance at which white bold text still clears 4.5:1.
  static const double _maxLuminance = 0.18;

  /// The cover's hue as Apple's Browse colours are: saturated, never muddy,
  /// and dark enough for white text. Steps lightness down until it reads.
  static Color _tileColor(Color base) {
    final hsl = HSLColor.fromColor(base);
    // A black-and-white cover stays neutral rather than gaining a hue.
    final saturation = hsl.saturation < 0.15 ? hsl.saturation : hsl.saturation.clamp(0.5, 0.78);
    var c = hsl.withSaturation(saturation).withLightness(0.4);
    while (c.toColor().computeLuminance() > _maxLuminance && c.lightness > 0.2) {
      c = c.withLightness(c.lightness - 0.02);
    }
    return c.toColor();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final cover = ref.watch(categoryCoverProvider(category));
    final palette = cover == null ? null : ref.watch(coverPaletteProvider(cover)).asData?.value;
    final fill = palette == null ? t.bgSurface : _tileColor(palette.base);
    final url = cover == null ? null : ref.read(subsonicServiceProvider).getCoverArtUrl(cover);
    final count = category.count == 1 ? '1 song' : '${category.count} songs';

    return CupertinoClickable(
      onTap: () => navigateInApp(context, CategoryScreen(category: category)),
      scaleFactor: 0.97,
      semanticLabel: '${category.name}, $count',
      child: LayoutBuilder(builder: (context, c) {
        final art = c.maxHeight * 0.78;
        return AnimatedContainer(
          duration: Motion.slow,
          decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(Radii.cover)),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              if (url != null)
                Positioned(
                  right: -art * 0.18,
                  bottom: -art * 0.12,
                  child: Transform.rotate(
                    angle: 0.42,
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        boxShadow: [BoxShadow(color: AppThemeTokens.liftShadow, blurRadius: 10, offset: Offset(-2, 4))],
                      ),
                      child: CoverArt(url: url, size: art, radius: Radii.thumb),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.xxxl + Space.lg, Space.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t.headline.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    Text(count, style: t.caption1.copyWith(color: Colors.white.withValues(alpha: 0.78))),
                  ],
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Results
// ─────────────────────────────────────────────────────────────────────────────

class _Results extends ConsumerStatefulWidget {
  final String query;
  final VoidCallback onUsed;
  const _Results({required this.query, required this.onUsed});

  @override
  ConsumerState<_Results> createState() => _ResultsState();
}

class _ResultsState extends ConsumerState<_Results> {
  /// Last results shown, kept on screen while the next query loads so the
  /// list doesn't flash to a skeleton on every keystroke.
  SearchResults? _last;

  /// Songs shown before "Show all": enough to pick from, short enough that the
  /// playlists, albums and artists below stay in reach.
  static int _songsFirst() => PlatformUtils.isDesktop ? 10 : 8;

  /// "Show all N songs" was tapped for this query.
  bool _allSongs = false;

  @override
  void didUpdateWidget(covariant _Results old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _allSongs = false;
  }

  @override
  Widget build(BuildContext context) {
    final query = widget.query;
    final onUsed = widget.onUsed;
    final results = ref.watch(searchProvider(query));
    final composers = ref.watch(composerSearchProvider(query));
    final films = ref.watch(filmSearchProvider(query));
    if (results.asData?.value case final value?) _last = value;
    final data = results.isLoading ? _last : (results.asData?.value ?? SearchResults.empty);

    final onDevice = ref.watch(localSearchProvider(query)).asData?.value ?? const <Song>[];
    if (results.hasError && onDevice.isNotEmpty) {
      // Offline or the server is down: what is on the device still searches.
      return LocalSearchSection(songs: onDevice, onUsed: onUsed);
    }
    if (results.hasError) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: MessageState.error(
          title: 'Search isn’t available',
          onRetry: () => ref.invalidate(searchProvider(query)),
        ),
      );
    }
    if (data == null) {
      return const SliverToBoxAdapter(child: TrackListSkeleton());
    }
    final lyricMatches = ref.watch(lyricsSearchProvider(query)).asData?.value ?? const <LyricMatch>[];
    // search3 has no playlists: match their names here.
    final needle = query.trim().toLowerCase();
    final playlists = [
      for (final p in ref.watch(playlistsProvider).asData?.value ?? const <Playlist>[])
        if (needle.isNotEmpty && p.name.toLowerCase().contains(needle)) p,
    ];
    final nothing = data.isEmpty && composers.isEmpty && films.isEmpty && playlists.isEmpty;
    if (nothing && (lyricMatches.isNotEmpty || onDevice.isNotEmpty)) {
      return SliverMainAxisGroup(slivers: [
        LocalSearchSection(songs: onDevice, onUsed: onUsed),
        if (lyricMatches.isNotEmpty) _LyricMatches(matches: lyricMatches, query: query, onUsed: onUsed),
        SliverToBoxAdapter(child: SearchOnlineRow(query: query)),
      ]);
    }
    if (nothing) {
      final online = ref.watch(onlineFetchEnabledProvider).asData?.value ?? false;
      if (online && looksLikeLink(query)) {
        // A pasted link: offer to send it rather than "no results".
        final video = isVideoLink(query);
        return SliverFillRemaining(
          hasScrollBody: false,
          child: MessageState(
            icon: NaviGlyph.link,
            title: video ? 'YouTube video' : 'Playlist link',
            message: video
                ? 'Find this song and add it to your library in lossless quality.'
                : 'Add its songs in lossless quality and make it a playlist in your library.',
            actionLabel: video ? 'Find Song' : 'Send Playlist',
            onAction: () => showSendPlaylist(context, link: query),
          ),
        );
      }
      return SliverFillRemaining(hasScrollBody: false, child: NoLibraryResults(query: query));
    }

    final svc = ref.read(subsonicServiceProvider);
    final allSongs = data.songs;
    final limit = _songsFirst();
    final songs = _allSongs || allSongs.length <= limit ? allSongs : allSongs.take(limit).toList();
    // What the search names exactly (an artist, then an album, then a
    // playlist) leads, so typing a name never leaves it below the songs.
    final top = _topResult(needle, data, playlists);
    // The order results are read in: the Top Result, Songs, films, Playlists,
    // Albums, then artists and composers.
    return SliverMainAxisGroup(slivers: [
      if (top != null) ...[
        const SliverToBoxAdapter(child: SectionHeader(title: 'Top Result')),
        SliverToBoxAdapter(child: _TopResultRow(result: top, onUsed: onUsed)),
      ],
      if (songs.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SectionHeader(title: 'Songs')),
        if (useSongTable())
          // The page's margin, as on Songs: flush to the panes the rows read
          // as cut off.
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: pageGutter(context)),
            sliver: SongTableSliver(
              songs: songs,
              onPlay: (song, ordered) {
                onUsed();
                ref.read(playerProvider.notifier).setQueue(ordered, ordered.indexOf(song), playlistName: 'Search');
              },
            ),
          )
        else
          SliverFixedExtentList(
            itemExtent: SongTile.extent,
            delegate: SliverChildBuilderDelegate(
              (context, i) => Entrance(
                group: 'search',
                index: i,
                rise: 8,
                child: SongTile(
                  song: songs[i],
                  onTap: () {
                    onUsed();
                    ref.read(playerProvider.notifier).setQueue(allSongs, i, playlistName: 'Search');
                  },
                ),
              ),
              childCount: songs.length,
            ),
          ),
        if (songs.length < allSongs.length)
          SliverToBoxAdapter(
            child: CollectionRow(
              title: 'Show all ${allSongs.length} songs',
              titleColor: ThemeTokens.of(context).accent,
              leading: const GlyphTile(NaviGlyph.note, accent: true),
              showChevron: false,
              showSeparator: false,
              onTap: () => setState(() => _allSongs = true),
            ),
          ),
      ],
      if (films.isNotEmpty) FilmSearchSection(query: query, onBeforeOpen: onUsed),
      if (playlists.isNotEmpty)
        SliverToBoxAdapter(
          child: MediaShelf(
            title: 'Playlists',
            itemCount: playlists.length,
            itemBuilder: (context, i) {
              final p = playlists[i];
              return MediaCard(
                title: p.name,
                subtitle: songCount(p.songCount),
                art: PlaylistCover(playlist: p, size: 150),
                size: 150,
                placeholderIcon: NaviGlyph.playlist,
                onTap: () {
                  onUsed();
                  navigateInApp(context, PlaylistDetailsScreen(playlist: p));
                },
                onLongPress: () => showPlaylistMenu(context, ref, p),
              );
            },
          ),
        ),
      if (data.albums.isNotEmpty)
        SliverToBoxAdapter(
          child: MediaShelf(
            title: 'Albums',
            itemCount: data.albums.length,
            itemBuilder: (context, i) {
              final a = data.albums[i];
              final art = svc.getCoverArtUrl(a.coverArt);
              return MediaCard(
                title: a.name,
                subtitle: a.artist,
                artUrl: art,
                size: 150,
                placeholderIcon: NaviGlyph.library,
                onTap: () {
                  onUsed();
                  navigateInApp(context, AlbumDetailsScreen(album: a));
                },
                onLongPress: () => showCollectionActions(
                  context,
                  title: a.name,
                  subtitle: a.artist,
                  artUrl: art,
                  placeholderIcon: NaviGlyph.library,
                  loadSongs: () => svc.getAlbum(a.id),
                  pin: Pin.album(a),
                ),
              );
            },
          ),
        ),
      if (data.artists.isNotEmpty)
        SliverToBoxAdapter(
          child: MediaShelf(
            title: 'Artists',
            cardSize: 110,
            hasSubtitle: false,
            itemCount: data.artists.length,
            itemBuilder: (context, i) {
              final a = data.artists[i];
              return MediaCard(
                title: a.name,
                artUrl: svc.getCoverArtUrl(a.coverArtId),
                size: 110,
                circular: true,
                placeholderIcon: NaviGlyph.person,
                onTap: () {
                  onUsed();
                  navigateInApp(context, ArtistScreen(artistId: a.id, name: a.name));
                },
              );
            },
          ),
        ),
      if (composers.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SectionHeader(title: 'Composers')),
        SliverList.list(children: [
          for (final (i, c) in composers.indexed)
            ComposerRow(composer: c, showSeparator: i < composers.length - 1, onBeforeOpen: onUsed),
        ]),
      ],
      LocalSearchSection(songs: onDevice, onUsed: onUsed),
      if (lyricMatches.isNotEmpty) _LyricMatches(matches: lyricMatches, query: query, onUsed: onUsed),
      SliverToBoxAdapter(child: SearchOnlineRow(query: query)),
    ]);
  }
}

/// The one result whose name is exactly what was searched (case and spacing
/// aside): an artist first, then an album, then a playlist.
sealed class _Top {
  const _Top();
}

class _TopArtist extends _Top {
  final Artist artist;
  const _TopArtist(this.artist);
}

class _TopAlbum extends _Top {
  final Album album;
  const _TopAlbum(this.album);
}

class _TopPlaylist extends _Top {
  final Playlist playlist;
  const _TopPlaylist(this.playlist);
}

_Top? _topResult(String needle, SearchResults data, List<Playlist> playlists) {
  if (needle.isEmpty) return null;
  bool same(String name) => name.trim().toLowerCase() == needle;
  for (final a in data.artists) {
    if (same(a.name)) return _TopArtist(a);
  }
  for (final a in data.albums) {
    if (same(a.name)) return _TopAlbum(a);
  }
  for (final p in playlists) {
    if (same(p.name)) return _TopPlaylist(p);
  }
  return null;
}

/// The Top Result as one row: its art, its name and what it is.
class _TopResultRow extends ConsumerWidget {
  final _Top result;
  final VoidCallback onUsed;
  const _TopResultRow({required this.result, required this.onUsed});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final svc = ref.read(subsonicServiceProvider);
    final (title, subtitle, art, icon, circular, Widget page) = switch (result) {
      _TopArtist(:final artist) => (
          artist.name,
          'Artist',
          svc.getCoverArtUrl(artist.coverArtId),
          NaviGlyph.person,
          true,
          ArtistScreen(artistId: artist.id, name: artist.name),
        ),
      _TopAlbum(:final album) => (
          album.name,
          'Album · ${album.artist}',
          svc.getCoverArtUrl(album.coverArt),
          NaviGlyph.library,
          false,
          AlbumDetailsScreen(album: album),
        ),
      _TopPlaylist(:final playlist) => (
          playlist.name,
          'Playlist · ${songCount(playlist.songCount)}',
          svc.getCoverArtUrl(playlist.coverArt ?? playlist.id),
          NaviGlyph.playlist,
          false,
          PlaylistDetailsScreen(playlist: playlist),
        ),
    };
    return CollectionRow(
      title: title,
      subtitle: subtitle,
      leading: switch (result) {
        _TopPlaylist(:final playlist) => PlaylistCover(playlist: playlist, size: 56),
        _ => CoverArt(url: art, size: 56, radius: Radii.cover, placeholderIcon: icon, circular: circular),
      },
      showSeparator: false,
      onTap: () {
        onUsed();
        navigateInApp(context, page);
      },
    );
  }
}

/// "Matches in Lyrics": songs whose words contain the search, each with the
/// line that matched. Tap plays the song.
class _LyricMatches extends ConsumerWidget {
  final List<LyricMatch> matches;
  final String query;
  final VoidCallback onUsed;
  const _LyricMatches({required this.matches, required this.query, required this.onUsed});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final svc = ref.read(subsonicServiceProvider);
    return SliverMainAxisGroup(slivers: [
      const SliverToBoxAdapter(child: SectionHeader(title: 'Matches in Lyrics')),
      SliverList.builder(
        itemCount: matches.length,
        itemBuilder: (context, i) {
          final m = matches[i];
          return LyricMatchRow(
            match: m,
            query: query,
            artUrl: svc.getCoverArtUrl(m.songId),
            onTap: () async {
              onUsed();
              final song = await svc.getSong(m.songId);
              ref.read(playerProvider.notifier).setQueue([song], 0, playlistName: 'Search');
            },
          );
        },
      ),
    ]);
  }
}

/// One lyric match: cover, title and artist, and the matching line with the
/// searched words in bold.
class LyricMatchRow extends StatelessWidget {
  final LyricMatch match;
  final String query;
  final String? artUrl;
  final VoidCallback onTap;

  const LyricMatchRow({super.key, required this.match, required this.query, this.artUrl, required this.onTap});

  /// [line] as spans with each word of [query] in bold. Case-insensitive.
  @visibleForTesting
  static List<TextSpan> highlight(String line, String query, TextStyle plain, TextStyle bold) {
    final words = query.split(RegExp(r'\s+')).where((w) => w.length > 1).map(RegExp.escape).toList();
    if (words.isEmpty) return [TextSpan(text: line, style: plain)];
    final re = RegExp('(${words.join('|')})', caseSensitive: false, unicode: true);
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in re.allMatches(line)) {
      if (m.start > at) spans.add(TextSpan(text: line.substring(at, m.start), style: plain));
      spans.add(TextSpan(text: m.group(0), style: bold));
      at = m.end;
    }
    if (at < line.length) spans.add(TextSpan(text: line.substring(at), style: plain));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final plain = t.subheadline.copyWith(color: t.textSecondary);
    final bold = plain.copyWith(color: t.textPrimary, fontWeight: FontWeight.w700);
    return CupertinoClickable(
      onTap: onTap,
      scaleFactor: 0.98,
      semanticLabel: '${match.title}, ${match.artist}. Lyric: ${match.line}',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.gutter, vertical: Space.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CoverArt(url: artUrl, size: 52, radius: Radii.thumb),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(match.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.body),
                  Text(match.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.footnote),
                  const SizedBox(height: Space.xs),
                  Text.rich(
                    TextSpan(children: [TextSpan(text: '“', style: plain), ...highlight(match.line, query, plain, bold), TextSpan(text: '”', style: plain)]),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
