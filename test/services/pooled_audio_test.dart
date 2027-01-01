import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/services/head_start_source.dart';
import 'package:navivibe/services/play_cache.dart';

void main() {
  late HttpServer server;
  late Directory dir;
  late PlayCache cache;
  late Uri url;
  final ports = <int>[];
  final data = Uint8List.fromList(List.generate(8192, (i) => i % 251));
  late Future<void> Function(HttpRequest) serve;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('audio_test');
    cache = PlayCache(dir: dir);
    ports.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    url = Uri(scheme: 'http', host: server.address.address, port: server.port, path: '/audio');
    serve = (request) async {
      request.response
        ..headers.contentType = ContentType('audio', 'flac')
        ..contentLength = data.length
        ..add(data);
      await request.response.close();
    };
    server.listen((request) async {
      ports.add(request.connectionInfo!.remotePort);
      await serve(request);
    });
  });
  PooledAudioSource source(String id) => PooledAudioSource(cache: cache, songId: id, quality: 'orig', url: url);
  Future<List<int>> read(String id, [int? start, int? end]) async =>
      (await source(id).request(start, end)).stream.expand((chunk) => chunk).toList();

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('two sequential prefetches share a socket', () async {
    await cache.prefetch('a', 'orig', url);
    await cache.prefetch('b', 'orig', url);
    expect(ports, hasLength(2));
    expect(ports.toSet(), hasLength(1));
    expect(await cache.fileFor('b', 'orig')!.readAsBytes(), data);
  });

  test('100 lazy sources, two plays on one socket, then offline resume', () async {
    final queue = List.generate(100, (i) => source('track$i'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ports, isEmpty);
    for (final song in queue.take(2)) {
      final response = await song.request();
      expect(response.contentLength, data.length);
      expect(response.contentType, contains('audio/flac'));
      expect(await response.stream.expand((c) => c).toList(), data);
      await cache.prefetch(song.songId, 'orig', url);
    }
    expect(ports, hasLength(2));
    expect(ports.toSet(), hasLength(1));
    await server.close(force: true);
    expect(await read('track0', 700, 950), data.sublist(700, 950));
    expect(await read('track1', 1250), data.sublist(1250));
  });

  test('first bytes before EOF, two readers and a prefetch share one writer', () async {
    final gate = Completer<void>();
    serve = (r) async {
      r.response
        ..contentLength = data.length
        ..bufferOutput = false
        ..add(data.sublist(0, 500));
      await r.response.flush();
      await gate.future;
      r.response.add(data.sublist(500));
      await r.response.close();
    };
    final writing = cache.prefetch('test', 'orig', url);
    final first = read('test', 0, 200);
    final second = read('test', 201, 401);
    try {
      expect(await first.timeout(const Duration(seconds: 4)), data.sublist(0, 200));
      expect(await second, data.sublist(201, 401));
      expect(cache.hasCompleteSync('test', 'orig'), isFalse);
    } finally {
      gate.complete();
      await writing;
    }
    expect(ports, hasLength(1));
    expect(await cache.fileFor('test', 'orig')!.readAsBytes(), data);
  });

  test('two rapid taps cancel the first prefetch and the player joins the second', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final served = <String>[];
    final normal = serve;
    serve = (request) async {
      served.add(request.uri.path);
      if (request.uri.path == '/first') {
        started.complete();
        await release.future;
        await request.response.close().catchError((_) => request.response);
      } else {
        await normal(request);
      }
    };
    final first = cache.prefetch('first', 'orig', url.resolve('/first'));
    try {
      await started.future.timeout(const Duration(seconds: 3));
      cache.cancelPrefetches(keepSongIds: {'second'});
      final second = cache.prefetch('second', 'orig', url.resolve('/second'));
      // A new signed URL must still join by song and quality.
      expect(await read('second'), data);
      await Future.wait([first, second]).timeout(const Duration(seconds: 3));
      expect(served, ['/first', '/second']);
      expect(cache.hasCompleteSync('first', 'orig'), isFalse);
      expect(await cache.fileFor('second', 'orig')!.readAsBytes(), data);
    } finally {
      release.complete();
    }
  });

  test('skip releases the reader and removes the partial file before replay', () async {
    final gate = Completer<void>();
    serve = (r) async {
      r.response
        ..contentLength = data.length
        ..bufferOutput = false
        ..add(data.sublist(0, 500));
      await r.response.flush();
      await gate.future;
      await r.response.close().catchError((_) => r.response);
    };
    final writing = cache.prefetch('partial', 'orig', url);
    final reader = StreamIterator((await source('partial').request()).stream);
    try {
      expect(await reader.moveNext(), isTrue);
      expect(reader.current, isNotEmpty);
      cache.cancelPrefetches();
      await reader.cancel();
      await writing.timeout(const Duration(seconds: 3));
      final file = cache.fileFor('partial', 'orig')!;
      expect(await File('${file.path}.dl').exists(), isFalse);
      expect(await file.exists(), isFalse);
    } finally {
      gate.complete();
    }
  });

  test('chunked transcode has no fabricated range or length', () async {
    serve = (r) async {
      r.response
        ..contentLength = -1
        ..add(data);
      await r.response.close();
    };
    final response = await source('live').request(0);
    expect(response.offset, isNull);
    expect(response.contentLength, isNull);
    expect(response.rangeRequestsSupported, isFalse);
    expect(await response.stream.expand((c) => c).toList(), data);
    expect(ports, hasLength(1));
    expect(await read('live', 100, 300), data.sublist(100, 300));
  });

  for (final ignore in [false, true]) {
    test('far seek when origin ignores ranges = $ignore', () async {
      const from = 2300000;
      final block = Completer<void>();
      final song = Uint8List(from + 500)..setRange(from, from + 500, data);
      serve = (r) async {
        final range = r.headers.value(HttpHeaders.rangeHeader);
        if (range == null) {
          r.response
            ..bufferOutput = false
            ..contentLength = song.length
            ..add(song.sublist(0, 500));
          await r.response.flush();
          await block.future;
          r.response.add(song.sublist(500));
        } else if (ignore) {
          r.response
            ..contentLength = song.length
            ..add(song);
        } else {
          r.response
            ..statusCode = 206
            ..headers.set('content-range', 'bytes $from-2300099/${song.length}')
            ..contentLength = 100
            ..add(song.sublist(from, from + 100));
        }
        await r.response.close();
      };
      try {
        expect(await read('far', from, from + 100).timeout(const Duration(seconds: 4)), data.sublist(0, 100));
      } finally {
        block.complete();
        await cache.prefetch('far', 'orig', url);
      }
      expect(ports, hasLength(2));
      expect(await cache.fileFor('far', 'orig')!.length(), song.length);
    });
  }

  test('dropped response resumes at the last written byte', () async {
    final ranges = <String?>[];
    serve = (r) async {
      ranges.add(r.headers.value(HttpHeaders.rangeHeader));
      if (ranges.length == 1) {
        // Detach before writing: HttpResponse enforces Content-Length on close.
        final socket = await r.response.detachSocket(writeHeaders: false);
        socket.write('HTTP/1.1 200 OK\r\nContent-Length: 8192\r\n\r\n');
        socket.add(data.sublist(0, 1024));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        socket.destroy();
      } else {
        r.response
          ..statusCode = 206
          ..headers.set('content-range', 'bytes 1024-8191/8192')
          ..contentLength = data.length - 1024
          ..add(data.sublist(1024));
        await r.response.close();
      }
    };
    expect(await read('broken'), data);
    await cache.prefetch('broken', 'orig', url);
    expect(ranges, [null, 'bytes=1024-']);
    expect(await cache.fileFor('broken', 'orig')!.readAsBytes(), data);
  });

  test('skipping cancels the old writer without retrying or caching a partial song', () async {
    final gate = Completer<void>();
    final normal = serve;
    serve = (r) async {
      r.response
        ..bufferOutput = false
        ..contentLength = data.length
        ..add(data.sublist(0, 100));
      await r.response.flush();
      await gate.future;
      await r.response.close().catchError((_) {});
    };
    final writing = cache.prefetch('old', 'orig', url);
    await read('old', 0, 64);
    serve = normal;
    cache.cancelPrefetches(keepSongIds: {'new'});
    try {
      await writing.timeout(const Duration(seconds: 3));
      expect(cache.hasCompleteSync('old', 'orig'), isFalse);
      expect(await read('new'), data);
      await cache.prefetch('new', 'orig', url);
      expect(ports, hasLength(2));
    } finally {
      gate.complete();
    }
  });

  Future<void> warm() async {
    await cache.prefetch('warm', 'orig', url);
    expect(ports, hasLength(1));
  }

  Future<void> reset(HttpRequest r) async {
    final socket = await r.response.detachSocket(writeHeaders: false);
    socket.destroy();
  }

  for (final failure in ['silent', 'reset', 'second tap', 'headers only']) {
    test('reused socket: $failure recovers once on a fresh connection', () async {
      await warm();
      final normal = serve;
      final stalled = Completer<void>();
      final elapsed = Stopwatch()..start();
      serve = (r) async {
        if (ports.length == 2) {
          stalled.complete();
          if (failure == 'reset') await reset(r);
          if (failure == 'headers only') {
            final socket = await r.response.detachSocket(writeHeaders: false);
            socket.write('HTTP/1.1 200 OK\r\nContent-Length: 8192\r\n\r\n');
            await socket.flush();
            await Future<void>.delayed(const Duration(milliseconds: 50));
            socket.destroy();
          }
          return;
        }
        await normal(r);
      };
      final first = read('cold');
      await stalled.future;
      final reads = await Future.wait([first, if (failure == 'second tap') read('cold')]).timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          cache.cancelPrefetches();
          throw TimeoutException('First audio took over five seconds');
        },
      );
      elapsed.stop();
      if (failure == 'silent') {
        expect(elapsed.elapsedMilliseconds, greaterThanOrEqualTo(2800));
      }
      await cache.prefetch('cold', 'orig', url);
      for (final bytes in reads) {
        expect(bytes, data);
      }
      expect(ports, hasLength(3));
      expect(ports.first, ports[1]);
      expect(ports.last, isNot(ports.first));
      expect(await cache.fileFor('cold', 'orig')!.readAsBytes(), data);
    });
  }

  test('reset bypasses even a second idle pooled connection', () async {
    final normal = serve;
    final bothConnected = Completer<void>();
    serve = (r) async {
      if (ports.length == 2) bothConnected.complete();
      await bothConnected.future;
      await normal(r);
    };
    await Future.wait([cache.prefetch('one', 'orig', url), cache.prefetch('two', 'orig', url)]);
    final pooled = ports.toSet();
    expect(pooled, hasLength(2));

    serve = (r) => ports.length == 3 ? reset(r) : normal(r);
    final bytes = await read('third').timeout(const Duration(seconds: 2));
    await cache.prefetch('third', 'orig', url);
    expect(bytes, data);
    expect(ports, hasLength(4));
    expect(pooled, contains(ports[2]));
    expect(pooled, isNot(contains(ports[3])));

    // Only the failed socket was lost. The other pooled socket is still usable.
    await cache.prefetch('fourth', 'orig', url);
    expect(ports, hasLength(5));
    expect(ports.last, pooled.singleWhere((port) => port != ports[2]));
  });

  test('healthy six-second first response can win against a stalled retry', () async {
    await warm();
    final normal = serve;
    serve = (r) async {
      if (ports.length == 2) {
        await Future<void>.delayed(const Duration(seconds: 6));
        await normal(r);
      }
    };
    expect(await read('slow').timeout(const Duration(seconds: 9)), data);
    await cache.prefetch('slow', 'orig', url);
    expect(ports, hasLength(3));
    expect(ports[2], isNot(ports[1]));
  });

  for (final status in [401, 404]) {
    test('HTTP $status is terminal', () async {
      await warm();
      serve = (r) async {
        r.response.statusCode = status;
        await r.response.close();
      };
      await expectLater(read('bad'), throwsStateError);
      expect(ports, hasLength(2));
      expect(cache.hasCompleteSync('bad', 'orig'), isFalse);
    });
  }

  test('skip during retry cancels both attempts without a cache entry', () async {
    await warm();
    final retry = Completer<void>();
    serve = (r) async {
      if (ports.length == 3) retry.complete();
    };
    final waiting = expectLater(read('skip'), throwsStateError);
    await retry.future.timeout(const Duration(seconds: 5));
    cache.cancelPrefetches();
    await waiting.timeout(const Duration(seconds: 2));
    expect(ports, hasLength(3));
    expect(cache.hasCompleteSync('skip', 'orig'), isFalse);
    expect(await File('${cache.fileFor('skip', 'orig')!.path}.dl').exists(), isFalse);
  });

  test('skip before the delay prevents a second attempt', () async {
    final started = Completer<void>();
    serve = (r) async {
      if (!started.isCompleted) started.complete();
    };
    final waiting = expectLater(read('skipEarly'), throwsStateError);
    await started.future;
    cache.cancelPrefetches();
    await waiting.timeout(const Duration(seconds: 1));
    await Future<void>.delayed(const Duration(milliseconds: 3300));
    expect(ports, hasLength(1));
  });

  test('a saved head resumes on a fresh socket with the same byte offset', () async {
    const prefix = PlayCache.headBytes;
    final length = prefix + data.length;
    final ranges = <String?>[];
    serve = (r) async {
      ranges.add(r.headers.value(HttpHeaders.rangeHeader));
      if (ranges.length == 2) {
        await reset(r);
        return;
      }
      final first = ranges.length == 1;
      final start = first ? 0 : prefix;
      final body = first ? Uint8List(prefix) : data;
      r.response
        ..statusCode = 206
        ..headers.set('content-range', 'bytes $start-${start + body.length - 1}/$length')
        ..contentLength = body.length
        ..add(body);
      await r.response.close();
    };
    await cache.prefetchHead('head', 'orig', url);
    final head = cache.headSync('head', 'orig')!;
    final bytes = await cache
        .readThrough('head', 'orig', url, start: prefix, end: length, total: head.total)
        .expand((c) => c)
        .toList();
    await cache.prefetch('head', 'orig', url);
    expect(bytes, data);
    expect(ranges, ['bytes=0-${prefix - 1}', 'bytes=$prefix-', 'bytes=$prefix-']);
    expect(ports.last, isNot(ports[1]));
    expect(await cache.fileFor('head', 'orig')!.length(), length);
  });

  test('a silent far seek races only the range, leaving the cache writer alone', () async {
    const from = 2300000;
    final song = Uint8List(from + data.length)..setRange(from, from + data.length, data);
    final release = Completer<void>();
    final ranges = <String?>[];
    serve = (r) async {
      ranges.add(r.headers.value(HttpHeaders.rangeHeader));
      if (ranges.length == 1) {
        r.response
          ..bufferOutput = false
          ..contentLength = song.length
          ..add(song.sublist(0, 100));
        await r.response.flush();
        await release.future;
        r.response.add(song.sublist(100));
      } else if (ranges.length == 2) {
        return;
      } else {
        r.response
          ..statusCode = 206
          ..headers.set('content-range', 'bytes $from-${song.length - 1}/${song.length}')
          ..contentLength = data.length
          ..add(data);
      }
      await r.response.close();
    };
    try {
      expect(await read('seek', from).timeout(const Duration(seconds: 5)), data);
    } finally {
      release.complete();
      await cache.prefetch('seek', 'orig', url);
    }
    final range = 'bytes=$from-${song.length - 1}';
    expect(ranges, [null, range, range]);
    expect(ports[2], isNot(ports[1]));
    expect(await cache.fileFor('seek', 'orig')!.length(), song.length);
  });
}
