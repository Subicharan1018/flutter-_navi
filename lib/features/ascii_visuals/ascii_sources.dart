import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../lyrics/controllers/lyrics_controller.dart';
import '../../models/song.dart';
import '../../player/artwork.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart' show subsonicServiceProvider;
import '../local_library/logic/local_library_providers.dart' show localIndexRevisionProvider;
import '../local_library/logic/local_models.dart' show isLocalSongId;
import 'ascii_cover.dart';
import 'ascii_words.dart';

/// Pixels a side the characters are read from. Twice the finest grid, so
/// outlines have something to follow.
const int _coverPx = 160;

AsciiCover _read((Uint8List, int, String) cover) => AsciiCover.fromRgba(cover.$3, cover.$1, cover.$2);

/// The playing cover, ready for characters; a drawn record when the song has
/// none. Loaded only while an ASCII visual is watching. While the next song's
/// loads, `.value` still holds the last one, so the picture never blanks.
final asciiCoverProvider = FutureProvider.autoDispose<AsciiCover?>((ref) async {
  final song = ref.watch(playerProvider.select((s) => s.currentSong));
  if (song == null) return null;
  if (isLocalSongId(song.coverArt)) ref.watch(localIndexRevisionProvider);
  final key = coverCacheKey(song);
  final url = ref.read(subsonicServiceProvider).getCoverArtUrl(song.coverArt);
  return await ArtworkRepository.instance.readPixels(key, url, _coverPx, _read) ?? AsciiCover.record('$key/record');
});

/// [song]'s cover for characters from what is already on the device, or null.
/// The playing cover may still be landing in the cache, so it looks again
/// twice; it never asks the server for one.
Future<AsciiCover?> cachedAsciiCover(Ref ref, Song song) async {
  final key = coverCacheKey(song);
  final url = ref.read(subsonicServiceProvider).getCoverArtUrl(song.coverArt);
  for (final wait in const [0, 350, 900]) {
    if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
    final cover = await ArtworkRepository.instance.readPixels(key, url, _coverPx, _read, cachedOnly: true);
    if (cover != null) return cover;
  }
  return null;
}

final _lyricBlocksProvider = Provider.autoDispose<LyricBlocks>((ref) {
  final lyrics = ref.watch(lyricsControllerProvider.select((s) => s.status == LyricsStatus.synced ? s.lyrics : null));
  return LyricBlocks(lyrics?.lines ?? const []);
});

/// The words for the lyrics scene: the lines being sung, or the song's title
/// before the first line, in a break, and for songs with no timed lyrics.
final asciiWordsProvider = Provider.autoDispose<AsciiWords>((ref) {
  final title = ref.watch(playerProvider.select((s) => s.currentSong?.title)) ?? '';
  final line = ref.watch(lyricsControllerProvider.select((s) => s.activeLineIndex));
  return ref.watch(_lyricBlocksProvider).at(line, title: title);
});
