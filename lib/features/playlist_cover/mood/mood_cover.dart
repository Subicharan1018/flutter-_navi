import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/playlist.dart';
import '../../../providers/catalog_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../moods/logic/mood_overrides_provider.dart';
import 'cover_style.dart';
import 'mood_cover_painter.dart';
import 'mood_palette.dart';
import 'playlist_mood.dart';

/// Below this size the name is never printed on a cover: it would not read.
const moodCoverNameMinSize = 120.0;

/// Which song list a cover was drawn from. A playlist whose songs changed
/// (another count or length) is read again; a rename keeps its cover.
typedef PlaylistCoverKey = ({String id, int songs, int seconds});

PlaylistCoverKey playlistCoverKey(Playlist p) => (id: p.id, songs: p.songCount, seconds: p.duration);

/// The song ids of a playlist in play order. Kept for the session (the
/// service caches the list too); a failed fetch is tried again next time.
final playlistCoverSongIdsProvider = FutureProvider.family<List<String>, PlaylistCoverKey>((ref, key) async {
  final link = ref.keepAlive();
  try {
    final songs = await ref.watch(subsonicServiceProvider).getPlaylistSongs(key.id);
    return [for (final s in songs) s.id];
  } catch (_) {
    link.close();
    return const [];
  }
});

/// The mood of a playlist, from the Smart Shuffle labels of its songs and
/// your "Not this mood" marks. No mood (a neutral cover) while the songs load
/// or when too few are labelled.
final playlistMoodProvider = Provider.family<PlaylistMood, PlaylistCoverKey>((ref, key) {
  final ids = ref.watch(playlistCoverSongIdsProvider(key)).asData?.value;
  if (ids == null || ids.isEmpty) return PlaylistMood.none;
  final catalog = ref.watch(catalogProvider.select((d) => d.asData?.value.songs));
  if (catalog == null) return PlaylistMood.none;
  return summarisePlaylistMood(songIds: ids, catalog: catalog, notThese: ref.watch(moodOverridesProvider));
});

/// NaviVibe's generated cover for a playlist with no picture of its own:
/// the mood of its songs, in the style chosen in Edit Playlist (energy wave
/// unless changed). The name is printed only when [showName] asks for it. Static, so it
/// is the same under reduced motion and on TV.
class MoodCover extends ConsumerWidget {
  final Playlist playlist;
  final double size;
  final double radius;

  /// Draw this style instead of the playlist's own (the Edit Playlist picker).
  final PlaylistCoverStyle? style;

  /// Print the playlist name on the cover. Only where the cover stands alone
  /// (the playlist page header, the Edit Playlist preview); tiles and rows
  /// already print the name beside or under it.
  final bool showName;

  const MoodCover({
    super.key,
    required this.playlist,
    required this.size,
    this.radius = 0,
    this.style,
    this.showName = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mood = ref.watch(playlistMoodProvider(playlistCoverKey(playlist)));
    final PlaylistCoverStyle chosen = style ?? ref.watch(playlistCoverStyleProvider(playlist.id));
    final palette = MoodPalette.of(mood, seed: playlist.id);
    final named = showName && size >= moodCoverNameMinSize && playlist.name.trim().isNotEmpty;
    final scrim = palette.ink.computeLuminance() > .5 ? Colors.black : Colors.white;

    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: MoodCoverPainter(mood: mood, palette: palette, style: chosen, seed: playlist.id)),
                if (named) ...[
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: size * .45,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [scrim.withValues(alpha: 0), scrim.withValues(alpha: .45)],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: size * .07,
                    right: size * .07,
                    bottom: size * .07,
                    child: Text(
                      playlist.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: (size * .075).clamp(14.0, 30.0),
                        fontWeight: FontWeight.w800,
                        height: 1.1,
                        letterSpacing: -.3,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
