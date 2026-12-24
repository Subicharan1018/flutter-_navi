// Both shared clients ask for gzip and unpack it, and the debug log says how
// much arrived without ever printing a query or a header.

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/net/shared_http.dart';

void main() {
  test('gzip is asked for, unpacked and logged without the query or headers', () async {
    final asked = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = true;
    server.listen((req) {
      asked.add(req.headers.value('accept-encoding'));
      req.response
        ..headers.contentType = ContentType.text
        ..write('a' * 4000)
        ..close();
    });
    addTearDown(() => server.close(force: true));

    final lines = <String>[];
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => lines.add(message ?? '');
    addTearDown(() => debugPrint = print);

    final base = 'http://127.0.0.1:${server.port}';
    final dio = Dio();
    usePooledConnections(dio);
    final viaDio = await dio.get<String>('$base/dio?t=secret', options: Options(headers: {'authorization': 'Basic secret'}));
    final viaHttp = await sharedHttpClient().get(Uri.parse('$base/http?t=secret'));
    debugPrint = print;

    expect(asked, everyElement(contains('gzip')));
    expect(viaDio.data!.length, 4000);
    expect(viaHttp.body.length, 4000);
    final net = lines.where((l) => l.startsWith('[net] GET')).toList();
    expect(net, hasLength(2));
    expect(net, everyElement(allOf(contains('bytes=4000'), contains('enc=gzip'))));
    expect(lines.join('\n'), isNot(contains('secret')));
  });
}
