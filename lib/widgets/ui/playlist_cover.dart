import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../features/playlist_cover/mood/mood_cover.dart';
import '../../features/playlist_cover/playlist_image_providers.dart';
import '../../models/playlist.dart';
import '../../providers/settings_provider.dart';
import '../art/navi_icons.dart';
import 'mosaic_art.dart';

/// A playlist's artwork: the picture you gave it when it has one (an upload,
/// or a picture set in the playlist file), otherwise NaviVibe's mood cover,
/// drawn from the mood of its songs in the style chosen in Edit Playlist.
///
/// Navidrome gives every playlist a cover id, even when that id only stands
/// for a grid of song covers, so the id alone never decides: the server's own
/// playlist list says which have a picture of their own.
///
/// Inside a desktop shelf it takes the shelf's tile size ([ShelfSize]); [size] is
/// used everywhere else.
class PlaylistCover extends ConsumerWidget {
  final Playlist playlist;
  final double size;
  final double radius;

  /// Kept for callers: the mood cover reads at every size, so a small
  /// thumbnail needs nothing different.
  final bool compact;

  /// Print the name on a generated cover (the playlist page header only).
  final bool showName;
  const PlaylistCover({
    super.key,
    required this.playlist,
    required this.size,
    this.radius = Radii.cover,
    this.compact = false,
    this.showName = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ShelfSize.of(context) ?? size;
    if (ref.watch(playlistHasOwnImageProvider(playlist.id))) {
      final id = (playlist.coverArt ?? '').isNotEmpty ? playlist.coverArt! : 'pl-${playlist.id}';
      return MosaicArt(
        urls: [ref.read(subsonicServiceProvider).getCoverArtUrl(id)],
        size: s,
        radius: radius,
        placeholderIcon: NaviGlyph.playlist,
      );
    }
    return MoodCover(playlist: playlist, size: s, radius: radius, showName: showName);
  }
}
