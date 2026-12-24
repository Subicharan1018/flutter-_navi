// The library mirror checks for new songs instead of downloading every song
// again each time it is stale. Counted in requests against a pretend server.

import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/database/app_database.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/playlist_cache_service.dart';
import 'package:navivibe/services/subsonic_service.dart';

/// Albums newest first, each with its song ids.
class _Server {
  final albums = <String, List<String>>{
    for (var a = 0; a < 25; a++) 'al$a': ['s${a}a', 's${a}b'],
  };
  final asked = <String>[];
  bool scanning = false;

  int get songs => albums.values.fold(0, (n, s) => n + s.length);
  int count(String endpoint) => asked.where((e) => e == endpoint).length;

  Map<String, dynamic> _song(String id, String album) =>
      {'id': id, 'title': 't$id', 'artist': 'x', 'album': album, 'albumId': album, 'duration': 100};

  http.Client get client => MockClient((r) async {
        final endpoint = r.url.pathSegments.last.replaceAll('.view', '');
        asked.add(endpoint);
        final q = r.url.queryParameters;
        final all = [for (final e in albums.entries) for (final s in e.value) _song(s, e.key)];
        final body = switch (endpoint) {
          'search3' => {
              'searchResult3': {
                'song': all.skip(int.parse(q['songOffset']!)).take(int.parse(q['songCount']!)).toList(),
              },
            },
          'getScanStatus' => {
              'scanStatus': {'scanning': scanning, 'count': songs},
            },
          'getAlbumList2' => {
              'albumList2': {
                'album': [for (final id in albums.keys.take(int.parse(q['size']!))) {'id': id, 'name': id}],
              },
            },
          'getAlbum' => {
              'album': {
                'id': q['id'],
                'song': [for (final s in albums[q['id']]!) _song(s, q['id']!)],
              },
            },
          'getSong' => {'song': _song(q['id']!, 'al0')},
          _ => <String, dynamic>{},
        };
        return http.Response(jsonEncode({'subsonic-response': {'status': 'ok', ...body}}), 200);
      });

  /// A new album, which lists first.
  void add(String id, List<String> songIds) {
    final old = Map.of(albums);
    albums
      ..clear()
      ..[id] = songIds
      ..addAll(old);
  }
}

void main() {
  late AppDatabase db;
  late _Server server;
  late ProviderContainer container;

  Future<void> settle() async {
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// Opens the library and lets any background work finish.
  Future<Set<String>> open() async {
    container.invalidate(allSongsProvider);
    await container.read(allSongsProvider.future);
    await settle();
    return {for (final s in await container.read(allSongsProvider.future)) s.id};
  }

  /// Moves the clocks back, as if that long had passed.
  Future<void> age({Duration full = const Duration(hours: 7)}) async {
    final now = DateTime.now();
    await HiveBoxes.prefs.put('library_synced_at_ms', now.subtract(full).millisecondsSinceEpoch);
    await HiveBoxes.prefs.delete('library_checked_at_ms');
  }

  setUp(() async {
    final dir = Directory.systemTemp.createTempSync('hive_lib_sync');
    Hive.init(dir.path);
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.audio = await Hive.openBox('audio');
    await HiveBoxes.auth.put(HiveBoxes.kServerUrl, 'https://navi.test');
    await HiveBoxes.auth.put(HiveBoxes.kUsername, 'u');
    await HiveBoxes.auth.put(HiveBoxes.kPassword, 'p');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    server = _Server();
    container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      subsonicServiceProvider.overrideWithValue(SubsonicService(
          serverUrl: 'https://navi.test', username: 'u', password: 'p', cache: PlaylistCacheService(db), client: server.client)),
    ]);
    expect((await open()).length, 50); // the first, full sync
    server.asked.clear();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await Hive.close();
  });

  test('a fresh mirror asks nothing', () async {
    await open();
    expect(server.asked, isEmpty);
  });

  test('stale with nothing new: two small requests and no song download', () async {
    await age();
    await open();
    expect(server.asked, ['getScanStatus', 'getAlbumList2']);
    // And the answer is remembered for another six hours.
    server.asked.clear();
    await open();
    expect(server.asked, isEmpty);
  });

  test('a new album: only its songs are fetched', () async {
    server.add('new', ['n1', 'n2', 'n3']);
    await age();
    expect(await open(), containsAll(['n1', 'n2', 'n3']));
    expect(server.asked, ['getScanStatus', 'getAlbumList2', 'getAlbum']);
  });

  test('songs already mirrored one by one do not force a full sync', () async {
    server.add('new', ['n1']);
    await db.customStatement(
        "INSERT INTO song_metadata (song_id, track_name, artist_name, album_name, duration_sec, updated_at) VALUES ('n1','t','a','b',1,0)");
    await age();
    await open();
    expect(server.count('search3'), 0);
  });

  test('songs gone from the server: a full sync prunes them', () async {
    server.albums.remove('al3');
    await age();
    final ids = await open();
    expect(server.count('search3'), greaterThan(0));
    expect(ids, isNot(contains('s3a')));
    expect(ids.length, 48);
  });

  test('a song added to an old album does not add up, so everything is synced', () async {
    server.albums['al24']!.add('late');
    await age();
    expect(await open(), contains('late'));
    expect(server.count('search3'), greaterThan(0));
  });

  test('more new albums than the check can see: full sync', () async {
    for (var i = 0; i < 21; i++) {
      server.add('n$i', ['n$i']);
    }
    await age();
    expect((await open()).length, 71);
    expect(server.count('search3'), greaterThan(0));
  });

  test('a full sync still runs every seven days, for edited tags and play counts', () async {
    await age(full: const Duration(days: 8));
    await open();
    expect(server.count('search3'), greaterThan(0));
  });

  test('pull-to-refresh and Retry always download everything', () async {
    requestFullLibrarySync();
    await open();
    expect(server.count('search3'), greaterThan(0));
  });

  test('while the server is scanning, nothing is concluded', () async {
    server.scanning = true;
    await age();
    await open();
    expect(server.count('search3'), 0);
    expect(server.count('getAlbumList2'), 0);
  });
}
