/// The last session on every device, end to end: the real player notifier and the real
/// session client, against the real relay code, over real sockets on this machine.
///
///   SESSION_SERVER_NEW=(a folder)   it holding the `navivibe` package WITH session-resume-v1
///   SESSION_SERVER_OLD=(a folder)   the same WITHOUT it
///   PYTHON=python                 (optional) a Python with fastapi, httpx, uvicorn and websockets
///
///   flutter test tool/live/session_resume_live_test.dart
///
/// It starts its own relays on free ports with sign-in stubbed (tools/session_sim/run_sim.py) and
/// production timings, so nothing here can reach a real server. Lives outside test/ on purpose:
/// CI has no relay. Prints one MEASURE line per scenario.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:mocktail/mocktail.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/session_sync_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/session_sync_service.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/user_activity.dart';

import '../../test/providers/player_provider_sync_test.dart'
    show ControlledAudioPlayer, MockListeningEventCollector, QueueKeepingHandler;

// ignore_for_file: avoid_print, invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

Song _song(String id) => Song(
      id: id, title: 'T$id', artist: 'A', album: 'B', genre: '', composer: '',
      coverArt: '', duration: 240, track: 1, year: 2024);

/// A song that really moves while it plays.
class _Clocked extends ControlledAudioPlayer {
  final _run = Stopwatch();
  Duration _from = Duration.zero;

  @override
  Duration get position => _from + _run.elapsed;

  @override
  Future<void> play() {
    _run.start();
    return super.play();
  }

  @override
  Future<void> pause() {
    _run.stop();
    return super.pause();
  }

  @override
  Future<void> seek(Duration? position, {int? index}) {
    if (position != null) {
      _from = position;
      _run.reset();
    }
    return super.seek(position, index: index);
  }
}

class _Handler extends QueueKeepingHandler {
  @override
  // ignore: overridden_fields
  final _Clocked player = _Clocked();
  int plays = 0;

  @override
  Future<void> play() {
    plays++;
    return super.play();
  }

  @override
  Future<void> insertAllNext(List<Song> songs, {int? atIndex}) async {
    await super.insertAllNext(songs, atIndex: atIndex);
    if (atIndex != null && atIndex <= currentIndex) await player.seek(null, index: currentIndex + songs.length);
  }
}

class _Songs extends Mock implements SubsonicService {
  @override
  Future<List<Song>> getSongs(List<String> ids) async {
    await Future<void>.delayed(const Duration(milliseconds: 30)); // a server round trip
    return [for (final i in ids) _song(i)];
  }
}

/// The network between one device and the relay: it can be cut, or go silent.
class Wire {
  late final ServerSocket _listen;
  int relayPort;
  final _pairs = <(Socket, Socket)>[];
  bool frozen = false;
  bool refuse = false;
  int down = 0;

  Wire._(this.relayPort);

  static Future<Wire> to(int port) async {
    final w = Wire._(port);
    w._listen = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    w._listen.listen((a) async {
      if (w.refuse) return a.destroy();
      final Socket b;
      try {
        b = await Socket.connect(InternetAddress.loopbackIPv4, w.relayPort);
      } catch (_) {
        return a.destroy();
      }
      w._pairs.add((a, b));
      a.listen((d) => w.frozen ? null : b.add(d), onDone: () => w.frozen ? null : b.destroy(), onError: (_) => b.destroy());
      b.listen((d) {
        if (w.frozen) return;
        w.down += d.length;
        a.add(d);
      }, onDone: () => w.frozen ? null : a.destroy(), onError: (_) => a.destroy());
      unawaited(a.done.catchError((_) {}));
      unawaited(b.done.catchError((_) {}));
    });
    return w;
  }

  int get port => _listen.port;

  void cut() {
    for (final (a, b) in _pairs) {
      a.destroy();
      b.destroy();
    }
    _pairs.clear();
  }

  Future<void> close() async {
    cut();
    await _listen.close();
  }
}

class Relay {
  Relay._(this.folder, this.port, this.stateDir);
  final String folder;
  final int port;
  final String stateDir;
  Process? _p;

  static Future<Relay> start(String folder) async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    final r = Relay._(folder, port, Directory.systemTemp.createTempSync('nv_sim_state').path);
    await r.up();
    return r;
  }

  Future<void> up() async {
    final p = _p = await Process.start(
      Platform.environment['PYTHON'] ?? 'python',
      ['tools/session_sim/run_sim.py'],
      environment: {
        'PYTHONPATH': folder,
        'SIM_PORT': '$port',
        'NAVIVIBE_SESSION_STATE_DIR': stateDir,
        'NAVIDROME_URL': 'http://127.0.0.1:9', // nobody: sign-in is stubbed
      },
    );
    final said = StringBuffer();
    p.stdout.transform(utf8.decoder).listen(said.write);
    p.stderr.transform(utf8.decoder).listen(said.write);
    await until(() async {
      try {
        return (await http.get(Uri.parse('$url/health'))).statusCode == 200;
      } catch (_) {
        return false;
      }
    }, what: 'the relay to start: $said', within: const Duration(seconds: 20));
  }

  /// Ends it with no chance to save (on Windows every kill is one).
  Future<void> kill() async {
    _p?.kill(ProcessSignal.sigkill);
    await _p?.exitCode;
  }

  String get url => 'http://127.0.0.1:$port';

  Future<Map<String, dynamic>?> room(String user) async =>
      (jsonDecode((await http.get(Uri.parse('$url/_sim/rooms'))).body) as Map<String, dynamic>)[user] as Map<String, dynamic>?;
}

Future<void> until(FutureOr<bool> Function() ok, {required String what, Duration within = const Duration(seconds: 8)}) async {
  final end = DateTime.now().add(within);
  while (!await ok()) {
    if (DateTime.now().isAfter(end)) throw TestFailure('timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// One device with the app open.
class App {
  App._(this.id, this.wire);
  final String id;
  final Wire wire;
  late final SessionSyncService sync;
  // ignore: library_private_types_in_public_api
  late final _Handler handler;
  late final ProviderContainer container;
  late final PlayerNotifier player;
  late String token;
  bool closed = false;

  static Future<App> open(Relay relay, String user, String id) async {
    final app = App._(id, await Wire.to(relay.port));
    app.signInAs(user);
    app.sync = SessionSyncService(
      jwtSupplier: ({bool forceRefresh = false}) => app.token,
      deviceIdProvider: () async => id,
      wsBaseUrl: 'ws://127.0.0.1:${app.wire.port}/ws/session',
      httpBaseUrl: 'http://127.0.0.1:${app.wire.port}',
      deviceName: id,
    );
    app.handler = _Handler();
    // All devices of a test share this machine's boxes: a device opens with nothing saved.
    await HiveBoxes.session.clear();
    await HiveBoxes.auth.put(HiveBoxes.kServerUrl, 'https://music.example');
    await HiveBoxes.auth.put(HiveBoxes.kUsername, user);
    app.container = ProviderContainer(overrides: [sessionSyncServiceProvider.overrideWithValue(app.sync)]);
    app.player = PlayerNotifier(
        app.container.read(Provider((ref) => ref)), app.handler, _Songs(), MockListeningEventCollector(),
        deviceIdProvider: () async => id);
    unawaited(app.sync.connect());
    await until(() => app.sync.isConnected && app.sync.currentState.epoch != null, what: '$id online');
    return app;
  }

  void signInAs(String user) => token = base64Encode(utf8.encode('$user:sim'));

  PlayerState get state => player.state;
  List<String> get queue => [for (final s in state.queue) s.id];
  int get positionMs => handler.player.position.inMilliseconds;

  /// A person picks a song here.
  Future<void> pick(List<String> ids, int index, {int atMs = 0}) async {
    UserActivity.mark();
    await player.setQueue([for (final i in ids) _song(i)], index);
    if (atMs > 0) await player.seek(Duration(milliseconds: atMs));
    await player.play();
    await until(() => sync.currentState.activeDevice == id, what: '$id is the host');
    UserActivity.debugSet(null);
  }

  /// The process ends: nothing more is said.
  Future<void> gone() async {
    if (closed) return;
    closed = true;
    await wire.close();
    player.dispose();
    sync.dispose();
    container.dispose();
  }
}

/// A build from before this change: protocol 4, spoken by hand.
class OldApp {
  OldApp._(this._ws);
  final WebSocket _ws;
  Map<String, dynamic> last = {};
  int states = 0;
  int statesWithQueue = 0;

  static Future<OldApp> open(Relay relay, String user, String id) async {
    final ws = await WebSocket.connect('ws://127.0.0.1:${relay.port}/ws/session'
        '?token=${Uri.encodeComponent(base64Encode(utf8.encode('$user:sim')))}&device_id=$id&device_name=$id&proto=4');
    final o = OldApp._(ws);
    ws.listen((m) {
      final j = jsonDecode(m as String) as Map<String, dynamic>;
      if (j['type'] != 'state') return;
      o.last = j;
      o.states++;
      if (j['queue'] is List) o.statesWithQueue++;
    });
    return o;
  }

  void send(Map<String, dynamic> m) => _ws.add(jsonEncode(m));
  Future<void> close() => _ws.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // real sockets
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final tmp = Directory.systemTemp.createTempSync('session_resume_live');
  messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
  messenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (_) async => null);
  messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/connectivity'), (_) async => ['wifi']);

  String folder(String name) => Platform.environment[name] ?? (throw StateError('Set $name (see the header).'));
  final q200 = [for (var i = 0; i < 200; i++) 'song$i'];
  late Relay fresh;
  late Relay old;
  final apps = <App>[];
  final oldApps = <OldApp>[];

  setUpAll(() async {
    await Hive.initFlutter('live');
    await HiveBoxes.init();
    (fresh, old) = await (Relay.start(folder('SESSION_SERVER_NEW')), Relay.start(folder('SESSION_SERVER_OLD'))).wait;
  });
  tearDownAll(() async {
    await fresh.kill();
    await old.kill();
    await Hive.close();
  });
  setUp(() => UserActivity.debugSet(null));
  tearDown(() async {
    for (final a in apps) {
      await a.gone();
    }
    for (final o in oldApps) {
      await o.close();
    }
    apps.clear();
    oldApps.clear();
  });

  Future<App> open(Relay r, String user, String id) async {
    final a = await App.open(r, user, id);
    apps.add(a);
    return a;
  }

  /// [phone] holds what the PC played: paused, the same second and the whole queue.
  Future<void> holds(App phone, String track, int atMs, {List<String>? queue, int offBy = 700, Duration within = const Duration(seconds: 8)}) async {
    await until(() => phone.state.syncMode == SyncMode.idle && phone.state.currentSong?.id == track,
        what: '${phone.id} shows $track (${phone.state.syncMode}, ${phone.state.currentSong?.id})', within: within);
    await until(() => phone.queue.length == (queue ?? q200).length, what: 'the whole queue on ${phone.id}, has ${phone.queue.length}');
    expect(phone.queue, queue ?? q200);
    expect(phone.positionMs, closeTo(atMs, offBy));
    expect(phone.state.isPlaying, isFalse);
    expect(phone.handler.plays, 0, reason: 'nothing starts by itself');
  }

  test('01 clean quit: the open phone has it at once, and Play continues there', () async {
    final pc = await open(fresh, 'u1', 'pc');
    final phone = await open(fresh, 'u1', 'phone');
    await pc.pick(q200, 50, atMs: 60000);
    await until(() => phone.state.syncMode == SyncMode.passive && phone.state.remoteIsPlaying, what: 'the phone shows it live');
    await Future<void>.delayed(const Duration(seconds: 2));
    final w = Stopwatch()..start();
    final leaving = pc.player.leaveSession();
    await until(() => phone.state.currentSong?.id == 'song50', what: 'the song on the phone');
    final seen = w.elapsedMilliseconds;
    await leaving;
    final left = w.elapsedMilliseconds;
    final stopped = pc.positionMs;
    await pc.gone();
    await holds(phone, 'song50', stopped, offBy: 60);
    print('MEASURE 01 clean quit: phone paused at ${phone.positionMs} (PC stopped at $stopped) after $seen ms; the PC was free to close after $left ms');
    UserActivity.mark();
    await phone.player.play();
    await until(() async => (await fresh.room('u1'))!['active'] == 'phone', what: 'the phone is the host');
    expect(phone.state.isPlaying, isTrue);
    await until(() => phone.sync.currentState.activeDevice == 'phone', what: 'confirmed');
    expect(phone.sync.currentState.queue, q200);
    expect(phone.sync.currentState.trackId, 'song50');
  });

  test('02 process killed while playing: the right second', () async {
    final pc = await open(fresh, 'u2', 'pc');
    final phone = await open(fresh, 'u2', 'phone');
    await pc.pick(q200, 3, atMs: 60000);
    await Future<void>.delayed(const Duration(seconds: 9)); // past one 7 s report
    final at = pc.positionMs;
    final w = Stopwatch()..start();
    await pc.gone();
    await until(() => phone.state.syncMode == SyncMode.idle, what: 'the phone is told', within: const Duration(seconds: 40));
    final told = w.elapsedMilliseconds;
    await holds(phone, 'song3', at, offBy: 1000);
    print('MEASURE 02 kill: told after $told ms, at ${phone.positionMs} (killed at $at)');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('03 dead connection (power loss, sleep): silence is noticed, the second is right', () async {
    final pc = await open(fresh, 'u3', 'pc');
    final phone = await open(fresh, 'u3', 'phone');
    await pc.pick(q200, 3, atMs: 60000);
    await Future<void>.delayed(const Duration(seconds: 9));
    final at = pc.positionMs;
    pc.wire.frozen = true;
    final w = Stopwatch()..start();
    await until(() => phone.state.syncMode == SyncMode.idle, what: 'the phone is told', within: const Duration(seconds: 100));
    final told = w.elapsedMilliseconds;
    // The last report is up to 7 s old by then; the sign of life after it counts too.
    await holds(phone, 'song3', at, offBy: 7500);
    print('MEASURE 03 dead connection: told after $told ms, at ${phone.positionMs} (died at $at)');
    expect(told, lessThan(36000));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('04 everything closed, the phone opened later', () async {
    final pc = await open(fresh, 'u4', 'pc');
    await pc.pick(q200, 120, atMs: 90000);
    await pc.player.leaveSession();
    final at = pc.positionMs;
    await pc.gone();
    await until(() async => await fresh.room('u4') == null || ((await fresh.room('u4'))!['devices'] as Map).isEmpty,
        what: 'the relay has no device of theirs left', within: const Duration(seconds: 90));
    final w = Stopwatch()..start();
    final phone = await open(fresh, 'u4', 'phone');
    await until(() => phone.state.currentSong?.id == 'song120', what: 'the song');
    final shown = w.elapsedMilliseconds;
    await holds(phone, 'song120', at, offBy: 60);
    print('MEASURE 04 opened later: song after $shown ms, whole queue after ${w.elapsedMilliseconds} ms, at ${phone.positionMs} (stopped at $at)');
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('05 the relay is killed and starts again', () async {
    final pc = await open(fresh, 'u5', 'pc');
    await pc.pick(q200, 10, atMs: 30000);
    await pc.player.leaveSession();
    final at = pc.positionMs;
    await pc.gone();
    await Future<void>.delayed(const Duration(seconds: 6)); // it writes within 5 s; a normal stop writes at once
    await fresh.kill();
    await fresh.up();
    final w = Stopwatch()..start();
    final phone = await open(fresh, 'u5', 'phone');
    await holds(phone, 'song10', at, offBy: 60);
    print('MEASURE 05 relay restart: whole session after ${w.elapsedMilliseconds} ms, at ${phone.positionMs} (stopped at $at)');
  });

  test('05b the relay restarts under a playing PC: it goes on, and the phone follows again', () async {
    final pc = await open(fresh, 'u5b', 'pc');
    final phone = await open(fresh, 'u5b', 'phone');
    await pc.pick(q200, 10, atMs: 30000);
    await until(() => phone.state.syncMode == SyncMode.passive, what: 'live');
    await Future<void>.delayed(const Duration(seconds: 2));
    await fresh.kill();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await fresh.up();
    final w = Stopwatch()..start();
    await until(() => phone.state.syncMode == SyncMode.passive && phone.state.remoteIsPlaying && pc.state.syncMode == SyncMode.activeHere,
        what: 'live again', within: const Duration(seconds: 40));
    print('MEASURE 05b relay restart while playing: live again after ${w.elapsedMilliseconds} ms');
    expect(pc.state.isPlaying, isTrue);
    expect(pc.handler.plays, 1, reason: 'never interrupted');
    expect(phone.handler.plays, 0);
    expect(phone.sync.currentState.queue, q200);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('06 both devices open at once: both show it, neither plays or claims', () async {
    final pc = await open(fresh, 'u6', 'pc');
    await pc.pick(q200, 77, atMs: 12000);
    await pc.player.leaveSession();
    final at = pc.positionMs;
    await pc.gone();
    final w = Stopwatch()..start();
    final a = await open(fresh, 'u6', 'pc');
    final b = await open(fresh, 'u6', 'phone');
    await holds(a, 'song77', at, offBy: 60);
    await holds(b, 'song77', at, offBy: 60);
    print('MEASURE 06 both at once: both ready after ${w.elapsedMilliseconds} ms');
    await Future<void>.delayed(const Duration(seconds: 2));
    expect((await fresh.room('u6'))!['active'], isNull);
    expect(a.handler.plays + b.handler.plays, 0);
  });

  test('07 played offline, then back: that is the last session, everywhere', () async {
    final pc = await open(fresh, 'u7', 'pc');
    final phone = await open(fresh, 'u7', 'phone');
    await pc.pick(q200, 5, atMs: 5000);
    await pc.player.pause();
    pc.player.releaseIfPaused();
    await holds(phone, 'song5', pc.positionMs, offBy: 60);
    phone.wire.refuse = true;
    phone.wire.cut();
    await until(() => phone.state.syncMode == SyncMode.standalone, what: 'the phone is offline');
    UserActivity.mark();
    await phone.player.setQueue([for (var i = 0; i < 30; i++) _song('train$i')], 7);
    await phone.player.play();
    await Future<void>.delayed(const Duration(seconds: 3));
    await phone.player.pause();
    UserActivity.debugSet(null);
    await Future<void>.delayed(const Duration(seconds: 16)); // its claims are old news by now
    phone.wire.refuse = false;
    phone.sync.checkNow();
    final w = Stopwatch()..start();
    await until(() => pc.state.currentSong?.id == 'train7', what: 'the PC shows it', within: const Duration(seconds: 40));
    final told = w.elapsedMilliseconds;
    await until(() => pc.queue.length == 30, what: 'its queue');
    expect(pc.queue, [for (var i = 0; i < 30; i++) 'train$i']);
    expect(pc.positionMs, closeTo(phone.positionMs, 60));
    expect(pc.state.isPlaying, isFalse);
    expect(phone.state.isPlaying, isFalse);
    print('MEASURE 07 played offline: on the PC $told ms after the phone was back online');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('08 a queue that follows a Jam comes along, without the lock', () async {
    final pc = await open(fresh, 'u8', 'pc');
    final phone = await open(fresh, 'u8', 'phone');
    await pc.pick(q200.take(40).toList(), 4, atMs: 20000);
    pc.player.setQueueFollowsJam(true);
    await until(() => phone.sync.currentState.queueLocked == 'jam', what: 'the lock on the phone');
    final w = Stopwatch()..start();
    await pc.player.leaveSession();
    await holds(phone, 'song4', pc.positionMs, queue: q200.take(40).toList(), offBy: 60);
    print('MEASURE 08 Jam queue: ${w.elapsedMilliseconds} ms');
    expect(phone.sync.currentState.queueLocked, isNull);
  });

  test('09 account switch: nothing of one account reaches the other', () async {
    final pc = await open(fresh, 'u9a', 'pc');
    await pc.pick(q200, 9, atMs: 9000);
    await pc.player.leaveSession();
    await pc.gone();
    final phone = await open(fresh, 'u9a', 'phone');
    await until(() => phone.state.currentSong?.id == 'song9', what: 'the first account\'s song');
    phone.signInAs('u9b');
    final settings = phone.container.read(settingsProvider.notifier);

    settings.state = settings.state.copyWith(username: 'u9b');
    phone.sync.resetAccount();
    final w = Stopwatch()..start();
    unawaited(phone.sync.connect());
    await until(() => phone.sync.isConnected && phone.sync.currentState.epoch != null, what: 'the second account');
    await Future<void>.delayed(const Duration(seconds: 1));
    print('MEASURE 09 account switch: checked after ${w.elapsedMilliseconds} ms');
    expect((await fresh.room('u9b'))!['track'], isNull);
    expect((await fresh.room('u9a'))?['track'] ?? 'song9', 'song9');
  });

  test('10 a build from before this change on the new relay: works as it did, and its session stays too', () async {
    final watcher = await OldApp.open(fresh, 'u10', 'oldtv');
    final host = await OldApp.open(fresh, 'u10', 'oldpc');
    oldApps.addAll([watcher, host]);
    final phone = await open(fresh, 'u10', 'phone');
    host.send({'type': 'transfer_playback', 'device_id': 'oldpc', 'force': true});
    host.send({
      'type': 'state_update', 'track_id': 'song8', 'track_title': 'T', 'queue': q200, 'queue_index': 8,
      'position_ms': 40000, 'is_playing': true, 'duration_s': 240,
    });
    await until(() => phone.state.syncMode == SyncMode.passive && phone.state.remoteIsPlaying, what: 'the new phone shows it live');
    host.send({'type': 'state_update', 'position_ms': 40500});
    await until(() => watcher.last['position_ms'] == 40500, what: 'the old TV hears the tick');
    expect(watcher.statesWithQueue, watcher.states, reason: 'an old build gets the queue every time, as before');
    host.send({'type': 'state_update', 'is_playing': false, 'position_ms': 41000});
    final w = Stopwatch()..start();
    await host.close();
    await until(() => phone.state.syncMode == SyncMode.idle, what: 'told', within: const Duration(seconds: 40));
    final told = w.elapsedMilliseconds;
    await holds(phone, 'song8', 41000, offBy: 60);
    print('MEASURE 10 old app closed (it cannot say goodbye): told after $told ms, at ${phone.positionMs}');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('11 the new app on the old relay: a clean quit reaches the open phone, Play continues', () async {
    final pc = await open(old, 'u11', 'pc');
    final phone = await open(old, 'u11', 'phone');
    await pc.pick(q200, 50, atMs: 60000);
    await until(() => phone.state.syncMode == SyncMode.passive, what: 'live');
    await Future<void>.delayed(const Duration(seconds: 2));
    final w = Stopwatch()..start();
    await pc.player.leaveSession();
    final stopped = pc.positionMs;
    await pc.gone();
    await holds(phone, 'song50', stopped, offBy: 150);
    print('MEASURE 11 old relay, clean quit: ${w.elapsedMilliseconds} ms, at ${phone.positionMs} (stopped at $stopped)');
    UserActivity.mark();
    await phone.player.play();
    await until(() async => (await old.room('u11'))!['active'] == 'phone', what: 'the phone is the host');
    await until(() => phone.sync.currentState.queue.length == 200, what: 'the queue is still whole');
  });

  test('12 what one report costs a listening phone (500 songs)', () async {
    final q500 = [for (var i = 0; i < 500; i++) '${i}x'.padLeft(22, '0')];
    for (final (relay, name) in [(old, 'old relay'), (fresh, 'new relay')]) {
      final pc = await open(relay, 'u12', 'pc');
      final phone = await open(relay, 'u12', 'phone');
      await pc.pick(q500, 3, atMs: 1000);
      await until(() => phone.sync.currentState.queue.length == 500, what: 'the queue');
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final before = phone.wire.down;
      await pc.player.seek(const Duration(seconds: 50));
      await until(() => phone.sync.currentState.positionMs >= 50000, what: 'the report');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      print('MEASURE 12 one report, $name: ${phone.wire.down - before} bytes');
      expect(phone.sync.currentState.queue, q500);
      await pc.gone();
      await phone.gone();
    }
  });
}
