import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/database/app_database.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/providers/library_provider.dart' show samePlaylistLists;
import 'package:navivibe/services/playlist_cache_service.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/shuffle_payload.dart';

import '../helpers/test_utils.dart';

/// A pretend server: counts calls and serves one playlist whose songs and
/// "changed" stamp the test edits.
class _Server {
  int lists = 0, details = 0;
  bool down = false;
  String changed = '2024-01-01T00:00:00Z';
  List<String> ids = ['a', 'b'];

  http.Client get client => MockClient((r) async {
        if (down) throw const SocketException('no route');
        Map<String, dynamic> body;
        if (r.url.path.endsWith('getPlaylists.view')) {
          lists++;
          body = {
            'playlists': {
              'playlist': [
                {'id': 'p1', 'name': 'Road trip', 'songCount': ids.length, 'duration': ids.length * 180, 'changed': changed},
              ],
            },
          };
        } else {
          details++;
          body = {
            'playlist': {
              'id': 'p1',
              'name': 'Road trip',
              'songCount': ids.length,
              'duration': ids.length * 180,
              'changed': changed,
              'entry': [for (final id in ids) {'id': id, 'title': 't$id', 'artist': 'x', 'album': 'y', 'duration': 180}],
            },
          };
        }
        return http.Response(jsonEncode({'subsonic-response': {'status': 'ok', 'version': '1.16.1', ...body}}), 200);
      });
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late AppDatabase db;
  late PlaylistCacheService cache;
  late _Server server;
  late SubsonicService svc;

  setUp(() async {
    final dir = Directory.systemTemp.createTempSync('hive_pl_reval');
    Hive.init(dir.path);
    HiveBoxes.auth = await Hive.openBox('auth_pl_reval');
    HiveBoxes.prefs = await Hive.openBox('prefs_pl_reval');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    cache = PlaylistCacheService(db);
    server = _Server();
    svc = SubsonicService(
        serverUrl: 'https://navi.test', username: 'u', password: 'p', cache: cache, client: server.client);
  });
  tearDown(() async {
    await db.close();
    await Hive.close();
  });

  test('first open fetches the songs once; the next open shows the kept copy and sends no song request', () async {
    expect((await svc.getPlaylistSongs('p1')).map((s) => s.id), ['a', 'b']);
    expect(server.details, 1);
    await _settle();

    // Second open: kept songs at once, a single list check (stamp differs? it must not).
    expect((await svc.getPlaylistSongs('p1')).map((s) => s.id), ['a', 'b']);
    await _settle();
    expect(server.details, 1, reason: 'unchanged playlist must not be downloaded again');
  });

  test('a changed playlist is fetched again, and open pages are told', () async {
    await svc.getPlaylistSongs('p1');
    await svc.getPlaylists(); // the list the app already holds
    await _settle();
    final told = <String>[];
    svc.playlistUpdates.listen(told.add);

    server.ids = ['a', 'b', 'c'];
    server.changed = '2024-02-02T00:00:00Z';
    await svc.getPlaylists(); // list refreshed: stamp now differs
    // Opening shows the kept two immediately...
    expect((await svc.getPlaylistSongs('p1')).map((s) => s.id), ['a', 'b']);
    await _settle();
    // ...then the three arrive and the page is told.
    expect(told, ['p1']);
    expect(server.details, 2);
    expect((await svc.getPlaylistSongs('p1')).map((s) => s.id), ['a', 'b', 'c']);
    await _settle();
    expect(server.details, 2, reason: 'now stamped with the new signature');
  });

  test('the playlist list is asked at most once a minute and concurrent callers share it', () async {
    await svc.getPlaylistSongs('p1');
    await _settle();
    final before = server.lists;
    for (var i = 0; i < 5; i++) {
      await svc.getPlaylistSongs('p1');
    }
    await _settle();
    expect(server.lists - before, lessThanOrEqualTo(1));
    final both = await Future.wait([svc.getPlaylists(), svc.getPlaylists()]);
    expect(both[0], same(both[1]));
  });

  test('offline: the kept songs still show and nothing throws', () async {
    await svc.getPlaylistSongs('p1');
    await _settle();
    server.down = true;
    final fresh = SubsonicService(
        serverUrl: 'https://navi.test', username: 'u', password: 'p', cache: cache, client: server.client);
    expect((await fresh.getPlaylistSongs('p1')).map((s) => s.id), ['a', 'b']);
    await _settle();
  });

  test('songs kept before stamps existed are replaced once, then left alone', () async {
    await cache.putSongs('p1', [makeSong(id: 'old')]); // no signature
    await svc.getPlaylistSongs('p1');
    await _settle();
    expect(server.details, 1);
    expect((await cache.getSongs('p1'))!.songs.map((s) => s.id), ['a', 'b']);
    await svc.getPlaylistSongs('p1');
    await _settle();
    expect(server.details, 1);
  });

  test('forceRefresh always asks the server', () async {
    await svc.getPlaylistSongs('p1');
    await svc.getPlaylistSongs('p1', forceRefresh: true);
    expect(server.details, 2);
  });

  // The "Add to Playlist" sheet asks this for every row, each time it opens.
  // It used to force a full download per row, per opening.
  group('already-added check', () {
    Future<List<String>> ids() async => [for (final s in await svc.getPlaylistSongsIfChanged('p1')) s.id];

    test('opening again costs no song download', () async {
      for (var opening = 0; opening < 3; opening++) {
        expect(await ids(), ['a', 'b']);
        await _settle();
      }
      expect(server.details, 1);
      expect(server.lists, lessThanOrEqualTo(1));
    });

    test('a change the playlist list shows is downloaded before answering', () async {
      await ids();
      await _settle();
      server.ids = ['a', 'b', 'c'];
      server.changed = '2024-03-03T00:00:00Z';
      await svc.getPlaylists(); // the list the app refreshes
      expect(await ids(), ['a', 'b', 'c']);
      expect(server.details, 2);
    });

    test('after an edit made here the songs are fetched again, then kept', () async {
      await svc.getPlaylists();
      await ids();
      await _settle();
      server.ids = ['a'];
      server.changed = '2024-04-04T00:00:00Z';
      await svc.invalidatePlaylist('p1'); // what updatePlaylist does
      expect(await ids(), ['a']);
      await _settle();
      await svc.getPlaylists();
      expect(await ids(), ['a']);
      expect(server.details, 2, reason: 'stamped from the refetch, so the next list matches it');
    });

    test('offline: the kept songs answer', () async {
      await ids();
      await _settle();
      server.down = true;
      expect(await ids(), ['a', 'b']);
    });
  });

  group('cache stamp', () {
    test('is stored with the songs, hidden from reads and counts, and gone with invalidate', () async {
      await cache.putSongs('p1', [makeSong(id: 'a')], signature: 's1');
      expect(await cache.signatureOf('p1'), 's1');
      expect((await cache.getSongs('p1'))!.songs.length, 1);
      expect(await cache.cachedCounts(), {'p1': 1});
      await cache.invalidate('p1');
      expect(await cache.signatureOf('p1'), isNull);
      expect(await cache.getSongs('p1'), isNull);
    });

    test('a kept empty playlist is a hit, not a miss', () async {
      await cache.putSongs('p1', const [], signature: 's1');
      final r = await cache.getSongs('p1');
      expect(r, isNotNull);
      expect(r!.songs, isEmpty);
      expect(await cache.cachedCounts(), isEmpty);
    });
  });

  group('lists', () {
    Playlist pl({String changed = 'c1', int n = 3, String name = 'A'}) =>
        Playlist(
            id: 'p',
            name: name,
            comment: '',
            songCount: n,
            duration: 100,
            changed: DateTime.utc(2024, 1, int.parse(changed.substring(1))));

    test('samePlaylistLists notices a change time, a count or a rename, and nothing else', () {
      expect(samePlaylistLists([pl()], [pl()]), isTrue);
      expect(samePlaylistLists([pl()], [pl(changed: 'c2')]), isFalse);
      expect(samePlaylistLists([pl()], [pl(n: 4)]), isFalse);
      expect(samePlaylistLists([pl()], [pl(name: 'B')]), isFalse);
      expect(samePlaylistLists([pl()], [pl(), pl()]), isFalse);
    });

    test('changed survives the saved copy', () {
      expect(Playlist.fromJson(pl().toJson()).signature, pl().signature);
    });
  });

  group('reshuffleCandidateTitles', () {
    final pool = [makeSong(id: '1', title: 'A'), makeSong(id: '2', title: 'B'), makeSong(id: '3', title: 'A'), makeSong(id: '4', title: 'C')];
    test('each title once, banned ones left out', () {
      expect(reshuffleCandidateTitles(pool, excluded: ['C']), ['A', 'B']);
    });
    test('never empties a non-empty pool (empty would mean the whole library)', () {
      expect(reshuffleCandidateTitles(pool, excluded: ['A', 'B', 'C']), ['A', 'B', 'C']);
    });
  });
}
