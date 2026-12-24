import 'dart:math' as math;
// =============================================================================
// ShuffleApiService — Dio-based HTTP client for the Smart Shuffle server.
//
// Base URL: https://shuffle.subimusic.me (hardcoded — no user config needed)
// Auth:     HTTP Basic Auth with Navidrome username:password
//
// Endpoints (v4.0.0):
//   GET  /health
//   GET  /weather
//   POST /next
//   POST /feedback
//   GET  /model/status
//   GET  /predict/always-hear
//   GET  /predict/discovery
//   GET  /listening-log/stats
//   GET  /listening-log/history
//   GET  /listening-log/composers
//   GET  /listening-log/song
//   GET  /listening-log/contribution-graph
//   GET  /catalog/songs
// =============================================================================

import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/health_response.dart';
import '../models/intent_response.dart';
import '../models/next_response.dart';
import '../models/feedback_request.dart';
import '../models/model_status_response.dart';
import '../models/listening_stats_response.dart';
import '../models/listening_history_response.dart';
import '../models/contribution_graph_response.dart';
import '../models/song_deep_dive_response.dart';
import '../models/predict_response.dart';
import '../models/replay_response.dart';
import '../repositories/shuffle_exception.dart';
import '../../../../core/endpoints.dart';
import '../../../../core/net/shared_http.dart';
import '../../../../core/web_session.dart';

/// The canonical base URL for the Smart Shuffle hosted service.
/// `--dart-define=NAVIVIBE_SHUFFLE_URL=...` points a build (a local web test,
/// say) at another server; release builds use the default.
const _kShuffleBaseUrl = Endpoints.shuffle;

/// The Dio client every caller of shuffle.subimusic.me shares: Basic auth read
/// from [credentialsSupplier] on each request (so credentials loaded after
/// construction are honoured; empty ones send no header and get a 401), and
/// retries only where the server provably did no work. Also used by the
/// "Search online" client (features/online_fetch), which talks to the same
/// server's /fetch routes.
Dio createShuffleDio((String, String) Function() credentialsSupplier, {String logTag = 'ShuffleApi'}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: _kShuffleBaseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      headers: {'Accept': 'application/json'},
    ),
  );
  usePooledConnections(dio);
  dio.interceptors.add(_BasicAuthInterceptor(credentialsSupplier));
  dio.interceptors.add(_RetryInterceptor(dio));
  if (kDebugMode) {
    dio.interceptors.add(
      LogInterceptor(
        // Headers carry the password (Basic auth), so they stay out of the log.
        requestHeader: false,
        responseHeader: false,
        requestBody: false,
        responseBody: false,
        logPrint: (obj) => debugPrint('[$logTag] $obj'),
      ),
    );
  }
  return dio;
}

class ShuffleApiService {
  final Dio _dio;

  ShuffleApiService({required String username, required String password})
    : _dio = createShuffleDio(() => (username, password));

  // Named constructor that accepts a live credentials supplier — used by
  // shuffleApiServiceProvider so auth is always taken from the latest
  // SettingsState rather than from a snapshot captured at construction time.
  ShuffleApiService.withSupplier((String, String) Function() credentialsSupplier)
    : _dio = createShuffleDio(credentialsSupplier);

  // ---------------------------------------------------------------------------
  // GET /health
  // ---------------------------------------------------------------------------

  /// Returns server health + current weather. No auth required by the server,
  /// but we still send credentials so the connection is validated.
  Future<HealthResponse> getHealth() async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>('/health');
      return HealthResponse.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // GET /weather
  // ---------------------------------------------------------------------------

  /// Returns current weather. No auth required.
  Future<WeatherInfo> getWeather() async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>('/weather');
      return WeatherInfo.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // POST /next
  // ---------------------------------------------------------------------------

  /// Fetches the next shuffle queue.
  ///
  /// [source] — 'smart' | 'playlist' | 'all_songs' | 'candidates'
  /// [playlistId] — Navidrome playlist ID (triggers playlist mode)
  /// [count] — number of songs to return
  /// [depth] — session depth (affects exploration)
  /// [playlistName] — name of current playlist (sets genre streak)
  /// [genreStreakType] — genre of current streak
  /// [genreStreakCount] — consecutive songs in current streak
  /// [playedTitles] — titles played this session (excluded from results)
  /// [recentListenRatios] — last N listen ratios (0.0–1.0)
  /// [lastEndReason] — why the last song ended
  Future<NextResponse> getNext({
    String source = 'smart',
    String? playlistId,
    int count = 15,
    int depth = 0,
    String? playlistName,
    String genreStreakType = '',
    int genreStreakCount = 0,
    List<String> playedTitles = const [],
    List<double> recentListenRatios = const [],
    String lastEndReason = '',
    List<String> candidates = const [],
    bool reshuffle = false,
    List<String> excludedTitles = const [],
    String seedTitle = '',
  }) async {
    return _wrap(() async {
      final body = <String, dynamic>{
        'source': source,
        'count': count,
        'depth': depth,
        // Explicit pairing-chain seed: the song playing now, so the server
        // chains transitions from it regardless of played_titles dedup.
        if (seedTitle.isNotEmpty) 'seed_title': seedTitle,
        if (playlistId != null && playlistId.isNotEmpty)
          'playlist_id': playlistId,
        if (playlistName != null && playlistName.isNotEmpty)
          'playlist_name': playlistName,
        if (genreStreakType.isNotEmpty) 'genre_streak_type': genreStreakType,
        if (genreStreakCount > 0) 'genre_streak_count': genreStreakCount,
        // Sent as a JSON array (not comma-joined) so titles containing commas are
        // not corrupted — matches recent_listen_ratios / excluded_titles encoding.
        if (playedTitles.isNotEmpty) 'played_titles': playedTitles,
        if (recentListenRatios.isNotEmpty)
          'recent_listen_ratios': recentListenRatios,
        if (lastEndReason.isNotEmpty) 'last_end_reason': lastEndReason,
        if (candidates.isNotEmpty) 'candidates': candidates,
        // Reshuffle fields — sent as JSON array (not comma-joined)
        if (reshuffle) 'reshuffle': true,
        if (excludedTitles.isNotEmpty) 'excluded_titles': excludedTitles,
      };

      final response = await _dio.post<Map<String, dynamic>>(
        '/next',
        data: body,
        options: Options(contentType: 'application/json'),
      );

      return NextResponse.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // Predictive Endpoints (v4.0.0)
  // ---------------------------------------------------------------------------

  /// GET /predict/always-hear
  /// Returns personalized top-N ranked songs for the current context.
  Future<PredictResponse> getPredictAlwaysHear({
    int limit = 20,
    int? weatherCode,
  }) async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/predict/always-hear',
        queryParameters: {
          'limit': limit,
          'weather_code': ?weatherCode,
        },
      );
      return PredictResponse.fromJson(
        response.data!,
        PredictMode.alwaysHear,
      );
    });
  }

  /// GET /predict/discovery
  /// Returns unexplored/rarely-played songs ranked by audio taste fit.
  Future<PredictResponse> getPredictDiscovery({
    int limit = 20,
    int maxPriorPlays = 2,
    int? weatherCode,
  }) async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/predict/discovery',
        queryParameters: {
          'limit': limit,
          'max_prior_plays': maxPriorPlays,
          'weather_code': ?weatherCode,
        },
      );
      return PredictResponse.fromJson(
        response.data!,
        PredictMode.discovery,
      );
    });
  }

  /// POST /predict/playlist-suggestions
  /// Library songs that would fit a playlist, each with a one-line reason.
  /// [exclude] are ids already shown; a server without playlist-suggestions-v2 ignores it.
  Future<List<({String id, String why})>> getPlaylistSuggestions(List<String> songIds,
      {int limit = 10, List<String> exclude = const []}) async {
    return _wrap(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/predict/playlist-suggestions',
        data: {'song_ids': songIds, 'limit': limit, if (exclude.isNotEmpty) 'exclude': exclude.take(200).toList()},
        options: Options(contentType: 'application/json'),
      );
      final list = (response.data?['suggestions'] as List<dynamic>? ?? []).whereType<Map>();
      return [
        for (final s in list)
          if (s['navidrome_id'] != null) (id: s['navidrome_id'].toString(), why: s['why']?.toString() ?? ''),
      ];
    });
  }

  // ---------------------------------------------------------------------------
  // POST /feedback
  // ---------------------------------------------------------------------------

  /// Records a played track so the model learns the user's taste.
  Future<void> postFeedback(FeedbackRequest request) async {
    await _wrap(() async {
      await _dio.post<void>(
        '/feedback',
        data: request.toJson(),
        options: Options(contentType: 'application/json'),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // POST /feedback/impressions
  // ---------------------------------------------------------------------------

  /// Records which recommended titles were surfaced ([shown]) and which the
  /// user actually played ([played]). Songs repeatedly shown but never played
  /// are demoted on the next model rebuild. Fire-and-forget; never throws.
  Future<void> postImpressions({
    required List<String> shown,
    required List<String> played,
  }) async {
    if (shown.isEmpty) return;
    try {
      await _dio.post<void>(
        '/feedback/impressions',
        // batch_id lets the server count a re-sent batch once.
        data: {'shown': shown, 'played': played, 'batch_id': const Uuid().v4()},
        options: Options(contentType: 'application/json'),
      );
    } catch (_) {
      // Telemetry only — swallow errors so playback is never affected.
    }
  }

  // ---------------------------------------------------------------------------
  // GET /model/status
  // ---------------------------------------------------------------------------

  /// Returns the current state of the user's personal model.
  Future<ModelStatusResponse> getModelStatus() async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>('/model/status');
      return ModelStatusResponse.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // GET /listening-log/stats
  // ---------------------------------------------------------------------------

  /// Returns aggregate listening statistics for the given [period].
  /// [period] must be one of: daily | weekly | monthly | all
  Future<ListeningStatsResponse> getListeningStats({
    String period = 'weekly',
  }) async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/listening-log/stats',
        queryParameters: {'period': period},
      );
      return ListeningStatsResponse.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // GET /listening-log/history
  // ---------------------------------------------------------------------------

  /// Returns paginated play history with optional filters.
  Future<ListeningHistoryResponse> getListeningHistory({
    int limit = 50,
    int offset = 0,
    String? artist,
    String? title,
    String period = 'all',
  }) async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/listening-log/history',
        queryParameters: {
          'limit': limit,
          'offset': offset,
          'period': period,
          if (artist != null && artist.isNotEmpty) 'artist': artist,
          if (title != null && title.isNotEmpty) 'title': title,
        },
      );
      return ListeningHistoryResponse.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // GET /listening-log/contribution-graph
  // ---------------------------------------------------------------------------

  Future<ContributionGraphResponse> getContributionGraph() async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/listening-log/contribution-graph',
      );
      return ContributionGraphResponse.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // GET /listening-log/composers
  // ---------------------------------------------------------------------------

  /// Returns the composer loyalty table.
  Future<List<Map<String, dynamic>>> getComposers() async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/listening-log/composers',
      );
      final data = response.data!;
      return (data['composers'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    });
  }

  // ---------------------------------------------------------------------------
  // GET /listening-log/song
  // ---------------------------------------------------------------------------

  /// Returns the full history for a single song across all context buckets.
  Future<SongDeepDiveResponse> getSongDeepDive({required String title}) async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/listening-log/song',
        queryParameters: {'title': title},
      );
      return SongDeepDiveResponse.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // GET /replay  &  GET /replay/<year>/<month>
  // ---------------------------------------------------------------------------

  /// Returns the yearly listening Replay for [year] (defaults to current year
  /// on the server when null). Corresponds to GET /replay?year=`<year>`.
  Future<YearlyReplayResponse> getYearlyReplay({int? year}) async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/replay',
        queryParameters: {'year': ?year},
      );
      return YearlyReplayResponse.fromJson(response.data!);
    });
  }

  /// Returns the monthly listening Replay deep-dive for a specific
  /// [year]/[month]. Corresponds to GET `/replay/<year>/<month>`.
  Future<MonthlyReplayResponse> getMonthlyReplay({
    required int year,
    required int month,
  }) async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>(
        '/replay/$year/$month',
      );
      return MonthlyReplayResponse.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // GET /catalog/songs
  // ---------------------------------------------------------------------------

  /// The catalog document as raw JSON text plus its ETag. Pass the ETag of
  /// the copy already held: when nothing changed the server answers 304 and
  /// this returns null (the cached copy is current).
  Future<({String body, String? etag})?> getCatalog({String? etag}) => _getConditional('/catalog/songs', etag);

  // ---------------------------------------------------------------------------
  // GET /credits/films — film, year, directors, music directors, track lists
  // ---------------------------------------------------------------------------

  /// Same ETag contract as [getCatalog]. A server without film-credits-v1
  /// answers 404, which surfaces as an error the caller treats as "no data".
  Future<({String body, String? etag})?> getCreditsFilms({String? etag}) => _getConditional('/credits/films', etag);

  Future<({String body, String? etag})?> _getConditional(String path, String? etag) async {
    return _wrap(() async {
      final response = await _dio.get<String>(
        path,
        options: Options(
          responseType: ResponseType.plain,
          headers: {'If-None-Match': ?etag},
          validateStatus: (s) => s != null && (s == 304 || (s >= 200 && s < 300)),
        ),
      );
      if (response.statusCode == 304) return null;
      return (body: response.data ?? '', etag: response.headers.value('etag'));
    });
  }

  // ---------------------------------------------------------------------------
  // GET /id-map — song ids replaced by the last Navidrome upgrade
  // ---------------------------------------------------------------------------

  /// `(epoch, {oldId: newId})`. `epoch` is null before any upgrade. The app
  /// remaps its local data once per epoch (see id_migration_provider).
  Future<(String?, Map<String, String>)> getIdMap() async {
    return _wrap(() async {
      final response = await _dio.get<Map<String, dynamic>>('/id-map');
      final d = response.data ?? const {};
      final map = (d['map'] as Map?) ?? const {};
      return (d['epoch'] as String?, {for (final e in map.entries) e.key.toString(): e.value.toString()});
    });
  }

  // ---------------------------------------------------------------------------
  // POST /intent — "describe a mix"
  // ---------------------------------------------------------------------------

  /// Turns [text] ("calm Tamil melodies for night") into the library titles
  /// that fit it. The server may ask an AI model first (up to ~20 s), so this
  /// call waits longer than the default receive timeout.
  Future<IntentResponse> interpretIntent(String text) async {
    return _wrap(() async {
      final response = await _dio.post<Map<String, dynamic>>(
        '/intent',
        data: {'text': text},
        options: Options(receiveTimeout: const Duration(seconds: 40)),
      );
      return IntentResponse.fromJson(response.data!);
    });
  }

  // ---------------------------------------------------------------------------
  // Error mapping helper
  // ---------------------------------------------------------------------------

  Future<T> _wrap<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      debugPrint('[ShuffleApi] ❌ ${e.type}: ${e.message}');
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
          throw const ShuffleNetworkError();
        case DioExceptionType.badResponse:
          final code = e.response?.statusCode ?? 0;
          if (code == 401) throw const ShuffleAuthError();
          throw ShuffleServerError(code);
        default:
          throw ShuffleNetworkError(e.message ?? 'Unknown network error');
      }
    } catch (e) {
      debugPrint('[ShuffleApi] ❌ unexpected: $e');
      if (e is ShuffleException) rethrow;
      throw ShuffleNetworkError(e.toString());
    }
  }
}

// ---------------------------------------------------------------------------
// Retry interceptor
// ---------------------------------------------------------------------------

/// Retries only when the server provably did not do the work:
///  * 429 / 502 / 503 / 504 — rejected or unavailable (any method), honouring
///    `Retry-After` up to 5 s;
///  * connection errors and timeouts — GET only, so a slow `POST /feedback`
///    is never replayed and a play is never counted twice.
/// Exponential backoff with jitter so many clients don't retry in lockstep.
class _RetryInterceptor extends Interceptor {
  final Dio _dio;
  static const _maxRetries = 2;
  static final _rng = math.Random();

  _RetryInterceptor(this._dio);

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final req = err.requestOptions;
    final attempt = (req.extra['retry_attempt'] as int?) ?? 0;
    final code = err.response?.statusCode;
    final rejected = code == 429 || code == 502 || code == 503 || code == 504;
    final transient = req.method == 'GET' &&
        (err.type == DioExceptionType.connectionError ||
            err.type == DioExceptionType.connectionTimeout ||
            err.type == DioExceptionType.receiveTimeout);
    if (attempt >= _maxRetries || !(rejected || transient)) {
      return handler.next(err);
    }
    final retryAfter = int.tryParse(err.response?.headers.value('retry-after') ?? '');
    if (retryAfter != null && retryAfter > 5) return handler.next(err);
    final backoffMs = retryAfter != null
        ? retryAfter * 1000
        : (400 * math.pow(3, attempt)).toInt() + _rng.nextInt(250);
    await Future<void>.delayed(Duration(milliseconds: backoffMs));
    req.extra['retry_attempt'] = attempt + 1;
    try {
      handler.resolve(await _dio.fetch<dynamic>(req));
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}

// ---------------------------------------------------------------------------
// Basic Auth interceptor
// ---------------------------------------------------------------------------

/// Reads credentials dynamically on each request so settings loaded after
/// construction (e.g. from Hive at app startup) are always honoured.
class _BasicAuthInterceptor extends Interceptor {
  final (String, String) Function() _supplier;

  _BasicAuthInterceptor(this._supplier);

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (options.path != '/health' && options.path != '/weather') {
      final (username, password) = _supplier();
      if (WebSession.isPlaceholder(password)) {
        // Browser: the Navidrome JWT, never a password (see WebSession).
        final bearer = WebSession.authorizationHeader();
        if (bearer != null) options.headers['Authorization'] = bearer;
      } else if (username.isNotEmpty && password.isNotEmpty) {
        options.headers['Authorization'] =
            'Basic ${base64Encode(utf8.encode('$username:$password'))}';
      }
    }
    super.onRequest(options, handler);
  }
}
