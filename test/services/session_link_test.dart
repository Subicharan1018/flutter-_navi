// The link to the session server: nothing said while it opens is lost, a dead
// socket is found at once, a position tick stays small (protocol 5), and the
// sign-in stays out of the address.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navivibe/services/session_sync_service.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Sink implements WebSocketSink {
  final all = <Map<String, dynamic>>[];
  bool closed = false;

  /// Everything but the heartbeat.
  List<Map<String, dynamic>> get frames => [for (final f in all) if (f['type'] != 'ping') f];
  int get pings => all.where((f) => f['type'] == 'ping').length;

  @override
  void add(dynamic data) => all.add(jsonDecode(data as String) as Map<String, dynamic>);
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) async => closed = true;
  @override
  Future get done => Future.value();
}

class _Channel extends StreamChannelMixin implements WebSocketChannel {
  _Channel([this._ready]);
  final Future<void>? _ready;
  final _in = StreamController<dynamic>.broadcast(sync: true);
  final _Sink out = _Sink();
  @override
  Stream get stream => _in.stream;
  @override
  WebSocketSink get sink => out;
  @override
  Future<void> get ready => _ready ?? Future.value();
  @override
  String? get protocol => null;
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;

  void server(Map<String, dynamic> m) => _in.add(jsonEncode(m));
  void closes() => _in.close();

  void state(Map<String, dynamic> payload, {bool flat = false}) =>
      server({'type': 'state', if (flat) ...payload, 'payload': payload});
}

class _NoJitter implements Random {
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0.99;
  @override
  int nextInt(int max) => 0;
}

class _Link {
  _Link({http.Client? rest, _Channel Function(int n)? open, FakeAsync? time}) {
    service = SessionSyncService(
      jwt: 'tok',
      deviceIdProvider: () async => 'me',
      random: _NoJitter(),
      now: time == null ? DateTime.now : (() => time.getClock(DateTime(2026)).now()),
      channelFactory: (u) {
        uris.add(u);
        final c = open?.call(channels.length) ?? _Channel();
        channels.add(c);
        return c;
      },
      httpClient: rest ?? MockClient((_) async => http.Response('{}', 404)),
    );
    service.stateStream.listen(states.add);
  }
  late final SessionSyncService service;
  final channels = <_Channel>[];
  final uris = <Uri>[];
  final states = <PlaybackState>[];
  _Channel get ch => channels.last;
}

Future<void> _pump() => Future<void>.delayed(Duration.zero);

Map<String, dynamic> _state({int epoch = 1, int version = 1, String? active, String? track, int pos = 0, List<String>? queue, int? rev}) => {
      'epoch': epoch,
      'version': version,
      'active_device': active,
      'track_id': track,
      'position_ms': pos,
      'is_playing': active != null,
      'queue': ?queue,
      'queue_rev': ?rev,
    };

void main() {
  group('while the link opens', () {
    test('a full update followed by a tick arrives whole', () async {
      final l = _Link();
      l.service.pushStateUpdate(trackId: 'new', queue: ['new', 'b'], positionMs: 0, isPlaying: true, trackTitle: 'New');
      l.service.pushStateUpdate(positionMs: 7000);
      await l.service.connect();
      expect(l.ch.out.frames, [
        {'type': 'state_update', 'track_id': 'new', 'queue': ['new', 'b'], 'position_ms': 7000, 'is_playing': true, 'track_title': 'New'},
      ]);
      l.service.dispose();
    });

    test('the next song does not inherit the last one’s position or name, but keeps the queue', () async {
      final l = _Link();
      l.service.pushStateUpdate(trackId: 'a', queue: ['a', 'b'], positionMs: 90000, trackTitle: 'A', isPlaying: true);
      l.service.pushStateUpdate(trackId: 'b', queueIndex: 1);
      await l.service.connect();
      expect(l.ch.out.frames, [
        {'type': 'state_update', 'track_id': 'b', 'queue': ['a', 'b'], 'queue_index': 1, 'is_playing': true},
      ]);
      l.service.dispose();
    });

    test('what is said before the socket is ready waits for the claim', () async {
      final ready = Completer<void>();
      final l = _Link(open: (_) => _Channel(ready.future));
      final connecting = l.service.connect();
      await _pump();
      l.service.pushStateUpdate(trackId: 'a', isPlaying: true);
      l.service.transferPlayback('me', force: true);
      expect(l.ch.out.frames, isEmpty);
      ready.complete();
      await connecting;
      expect(l.ch.out.frames.map((f) => f['type']), ['transfer_playback', 'state_update']);
      l.service.dispose();
    });

    test('after a reconnect a protocol 3 claim goes out before its updates, once, and is not refused as stale', () async {
      final l = _Link();
      await l.service.connect();
      l.ch.state(_state(epoch: 4, version: 9, active: 'pc', track: 'x'));
      l.ch.closes();
      await _pump();
      l.service.pushStateUpdate(trackId: 'a', isPlaying: true);
      l.service.transferPlayback('me', force: true);
      l.service.pushStateUpdate(positionMs: 3000);
      await l.service.connect();
      final out = l.ch.out.frames;
      expect(out.map((f) => f['cmdType'] ?? f['type']), ['transfer', 'state_update']);
      expect((out.first['args'] as Map).containsKey('baseEpoch'), isFalse,
          reason: 'the epoch it last saw may be gone; a person pressed Play');
      expect(out.last, {'type': 'state_update', 'track_id': 'a', 'is_playing': true, 'position_ms': 3000});
      l.service.dispose();
    });

    test('an update from long ago is not sent over what happened since', () {
      fakeAsync((async) {
        final l = _Link(time: async);
        l.service.pushStateUpdate(trackId: 'old', isPlaying: false, positionMs: 5);
        async.elapse(const Duration(hours: 1));
        unawaited(l.service.connect());
        async.flushMicrotasks();
        expect(l.ch.out.frames, isEmpty);
        l.service.dispose();
      });
    });
  });

  group('protocol 5', () {
    final queue = [for (var i = 0; i < 500; i++) 'song-$i'];

    test('a tick without the queue keeps the queue', () async {
      final l = _Link();
      await l.service.connect();
      expect(l.uris.single.queryParameters['proto'], '5');
      l.ch.state(_state(version: 1, active: 'pc', track: 'song-3', queue: queue, rev: 7));
      l.ch.state(_state(version: 2, active: 'pc', track: 'song-3', pos: 7000, rev: 7));
      await _pump();
      expect(l.service.currentState.positionMs, 7000);
      expect(l.service.currentState.queue, queue);
      expect(l.ch.out.frames, isEmpty);
      l.service.dispose();
    });

    test('a missed queue is asked for once, and nothing half-known is shown', () async {
      final l = _Link();
      await l.service.connect();
      l.ch.state(_state(version: 1, active: 'pc', track: 'a', queue: ['a'], rev: 1));
      l.ch.state(_state(version: 3, active: 'pc', track: 'b', rev: 2));
      l.ch.state(_state(version: 4, active: 'pc', track: 'b', pos: 7000, rev: 2));
      await _pump();
      expect(l.ch.out.frames, [{'type': 'get_state'}]);
      expect(l.service.currentState.trackId, 'a');
      l.ch.state(_state(version: 4, active: 'pc', track: 'b', pos: 7000, queue: ['b', 'c'], rev: 2));
      await _pump();
      expect(l.service.currentState.queue, ['b', 'c']);
      expect(l.states.last.positionMs, 7000);
      l.service.dispose();
    });

    test('an old server that sends everything twice is read as before', () async {
      final l = _Link();
      await l.service.connect();
      l.ch.state(_state(active: 'pc', track: 'song-1', queue: queue), flat: true);
      await _pump();
      expect(l.service.currentState.queue, queue);
      l.service.dispose();
    });
  });

  group('the state on connecting', () {
    test('the socket brings it: no request besides', () {
      fakeAsync((async) {
        var rest = 0;
        final l = _Link(rest: MockClient((_) async {
          rest++;
          return http.Response('{"track_id": "rest"}', 200);
        }));
        unawaited(l.service.connect());
        async.flushMicrotasks();
        l.ch.state(_state(track: 'x'));
        async.elapse(const Duration(seconds: 9));
        expect(rest, 0);
        l.service.dispose();
      });
    });

    test('it is asked for when the socket stays quiet', () {
      fakeAsync((async) {
        final l = _Link(rest: MockClient((_) async => http.Response('{"track_id": "rest"}', 200)));
        unawaited(l.service.connect());
        async.elapse(const Duration(seconds: 3));
        expect(l.service.currentState.trackId, 'rest');
        l.service.dispose();
      });
    });
  });

  group('checkNow: the device woke up or changed network', () {
    test('a socket that died in its sleep is replaced in 3 s, not after the next ping', () {
      fakeAsync((async) {
        final l = _Link();
        unawaited(l.service.connect());
        async.flushMicrotasks();
        l.ch.server({'type': 'pong'});
        final pings = l.ch.out.pings;
        l.service.checkNow();
        expect(l.ch.out.pings, pings + 1, reason: 'asks at once');
        async.elapse(const Duration(milliseconds: 2900));
        expect(l.channels, hasLength(1));
        async.elapse(const Duration(milliseconds: 200));
        expect(l.channels, hasLength(2));
        expect(l.service.connection, SyncConnection.online);
        l.service.dispose();
      });
    });

    test('a healthy one is kept', () {
      fakeAsync((async) {
        final l = _Link();
        unawaited(l.service.connect());
        async.elapse(const Duration(seconds: 7));
        l.ch.server({'type': 'pong'});
        l.service.checkNow();
        async.elapse(const Duration(milliseconds: 300));
        l.ch.server({'type': 'pong'});
        async.elapse(const Duration(seconds: 15));
        expect(l.channels, hasLength(1));
        l.service.dispose();
      });
    });

    test('a retry that was waiting out its back-off happens now', () {
      fakeAsync((async) {
        final l = _Link();
        unawaited(l.service.connect());
        async.flushMicrotasks();
        l.ch.closes();
        async.flushMicrotasks();
        l.service.checkNow();
        async.flushMicrotasks();
        expect(l.channels, hasLength(2));
        l.service.dispose();
      });
    });

    test('an opening that hangs on the old network is given up, and its late failure hurts nobody', () {
      fakeAsync((async) {
        final hung = Completer<void>();
        final l = _Link(time: async, open: (n) => n == 0 ? _Channel(hung.future) : _Channel());
        unawaited(l.service.connect());
        async.elapse(const Duration(seconds: 5));
        l.service.checkNow();
        async.flushMicrotasks();
        expect(l.service.connection, SyncConnection.online);
        hung.completeError(const SocketException('gone'));
        async.flushMicrotasks();
        expect(l.service.connection, SyncConnection.online);
        expect(l.service.isConnected, isTrue);
        l.service.dispose();
      });
    });
  });

  group('leave: this device is closing', () {
    test('the host lets go and waits for the server to say so', () async {
      final l = _Link();
      await l.service.connect();
      l.ch.state(_state(active: 'me', track: 'a'));
      l.service.pushStateUpdate(trackId: 'a', positionMs: 60000, isPlaying: false);
      var left = false;
      final leaving = l.service.leave().then((_) => left = true);
      await _pump();
      expect(l.ch.out.frames.map((f) => f['type']), ['state_update', 'release_playback']);
      expect(left, isFalse);
      l.ch.state(_state(epoch: 2, version: 2, track: 'a', pos: 60000));
      await leaving;
      expect(l.ch.out.closed, isTrue);
      l.service.dispose();
    });

    test('a server that never answers holds the exit up for one second at most', () {
      fakeAsync((async) {
        final l = _Link();
        unawaited(l.service.connect());
        async.flushMicrotasks();
        l.ch.state(_state(active: 'me', track: 'a'));
        var left = false;
        l.service.leave().then((_) => left = true);
        async.elapse(const Duration(seconds: 1));
        expect(left, isTrue);
        l.service.dispose();
      });
    });

    test('a device that only follows another says nothing and closes', () async {
      final l = _Link();
      await l.service.connect();
      l.ch.state(_state(active: 'pc', track: 'a'));
      await l.service.leave();
      expect(l.ch.out.frames, isEmpty);
      l.service.dispose();
    });
  });

  test('the sign-in goes in a header, not in the address', () async {
    final asked = Completer<(Uri, String?)>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      if (!asked.isCompleted) asked.complete((r.uri, r.headers.value('authorization')));
      (await WebSocketTransformer.upgrade(r)).listen((_) {});
    });
    final service = SessionSyncService(
      jwt: 'SECRET',
      deviceIdProvider: () async => 'me',
      wsBaseUrl: 'ws://127.0.0.1:${server.port}/ws/session',
      httpClient: MockClient((_) async => http.Response('{}', 404)),
    );
    await service.connect();
    final (uri, auth) = await asked.future;
    expect(auth, 'Bearer SECRET');
    expect(uri.toString(), isNot(contains('SECRET')));
    expect(uri.queryParameters['device_id'], 'me');
    service.dispose();
    await server.close(force: true);
  });
}
