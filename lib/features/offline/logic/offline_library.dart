import 'dart:convert';

import '../../../models/album.dart';
import '../../../models/playlist.dart';
import '../../../models/song.dart';

// What the app can show from this device alone: the playlist list kept from
// the last time the server answered, and the downloaded songs grouped into
// playlists, albums and artists, as Apple Music's Downloaded view does.

/// The playlist list, kept for one account (server and user name), so a
/// list from another server never shows.
String encodeSavedPlaylists(String account, List<Playlist> playlists) =>
    jsonEncode({'account': account, 'playlists': [for (final p in playlists) p.toJson()]});

/// The kept list for [account], or null when there is none for it.
List<Playlist>? decodeSavedPlaylists(Object? raw, String account) {
  if (raw is! String) return null;
  try {
    final map = jsonDecode(raw);
    if (map is! Map || map['account'] != account) return null;
    final list = map['playlists'];
    if (list is! List) return null;
    return [for (final e in list) if (e is Map) Playlist.fromJson(Map<String, dynamic>.from(e))];
  } catch (_) {
    return null;
  }
}

/// One playlist and how many of its songs are on this device.
class PlaylistDownloads {
  final Playlist playlist;
  final int downloaded;
  final int total;
  const PlaylistDownloads(this.playlist, this.downloaded, this.total);
}

/// The playlists holding at least one downloaded song, in the order given.
/// A playlist whose songs were never fetched is left out: nothing is known.
List<PlaylistDownloads> playlistsWithDownloads(
  List<Playlist> playlists, {
  required Map<String, List<Song>> songsOf,
  required Set<String> downloaded,
}) {
  final out = <PlaylistDownloads>[];
  for (final p in playlists) {
    final songs = songsOf[p.id];
    if (songs == null) continue;
    final n = songs.where((s) => downloaded.contains(s.id)).length;
    if (n > 0) out.add(PlaylistDownloads(p, n, songs.length));
  }
  return out;
}

/// The playlists whose songs to fetch while online, so they open offline:
/// those with none kept, or whose song count changed since.
List<String> playlistsToFetch(List<Playlist> playlists, {required Map<String, int> cachedCounts}) => [
      for (final p in playlists)
        if (cachedCounts[p.id] != p.songCount) p.id,
    ];

/// An album made from the downloaded songs that belong to it.
class DownloadedAlbum {
  final Album album;
  final List<Song> songs;
  const DownloadedAlbum(this.album, this.songs);
  String get title => album.name;
  String get artist => album.artist;
  String get coverArt => album.coverArt;
}

/// Downloaded songs grouped by album (by id, else by name and artist), in
/// name order, each album's songs in track order.
List<DownloadedAlbum> downloadedAlbums(List<Song> songs) {
  final groups = <String, List<Song>>{};
  for (final s in songs) {
    final key = s.albumId.isNotEmpty ? 'id:${s.albumId}' : 'name:${s.album}\u0000${s.artist}';
    (groups[key] ??= []).add(s);
  }
  final out = [
    for (final g in groups.values)
      () {
        final list = [...g]..sort((a, b) => a.track.compareTo(b.track));
        final first = list.first;
        final cover = list.map((s) => s.coverArt).firstWhere((c) => c.isNotEmpty, orElse: () => '');
        return DownloadedAlbum(
          Album(
            id: first.albumId,
            name: first.album,
            artist: first.artist,
            artistId: first.artistId,
            coverArt: cover.isNotEmpty ? cover : first.albumId,
            songCount: list.length,
            duration: list.fold(0, (t, s) => t + s.duration),
            year: first.year,
          ),
          list,
        );
      }(),
  ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  return out;
}

/// An artist and their downloaded songs.
class DownloadedArtist {
  final String name;
  final List<Song> songs;
  const DownloadedArtist(this.name, this.songs);
  int get albumCount => songs.map((s) => s.albumId.isNotEmpty ? s.albumId : s.album).toSet().length;
}

/// Downloaded songs grouped by artist name, in name order.
List<DownloadedArtist> downloadedArtists(List<Song> songs) {
  final groups = <String, List<Song>>{};
  for (final s in songs) {
    (groups[s.artist] ??= []).add(s);
  }
  return [for (final e in groups.entries) DownloadedArtist(e.key, e.value)]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// The line over a playlist or album that offline shows only its downloaded
/// songs; null when every song is on this device.
String? offlineShowingLine({required int shown, required int total}) =>
    shown >= total ? null : 'Showing $shown of $total songs, the ones on this device';
