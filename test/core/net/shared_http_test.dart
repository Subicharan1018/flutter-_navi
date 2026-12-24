import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/net/shared_http.dart';

void main() {
  late HttpServer server;
  final ports = <int>[];

  setUp(() async {
    ports.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      ports.add(req.connectionInfo!.remotePort);
      req.response
        ..write('ok')
        ..close();
    });
  });
  tearDown(() => server.close(force: true));

  test('separate Dio clients reuse one socket to the same host', () async {
    final base = 'http://127.0.0.1:${server.port}';
    final a = Dio(BaseOptions(baseUrl: base))..also(usePooledConnections);
    final b = Dio(BaseOptions(baseUrl: base))..also(usePooledConnections);
    await a.get<String>('/x');
    await b.get<String>('/y');
    await a.get<String>('/z');
    expect(ports.length, 3);
    expect(ports.toSet().length, 1, reason: 'all three requests should ride one connection');
  });

  test('the shared package:http client uses the same pool and survives close()', () async {
    final base = 'http://127.0.0.1:${server.port}';
    final dio = Dio(BaseOptions(baseUrl: base));
    usePooledConnections(dio);
    final client = sharedHttpClient();
    await dio.get<String>('/a');
    await client.get(Uri.parse('$base/b'));
    client.close();
    await sharedHttpClient().get(Uri.parse('$base/c'));
    expect(ports.toSet().length, 1);
  });

  test('an https request is encrypted on the wire', () async {
    final raw = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final first = Completer<int>();
    raw.listen((s) => s.listen((bytes) {
          if (!first.isCompleted) first.complete(bytes.first);
          s.destroy();
        }));
    final dio = Dio();
    usePooledConnections(dio);
    await expectLater(dio.get<String>('https://127.0.0.1:${raw.port}/x'), throwsA(isA<DioException>()));
    // 0x16 opens a TLS handshake; a plain request would start with "G".
    expect(await first.future, 0x16);
    await raw.close();
  });
}

extension<T> on T {
  void also(void Function(T) f) => f(this);
}
