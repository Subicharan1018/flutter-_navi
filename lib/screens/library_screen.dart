import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/offline/ui/downloaded_screen.dart';
import '../features/offline/ui/offline_line.dart';

import '../core/layout/window_size.dart';
import '../core/theme.dart';
import '../features/library_extras/logic/library_extras_providers.dart' show duplicateCountProvider, sharedInboxProvider;
import '../features/library_extras/ui/duplicates_screen.dart';
import '../features/library_extras/ui/shared_inbox_screen.dart';
import '../features/local_library/logic/local_library_providers.dart';
import '../features/local_library/ui/local_songs_page.dart';
import '../utils/platform_utils.dart';
import 'library/desktop_library_page.dart';
import '../models/album.dart';
import '../models/playlist.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/pins_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/app_scaffold.dart' show navigateInApp;
import '../widgets/art/navi_icons.dart';
import '../widgets/collection_actions.dart';
import '../widgets/cover_art.dart';
import '../widgets/ui/large_title_page.dart';
import '../widgets/ui/media.dart';
import 'album_details_screen.dart';
import 'artist_screen.dart';
import 'favorites_screen.dart';
import 'library/albums_page.dart';
import 'library/artists_page.dart';
import 'library/composers_page.dart';
import 'library/playlists_page.dart';
import 'library/songs_page.dart';
import 'playlist_details_screen.dart';
import 'playlist_editor.dart';
import '../widgets/ui/playlist_cover.dart';

/// Apple Music's Library (iOS 26): your pins up top, the sections, then
/// what was recently added to the server.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Windows: the collection itself, as tiles or a list.
    if (PlatformUtils.isDesktop) return const DesktopLibraryPage();
    final recent = ref.watch(recentlyAddedAlbumsProvider).asData?.value ?? const <Album>[];
    final pins = ref.watch(pinsProvider);
    final svc = ref.read(subsonicServiceProvider);

    final extrasShown = ref.watch(sharedInboxProvider.select((i) => i.entries.isNotEmpty)) ||
        ref.watch(duplicateCountProvider) > 0;
    final hasLocal = ref.watch(localFoldersProvider.select((f) => f.isNotEmpty));
    // Offline, say so first and point to where the music is.
    final offline = PlatformUtils.supportsOfflineFiles && ref.watch(isOfflineProvider);

    // The desktop sidebar already lists Playlists, Albums, Songs and Downloaded;
    // here only what it doesn't.
    final inSidebar = ShellKind.ofContext(context) == ShellKind.sidebar;
    final destinations = <(NaviGlyph, String, Widget)>[
      if (!inSidebar) (NaviGlyph.playlist, 'Playlists', const PlaylistsPage()),
      (NaviGlyph.mic, 'Artists', const ArtistsPage()),
      (NaviGlyph.edit, 'Composers', const ComposersPage()),
      if (!inSidebar) (NaviGlyph.stack, 'Albums', const AlbumsPage()),
      if (!inSidebar) (NaviGlyph.note, 'Songs', const SongsPage()),
      (NaviGlyph.star, 'Favorites', const FavoritesScreen()),
      if (!inSidebar && PlatformUtils.supportsOfflineFiles)
        (NaviGlyph.downloadCircle, 'Downloaded', const DownloadedScreen()),
      if (hasLocal) (NaviGlyph.folder, 'On This Device', const LocalSongsPage()),
    ];

    return LargeTitlePage(
      title: 'Library',
      trailing: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(44, 44),
        onPressed: () => showPlaylistEditor(context),
        child: const NaviIcon(NaviGlyph.plus, semanticLabel: 'New Playlist'),
      ),
      onRefresh: () async {
        ref.invalidate(recentlyAddedAlbumsProvider);
        ref.invalidate(playlistsProvider);
      },
      slivers: [
        if (offline)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: Space.sm, bottom: Space.xs),
              child: OfflineLine(text: 'You’re offline. Downloaded has the music on this device.'),
            ),
          ),
        // The sections come first and stay where they are; pins (which come and
        // go) sit below them, so the destinations never jump as pins are added.
        SliverList.list(children: [
          for (final (i, (icon, title, page)) in destinations.indexed)
            CollectionRow.destination(
              context: context,
              icon: icon,
              title: title,
              showSeparator: extrasShown || i < destinations.length - 1,
              onTap: () => navigateInApp(context, page),
            ),
        ]),
        const SliverToBoxAdapter(child: _LibraryExtrasRows()),
        if (pins.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SectionHeader(title: 'Pinned')),
          PinsGrid(pins: pins),
        ],
        if (pins.isEmpty)
          SliverToBoxAdapter(
            child: Builder(builder: (context) {
              final t = ThemeTokens.of(context);
              return Padding(
                padding: const EdgeInsets.fromLTRB(Space.gutter, Space.lg, Space.gutter, 0),
                child: Row(
                  children: [
                    NaviIcon(NaviGlyph.pin, size: 15, color: t.textMuted),
                    const SizedBox(width: Space.sm),
                    Expanded(
                      child: Text(
                        'Touch and hold an album, playlist or artist to pin it here.',
                        style: t.footnote,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        if (recent.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: SectionHeader(title: 'Recently Added', onTap: () => navigateInApp(context, const AlbumsPage())),
          ),
          MediaGrid(
            itemCount: recent.length,
            itemBuilder: (context, i, size) {
              final a = recent[i];
              final art = svc.getCoverArtUrl(a.coverArt);
              return MediaCard(
                title: a.name,
                subtitle: a.artist,
                artUrl: art,
                size: size,
                placeholderIcon: NaviGlyph.library,
                onTap: () => navigateInApp(context, AlbumDetailsScreen(album: a)),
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
        ],
      ],
    );
  }
}

/// Library › "Shared with you" (a count of what's new) and "Merge Duplicates".
class _LibraryExtrasRows extends ConsumerWidget {
  const _LibraryExtrasRows();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final fresh = ref.watch(sharedInboxProvider.select((i) => i.newCount));
    final total = ref.watch(sharedInboxProvider.select((i) => i.entries.length));
    // Offered once the scan has found something.
    final dupes = ref.watch(duplicateCountProvider) > 0;
    Widget row(NaviGlyph icon, String title, Widget page, {String? count, bool last = false}) => CollectionRow(
          title: title,
          titleStyle: t.title3.copyWith(fontWeight: FontWeight.w400),
          leading: SizedBox(width: 30, child: NaviIcon(icon, size: 24, color: t.accent)),
          showSeparator: !last,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (count != null) Text(count, style: t.subheadline.copyWith(color: t.accent, fontWeight: FontWeight.w600)),
            if (count != null) const SizedBox(width: Space.sm),
            NaviIcon(NaviGlyph.chevron, size: 16, color: t.textMuted),
          ]),
          onTap: () => navigateInApp(context, page),
        );
    return Column(children: [
      if (total > 0) row(NaviGlyph.share, 'Shared with you', const SharedInboxScreen(), count: fresh > 0 ? '$fresh new' : null),
      if (dupes) row(NaviGlyph.swap, 'Merge Duplicates', const DuplicatesScreen(), last: true),
    ]);
  }
}

/// Pinned items as a grid of large tiles, three across (artists round).
class PinsGrid extends ConsumerWidget {
  final List<Pin> pins;
  const PinsGrid({super.key, required this.pins});

  void _open(BuildContext context, WidgetRef ref, Pin p) {
    switch (p.kind) {
      case PinKind.album:
        navigateInApp(
          context,
          AlbumDetailsScreen(
            album: Album.fromJson({'id': p.id, 'name': p.title, 'artist': p.subtitle, 'coverArt': p.coverArt}),
          ),
        );
      case PinKind.playlist:
        // Prefer the live playlist (name/cover may have changed since pinning).
        final live = ref.read(playlistsProvider).asData?.value.where((e) => e.id == p.id).firstOrNull;
        navigateInApp(
          context,
          PlaylistDetailsScreen(
            playlist: live ??
                Playlist(id: p.id, name: p.title, comment: '', songCount: 0, duration: 0, coverArt: p.coverArt),
          ),
        );
      case PinKind.artist:
        navigateInApp(context, ArtistScreen(artistId: p.id, name: p.title));
    }
  }

  Future<List<Song>> _songs(WidgetRef ref, Pin p) async {
    final svc = ref.read(subsonicServiceProvider);
    switch (p.kind) {
      case PinKind.album:
        return svc.getAlbum(p.id);
      case PinKind.playlist:
        return svc.getPlaylistSongs(p.id);
      case PinKind.artist:
        final albums = await svc.getArtistAlbums(p.id);
        final lists = await Future.wait(albums.map((a) => svc.getAlbum(a.id)));
        return [for (final l in lists) ...l];
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final svc = ref.read(subsonicServiceProvider);
    // The same grid, and so the same tile size, as Recently Added below it.
    return MediaGrid(
      itemCount: pins.length,
      itemBuilder: (context, i, tile) {
        final p = pins[i];
        final artist = p.kind == PinKind.artist;
        final url = p.coverArt.isEmpty ? null : svc.getCoverArtUrl(p.coverArt);
        return MediaCard(
          title: p.title,
          subtitle: p.subtitle,
          art: p.kind == PinKind.playlist
              ? PlaylistCover(
                  playlist: Playlist(id: p.id, name: p.title, comment: '', songCount: 0, duration: 0, coverArt: p.coverArt),
                  size: tile,
                )
              : CoverArt(
            url: url,
            size: tile,
            radius: Radii.cover,
            circular: artist,
            placeholderIcon: switch (p.kind) {
              PinKind.album => NaviGlyph.library,
              PinKind.playlist => NaviGlyph.playlist,
              PinKind.artist => NaviGlyph.person,
            },
          ),
          size: tile,
          circular: artist,
          onTap: () => _open(context, ref, p),
          onLongPress: () => showCollectionActions(
            context,
            title: p.title,
            subtitle: p.subtitle,
            artUrl: url,
            loadSongs: () => _songs(ref, p),
            pin: p,
          ),
        );
      },
    );
  }
}
