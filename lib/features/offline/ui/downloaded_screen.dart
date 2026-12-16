import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme.dart';
import '../../../models/playlist_access.dart' show PlaylistOwnership;
import '../../../models/song.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../screens/library/songs_page.dart';
import '../../../screens/playlist_details_screen.dart';
import '../../../utils/queue_actions.dart';
import '../../../widgets/app_scaffold.dart' show navigateInApp;
import '../../../widgets/art/navi_icons.dart';
import '../../../widgets/cover_art.dart';
import '../../../widgets/song_tile.dart';
import '../../../widgets/ui/large_title_page.dart';
import '../../../widgets/ui/media.dart';
import '../../../widgets/ui/states.dart';
import '../../../widgets/ui/swipe_actions.dart';
import '../../smart_playlists/ui/smart_widgets.dart' show GlyphTile;
import '../logic/offline_library.dart' show PlaylistDownloads;
import '../logic/offline_providers.dart';

String _count(int n, String one, String many) => '$n ${n == 1 ? one : many}';

/// Everything on this device, the way Apple Music's Downloaded view lays it
/// out: Playlists, Artists, Albums and Songs, each holding only downloaded
/// music, with a Downloading row while songs are still coming in. Works the
/// same with or without a connection.
class DownloadedScreen extends ConsumerWidget {
  const DownloadedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(downloadedLibraryProvider);
    final downloading = ref.watch(downloadingCountProvider);
    final data = lib.asData?.value;

    Widget row(String key, NaviGlyph icon, String title, String? detail, VoidCallback onTap, {bool last = false}) =>
        CollectionRow.destination(
          key: ValueKey('downloaded-$key'),
          context: context,
          icon: icon,
          title: detail == null ? title : '$title · $detail',
          showSeparator: !last,
          onTap: onTap,
        );

    return LargeTitlePage(
      title: 'Downloaded',
      onRefresh: () async => ref.invalidate(downloadedLibraryProvider),
      slivers: [
        if (data == null)
          const SliverToBoxAdapter(child: LoadingState())
        else if (data.songs.isEmpty && downloading == 0)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: MessageState(
              icon: NaviGlyph.downloadCircle,
              art: EmptyArtKind.downloads,
              title: 'No downloads yet',
              message: 'Download a song, album or playlist from its menu to listen without a connection.',
            ),
          )
        else
          SliverList.list(children: [
            if (downloading > 0)
              row('downloading', NaviGlyph.download, 'Downloading', _count(downloading, 'song', 'songs'),
                  () => navigateInApp(context, const SongsPage(downloadedOnly: true))),
            row('playlists', NaviGlyph.playlist, 'Playlists', '${data.playlists.length}',
                () => navigateInApp(context, const DownloadedPlaylistsPage())),
            row('artists', NaviGlyph.mic, 'Artists', '${data.artists.length}',
                () => navigateInApp(context, const DownloadedArtistsPage())),
            row('albums', NaviGlyph.stack, 'Albums', '${data.albums.length}',
                () => navigateInApp(context, const DownloadedAlbumsPage())),
            row('songs', NaviGlyph.note, 'Songs', '${data.songs.length}',
                () => navigateInApp(context, const SongsPage(downloadedOnly: true)),
                last: true),
          ]),
      ],
    );
  }
}

/// Playlists that hold at least one downloaded song, with how many are here.
class DownloadedPlaylistsPage extends ConsumerWidget {
  const DownloadedPlaylistsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(downloadedLibraryProvider).asData?.value.playlists;
    final svc = ref.read(subsonicServiceProvider);
    final me = ref.watch(settingsProvider.select((s) => s.username));
    final mine = [for (final e in list ?? const <PlaylistDownloads>[]) if (e.playlist.isOwnedBy(me)) e];
    final shared = [for (final e in list ?? const <PlaylistDownloads>[]) if (!e.playlist.isOwnedBy(me)) e];
    return LargeTitlePage(
      title: 'Downloaded Playlists',
      slivers: [
        if (list == null)
          const SliverToBoxAdapter(child: LoadingState())
        else if (list.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: MessageState(
              icon: NaviGlyph.playlist,
              title: 'No playlists with downloads',
              message: 'Playlists show here once one of their songs is downloaded and the app has seen the playlist online.',
            ),
          )
        else ...[
          // Yours first; other people's (an admin sees everyone's) under their own header.
          for (final (i, part) in [mine, shared].indexed)
            if (part.isNotEmpty) ...[
              if (i == 1) const SliverToBoxAdapter(child: SectionHeader(title: 'Shared with you')),
              SliverList.builder(
                itemCount: part.length,
                itemBuilder: (context, i) {
                  final e = part[i];
                  final p = e.playlist;
                  final art = (p.coverArt ?? '').isEmpty ? null : svc.getCoverArtUrl(p.coverArt);
                  return CollectionRow(
                    key: ValueKey('dl-playlist-${p.id}'),
                    title: p.name,
                    subtitle: e.downloaded == e.total ? _count(e.total, 'song', 'songs') : '${e.downloaded} of ${e.total} songs downloaded',
                    leading: CoverArt(url: art, size: 56, radius: Radii.cover, placeholderIcon: NaviGlyph.playlist),
                    onTap: () => navigateInApp(context, PlaylistDetailsScreen(playlist: p)),
                  );
                },
              ),
            ],
        ],
      ],
    );
  }
}

/// Albums made from downloaded songs.
class DownloadedAlbumsPage extends ConsumerWidget {
  const DownloadedAlbumsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(downloadedLibraryProvider).asData?.value.albums;
    final svc = ref.read(subsonicServiceProvider);
    return LargeTitlePage(
      title: 'Downloaded Albums',
      slivers: [
        if (list == null)
          const SliverToBoxAdapter(child: LoadingState())
        else
          SliverList.builder(
            itemCount: list.length,
            itemBuilder: (context, i) {
              final a = list[i];
              return CollectionRow(
                key: ValueKey('dl-album-${a.album.id}-$i'),
                title: a.title,
                subtitle: '${a.artist} · ${_count(a.songs.length, 'song', 'songs')}',
                leading: CoverArt(url: svc.getCoverArtUrl(a.coverArt), size: 56, radius: Radii.cover, placeholderIcon: NaviGlyph.stack),
                onTap: () => navigateInApp(context, DownloadedSongsPage(title: a.title, subtitle: a.artist, songs: a.songs)),
              );
            },
          ),
      ],
    );
  }
}

/// Artists with downloaded songs.
class DownloadedArtistsPage extends ConsumerWidget {
  const DownloadedArtistsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(downloadedLibraryProvider).asData?.value.artists;
    return LargeTitlePage(
      title: 'Downloaded Artists',
      slivers: [
        if (list == null)
          const SliverToBoxAdapter(child: LoadingState())
        else
          SliverList.builder(
            itemCount: list.length,
            itemBuilder: (context, i) {
              final a = list[i];
              return CollectionRow(
                key: ValueKey('dl-artist-$i'),
                title: a.name,
                subtitle: '${_count(a.albumCount, 'album', 'albums')} · ${_count(a.songs.length, 'song', 'songs')}',
                leading: const GlyphTile(NaviGlyph.mic),
                onTap: () => navigateInApp(context, DownloadedSongsPage(title: a.name, songs: a.songs)),
              );
            },
          ),
      ],
    );
  }
}

/// A plain list of downloaded songs with Play and Shuffle: one album's or
/// one artist's music on this device.
class DownloadedSongsPage extends ConsumerWidget {
  final String title;
  final String? subtitle;
  final List<Song> songs;
  const DownloadedSongsPage({super.key, required this.title, this.subtitle, required this.songs});

  void _play(WidgetRef ref, {int index = 0, bool shuffle = false}) {
    final n = ref.read(playerProvider.notifier);
    shuffle
        ? n.playPlaylist(songs, shuffle: true, playlistName: title)
        : n.setQueue(songs, index, playlistName: title, unshuffledSongs: songs);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    return LargeTitlePage(
      title: title,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pageGutter(context), 0, pageGutter(context), Space.md),
          sliver: SliverToBoxAdapter(
            child: Column(
              children: [
                if (subtitle != null) ...[
                  Text(subtitle!, style: t.subheadline.copyWith(color: t.textMuted)),
                  const SizedBox(height: Space.sm),
                ],
                PlayShuffleButtons(
                  onPlay: songs.isEmpty ? null : () => _play(ref),
                  onShuffle: songs.isEmpty ? null : () => _play(ref, shuffle: true),
                ),
              ],
            ),
          ),
        ),
        SliverFixedExtentList(
          itemExtent: SongTile.extent,
          delegate: SliverChildBuilderDelegate(
            (context, i) => SwipeActions.queue(
              rowKey: ValueKey('dl_song_${songs[i].id}'),
              context: context,
              onPlayNext: () => queueSongs(context, ref, [songs[i]], next: true),
              onPlayLast: () => queueSongs(context, ref, [songs[i]], next: false),
              child: SongTile(song: songs[i], onTap: () => _play(ref, index: i)),
            ),
            childCount: songs.length,
          ),
        ),
      ],
    );
  }
}
