import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/keep_fresh.dart' show keepFreshFor;
import '../../models/artist.dart';
import '../../models/library_sort.dart';
import '../../providers/library_provider.dart';
import '../../utils/library_sorting.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/app_scaffold.dart' show navigateInApp;
import '../../widgets/art/navi_icons.dart';
import '../../providers/pins_provider.dart';
import '../../widgets/collection_actions.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/ui/large_title_page.dart';
import '../../widgets/ui/media.dart';
import '../../widgets/ui/states.dart';
import '../artist_screen.dart';
import 'sort_menu.dart';

/// Every artist on the server, alphabetical (the page sorts it as chosen).
final libraryArtistsProvider = FutureProvider.autoDispose<List<Artist>>((ref) async {
  final index = await ref.watch(artistIndexProvider.future);
  // An old index shows at once and is fetched again behind it.
  if (DateTime.now().difference(index.at) >= keepFreshFor) {
    Future.microtask(() {
      if (ref.mounted) ref.invalidate(artistIndexProvider);
    });
  }
  return [for (final m in index.artists) Artist.fromJson(m)]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
});

/// Library › Artists: round portraits in a list, as in Apple Music.
class ArtistsPage extends ConsumerWidget {
  const ArtistsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pref = ref.watch(librarySortProvider.select((m) => m[LibraryFilter.artists] ?? const LibrarySortPreference()));
    final artists = ref.watch(libraryArtistsProvider).whenData((list) => sortArtists(list, pref));
    final svc = ref.read(subsonicServiceProvider);
    return LargeTitlePage(
      title: 'Artists',
      trailing: const SortButton(
        section: LibraryFilter.artists,
        fields: [LibrarySortField.name, LibrarySortField.songCount],
        labels: {LibrarySortField.name: 'Name', LibrarySortField.songCount: 'Number of Albums'},
      ),
      onRefresh: () async => ref.invalidate(artistIndexProvider),
      slivers: artists.when(
        loading: () => const [SliverFillRemaining(hasScrollBody: false, child: LoadingState())],
        error: (_, _) => [
          SliverFillRemaining(
            hasScrollBody: false,
            child: MessageState.error(
              title: 'Couldn’t load artists',
              onRetry: () => ref.invalidate(artistIndexProvider),
            ),
          ),
        ],
        data: (list) => list.isEmpty
            ? const [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: MessageState(
                    icon: NaviGlyph.mic,
                    title: 'No artists yet',
                    message: 'Artists on your server appear here.',
                  ),
                ),
              ]
            : [
                SliverFixedExtentList(
                  itemExtent: 62,
                  delegate: SliverChildBuilderDelegate(
                    (context, i) {
                      final a = list[i];
                      return CollectionRow(
                        title: a.name,
                        subtitle: a.albumCount == 0 ? null : (a.albumCount == 1 ? '1 album' : '${a.albumCount} albums'),
                        leading: CoverArt(
                          url: svc.getCoverArtUrl(a.coverArtId),
                          size: 46,
                          circular: true,
                          placeholderIcon: NaviGlyph.person,
                        ),
                        showSeparator: i < list.length - 1,
                        onTap: () => navigateInApp(context, ArtistScreen(artistId: a.id, name: a.name)),
                        onLongPress: () => showCollectionActions(
                          context,
                          title: a.name,
                          subtitle: a.albumCount == 1 ? '1 album' : '${a.albumCount} albums',
                          artUrl: svc.getCoverArtUrl(a.coverArtId),
                          placeholderIcon: NaviGlyph.person,
                          loadSongs: () async {
                            final albums = await svc.getArtistAlbums(a.id);
                            final lists = await Future.wait(albums.map((al) => svc.getAlbum(al.id)));
                            return [for (final l in lists) ...l];
                          },
                          pin: Pin.artist(a.id, a.name),
                        ),
                      );
                    },
                    childCount: list.length,
                  ),
                ),
              ],
      ),
    );
  }
}
