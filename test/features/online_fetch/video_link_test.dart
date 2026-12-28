import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/online_fetch/data/fetch_models.dart';
import 'package:navivibe/features/online_fetch/data/online_fetch_api.dart';
import 'package:navivibe/features/online_fetch/logic/online_fetch_providers.dart';
import 'package:navivibe/features/online_fetch/ui/online_search_sheet.dart';
import 'package:navivibe/features/online_fetch/ui/search_online_row.dart';
import 'package:navivibe/features/online_fetch/ui/send_playlist_sheet.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/widgets/ui/controls.dart';

const _id = 'abcDEF12_-3';
const _link = 'https://youtu.be/$_id?si=share';
const _videoTitle = 'Neela Nilave - Video Song | Kadal Oram | Meera Anand';

class _FakeAdapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions o) handler;
  _FakeAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? body, Future<void>? cancel) async => handler(o);

  @override
  void close({bool force = false}) {}
}

class _FakeSvc extends Fake implements SubsonicService {}

ResponseBody _json(int status, Object body) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {'content-type': ['application/json']});

/// What tg-fetcher's youtube-song-v1 answers for one video.
Map<String, dynamic> _answer(String status, {List<Object> candidates = const [], Object? library, String? error}) => {
      'id': 61, 'query': _link, 'kind': 'video', 'title': _videoTitle, 'status': status, 'did_you_mean': null,
      'llm_state': 'off', 'error': error, 'library': library, 'candidates': candidates,
    };

final _match = {
  'id': 901, 'title': 'Neela Nilave', 'artist': 'Meera Anand', 'album': 'Kadal Oram', 'score': 96.0, 'kind': 'original',
  'reasons': [], 'library': 'not_found', 'llm': null, 'type': 'song', 'track_count': null, 'duration_s': 252,
  'source_title': _videoTitle,
};

void main() {
  setUp(() => OnlineSearchController.pollEvery = Duration.zero);

  group('link rules (the server’s)', () {
    test('a link to one video is accepted, tracking ignored', () {
      for (final l in [
        'https://www.youtube.com/watch?v=$_id',
        'https://youtube.com/watch?v=$_id&feature=share&t=42',
        'https://m.youtube.com/watch?v=$_id',
        'https://music.youtube.com/watch?v=$_id&si=x',
        'https://www.youtube.com/watch?v=$_id&list=',
        'https://www.youtube.com/shorts/$_id?feature=share',
        ' $_link ',
      ]) {
        expect(isVideoLink(l), isTrue, reason: l);
        expect(linkProblem(l), isNull, reason: l);
      }
    });

    test('a video link that also names a playlist stays a playlist link', () {
      const list = 'PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf';
      for (final l in ['https://www.youtube.com/watch?v=$_id&list=$list', 'https://youtu.be/$_id?list=$list']) {
        expect(isVideoLink(l), isFalse, reason: l);
        expect(linkProblem(l), isNull, reason: l);
      }
      expect(linkProblem('https://www.youtube.com/watch?v=$_id&list=RD$_id'), contains('mixes'));
    });

    test('a bad video link says so; other links keep their words', () {
      expect(linkProblem('https://youtu.be/short'), contains("doesn't look right"));
      expect(linkProblem('https://www.youtube.com/watch?v=$_id&v=zzzzzzzzzzz'), contains("doesn't look right"));
      expect(linkProblem('http://youtu.be/$_id'), "Paste the video's https:// link.");
      expect(linkProblem('https://www.youtube.com/watch'), contains("isn't a playlist"));
      expect(isVideoLink('https://notyoutube.com/watch?v=$_id'), isFalse);
      expect(linkProblem('https://www.youtube.com/watch?v=%zz'), contains("doesn't look right"));
      expect(isVideoLink('neela nilave'), isFalse);
      // Playlist-only callers (the queue) still refuse a video.
      expect(playlistLinkProblem(_link), isNotNull);
    });
  });

  group('the link sheet, for a video', () {
    late List<Object?> posts;

    Future<ProviderContainer> open(WidgetTester tester, ResponseBody Function(RequestOptions o) server) async {
      posts = [];
      final api = OnlineFetchApi(Dio(BaseOptions(baseUrl: 'https://x.test'))
        ..httpClientAdapter = _FakeAdapter((o) {
          if (o.method == 'POST') posts.add(o.data);
          return server(o);
        }));
      final c = ProviderContainer(overrides: [
        onlineFetchEnabledProvider.overrideWith((ref) async => false),
        onlineFetchApiProvider.overrideWithValue(api),
      ]);
      addTearDown(c.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Scaffold(
            body: ThemeTokens(
              tokens: AppThemeTokens.fallback,
              child: const SingleChildScrollView(child: SendPlaylistSheet()),
            ),
          ),
        ),
      ));
      await tester.runAsync(() => c.read(sendPlaylistProvider.notifier).startLink(_link));
      await tester.pump();
      return c;
    }

    ResponseBody Function(RequestOptions) answers(Map<String, dynamic> a) =>
        (o) => o.method == 'POST' ? _json(202, {'search_id': 61}) : _json(200, a);

    testWidgets('shows the match under the video’s own title and downloads nothing by itself', (tester) async {
      await open(tester, answers(_answer('done', candidates: [_match])));
      expect(posts, [{'link': _link}]);                    // the search, and no download
      expect(find.text(_videoTitle), findsOneWidget);      // once, not on the row too
      expect(find.text('Is this the song?'), findsOneWidget);
      expect(find.text('Neela Nilave'), findsOneWidget);
      expect(find.textContaining('4:12'), findsOneWidget); // its length, to compare
      expect(find.textContaining('New Song'), findsNothing);
    });

    testWidgets('a tap on the match downloads that song', (tester) async {
      await open(tester, (o) {
        if (o.method != 'POST') return _json(200, _answer('done', candidates: [_match]));
        return posts.length == 1 ? _json(202, {'search_id': 61}) : _json(429, {'error': 'daily download limit reached'});
      });
      await tester.runAsync(() async {
        await tester.tap(find.text('Neela Nilave'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      expect(posts, hasLength(2));
      expect(posts.last, containsPair('candidate_id', 901));
    });

    testWidgets('a song the library has is said so, with Play', (tester) async {
      await open(tester, answers(_answer('in_library', library: {
        'verdict': 'in_library',
        'matches': [{'id': 's1', 'title': 'Neela Nilave', 'artist': 'Meera Anand', 'album': 'Kadal Oram', 'score': 100.0}],
      })));
      expect(find.textContaining('You may already have'), findsOneWidget);
      expect(find.text('Play'), findsOneWidget);
      expect(find.text(_videoTitle), findsOneWidget);
    });

    testWidgets('no match says so, names the video and offers nothing doubtful', (tester) async {
      await open(tester, answers(_answer('no_results', candidates: [_match])));
      expect(find.text('No match for this video'), findsOneWidget);
      expect(find.textContaining(_videoTitle), findsOneWidget);
      expect(find.textContaining('Nothing was downloaded'), findsOneWidget);
      expect(find.text('Is this the song?'), findsNothing);
    });

    testWidgets('a silent bot shows the server’s sentence and Try Again', (tester) async {
      const said = "The music bot isn't answering right now. Try again later.";
      await open(tester, answers(_answer('failed', error: said)));
      expect(find.text('Couldn’t find this song'), findsOneWidget);
      expect(find.text(said), findsOneWidget);
    });

    testWidgets('a server without the package: a plain sentence, not “isn’t a playlist”', (tester) async {
      await open(tester, (_) => _json(422, {'error': "That YouTube link isn't a playlist. Open the playlist and copy its link."}));
      expect(find.text(kVideoLinksUnsupported), findsOneWidget);
      expect(find.textContaining("isn't a playlist"), findsNothing);
      expect(find.text('Try Again'), findsNothing);        // it won't help
    });
  });

  Widget host(Widget child) => ProviderScope(
        overrides: [onlineFetchEnabledProvider.overrideWith((ref) async => true)],
        child: MaterialApp(home: Scaffold(body: ThemeTokens(tokens: AppThemeTokens.fallback, child: child))),
      );

  testWidgets('under the library results a video link offers its song, a playlist link its playlist', (tester) async {
    await tester.pumpWidget(host(const SearchOnlineRow(query: _link)));
    await tester.pump();
    expect(find.text('Find this video’s song'), findsOneWidget);
    expect(find.textContaining('Search online for'), findsNothing);
    await tester.pumpWidget(host(const SearchOnlineRow(query: 'https://www.deezer.com/playlist/15824893581')));
    await tester.pump();
    expect(find.text('Send this playlist link'), findsOneWidget);
  });

  testWidgets('a link typed into Search Online opens the link sheet instead of a song search', (tester) async {
    final asked = <Object?>[];
    final api = OnlineFetchApi(Dio(BaseOptions(baseUrl: 'https://x.test'))
      ..httpClientAdapter = _FakeAdapter((o) {
        if (o.method == 'POST') asked.add(o.data);
        return o.method == 'POST' ? _json(202, {'search_id': 61}) : _json(200, _answer('no_results'));
      }));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        onlineFetchEnabledProvider.overrideWith((ref) async => false),
        onlineFetchApiProvider.overrideWithValue(api),
        subsonicServiceProvider.overrideWithValue(_FakeSvc()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: ThemeTokens(
            tokens: AppThemeTokens.fallback,
            child: const SingleChildScrollView(child: OnlineSearchSheet(query: '')),
          ),
        ),
      ),
    ));
    await tester.pump();
    tester.widget<NaviSearchField>(find.byType(NaviSearchField)).onSubmitted!(_link);
    // Not pumpAndSettle: the sheet's "Looking for this song…" spinner never settles.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(SendPlaylistSheet), findsOneWidget);
    expect(asked, [{'link': _link}]);
  });
}
