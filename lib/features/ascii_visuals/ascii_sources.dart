import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../lyrics/controllers/lyrics_controller.dart';
import '../../player/artwork.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart' show subsonicServiceProvider;
import '../local_library/logic/local_library_providers.dart' show localIndexRevisionProvider;
import '../local_library/logic/local_models.dart' show isLocalSongId;
import 'ascii_cover.dart';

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

/// The words for the lyrics scene: the line being sung, or the song's title
/// before the first line, in a break, and for songs with no timed lyrics.
final asciiWordsProvider = Provider.autoDispose<String>((ref) {
  final title = ref.watch(playerProvider.select((s) => s.currentSong?.title)) ?? '';
  final line = ref.watch(lyricsControllerProvider.select((s) {
    final lines = s.lyrics?.lines;
    if (s.status != LyricsStatus.synced || lines == null) return null;
    final i = s.activeLineIndex;
    return i < 0 || i >= lines.length ? null : lines[i].text;
  }));
  return wordsToShow(title: title, line: line);
});

String wordsToShow({required String title, String? line}) {
  final sung = line?.trim() ?? '';
  // "♪" and the like mark a break.
  if (sung.contains(RegExp(r'[\p{L}\p{N}]', unicode: true))) return sung;
  // "Song (From "Film")" is too long to build; the song's own name isn't.
  final short = title.replaceFirst(RegExp(r'\s*[(\[].*$'), '').trim();
  return short.isEmpty ? title.trim() : short;
}
