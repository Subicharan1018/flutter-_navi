import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/offline/logic/offline_library.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/song.dart';

Song _s(String id, {String album = 'A', String albumId = 'al1', String artist = 'X', int track = 1, String cover = ''}) => Song(
      id: id,
      title: 'Song $id',
      artist: artist,
      album: album,
      albumId: albumId,
      coverArt: cover,
      duration: 180,
      track: track,
      year: 2024,
    );

Playlist _p(String id, {int count = 3, String? owner = 'me'}) =>
    Playlist(id: id, name: 'List $id', comment: '', songCount: count, duration: 600, coverArt: 'c$id', owner: owner);

void main() {
  group('saved playlists', () {
    test('a playlist survives the round trip through JSON', () {
      final p = _p('1');
      final back = Playlist.fromJson(p.toJson());
      expect(back, p);
      expect(back.owner, 'me');
    });

    test('are kept per account, and another account reads nothing', () {
      final raw = encodeSavedPlaylists('server-a|me', [_p('1'), _p('2')]);
      expect(decodeSavedPlaylists(raw, 'server-a|me')!.map((p) => p.id), ['1', '2']);
      expect(decodeSavedPlaylists(raw, 'server-b|me'), isNull);
      expect(decodeSavedPlaylists(null, 'server-a|me'), isNull);
      expect(decodeSavedPlaylists('not json', 'server-a|me'), isNull);
    });
  });

  group('playlists with downloads', () {
    test('counts the downloaded songs of each playlist and leaves out the empty ones', () {
      final out = playlistsWithDownloads(
        [_p('1'), _p('2'), _p('3')],
        songsOf: {
          '1': [_s('a'), _s('b'), _s('c')],
          '2': [_s('d')],
          // '3' was never fetched: nothing known, so it is left out.
        },
        downloaded: {'a', 'c'},
      );
      expect(out.map((e) => e.playlist.id), ['1']);
      expect(out.single.downloaded, 2);
      expect(out.single.total, 3);
    });

    test('fetches only playlists it has no songs for, or whose song count changed', () {
      final ids = playlistsToFetch([_p('1', count: 3), _p('2', count: 5), _p('3')], cachedCounts: {'1': 3, '2': 4});
      expect(ids, ['2', '3']);
    });
  });

  group('downloaded albums and artists', () {
    final songs = [
      _s('1', album: 'Beta', albumId: 'b', artist: 'Zed', track: 2, cover: 'cb'),
      _s('2', album: 'Alpha', albumId: 'a', artist: 'Amy', track: 1, cover: 'ca'),
      _s('3', album: 'Beta', albumId: 'b', artist: 'Zed', track: 1, cover: 'cb'),
      _s('4', album: 'Loose', albumId: '', artist: 'Amy', track: 1),
    ];

    test('albums are grouped by id, in name order, songs in track order', () {
      final albums = downloadedAlbums(songs);
      expect(albums.map((a) => a.title), ['Alpha', 'Beta', 'Loose']);
      final beta = albums[1];
      expect(beta.songs.map((s) => s.id), ['3', '1']);
      expect(beta.artist, 'Zed');
      expect(beta.coverArt, 'cb');
      expect(beta.album.id, 'b');
      expect(beta.album.songCount, 2);
    });

    test('artists are grouped by name, in name order', () {
      final artists = downloadedArtists(songs);
      expect(artists.map((a) => a.name), ['Amy', 'Zed']);
      expect(artists.first.songs.length, 2);
      expect(artists.first.albumCount, 2);
    });
  });

  test('the offline line says how many songs are on this device', () {
    expect(offlineShowingLine(shown: 4, total: 20), 'Showing 4 of 20 songs, the ones on this device');
    expect(offlineShowingLine(shown: 1, total: 2), 'Showing 1 of 2 songs, the ones on this device');
    expect(offlineShowingLine(shown: 3, total: 3), isNull);
  });
}
