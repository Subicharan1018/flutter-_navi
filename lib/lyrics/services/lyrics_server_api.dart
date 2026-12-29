import 'package:dio/dio.dart';

import '../models/lyric_translation.dart';

/// A lyrics-server request failed. [message] is safe to show as is.
class LyricsServerException implements Exception {
  final String message;
  final int? statusCode;
  final int? retryAfter;
  const LyricsServerException(this.message, {this.statusCode, this.retryAfter});

  @override
  String toString() => message;
}

/// What `GET /lyrics/fetch` answers: [lrc] is enhanced LRC (word tags
/// `<mm:ss.xx>` inside a timed line), [sync] is `word`, `line` or `plain`.
class ProxyLyrics {
  final String source;
  final String sync;
  final String lrc;
  const ProxyLyrics({required this.source, required this.sync, required this.lrc});

  /// Null-safe: an answer without text is not an answer.
  static ProxyLyrics? tryParse(Map<String, dynamic> json) {
    final lrc = json['lrc']?.toString() ?? '';
    if (lrc.trim().isEmpty) return null;
    return ProxyLyrics(
      source: json['source']?.toString() ?? '',
      sync: json['sync']?.toString() ?? 'line',
      lrc: lrc.trim(),
    );
  }

  static ProxyLyrics? fromJson(Map<String, dynamic> json) => tryParse(json);
}

typedef TranslationProgress = ({String phase, int completed, int total, int wait});

/// Client for the shuffle server's lyrics routes: translation and
/// pronunciation (`POST /lyrics/translate`) and search by lyrics
/// (`GET /search/lyrics`). Build the Dio with `createShuffleDio`.
class LyricsServerApi {
  final Dio _dio;
  const LyricsServerApi(this._dio);

  /// Translates [lines] (the song's lyric lines in order, blanks included) to
  /// [target]. The result lines are index-aligned with [lines]. The server
  /// asks its LLM once per song and target, then serves it from its cache; the
  /// first call can take a while, hence the long receive timeout.
  Future<LyricsTranslation> translate({
    required String songId,
    required String title,
    required String artist,
    required List<String> lines,
    String target = 'en',
    int playCount = 0,
    void Function(TranslationProgress)? onProgress,
    bool Function()? isActive,
  }) => _wrap(() async {
    var r = await _dio.post<Map<String, dynamic>>(
      '/lyrics/translate',
      data: {
        'song_id': songId,
        'title': title,
        'artist': artist,
        'target': target,
        'background': true,
        'play_count': playCount,
        'lines': lines,
      },
      options: Options(receiveTimeout: const Duration(seconds: 90)),
    );
    // Old servers and complete cache hits return the final result directly.
    String? job;
    var failures = 0;
    while (r.statusCode == 202) {
      final data = r.data ?? const {};
      final token = data['job'];
      if (token is! String || token.isEmpty || (job != null && job != token)) {
        throw const LyricsServerException('Invalid translation progress. Try again.');
      }
      job = token;
      if (isActive?.call() == false) throw const LyricsServerException('Translation continues in the background.');
      onProgress?.call((
        phase: data['state'] as String? ?? 'queued',
        completed: data['completed'] as int? ?? 0,
        total: data['total'] as int? ?? 0,
        wait: data['retry_after'] as int? ?? 0,
      ));
      final delay = (data['poll_after'] as int? ?? 4).clamp(2, 15);
      await Future<void>.delayed(Duration(seconds: delay));
      if (isActive?.call() == false) throw const LyricsServerException('Translation continues in the background.');
      try {
        r = await _dio.get<Map<String, dynamic>>(
          '/lyrics/translation-status',
          queryParameters: {'job': job},
          options: Options(receiveTimeout: const Duration(seconds: 15)),
        );
        failures = 0;
      } on DioException catch (e) {
        if (e.response != null || ++failures > 3) rethrow;
      }
    }
    try {
      return LyricsTranslation.fromJson(r.data ?? const {}, expectedLines: lines.length);
    } on FormatException {
      throw const LyricsServerException('The translation doesn’t match these lyrics. Try again.');
    }
  });

  /// Songs whose lyrics contain [query], best match first.
  Future<List<LyricMatch>> searchLyrics(String query, {int limit = 20}) =>
      _wrap(() async {
        final r = await _dio.get<Map<String, dynamic>>(
          '/search/lyrics',
          queryParameters: {'q': query, 'limit': limit},
        );
        final raw = r.data?['results'];
        return [
          if (raw is List)
            for (final m in raw)
              if (m is Map) LyricMatch.fromJson(Map<String, dynamic>.from(m)),
        ];
      });

  /// Synced lyrics from the third-party [sources] (`LyricsSource.wire` names,
  /// in the order to try), fetched and cached per song by the server. Null when
  /// every source answered and none has the song (404, or 200 without text);
  /// throws [LyricsServerException] for anything else — including a 404 that
  /// says `retry: true` (a source did not answer) — so the caller can tell
  /// "nobody has it" from "could not find out" and fall back.
  ///
  /// [refresh] asks the server to ignore a remembered "nobody has it" and ask
  /// its sources again (the server limits it to a few times an hour).
  Future<ProxyLyrics?> fetchSynced({
    required String songId,
    required String title,
    required String artist,
    required String album,
    required int durationSeconds,
    required List<String> sources,
    String? spotifyId,
    bool refresh = false,
  }) => _wrap(() async {
    try {
      final r = await _dio.get<Map<String, dynamic>>(
        '/lyrics/fetch',
        queryParameters: {
          'song_id': songId,
          'title': title,
          'artist': artist,
          if (album.isNotEmpty) 'album': album,
          if (durationSeconds > 0) 'duration': durationSeconds,
          'sources': sources.join(','),
          if (spotifyId != null && spotifyId.isNotEmpty) 'spotify_id': spotifyId,
          if (refresh) 'refresh': 1,
        },
        options: Options(receiveTimeout: const Duration(seconds: 25)),
      );
      return ProxyLyrics.fromJson(r.data ?? const {});
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        final body = e.response?.data;
        if (body is Map && body['retry'] == true) {
          throw LyricsServerException(
            body['error'] is String ? body['error'] as String : 'The lyrics sources did not answer.',
            statusCode: 404,
          );
        }
        return null;
      }
      rethrow;
    }
  });

  Future<T> _wrap<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      final body = e.response?.data;
      final serverMessage = body is Map && body['error'] is String
          ? body['error'] as String
          : null;
      if (e.requestOptions.path == '/lyrics/translate' || e.requestOptions.path == '/lyrics/translation-status') {
        final reason = body is Map ? body['reason'] : null;
        if (code == 429) {
          // The server's per-user limiter returns fractional seconds. The
          // translation provider's cooldown is shared and uses whole seconds.
          final local = body is Map && body.containsKey('retry_after_s');
          final delay = body is Map ? body['retry_after_s'] ?? body['retry_after'] : null;
          final seconds = delay is num && delay.isFinite && delay >= 0
              ? (delay == 0 ? 1 : delay.ceil())
              : int.tryParse(e.response?.headers.value('retry-after') ?? '');
          throw LyricsServerException(
            local
                ? 'Too many translation requests in a row.'
                : reason == 'provider_limit' || (body is Map && body.containsKey('retry_after'))
                    ? 'The translation provider has reached its limit.'
                    : 'Translation requests are temporarily limited.',
            statusCode: code,
            retryAfter: seconds != null && seconds > 0 ? seconds : null,
          );
        }
        if (code == 502 && reason == 'provider_rejected') {
          throw const LyricsServerException(
            'The translation provider rejected this request. Original lyrics are still available.',
            statusCode: 502,
          );
        }
      }
      throw LyricsServerException(switch (code) {
        null => 'Can’t reach the server. Check your connection.',
        401 => 'Sign in again to use lyrics tools.',
        429 => serverMessage ?? 'Too many requests. Try again in a minute.',
        _ => serverMessage ?? 'The lyrics service isn’t available right now.',
      }, statusCode: code);
    }
  }
}
