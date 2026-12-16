import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/hive_boxes.dart';
import '../../../models/download_state.dart';
import '../../../models/playlist.dart';
import '../../../models/song.dart';
import '../../../providers/download_provider.dart';
import '../../../providers/library_provider.dart' show playlistsProvider;
import '../../../providers/settings_provider.dart';
import '../../../services/playlist_cache_service.dart';
import '../../../services/subsonic_service.dart';
import '../../../utils/platform_utils.dart';
import 'offline_library.dart';

/// Hive key for the playlist list kept on the device.
const kSavedPlaylists = 'offline_playlists_v1';

/// Which account a kept list belongs to: the server and the user name.
final offlineAccountProvider = Provider<String>((ref) =>
    ref.watch(settingsProvider.select((s) => '${s.serverUrl}|${s.username}')));

/// The playlist list from the last time the server answered.
class SavedPlaylistsStore {
  const SavedPlaylistsStore();

  List<Playlist>? read(String account) {
    try {
      return decodeSavedPlaylists(HiveBoxes.prefs.get(kSavedPlaylists), account);
    } catch (_) {
      return null; // the box isn't open (some tests), or can't be read
    }
  }

  void write(String account, List<Playlist> playlists) {
    try {
      HiveBoxes.prefs.put(kSavedPlaylists, encodeSavedPlaylists(account, playlists));
    } catch (_) {}
  }
}

final savedPlaylistsStoreProvider = Provider<SavedPlaylistsStore>((ref) => const SavedPlaylistsStore());

/// Bumps after playlist songs were fetched to keep, so the Downloaded view
/// can count the playlists it now knows.
final keptPlaylistSongs = ValueNotifier<int>(0);

bool _keeping = false;

/// While online, fetch and keep the songs of playlists the device has none
/// for (or whose song count changed), so a playlist holding a downloaded song
/// opens offline. Only where songs can be downloaded, only once there is a
/// download, one playlist at a time; stops at the first failure.
Future<void> keepPlaylistSongs({
  required SubsonicService service,
  required PlaylistCacheService cache,
  required int downloadedCount,
  required List<Playlist> playlists,
}) async {
  if (_keeping || downloadedCount == 0 || !PlatformUtils.supportsOfflineFiles) return;
  _keeping = true;
  try {
    final ids = playlistsToFetch(playlists, cachedCounts: await cache.cachedCounts());
    for (final id in ids) {
      await service.getPlaylistSongs(id, forceRefresh: true);
    }
    if (ids.isNotEmpty) keptPlaylistSongs.value++;
  } catch (e) {
    debugPrint('[Offline] keeping playlist songs stopped: $e');
  } finally {
    _keeping = false;
  }
}

/// Everything downloaded to this device, grouped as Apple Music's Downloaded
/// view groups it.
class DownloadedLibrary {
  final List<PlaylistDownloads> playlists;
  final List<DownloadedAlbum> albums;
  final List<DownloadedArtist> artists;
  final List<Song> songs;
  const DownloadedLibrary({required this.playlists, required this.albums, required this.artists, required this.songs});
  static const empty = DownloadedLibrary(playlists: [], albums: [], artists: [], songs: []);
}

final _keptRevisionProvider = Provider<int>((ref) {
  void listener() => ref.invalidateSelf();
  keptPlaylistSongs.addListener(listener);
  ref.onDispose(() => keptPlaylistSongs.removeListener(listener));
  return keptPlaylistSongs.value;
});

final downloadedLibraryProvider = FutureProvider.autoDispose<DownloadedLibrary>((ref) async {
  // Rebuilt when a download finishes or is removed, and when playlist songs
  // were kept.
  ref.watch(downloadStateProvider.select((m) => m.values.where((s) => s.status == SongDownloadStatus.downloaded).length));
  ref.watch(_keptRevisionProvider);
  final songs = await ref.read(offlineServiceProvider).getDownloadedSongsMetadata();
  if (songs.isEmpty) return DownloadedLibrary.empty;
  List<Playlist> playlists;
  try {
    // The server's list when it answers, else the kept one.
    playlists = await ref.watch(playlistsProvider.future);
  } catch (_) {
    playlists = const [];
  }
  final songsOf = await ref.read(playlistCacheServiceProvider).songsOf([for (final p in playlists) p.id]);
  return DownloadedLibrary(
    playlists: playlistsWithDownloads(playlists, songsOf: songsOf, downloaded: {for (final s in songs) s.id}),
    albums: downloadedAlbums(songs),
    artists: downloadedArtists(songs),
    songs: songs,
  );
});

/// How many songs are queued or downloading now.
final downloadingCountProvider = Provider.autoDispose<int>((ref) => ref.watch(downloadStateProvider.select((m) => m.values
    .where((s) => s.status == SongDownloadStatus.queued || s.status == SongDownloadStatus.downloading)
    .length)));
