// Screens that are opened again, and two readers of one list, no longer ask the
// server again. Counted in requests.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/keep_fresh.dart';
import 'package:navivibe/models/album.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/library/artists_page.dart';
import 'package:navivibe/services/subsonic_service.dart';

import '../helpers/test_utils.dart';

class _Svc extends Fake implements SubsonicService {
  int artistCalls = 0, starredCalls = 0, newestCalls = 0;
  List<Song> starred = [makeSong(id: 'a')];

  @override
  Future<List<Map<String, dynamic>>> getArtists() async {
    artistCalls++;
    return [
      {'id': 'ar1', 'name': 'Asha', 'albumCount': 1},
    ];
  }

  @override
  Future<({List<Song> songs, List<Album> albums})> getStarred() async {
    starredCalls++;
    return (songs: List.of(starred), albums: <Album>[]);
  }

  @override
  Future<List<Album>> getAlbumList({String type = 'recent', int size = 20, int offset = 0}) async {
    newestCalls++;
    return [];
  }
}

void main() {
  late _Svc svc;
  late ProviderContainer container;

  setUp(() async {
    Hive.init(Directory.systemTemp.createTempSync('hive_refetch').path);
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.audio = await Hive.openBox('audio');
    await HiveBoxes.auth.put(HiveBoxes.kServerUrl, 'https://navi.test');
    await HiveBoxes.auth.put(HiveBoxes.kUsername, 'u');
    await HiveBoxes.auth.put(HiveBoxes.kPassword, 'p');
    svc = _Svc();
    container = ProviderContainer(overrides: [subsonicServiceProvider.overrideWithValue(svc)]);
    addTearDown(() async {
      container.dispose();
      clearKeptAnswers();
      await Hive.close();
    });
  });

  Future<void> visit<T>(ProviderListenable<AsyncValue<T>> p) async {
    final sub = container.listen(p, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    sub.close();
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  test('the Artists page and the name lookup share one artist index', () async {
    await visit(libraryArtistsProvider);
    await visit(artistIdsByNameProvider);
    await visit(libraryArtistsProvider);
    expect(svc.artistCalls, 1); // before: 3
    container.invalidate(artistIndexProvider); // pull to refresh
    await visit(libraryArtistsProvider);
    expect(svc.artistCalls, 2);
  });

  test('Favorites and Recently Added opened again ask once', () async {
    for (var i = 0; i < 3; i++) {
      await visit(favoritesProvider);
      await visit(recentlyAddedAlbumsProvider);
    }
    expect(svc.starredCalls, 1); // before: 3
    expect(svc.newestCalls, 1); // before: 3
  });

  test('a star shows in Favorites at once (toggleStar invalidates it)', () async {
    await visit(favoritesProvider);
    svc.starred = [makeSong(id: 'a'), makeSong(id: 'b')];
    container.invalidate(favoritesProvider);
    await visit(favoritesProvider);
    expect(svc.starredCalls, 2);
    expect(container.read(favoritesProvider).value!.songs.map((s) => s.id), ['a', 'b']);
  });
}
