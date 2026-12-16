import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navivibe/features/playlist_cover/playlist_image_api.dart';

PlaylistImageApi _api(http.Client c) => PlaylistImageApi(base: 'https://nd.test', jwt: () async => 'tok', client: c);

void main() {
  group('hasOwnImage (one playlist)', () {
    test('asks Navidrome for the playlist with its token', () async {
      late http.Request seen;
      final api = _api(MockClient((r) async {
        seen = r;
        return http.Response(jsonEncode({'id': 'p1', 'uploadedImage': ''}), 200);
      }));
      await api.hasOwnImage('p1');
      expect(seen.method, 'GET');
      expect(seen.url.toString(), 'https://nd.test/api/playlist/p1');
      expect(seen.headers['X-ND-Authorization'], 'Bearer tok');
    });

    test('an uploaded picture counts', () async {
      final api = _api(MockClient((_) async => http.Response(jsonEncode({'uploadedImage': 'pl-1.png'}), 200)));
      expect(await api.hasOwnImage('p1'), isTrue);
    });

    test('a picture set in the playlist file counts', () async {
      final api = _api(MockClient(
          (_) async => http.Response(jsonEncode({'uploadedImage': '', 'externalImageUrl': 'https://x/y.jpg'}), 200)));
      expect(await api.hasOwnImage('p1'), isTrue);
    });

    test('no picture fields (empty, or a server older than 0.61) means none', () async {
      expect(await _api(MockClient((_) async => http.Response(jsonEncode({'uploadedImage': ''}), 200))).hasOwnImage('p'),
          isFalse);
      expect(await _api(MockClient((_) async => http.Response(jsonEncode({'id': 'p'}), 200))).hasOwnImage('p'),
          isFalse);
    });

    test('an error, a refusal or no connection is unknown', () async {
      for (final code in [401, 403, 404, 500]) {
        expect(await _api(MockClient((_) async => http.Response('', code))).hasOwnImage('p'), isNull, reason: '$code');
      }
      expect(await _api(MockClient((_) async => throw Exception('offline'))).hasOwnImage('p'), isNull);
      expect(await _api(MockClient((_) async => http.Response('<html>', 200))).hasOwnImage('p'), isNull);
    });
  });

  // One request answers for every playlist, so a library of playlists costs
  // one sign-in and one call, not one per tile.
  group('ownImages (all playlists)', () {
    test('lists the playlists the account can see and marks those with a picture', () async {
      late http.Request seen;
      final api = _api(MockClient((r) async {
        seen = r;
        return http.Response(
            jsonEncode([
              {'id': 'a', 'uploadedImage': 'a.png'},
              {'id': 'b', 'uploadedImage': ''},
              {'id': 'c', 'externalImageUrl': 'cover.jpg'},
              {'id': 'd'},
              {'name': 'no id'},
            ]),
            200);
      }));
      final got = await api.ownImages();
      expect(seen.url.toString(), 'https://nd.test/api/playlist');
      expect(seen.headers['X-ND-Authorization'], 'Bearer tok');
      expect(got, {'a': true, 'b': false, 'c': true, 'd': false});
    });

    test('a failure is unknown, not "no pictures"', () async {
      expect(await _api(MockClient((_) async => http.Response('', 500))).ownImages(), isNull);
      expect(await _api(MockClient((_) async => throw Exception('offline'))).ownImages(), isNull);
      expect(await _api(MockClient((_) async => http.Response('{}', 200))).ownImages(), isNull);
      final noToken = PlaylistImageApi(
          base: 'https://nd.test',
          jwt: () async => throw Exception('no sign-in'),
          client: MockClient((_) async => http.Response('[]', 200)));
      expect(await noToken.ownImages(), isNull);
    });
  });
}
