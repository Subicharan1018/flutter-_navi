import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/database/app_database.dart';
import 'package:navivibe/services/playlist_cache_service.dart';

import '../../helpers/test_utils.dart';

void main() {
  test('counts the kept songs of each playlist, and reads several at once', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final cache = PlaylistCacheService(db);
    await cache.putSongs('p1', [makeSong(id: 'a'), makeSong(id: 'b')]);
    await cache.putSongs('p2', [makeSong(id: 'c')]);
    expect(await cache.cachedCounts(), {'p1': 2, 'p2': 1});
    final many = await cache.songsOf(['p1', 'p3']);
    expect(many.keys, ['p1']);
    expect(many['p1']!.map((s) => s.id), ['a', 'b']);
  });
}
