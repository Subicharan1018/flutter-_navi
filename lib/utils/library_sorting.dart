import 'package:collection/collection.dart' show mergeSort;

import '../models/album.dart';
import '../models/artist.dart';
import '../models/library_sort.dart';
import '../models/playlist.dart';
import '../models/song.dart';

// =============================================================================
// Library sorting: one place that orders songs, albums, playlists and artists
// by a [LibrarySortPreference]. Pure functions, safe in isolates and tests.
//
// - Ties fall back to the name, A to Z, whatever the direction.
// - Something with no date (the server didn't say) goes last either way.
// - The sort is stable, so the playlist's own order is kept among equals.
// =============================================================================

/// A key to sort by: a string, a number, a date, or null ("unknown", last).
typedef _Key<T> = Comparable<Object>? Function(T item);

List<T> _sortBy<T>(
  List<T> items,
  LibrarySortPreference pref, {
  required _Key<T> key,
  required String Function(T item) name,
}) {
  final desc = pref.direction == LibrarySortDirection.desc;
  int cmp(T a, T b) {
    final ka = key(a), kb = key(b);
    if (ka == null || kb == null) {
      if (ka != null) return -1;
      if (kb != null) return 1;
    } else {
      final c = ka.compareTo(kb);
      if (c != 0) return desc ? -c : c;
    }
    return name(a).toLowerCase().compareTo(name(b).toLowerCase());
  }

  final out = [...items];
  mergeSort(out, compare: cmp);
  return out;
}

String _lower(String s) => s.toLowerCase();

/// [songs] in the order [pref] asks for. [LibrarySortField.playlistOrder]
/// keeps the order given (or reverses it).
List<Song> sortSongs(List<Song> songs, LibrarySortPreference pref) {
  if (pref.field == LibrarySortField.playlistOrder) {
    return pref.direction == LibrarySortDirection.asc ? [...songs] : songs.reversed.toList();
  }
  return _sortBy<Song>(
    songs,
    pref,
    name: (s) => s.title,
    key: (s) => switch (pref.field) {
      LibrarySortField.name => _lower(s.title),
      LibrarySortField.artistName => _lower(s.artist),
      LibrarySortField.album => _lower(s.album),
      LibrarySortField.year => s.year > 0 ? s.year : null,
      LibrarySortField.duration => s.duration,
      LibrarySortField.playCount || LibrarySortField.songCount => s.playCount,
      LibrarySortField.recentlyAdded || LibrarySortField.updated => s.created,
      LibrarySortField.recentlyPlayed => s.lastPlayed,
      LibrarySortField.playlistOrder => null,
    },
  );
}

/// [albums] in the order [pref] asks for.
List<Album> sortAlbums(List<Album> albums, LibrarySortPreference pref) {
  if (pref.field == LibrarySortField.playlistOrder) return [...albums];
  return _sortBy<Album>(
    albums,
    pref,
    name: (a) => a.name,
    key: (a) => switch (pref.field) {
      LibrarySortField.name || LibrarySortField.album => _lower(a.name),
      LibrarySortField.artistName => _lower(a.artist),
      LibrarySortField.year => a.year > 0 ? a.year : null,
      LibrarySortField.duration => a.duration,
      LibrarySortField.songCount => a.songCount,
      LibrarySortField.playCount => a.playCount,
      LibrarySortField.recentlyAdded || LibrarySortField.updated => a.created,
      LibrarySortField.recentlyPlayed => a.lastPlayed,
      LibrarySortField.playlistOrder => null,
    },
  );
}

/// [playlists] in the order [pref] asks for.
List<Playlist> sortPlaylists(List<Playlist> playlists, LibrarySortPreference pref) {
  if (pref.field == LibrarySortField.playlistOrder) return [...playlists];
  return _sortBy<Playlist>(
    playlists,
    pref,
    name: (p) => p.name,
    key: (p) => switch (pref.field) {
      LibrarySortField.recentlyAdded => p.created,
      LibrarySortField.updated || LibrarySortField.recentlyPlayed => p.changed,
      LibrarySortField.songCount || LibrarySortField.playCount => p.songCount,
      LibrarySortField.duration => p.duration,
      _ => _lower(p.name),
    },
  );
}

/// [artists] by name, or by how many albums each has
/// ([LibrarySortField.songCount] stands for "how many").
List<Artist> sortArtists(List<Artist> artists, LibrarySortPreference pref) {
  return _sortBy<Artist>(
    artists,
    pref,
    name: (a) => a.name,
    key: (a) => switch (pref.field) {
      LibrarySortField.songCount || LibrarySortField.playCount => a.albumCount,
      _ => _lower(a.name),
    },
  );
}
