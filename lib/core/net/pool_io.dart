import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// One dart:io [HttpClient] for the whole app. It keeps a connection pool per
/// host, so every feature that talks to the same server reuses an open socket
/// (and its TLS session) instead of paying DNS + TCP + TLS again.
final HttpClient _pool = _make();

/// Debug builds only: `--dart-define=NAVI_NO_POOL=true` gives every client its
/// own pool again (the old behaviour), so before/after can be measured with the
/// same build.
const bool _noPool = bool.fromEnvironment('NAVI_NO_POOL');

int _connections = 0;

HttpClient _make() {
  final c = HttpClient();
  if (!_noPool) {
    // The default 15 s drops a warm socket between two screens; a minute still
    // sits under what the tunnel keeps open, and the retry rules cover a stale one.
    c.idleTimeout = const Duration(seconds: 60);
  }
  if (kDebugMode) {
    c.connectionFactory = (uri, proxyHost, proxyPort) {
      final id = ++_connections;
      final sw = Stopwatch()..start();
      // HttpClient does not add TLS to a factory's socket: an https request on
      // a plain one goes out unencrypted, password and all. (Through a proxy
      // it does, after its CONNECT.)
      final Future<ConnectionTask<Socket>> connecting = proxyHost != null
          ? Socket.startConnect(proxyHost, proxyPort!)
          : uri.scheme == 'https'
              ? SecureSocket.startConnect(uri.host, uri.port)
              : Socket.startConnect(uri.host, uri.port);
      return connecting.then((task) {
        task.socket.then((_) => debugPrint('[net] new connection #$id connect=${sw.elapsedMilliseconds}ms'), onError: (_) {});
        return task;
      });
    };
  }
  return c;
}

HttpClientAdapter createPooledAdapter() => IOHttpClientAdapter(createHttpClient: () => _noPool ? _make() : _pool);

http.Client createPooledClient() => IOClient(_noPool ? _make() : _pool);
