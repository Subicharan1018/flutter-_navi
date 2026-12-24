import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'pool_stub.dart' if (dart.library.io) 'pool_io.dart' as pool;

/// Makes [dio] use the app-wide connection pool instead of its own.
/// Every Dio built through here shares sockets with every other one.
void usePooledConnections(Dio dio) {
  dio.httpClientAdapter = pool.createPooledAdapter();
  if (kDebugMode) {
    dio.httpClientAdapter = _CountingAdapter(dio.httpClientAdapter);
    dio.interceptors.add(NetTimingInterceptor());
  }
}

const bool _noPool = bool.fromEnvironment('NAVI_NO_POOL');

http.Client? _shared;

/// The shared `package:http` client. Closing it does nothing: the pool outlives
/// any one service (a service that is disposed must not tear down the sockets
/// the rest of the app is using).
http.Client sharedHttpClient() {
  if (kDebugMode && _noPool) return _TimedClient(pool.createPooledClient());
  return _shared ??= _NoCloseClient(kDebugMode ? _TimedClient(pool.createPooledClient()) : pool.createPooledClient());
}

class _NoCloseClient extends http.BaseClient {
  _NoCloseClient(this._inner);
  final http.Client _inner;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _inner.send(request);
  @override
  void close() {}
}

/// Debug-only: one short line per request. Method, path (never the query, which
/// carries Subsonic tokens), status, time to headers and total time, and for an
/// answer the size of the body and how it was compressed. `bytes` is the size
/// after unpacking; `wire` is what crossed the network, shown only when the
/// server declared it (a chunked answer doesn't).
void _logRequest(String method, Uri uri, Object status, int firstByteMs, int totalMs,
    {int? bytes, int? wire, String? encoding}) {
  final size = bytes == null ? '' : ' bytes=$bytes${wire == null ? '' : ' wire=$wire'} enc=${encoding ?? 'none'}';
  debugPrint('[net] $method ${uri.path} $status${firstByteMs < 0 ? '' : ' first=${firstByteMs}ms'} total=${totalMs}ms$size');
}

const _bytesKey = '_net_bytes';

/// Counts a Dio answer's body as it streams past, for the log line: by the time
/// an interceptor sees it, it has already been parsed.
class _CountingAdapter implements HttpClientAdapter {
  _CountingAdapter(this._inner);
  final HttpClientAdapter _inner;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final body = await _inner.fetch(options, requestStream, cancelFuture);
    var n = 0;
    options.extra[_bytesKey] = 0;
    body.stream = body.stream.map((chunk) {
      options.extra[_bytesKey] = n += chunk.length;
      return chunk;
    });
    return body;
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);
}

class NetTimingInterceptor extends Interceptor {
  static const _key = '_net_sw';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra[_key] = Stopwatch()..start();
    handler.next(options);
  }

  void _done(RequestOptions o, Object status, Headers? headers) {
    final sw = o.extra[_key];
    if (sw is! Stopwatch) return;
    final ms = sw.elapsedMilliseconds;
    _logRequest(o.method, o.uri, status, -1, ms,
        bytes: o.extra[_bytesKey] as int?,
        wire: int.tryParse(headers?.value('content-length') ?? ''),
        encoding: headers?.value('content-encoding'));
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    _done(response.requestOptions, response.statusCode ?? 0, response.headers);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    _done(err.requestOptions, err.response?.statusCode ?? err.type.name, err.response?.headers);
    handler.next(err);
  }
}

class _TimedClient extends http.BaseClient {
  _TimedClient(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final sw = Stopwatch()..start();
    try {
      final res = await _inner.send(request);
      final first = sw.elapsedMilliseconds;
      var bytes = 0;
      final body = res.stream.transform(StreamTransformer<List<int>, List<int>>.fromHandlers(
        handleData: (chunk, sink) {
          bytes += chunk.length;
          sink.add(chunk);
        },
        handleDone: (sink) {
          _logRequest(request.method, request.url, res.statusCode, first, sw.elapsedMilliseconds,
              bytes: bytes, wire: res.contentLength, encoding: res.headers['content-encoding']);
          sink.close();
        },
      ));
      return http.StreamedResponse(body, res.statusCode,
          contentLength: res.contentLength,
          request: res.request,
          headers: res.headers,
          isRedirect: res.isRedirect,
          persistentConnection: res.persistentConnection,
          reasonPhrase: res.reasonPhrase);
    } catch (e) {
      _logRequest(request.method, request.url, e.runtimeType, sw.elapsedMilliseconds, sw.elapsedMilliseconds);
      rethrow;
    }
  }

  @override
  void close() => _inner.close();
}
