import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/online_fetch/data/fetch_models.dart';
import 'package:navivibe/features/online_fetch/data/online_fetch_api.dart';
import 'package:navivibe/features/online_fetch/logic/online_fetch_providers.dart';
import 'package:navivibe/features/recognize/data/recognize_models.dart';
import 'package:navivibe/features/recognize/logic/identified_download.dart';

const _match = {
  'recognized': true,
  'title': 'Blue Moon',
  'artist': 'Echo',
  'album': 'Night',
  'score': .95,
  'auto_download_safe': true,
};

const _song = {
  'id': 12,
  'title': 'blue   moon',
  'artist': 'Echo',
  'album': 'Night',
  'kind': 'original',
  'library': 'not_found',
  'score': 100,
};

FetchSearch _results([Map<String, dynamic> changes = const {}]) =>
    FetchSearch.fromJson({
      'id': 1,
      'query': 'Blue Moon Echo',
      'status': 'done',
      'candidates': [_song],
      ...changes,
    });

class _Lookup extends Fake implements OnlineFetchApi {
  final searches = <String>[];
  final picks = <int>[];
  final reply = Completer<FetchSearch>();
  final waiting = Completer<void>();
  int polls = 0;

  @override
  Future<int> startSearch(
    String query, {
    FetchSearchType type = FetchSearchType.song,
    bool force = false,
  }) async {
    expect(force, isFalse);
    searches.add(query);
    return 1;
  }

  @override
  Future<FetchSearch> search(int id) async {
    if (++polls == 1) return _results({'llm_state': 'pending'});
    if (!waiting.isCompleted) waiting.complete();
    return reply.future;
  }

  @override
  Future<int> startDownload(int candidateId) async {
    picks.add(candidateId);
    return 45;
  }

  @override
  Future<FetchJob> job(int id) async => const FetchJob(
    id: 45,
    candidateId: 12,
    phase: FetchJobPhase.duplicate,
    songId: 'existing',
    title: 'Blue Moon',
    artist: 'Echo',
  );
}

void main() {
  final result = RecognizeResult.fromJson(_match);

  test(
    'only one exact original passes, preserving version and language labels',
    () {
      expect(exactRecording(result, _results())?.id, 12);
      for (final change in <Map<String, dynamic>>[
        {'title': 'Blue Moon (Tamil)'},
        {'artist': 'Other'},
        {'album': 'Night Live'},
        {'kind': 'dub'},
        {'kind': 'cover'},
        {'kind': 'remix'},
        {'kind': 'unknown'},
        {'type': 'playlist'},
        {'library': 'in_library'},
        {'library': null},
        {'library': 'other_version'},
        {'blocked': true},
        {'unreadable': true},
        {
          'llm': {'is_requested_song': false},
        },
      ]) {
        expect(
          exactRecording(
            result,
            _results({
              'candidates': [
                {..._song, ...change},
              ],
            }),
          ),
          isNull,
          reason: '$change',
        );
      }
    },
  );

  test('contradictory recording IDs veto even an exact text match', () {
    final known = RecognizeResult.fromJson({..._match, 'isrc': 'track-one'});
    expect(
      exactRecording(
        known,
        _results({
          'candidates': [
            {..._song, 'isrc': 'track-two'},
          ],
        }),
      ),
      isNull,
    );
  });

  test(
    'ambiguity, owned hints, incomplete and unsuccessful searches need review',
    () {
      for (final change in <Map<String, dynamic>>[
        {
          'candidates': [
            _song,
            {..._song, 'id': 13},
          ],
        },
        {
          'owned_hint': {'song_id': 'existing'},
        },
        {
          'library': {
            'verdict': 'in_library',
            'matches': [
              {'id': 'existing'},
            ],
          },
        },
        {'llm_state': 'pending'},
        {'status': 'no_results'},
        {'status': 'failed'},
        {'status': 'in_library'},
      ]) {
        expect(
          exactRecording(result, _results(change)),
          isNull,
          reason: '$change',
        );
      }
    },
  );

  group('automatic search', () {
    late _Lookup api;
    late ProviderContainer container;
    void setup({bool enabled = true}) {
      api = _Lookup();
      container = ProviderContainer(
        overrides: [
          onlineFetchEnabledProvider.overrideWith((ref) async => enabled),
          onlineFetchApiProvider.overrideWithValue(api),
        ],
      );
      addTearDown(container.dispose);
      final interval = OnlineSearchController.pollEvery;
      final jobInterval = FetchJobsController.pollEvery;
      OnlineSearchController.pollEvery = Duration.zero;
      FetchJobsController.pollEvery = Duration.zero;
      addTearDown(() {
        OnlineSearchController.pollEvery = interval;
        FetchJobsController.pollEvery = jobInterval;
      });
    }

    Future<int?> start(RecognizeResult match) {
      final provider = identifiedDownloadProvider(match);
      container.listen(provider, (_, _) {});
      return container.read(provider.future);
    }

    test('no permission or public build means no requests', () async {
      setup(enabled: false);
      expect(await start(result), isNull);
      expect(api.searches, isEmpty);
    });

    test(
      'old server, weak or incomplete recognition and owned songs stay manual',
      () async {
        setup();
        for (final entry in [
          {..._match}..remove('auto_download_safe'),
          {..._match, 'score': .75},
          {..._match, 'artist': ''},
          {
            ..._match,
            'library': [
              {'id': 'already-here'},
            ],
          },
        ]) {
          expect(await start(RecognizeResult.fromJson(entry)), isNull);
        }
        expect(api.searches, isEmpty);
      },
    );

    test(
      'waits for the final answer, then hands one job to the shared downloads list',
      () async {
        setup();
        final answer = start(result);
        await api.waiting.future;
        expect(api.searches, ['Blue Moon Echo']);
        expect(api.picks, isEmpty);
        api.reply.complete(_results());
        expect(await answer, 12);
        expect(api.polls, 2);
        expect(api.picks, [12]);
        expect(container.read(fetchJobsProvider).jobFor(12), isNotNull);
        expect(await start(RecognizeResult.fromJson(_match)), 12);
        expect(api.picks, [12]);
      },
    );

    test('a newer manual search supersedes Identify without retries', () async {
      setup();
      api.reply.complete(_results({'status': 'superseded'}));
      expect(await start(result), isNull);
      expect(api.searches, hasLength(1));
      expect(api.picks, isEmpty);
    });

    test(
      'closing Identify cancels a pending lookup before it can submit a download',
      () async {
        setup();
        final sub = container.listen(
          identifiedDownloadProvider(result),
          (_, _) {},
        );
        await api.waiting.future;
        expect(api.searches, hasLength(1));
        sub.close();
        await container.pump();
        api.reply.complete(_results());
        await container.pump();
        expect(api.picks, isEmpty);
      },
    );
  });
}
