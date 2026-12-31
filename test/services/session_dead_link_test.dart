// A tap on a link that died without a word: the command is sent again under its
// own id on a fresh link, or the person is told once. Never lost, never doubled.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navivibe/services/session_sync_service.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _Sink implements WebSocketSink {
  _Sink(this._onFrame);
  final void Function(Map<String, dynamic>) _onFrame;
  final all = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> get cmds => [for (final f in all) if (f['type'] == 'cmd') f];

  @override
  void add(dynamic data) {
    final f = jsonDecode(data as String) as Map<String, dynamic>;
    all.add(f);
    _onFrame(f);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) async {}
  @override
  Future get done => Future.value();
}

/// A socket whose far end answers pings while [alive].
class _Channel extends StreamChannelMixin implements WebSocketChannel {
  _Channel({this.opens});
  final Future<void>? opens;
  final _in = StreamController<dynamic>.broadcast();
  bool alive = true;
  late final _Sink out = _Sink((f) {
    if (alive && f['type'] == 'ping') server({'type': 'pong', 't0': f['t0'], 'server_t': f['t0']});
  });
  @override
  Stream get stream => _in.stream;
  @override
  WebSocketSink get sink => out;
  @override
  Future<void> get ready => opens ?? Future.value();
  @override
  String? get protocol => null;
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;

  void server(Map<String, dynamic> m) => _in.add(jsonEncode(m));
  void closes() => _in.close();
  void ack(Object? id, {String status = 'ok', String? reason, bool pending = false}) =>
      server({'type': 'ack', 'cmdId': id, 'status': status, 'reason': ?reason, if (pending) 'pending': true});
  void hostIs(String? device, {int version = 1}) {
    final p = {
      'epoch': 1,
      'version': version,
      'active_device': device,
      'active_device_name': 'Windows PC',
      'track_id': 't1',
      'track_title': 'Their song',
      'is_playing': true,
      'queue': ['t1', 't2'],
    };
    server({'type': 'state', 'payload': p});
  }
}

/// The back-off always takes its longest.
class _Longest implements Random {
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0.9999;
  @override
  int nextInt(int max) => 0;
}

class _Link {
  _Link(FakeAsync time) {
    service = SessionSyncService(
      jwt: 'tok',
      jwtSupplier: ({bool forceRefresh = false}) => 'tok',
      deviceIdProvider: () async => 'me',
      random: _Longest(),
      now: () => time.getClock(DateTime(2026)).now(),
      channelFactory: (_) {
        final c = open?.call(channels.length) ?? _Channel();
        channels.add(c);
        return c;
      },
      httpClient: MockClient((_) async => http.Response('{}', 404)),
    );
    service.resultStream.listen(results.add);
    service.stateStream.listen(states.add);
  }
  _Channel Function(int n)? open;
  late final SessionSyncService service;
  final channels = <_Channel>[];
  final results = <CommandResult>[];
  final states = <PlaybackState>[];
}

/// A link that is up and settled, with another device playing.
_Link _following(FakeAsync async) {
  final l = _Link(async);
  unawaited(l.service.connect());
  async.flushMicrotasks();
  l.channels.single.hostIs('pc');
  async.elapse(const Duration(seconds: 12));
  return l;
}

Never _refuses() => throw StateError('no network');

void main() {
  void scenario(String name, void Function(FakeAsync async) body) => test(name, () => fakeAsync(body));

  final sends = <String, void Function(SessionSyncService s)>{
    'pause': (s) => s.sendCommand('pause'),
    'transfer': (s) => s.transferPlayback('tv', force: true),
    'playOn': (s) => s.playOn('tv', ['a'], 0),
    'queue edit': (s) => s.sendQueueEdit(QueueEditType.remove, {'index': 1, 'track_id': 't2'}),
  };

  group('on a half-open link', () {
    for (final MapEntry(key: name, value: send) in sends.entries) {
      scenario('$name goes out again under the same id within 3 s, once', (async) {
        final l = _following(async);
        l.channels.single.alive = false;
        send(l.service);
        final id = l.channels.single.out.cmds.single['cmdId'];
        async.elapse(const Duration(milliseconds: 3100));
        expect(l.channels, hasLength(2));
        expect(l.channels.last.out.cmds.map((c) => c['cmdId']), [id]);
        l.channels.last.ack(id);
        async.elapse(const Duration(minutes: 1));
        expect(l.results.map((r) => (r.ok, r.cmdId)), [(true, id)]);
        expect(l.channels.last.out.cmds, hasLength(1));
        l.service.dispose();
      });
    }

    scenario('tapping again and again does not put the check off', (async) {
      final l = _following(async);
      l.channels.single.alive = false;
      for (var i = 0; i < 4; i++) {
        l.service.sendCommand('next');
        async.elapse(const Duration(seconds: 1));
      }
      expect(l.channels, hasLength(2));
      expect(l.channels.last.out.cmds, hasLength(4));
      l.service.dispose();
    });
  });

  scenario('a link that is merely slow to answer a command is kept, and the command is not repeated', (async) {
    final l = _following(async);
    l.service.sendCommand('pause');
    async.elapse(const Duration(seconds: 5));
    expect(l.channels, hasLength(1));
    expect(l.channels.single.out.cmds, hasLength(1));
    l.service.dispose();
  });

  scenario('a transfer the server is working on is not a failure', (async) {
    final l = _following(async);
    l.service.transferPlayback('tv', force: true);
    l.channels.single.ack(l.channels.single.out.cmds.single['cmdId'], pending: true);
    async.elapse(const Duration(minutes: 1));
    expect(l.results.where((r) => !r.ok), isEmpty);
    expect(l.channels, hasLength(1));
    l.service.dispose();
  });

  group('with no link', () {
    scenario('a tap is held and sent on reconnect, without waiting out the back-off', (async) {
      final l = _following(async);
      var network = false;
      l.open = (_) => network ? _Channel() : _refuses();
      l.channels.single.closes();
      async.elapse(const Duration(seconds: 20)); // the waits are long by now
      final id = l.service.sendCommand('pause');
      expect(id, isNotNull);
      async.elapse(const Duration(seconds: 2));
      network = true;
      async.elapse(const Duration(milliseconds: 1100));
      expect(l.channels.last.out.cmds.map((c) => c['cmdId']), [id]);
      l.service.dispose();
    });

    scenario('a tap that cannot be delivered is refused once, and never sent later', (async) {
      final l = _following(async);
      l.open = (_) => _refuses();
      l.channels.single.closes();
      async.flushMicrotasks();
      final id = l.service.sendCommand('pause');
      async.elapse(const Duration(seconds: 14));
      expect(l.results, isEmpty);
      async.elapse(const Duration(seconds: 2));
      expect(l.results.map((r) => (r.ok, r.action, r.reason, r.cmdId)), [(false, 'pause', 'offline', id)]);
      l.open = null;
      async.elapse(const Duration(minutes: 1));
      expect(l.channels.last.out.cmds, isEmpty);
      expect(l.results, hasLength(1));
      l.service.dispose();
    });

    scenario('signing out drops what was held without a word', (async) {
      final l = _following(async);
      l.open = (_) => _refuses();
      l.channels.single.closes();
      async.flushMicrotasks();
      l.service.sendCommand('pause');
      l.service.resetAccount();
      async.elapse(const Duration(minutes: 1));
      expect(l.results, isEmpty);
      l.service.dispose();
    });
  });

  group('what a drop leaves on screen', () {
    scenario('a remote keeps the other device’s song, marked unknown', (async) {
      final l = _following(async);
      l.channels.single.closes();
      async.flushMicrotasks();
      final s = l.states.last;
      expect(s.syncUnknown, isTrue);
      expect((s.activeDevice, s.activeDeviceName, s.trackTitle), ('pc', 'Windows PC', 'Their song'));
      expect(s.queue, ['t1', 't2']);
      l.service.dispose();
    });

    scenario('a host keeps nothing: its own player knows better', (async) {
      final l = _following(async);
      l.channels.single.hostIs('me', version: 2);
      async.flushMicrotasks();
      l.channels.single.closes();
      async.flushMicrotasks();
      expect(l.states.last.syncUnknown, isTrue);
      expect(l.states.last.activeDevice, isNull);
      l.service.dispose();
    });
  });

  group('back in the foreground', () {
    scenario('attempts that fail while the network wakes are repeated within a second', (async) {
      final l = _following(async);
      var network = false;
      var tries = 0;
      l.open = (_) {
        tries++;
        return network ? _Channel() : _refuses();
      };
      l.channels.single.closes();
      async.elapse(const Duration(minutes: 2));
      l.service.checkNow();
      async.elapse(const Duration(seconds: 6));
      network = true;
      async.elapse(const Duration(milliseconds: 1100));
      expect(l.service.connection, SyncConnection.online);
      // And it doesn't hammer a server that stays away.
      l.open = (_) {
        tries++;
        _refuses();
      };
      l.channels.last.closes();
      async.elapse(const Duration(seconds: 30));
      tries = 0;
      async.elapse(const Duration(minutes: 2));
      expect(tries, lessThan(12));
      l.service.dispose();
    });

    scenario('a first attempt that hangs is given up after 5 s', (async) {
      final l = _following(async);
      l.open = (n) => n == 1 ? _Channel(opens: Completer<void>().future) : _Channel();
      l.channels.single.closes();
      async.flushMicrotasks();
      l.service.checkNow();
      async.elapse(const Duration(milliseconds: 6100));
      expect(l.service.connection, SyncConnection.online);
      l.service.dispose();
    });
  });
}
