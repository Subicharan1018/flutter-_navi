import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/models/album.dart';
import 'package:navivibe/models/artist.dart';
import 'package:navivibe/models/library_sort.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/utils/library_sorting.dart';

Song _s(String id, {String? title, String artist = '', String album = '', int year = 0, int plays = 0, int duration = 0, DateTime? created, DateTime? played}) =>
    Song(
      id: id,
      title: title ?? id,
      artist: artist,
      album: album,
      duration: duration,
      coverArt: '',
      track: 0,
      year: year,
      playCount: plays,
      created: created,
      lastPlayed: played,
    );

Album _a(String id, {String? name, String artist = '', int year = 0, int plays = 0, DateTime? created, DateTime? played}) => Album(
      id: id,
      name: name ?? id,
      artist: artist,
      coverArt: '',
      songCount: 1,
      duration: 0,
      year: year,
      playCount: plays,
      created: created,
      lastPlayed: played,
    );

Playlist _p(String id, {int songs = 0, int duration = 0, DateTime? created, DateTime? changed}) =>
    Playlist(id: id, name: id, comment: '', songCount: songs, duration: duration, created: created, changed: changed);

LibrarySortPreference _pref(LibrarySortField f, [LibrarySortDirection? d]) =>
    LibrarySortPreference(field: f, direction: d ?? f.firstDirection);

List<String> _ids(List<dynamic> xs) => [for (final x in xs) (x as dynamic).id as String];

void main() {
  final d1 = DateTime(2024, 1, 1), d2 = DateTime(2025, 1, 1), d3 = DateTime(2026, 1, 1);

  group('sortSongs', () {
    final songs = [
      _s('c', artist: 'Bee', album: 'Zed', year: 2001, plays: 5, duration: 300, created: d2, played: d1),
      _s('a', artist: 'Ant', album: 'Mid', year: 1999, plays: 9, duration: 100, created: d3),
      _s('b', artist: 'Ant', album: 'Alp', year: 2020, plays: 0, duration: 200, played: d3),
    ];

    test('playlist order keeps the order given, and reverses it', () {
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.playlistOrder))), ['c', 'a', 'b']);
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.playlistOrder, LibrarySortDirection.desc))), ['b', 'a', 'c']);
    });

    test('artist ties fall back to the title', () {
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.artistName))), ['a', 'b', 'c']);
    });

    test('album, year, length and plays', () {
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.album))), ['b', 'a', 'c']);
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.year))), ['b', 'c', 'a']);
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.duration))), ['a', 'b', 'c']);
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.playCount))), ['a', 'c', 'b']);
    });

    test('songs with no date go last in either direction', () {
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.recentlyAdded))), ['a', 'c', 'b']);
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.recentlyAdded, LibrarySortDirection.asc))), ['c', 'a', 'b']);
      expect(_ids(sortSongs(songs, _pref(LibrarySortField.recentlyPlayed))), ['b', 'c', 'a']);
    });
  });

  group('sortAlbums', () {
    final albums = [
      _a('x', name: 'Blue', artist: 'Joni', year: 1971, plays: 3, created: d1, played: d2),
      _a('y', name: 'Alpha', artist: 'Ana', year: 2020, plays: 10, created: d3),
      _a('z', name: 'Court', artist: 'Joni', year: 1974, plays: 0, created: d2, played: d3),
    ];
    test('by name, artist then name, year, date added, last played, plays', () {
      expect(_ids(sortAlbums(albums, _pref(LibrarySortField.name))), ['y', 'x', 'z']);
      expect(_ids(sortAlbums(albums, _pref(LibrarySortField.artistName))), ['y', 'x', 'z']);
      expect(_ids(sortAlbums(albums, _pref(LibrarySortField.year))), ['y', 'z', 'x']);
      expect(_ids(sortAlbums(albums, _pref(LibrarySortField.recentlyAdded))), ['y', 'z', 'x']);
      expect(_ids(sortAlbums(albums, _pref(LibrarySortField.recentlyPlayed))), ['z', 'x', 'y']);
      expect(_ids(sortAlbums(albums, _pref(LibrarySortField.playCount))), ['y', 'x', 'z']);
    });
  });

  group('sortPlaylists', () {
    final lists = [
      _p('b', songs: 3, duration: 900, created: d2, changed: d3),
      _p('a', songs: 10, duration: 100, created: d3, changed: d1),
      _p('c', songs: 1, duration: 500),
    ];
    test('by name, made, changed, songs and length', () {
      expect(_ids(sortPlaylists(lists, _pref(LibrarySortField.name))), ['a', 'b', 'c']);
      expect(_ids(sortPlaylists(lists, _pref(LibrarySortField.recentlyAdded))), ['a', 'b', 'c']);
      expect(_ids(sortPlaylists(lists, _pref(LibrarySortField.updated))), ['b', 'a', 'c']);
      expect(_ids(sortPlaylists(lists, _pref(LibrarySortField.songCount))), ['a', 'b', 'c']);
      expect(_ids(sortPlaylists(lists, _pref(LibrarySortField.duration))), ['a', 'c', 'b']);
      expect(_ids(sortPlaylists(lists, _pref(LibrarySortField.name, LibrarySortDirection.desc))), ['c', 'b', 'a']);
    });
  });

  group('sortArtists', () {
    const artists = [Artist(id: 'b', name: 'beta', albumCount: 2), Artist(id: 'a', name: 'Alpha', albumCount: 5), Artist(id: 'c', name: 'Gamma', albumCount: 2)];
    test('by name or number of albums', () {
      expect(_ids(sortArtists(artists, _pref(LibrarySortField.name))), ['a', 'b', 'c']);
      expect(_ids(sortArtists(artists, _pref(LibrarySortField.songCount))), ['a', 'b', 'c']);
      expect(_ids(sortArtists(artists, _pref(LibrarySortField.songCount, LibrarySortDirection.asc))), ['b', 'c', 'a']);
    });
  });
}
