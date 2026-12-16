import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/features/playlist_cover/playlist_image_api.dart';
import 'package:navivibe/features/playlist_cover/playlist_image_providers.dart';

ProviderContainer _with(Future<http.Response> Function() answer) => ProviderContainer(overrides: [
      playlistImageApiProvider.overrideWithValue(PlaylistImageApi(
        base: 'https://nd.test',
        jwt: () async => 'tok',
        client: MockClient((_) => answer()),
      )),
    ]);

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('own_image');
    Hive.init(dir.path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });
  setUp(() async => HiveBoxes.prefs.clear());

  test('the server answer decides, and is kept for next time', () async {
    final c = _with(() async => http.Response(jsonEncode([{'id': 'a', 'uploadedImage': 'a.png'}, {'id': 'b'}]), 200));
    addTearDown(c.dispose);
    await c.read(playlistOwnImagesProvider.future);
    expect(c.read(playlistHasOwnImageProvider('a')), isTrue);
    expect(c.read(playlistHasOwnImageProvider('b')), isFalse);
    expect(HiveBoxes.prefs.get(playlistOwnImagesKey), {'a': true, 'b': false});
  });

  test('offline, the last answer is used; with none, no picture', () async {
    await HiveBoxes.prefs.put(playlistOwnImagesKey, {'a': true});
    final c = _with(() async => throw Exception('offline'));
    addTearDown(c.dispose);
    expect(c.read(playlistHasOwnImageProvider('a')), isTrue); // before the answer
    await c.read(playlistOwnImagesProvider.future);
    expect(c.read(playlistHasOwnImageProvider('a')), isTrue);
    expect(c.read(playlistHasOwnImageProvider('z')), isFalse);
  });

  test('an upload or removal in the app shows at once', () async {
    final c = _with(() async => http.Response('[]', 200));
    addTearDown(c.dispose);
    await c.read(playlistOwnImagesProvider.future);
    c.read(playlistOwnImagesProvider.notifier).mark('n', true);
    expect(c.read(playlistHasOwnImageProvider('n')), isTrue);
    c.read(playlistOwnImagesProvider.notifier).mark('n', false);
    expect(c.read(playlistHasOwnImageProvider('n')), isFalse);
  });
}
