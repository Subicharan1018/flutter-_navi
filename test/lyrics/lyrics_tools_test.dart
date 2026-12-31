import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/lyrics/controllers/lyrics_controller.dart';
import 'package:navivibe/lyrics/controllers/lyrics_search_provider.dart';
import 'package:navivibe/lyrics/controllers/lyrics_translation_controller.dart';
import 'package:navivibe/lyrics/models/lyric_line.dart';
import 'package:navivibe/lyrics/models/lyric_translation.dart';
import 'package:navivibe/lyrics/services/lyrics_server_api.dart';
import 'package:navivibe/player/lyrics_pane.dart';
import 'package:navivibe/player/now_playing_style.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/screens/search_screen.dart';

import '../helpers/fake_http.dart';
import '../helpers/test_utils.dart' show makeSong;

class _FakePlayer extends StateNotifier<PlayerState> implements PlayerNotifier {
  _FakePlayer(super.state);
  void select(String id) => state = _playing(id);
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

PlayerState _playing(String songId) => PlayerState(
      queue: [makeSong(id: songId)],
      currentIndex: 0,
      isPlaying: true,
      shuffleMode: false,
      autoplayMode: false,
      repeatMode: LoopMode.off,
      starredIds: const [],
      syncMode: SyncMode.activeHere,
    );

const _texts = ['Kannana kanne', '', 'Malare mounama'];

class _FakeLyrics extends LyricsController {
  void replace(List<String> texts) {
    state = state.copyWith(lyrics: SyncedLyrics(lines: [
      for (final (i, text) in texts.indexed) LyricLine(timestamp: Duration(seconds: i * 5), text: text),
    ]));
  }

  @override
  LyricsState build() => LyricsState(
        status: LyricsStatus.synced,
        lyrics: SyncedLyrics(lines: [
          for (final (i, t) in _texts.indexed) LyricLine(timestamp: Duration(seconds: i * 5), text: t),
        ]),
      );
}

Map<String, dynamic> _translated() => {
      'language': 'Tamil',
      'lines': [
        {'translation': 'My darling', 'pronunciation': 'Kannana kanne'},
        {'translation': '', 'pronunciation': ''},
        {'translation': 'Flower, silence?', 'pronunciation': 'Malare mounamaa'},
      ],
    };

ProviderContainer _container(FakeAdapter adapter) {
  final c = ProviderContainer(overrides: [
    playerProvider.overrideWith((ref) => _FakePlayer(_playing('s1'))),
    lyricsControllerProvider.overrideWith(_FakeLyrics.new),
    lyricsServerApiProvider.overrideWithValue(LyricsServerApi(fakeDio(adapter))),
  ]);
  addTearDown(c.dispose);
  return c;
}

/// Lets Dio's fake round trip finish (it takes a few event-loop turns).
Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 30));

/// Same, for widget tests: the request starts in fake time, so alternate
/// real waiting with frames until it has come back.
Future<void> _settleWidgets(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(_settle);
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('models', () {
    test('a short or long response cannot be aligned safely', () {
      for (final count in [2, 4]) {
        expect(() => LyricsTranslation.fromJson(_translated(), expectedLines: count), throwsFormatException);
      }
    });

    test('lyric match reads the optional start time', () {
      final m = LyricMatch.fromJson({'song_id': '1', 'title': 'T', 'artist': 'A', 'line': 'l', 'start_ms': 12500});
      expect(m.start, const Duration(milliseconds: 12500));
      expect(LyricMatch.fromJson({'song_id': '1', 'line': 'l'}).start, isNull);
    });
  });

  group('api', () {
    test('translate posts the lines in order and parses the aligned answer', () async {
      final adapter = FakeAdapter((_) => jsonBody(200, _translated()));
      final r = await LyricsServerApi(fakeDio(adapter))
          .translate(songId: 's1', title: 'T', artist: 'A', lines: _texts);
      final sent = adapter.requests.single;
      expect(sent.path, '/lyrics/translate');
      expect((sent.data as Map)['lines'], _texts);
      expect((sent.data as Map)['target'], 'en');
      expect(r.language, 'Tamil');
      expect(r[2].pronunciation, 'Malare mounamaa');
    });

    test('server wording is shown for limits, offline gets its own line', () async {
      final limited = LyricsServerApi(fakeDio(FakeAdapter((_) => jsonBody(429, {'error': 'slow down'}))));
      await expectLater(
        limited.searchLyrics('abc'),
        throwsA(isA<LyricsServerException>().having((e) => e.message, 'message', 'slow down')),
      );
      final offline = LyricsServerApi(Dio(BaseOptions(baseUrl: 'https://x.test'))
        ..httpClientAdapter = FakeAdapter((o) => throw DioException(requestOptions: o)));
      await expectLater(
        offline.searchLyrics('abc'),
        throwsA(isA<LyricsServerException>().having((e) => e.statusCode, 'code', isNull)),
      );
    });

    test('search parses results and skips junk', () async {
      final api = LyricsServerApi(fakeDio(FakeAdapter((_) => jsonBody(200, {
            'results': [
              {'song_id': '9', 'title': 'Song', 'artist': 'Art', 'line': 'hello there', 'start_ms': 1000},
              'junk',
            ],
          }))));
      final r = await api.searchLyrics('hello');
      expect(r.single.songId, '9');
      expect(r.single.line, 'hello there');
    });
  });

  group('translation controller', () {
    test('switching readings during a request reuses the same translation', () async {
      final adapter = FakeAdapter((_) => jsonBody(200, _translated()));
      final c = _container(adapter);
      final sub = c.listen(lyricsTranslationProvider, (_, _) {});
      addTearDown(sub.close);
      await c.pump();
      c.read(lyricsTranslationProvider.notifier)
        ..setTranslation(true)
        ..setPronunciation(true)
        ..setTranslation(false)
        ..setPronunciation(false)
        ..setPronunciation(true);
      await _settle();
      expect(adapter.requests, hasLength(1));
      expect(c.read(lyricsTranslationProvider).data, isNotNull);
    });

    test('same-length edits refetch and a truncated reply is never memoized', () async {
      var calls = 0;
      final adapter = FakeAdapter((_) {
        calls++;
        return jsonBody(200, {
          'lines': [
            {'translation': 'Reading $calls'},
            if (calls != 2) {'translation': ''},
            {'translation': 'Blue paper lantern'},
          ],
        });
      });
      final c = _container(adapter);
      final sub = c.listen(lyricsTranslationProvider, (_, _) {});
      addTearDown(sub.close);
      await c.pump();
      final ctl = c.read(lyricsTranslationProvider.notifier);
      Future<LyricsTranslationState> answer() async {
        for (var i = 0; i < 100 && c.read(lyricsTranslationProvider).loading; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return c.read(lyricsTranslationProvider);
      }
      ctl.setTranslation(true);
      expect((await answer()).data![0].translation, 'Reading 1');
      (c.read(lyricsControllerProvider.notifier) as _FakeLyrics).replace(['Sky box', '', 'Blue paper lantern']);
      final failed = await answer();
      expect(failed.data, isNull);
      expect(failed.error, contains('doesn’t match'));
      ctl.retry();
      expect((await answer()).data![0].translation, 'Reading 3');
      expect(calls, 3);
    });

    test('asks nothing until a toggle is on, then once per song', () async {
      final adapter = FakeAdapter((_) => jsonBody(200, _translated()));
      final c = _container(adapter);
      final sub = c.listen(lyricsTranslationProvider, (_, _) {});
      addTearDown(sub.close);
      await _settle();
      expect(adapter.requests, isEmpty);

      c.read(lyricsTranslationProvider.notifier).setTranslation(true);
      await _settle();
      expect(adapter.requests.length, 1);
      expect(c.read(lyricsTranslationProvider).data![0].translation, 'My darling');

      // The second toggle reuses the answer: no second request.
      c.read(lyricsTranslationProvider.notifier).setPronunciation(true);
      await _settle();
      expect(adapter.requests.length, 1);
      expect(c.read(lyricsTranslationProvider).data![2].pronunciation, 'Malare mounamaa');

      // Off and on again keeps it too.
      c.read(lyricsTranslationProvider.notifier)
        ..setTranslation(false)
        ..setPronunciation(false)
        ..setTranslation(true);
      await _settle();
      expect(adapter.requests.length, 1);
    });

    test('a failure is shown and retry asks again', () async {
      var fail = true;
      final adapter = FakeAdapter((_) => fail ? jsonBody(500, {'error': 'model busy'}) : jsonBody(200, _translated()));
      final c = _container(adapter);
      final sub = c.listen(lyricsTranslationProvider, (_, _) {});
      addTearDown(sub.close);
      await _settle();

      c.read(lyricsTranslationProvider.notifier).setTranslation(true);
      await _settle();
      expect(c.read(lyricsTranslationProvider).error, 'model busy');
      expect(c.read(lyricsTranslationProvider).loading, isFalse);

      fail = false;
      c.read(lyricsTranslationProvider.notifier).retry();
      await _settle();
      expect(c.read(lyricsTranslationProvider).error, isNull);
      expect(c.read(lyricsTranslationProvider).data, isNotNull);
    });
  });

  group('lyrics search provider', () {
    test('short queries and failures give an empty list', () async {
      final adapter = FakeAdapter((_) => jsonBody(500, {'error': 'x'}));
      final c = ProviderContainer(overrides: [
        lyricsServerApiProvider.overrideWithValue(LyricsServerApi(fakeDio(adapter))),
      ]);
      addTearDown(c.dispose);
      expect(await c.read(lyricsSearchProvider('ab').future), isEmpty);
      expect(adapter.requests, isEmpty, reason: 'too short to ask the server');
      expect(await c.read(lyricsSearchProvider('abcd').future), isEmpty);
      expect(adapter.requests.length, 1);
    });
  });

  group('lyric match row', () {
    test('bolds each searched word, ignoring case', () {
      const plain = TextStyle(fontWeight: FontWeight.w400);
      const bold = TextStyle(fontWeight: FontWeight.w700);
      final spans = LyricMatchRow.highlight('Hello there, World', 'world HELLO', plain, bold);
      expect([for (final s in spans) s.text], ['Hello', ' there, ', 'World']);
      expect([for (final s in spans) s.style == bold], [true, false, true]);
    });

    test('regex characters in the query are literal', () {
      const plain = TextStyle();
      const bold = TextStyle(fontWeight: FontWeight.bold);
      final spans = LyricMatchRow.highlight('what? (really)', '(really)', plain, bold);
      expect(spans.last.text, '(really)');
    });
  });

  group('lyrics pane', () {
    Widget app(ProviderContainer c) => UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(
            home: Scaffold(body: LyricsPane(style: NowPlayingStyle.onArtwork)),
          ),
        );

    testWidgets('shows translation and pronunciation under each line when switched on', (tester) async {
      final c = _container(FakeAdapter((_) => jsonBody(200, _translated())));
      await tester.pumpWidget(app(c));
      await tester.pump();
      expect(find.text('Kannana kanne'), findsOneWidget);
      expect(find.text('My darling'), findsNothing);
      expect(find.text('English meaning'), findsOneWidget);
      expect(find.text('Pronunciation'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('translate-pill')));
      await _settleWidgets(tester);
      expect(find.text('My darling'), findsOneWidget);
      expect(find.text('Tamil → English'), findsOneWidget);
      expect(find.text('Flower, silence?'), findsOneWidget);
      expect(find.text('Malare mounamaa'), findsNothing, reason: 'pronunciation is its own switch');

      await tester.tap(find.byKey(const ValueKey('pronounce-pill')));
      await tester.pump();
      expect(find.text('Malare mounamaa'), findsOneWidget);
      // The original lines stay, in order.
      expect(find.text('Malare mounama'), findsOneWidget);
    });

    testWidgets('a queued song progresses through cooldown and displays automatically', (tester) async {
      var step = 0;
      final adapter = FakeAdapter((request) {
        if (step++ == 0) {
          expect(request.method, 'POST');
          expect(request.data['background'], true);
          expect(request.data['play_count'], isA<int>());
        } else {
          expect(request.method, 'GET');
          expect(request.queryParameters['job'], 'paper');
          expect(request.data, isNull);
        }
        if (step == 4) return jsonBody(200, _translated());
        return jsonBody(202, {
          'job': 'paper',
          'state': ['queued', 'waiting', 'translating'][step - 1],
          'poll_after': 4,
          'retry_after': step == 2 ? 4 : 0,
          'completed': step == 3 ? 1 : 0,
          'total': 2,
        });
      });
      final c = _container(adapter);
      await tester.pumpWidget(app(c));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('translate-pill')));
      await _settleWidgets(tester);
      expect(find.textContaining('Queued'), findsOneWidget);
      for (final message in ['automatic retry', '1 of 2 lines', 'My darling']) {
        await tester.pump(const Duration(seconds: 4));
        await _settleWidgets(tester);
        expect(find.textContaining(message), findsOneWidget);
        expect(find.text(_texts.first), findsOneWidget);
      }
      expect(adapter.requests, hasLength(4));
    });

    testWidgets('returning to a queued song restores its priority and displays it automatically', (tester) async {
      // Selecting a song demotes every other job. Polling alone does not
      // promote a demoted job, so returning to it must reselect it first.
      String? selected;
      final adapter = FakeAdapter((request) {
        if (request.method == 'POST') {
          selected = request.data['song_id'] as String;
        } else if (request.queryParameters['job'] == selected) {
          return jsonBody(200, _translated());
        }
        return jsonBody(202, {
          'job': request.queryParameters['job'] ?? selected,
          'state': 'queued',
          'poll_after': 4,
          'completed': 0,
          'total': 2,
        });
      });
      final c = _container(adapter);
      await tester.pumpWidget(app(c));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('translate-pill')));
      await _settleWidgets(tester);

      final player = c.read(playerProvider.notifier) as _FakePlayer;
      final lyrics = c.read(lyricsControllerProvider.notifier) as _FakeLyrics;
      player.select('s2');
      lyrics.replace(['Paper clouds', '', 'Sky']);
      await _settleWidgets(tester);
      player.select('s1');
      lyrics.replace(_texts);
      await _settleWidgets(tester);

      await tester.pump(const Duration(seconds: 4));
      await _settleWidgets(tester);
      expect(find.text('My darling'), findsOneWidget);
      expect(find.textContaining('Queued'), findsNothing);
      expect(adapter.requests.where((r) => r.method == 'POST').map((r) => r.data['song_id']),
          ['s1', 's2', 's1']);
      expect(adapter.requests.where((r) => r.method == 'GET').single.queryParameters['job'], 's1');
    });

    testWidgets('turning off both readings stops background status checks', (tester) async {
      final adapter = FakeAdapter((_) => jsonBody(202, {'job': 'a', 'poll_after': 4}));
      final c = _container(adapter);
      await tester.pumpWidget(app(c));
      await tester.pump();
      final toggle = find.byKey(const ValueKey('translate-pill'));
      await tester.tap(toggle);
      await _settleWidgets(tester);
      await tester.tap(toggle);
      await tester.pump(const Duration(seconds: 5));
      expect(adapter.requests, hasLength(1));
      expect(find.textContaining('Queued'), findsNothing);
    });

    testWidgets('retry waits for the server cooldown and never sends automatically', (tester) async {
      var attempts = 0;
      final adapter = FakeAdapter((_) => ++attempts == 1
          ? jsonBody(429, {'retry_after': 65})
          : jsonBody(200, _translated()));
      final c = _container(adapter);
      await tester.pumpWidget(app(c));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('translate-pill')));
      await _settleWidgets(tester);
      expect(find.textContaining('translation provider has reached its limit'), findsOneWidget);
      expect(find.textContaining('1:05'), findsOneWidget);
      final retry = find.byKey(const ValueKey('translate-retry'));
      expect(retry, findsNothing);
      await tester.pump(const Duration(seconds: 65));
      expect(retry, findsOneWidget);
      expect(adapter.requests, hasLength(1));
      await tester.tap(retry);
      await _settleWidgets(tester);
      expect(adapter.requests, hasLength(2));
      expect(find.text('My darling'), findsOneWidget);
      expect(retry, findsNothing);
    });

    testWidgets('local throttling counts down without blaming the provider', (tester) async {
      final c = _container(FakeAdapter((_) => jsonBody(429, {
        'error': 'Too many requests', 'retry_after_s': 2.2,
      })));
      await tester.pumpWidget(app(c));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('translate-pill')));
      await _settleWidgets(tester);
      expect(find.textContaining('Too many translation requests in a row'), findsOneWidget);
      expect(find.textContaining('0:03'), findsOneWidget);
      expect(find.textContaining('provider'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(find.byKey(const ValueKey('translate-retry')), findsOneWidget);
    });

    testWidgets('a rejected provider request shows no quota warning', (tester) async {
      final c = _container(FakeAdapter((_) => jsonBody(502, {
        'reason': 'provider_rejected', 'error': 'private detail',
      })));
      await tester.pumpWidget(app(c));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('translate-pill')));
      await _settleWidgets(tester);
      expect(find.textContaining('provider rejected'), findsOneWidget);
      expect(find.textContaining('private detail'), findsNothing);
      expect(find.textContaining('limit'), findsNothing);
      expect(find.text(_texts.first), findsOneWidget);
    });

    testWidgets('quota status leaves original lyrics readable and avoids duplicate retries', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final adapter = FakeAdapter((_) => jsonBody(429, {'error': 'limit'}));
      final c = _container(adapter);
      await tester.pumpWidget(app(c));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('translate-pill')));
      await _settleWidgets(tester);
      expect(find.textContaining('Translation requests are temporarily limited'), findsOneWidget);
      expect(find.text(_texts.first), findsOneWidget);
      expect(find.byKey(const ValueKey('translate-retry')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('pronounce-pill')));
      await _settleWidgets(tester);
      expect(adapter.requests, hasLength(1));
      final pill = find.byKey(const ValueKey('translate-pill'));
      final start = tester.getTopLeft(pill);
      await tester.drag(find.text(_texts.first), const Offset(0, -160));
      await tester.pump();
      expect(tester.getTopLeft(pill), start);
      expect(tester.takeException(), isNull);
    });

    testWidgets('pronunciation alone never reports an English translation', (tester) async {
      final c = _container(FakeAdapter((_) => jsonBody(200, {
        'same_language': true,
        'lines': [for (final _ in _texts) {'pronunciation': ''}],
      })));
      await tester.pumpWidget(app(c));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pronounce-pill')));
      await _settleWidgets(tester);
      expect(find.text('No separate pronunciation available'), findsOneWidget);
      expect(find.text('Already in English'), findsNothing);
    });

    testWidgets('a failed translation says so and offers to retry', (tester) async {
      final c = _container(FakeAdapter((_) => jsonBody(500, {'error': 'model busy'})));
      await tester.pumpWidget(app(c));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('translate-pill')));
      await _settleWidgets(tester);
      expect(find.byKey(const ValueKey('translate-retry')), findsOneWidget);
      expect(find.textContaining('model busy'), findsOneWidget);
    });
  });
}
