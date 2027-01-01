import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/player/queue_snapshot.dart';
import 'package:navivibe/player/shared_session.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/session_sync_provider.dart';
import 'package:navivibe/services/session_sync_service.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/user_activity.dart';

import 'player_provider_sync_test.dart' show FakeSessionSyncService, MockListeningEventCollector, QueueKeepingHandler;

/// The song, second and queue of whichever device played last, on a device where
/// nothing plays: PlayerNotifier with a scripted session link.
Song _song(String id) => Song(
      id: id, title: 'T$id', artist: 'A', album: 'B', genre: '', composer: '',
      coverArt: '', duration: 240, track: 1, year: 2024);

class _Subsonic extends Mock implements SubsonicService {
  final calls = <int>[];
  Completer<void>? hold;
  bool fail = false;

  @override
  Future<List<Song>> getSongs(List<String> ids) async {
    calls.add(ids.length);
    if (hold != null) await hold!.future;
    if (fail) throw const SocketException('no network');
    return [for (final i in ids) _song(i)];
  }
}

class _Handler extends QueueKeepingHandler {
  var loads = <int>[];
  var plays = 0;
  Completer<void>? hold;

  @override
  Future<void> setQueue(List<Song> songs, int startIndex, {List<Song>? unshuffledSongs}) async {
    loads.add(songs.length);
    if (hold != null) await hold!.future;
    await super.setQueue(songs, startIndex, unshuffledSongs: unshuffledSongs);
  }

  @override
  Future<void> play() async {
    plays++;
    await super.play();
  }

  @override
  Future<void> insertAllNext(List<Song> songs, {int? atIndex}) async {
    await super.insertAllNext(songs, atIndex: atIndex);
    if (atIndex != null && atIndex <= currentIndex) {
      await player.seek(null, index: currentIndex + songs.length); // what just_audio does
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tempDir = Directory.systemTemp.createTempSync('shared_session_test');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tempDir.path);
  messenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (_) async => null);
  messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/connectivity'), (_) async => ['wifi']);

  const account = 'https://music.example|me';
  final queue = [for (var i = 0; i < 200; i++) 'q$i'];

  setUpAll(() async {
    await Hive.initFlutter('shared_session');
    await HiveBoxes.init();
  });
  tearDownAll(() async {
    await Hive.close();
    try {
      tempDir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows can still hold a Hive file; a leftover temp dir is harmless.
    }
  });

  late FakeSessionSyncService sync;
  late _Subsonic subsonic;
  late _Handler handler;
  late PlayerNotifier n;

  setUp(() async {
    UserActivity.debugSet(null);
    await HiveBoxes.session.clear();
    await HiveBoxes.auth.put(HiveBoxes.kServerUrl, 'https://music.example');
    await HiveBoxes.auth.put(HiveBoxes.kUsername, 'me');
    sync = FakeSessionSyncService();
    subsonic = _Subsonic();
    handler = _Handler();
  });

  Future<void> settle([int ms = 60]) => Future<void>.delayed(Duration(milliseconds: ms));

  /// Waits for [ok], however busy the machine is, then lets the rest settle.
  Future<void> reach(bool Function() ok) async {
    for (var i = 0; i < 500 && !ok(); i++) {
      await settle(10);
    }
    await settle();
  }

  Future<void> whole() => reach(() => n.state.queue.length == queue.length);

  void launch() {
    final container = ProviderContainer(overrides: [sessionSyncServiceProvider.overrideWithValue(sync)]);
    addTearDown(container.dispose);
    n = PlayerNotifier(container.read(Provider((ref) => ref)), handler, subsonic, MockListeningEventCollector(),
        deviceIdProvider: () async => 'me');
    addTearDown(() async {
      await settle();
      n.dispose();
    });
  }

  PlaybackState server({
    String? active,
    String track = 'q50',
    int index = 50,
    int positionMs = 60000,
    bool playing = false,
    DateTime? at,
    List<String>? ids,
    int? queueRev = 3,
    int epoch = 7,
  }) =>
      PlaybackState(
        activeDevice: active,
        trackId: track,
        trackTitle: 'T$track',
        artist: 'A',
        durationS: 240,
        positionMs: positionMs,
        isPlaying: playing,
        queue: ids ?? queue,
        queueIndex: index,
        queueRev: queueRev,
        epoch: epoch,
        version: 1,
        updatedAt: at ?? DateTime.now().subtract(const Duration(days: 2)),
      );

  List<String> ids() => [for (final s in n.state.queue) s.id];

  Future<void> saved({required List<String> songs, required int index, int posMs = 5000, DateTime? at, String who = account}) async {
    final snap = SavedQueue.capture(
        account: who, queue: [for (final i in songs) _song(i)], currentIndex: index, unshuffled: const [], shuffle: false, repeat: 0, source: null)!;
    await HiveBoxes.session.put(HiveBoxes.kQueueSnapshot, snap.encode());
    await HiveBoxes.session.put(HiveBoxes.kCurrentTrackId, songs[index]);
    await HiveBoxes.session.put(HiveBoxes.kLastPositionMs, posMs);
    if (at != null) await HiveBoxes.session.put(HiveBoxes.kLastPlayedAtMs, at.millisecondsSinceEpoch);
  }

  group('nobody plays (item 2)', () {
    test('the last session appears here, paused, with its whole queue; a small window loads first', () async {
      launch();
      await settle();
      sync.emitSyncState(server());
      await whole();
      expect(n.state.currentSong?.id, 'q50'); // before: null
      expect(ids(), queue); // before: []
      expect(n.state.currentIndex, 50);
      expect([for (final s in handler.currentQueue) s.id], queue);
      expect(handler.currentIndex, 50);
      expect(handler.player.position.inMilliseconds, 60000);
      expect(n.state.isPlaying, isFalse);
      expect(n.state.syncMode, SyncMode.idle);
      expect(handler.plays, 0);
      expect(sync.transferredDevices, isEmpty);
      expect(sync.pushedUpdates, isEmpty);
      expect(subsonic.calls.first, lessThanOrEqualTo(10)); // before: 200 (item 9)
      expect(handler.loads.first, lessThanOrEqualTo(10));
    });

    test('Play then takes over with the full song and queue (item 3)', () async {
      launch();
      await settle();
      sync.emitSyncState(server());
      await whole();
      UserActivity.mark();
      await n.play();
      expect(sync.transferredDevices, ['me']);
      final push = sync.pushedUpdates.lastWhere((u) => u['is_playing'] == true);
      expect(push['track_id'], 'q50'); // before: null
      expect(push['queue'], queue); // before: null
      expect(push['queue_index'], 50);
      expect(push['position_ms'], 60000);
    });

    test('started from a headset or the lock screen: this device takes the seat, nobody was playing', () async {
      launch();
      await settle();
      sync.emitSyncState(server());
      await whole();
      await handler.play(); // past the app's own Play
      await reach(() => sync.transferredDevices.isNotEmpty);
      expect(sync.transferredDevices, ['me']); // before: nobody was told
      expect(sync.forcedClaims, [false]);
      expect(sync.pushedUpdates.last['track_id'], 'q50');
      expect(sync.pushedUpdates.last['queue'], queue);
    });

    test('Play right away, while the rest is still loading, still tells the full queue', () async {
      launch();
      await settle();
      sync.emitSyncState(server());
      await n.play();
      final push = sync.pushedUpdates.lastWhere((u) => u['is_playing'] == true);
      expect(push['track_id'], 'q50');
      expect(push['queue'], queue);
      expect(push['queue_index'], 50);
      await whole();
      expect(ids(), queue);
    });

    test('a device that is playing is left alone and takes the empty seat', () async {
      launch();
      await settle();
      sync.emitSyncState(const PlaybackState.initial().copyWith(syncUnknown: true));
      await settle();
      handler.currentQueue = [_song('mine')];
      n.state = n.state.copyWith(queue: [_song('mine')], currentIndex: 0, isPlaying: true);
      sync.emitSyncState(server());
      await settle(200);
      expect(ids(), ['mine']);
      expect(n.state.isPlaying, isTrue);
      expect(sync.transferredDevices, ['me']);
      expect(sync.forcedClaims, [false]);
    });

    test('no network and nothing in the library: the song is shown from what the other device said', () async {
      subsonic.fail = true;
      launch();
      await settle();
      sync.emitSyncState(server());
      await reach(() => n.state.queue.isNotEmpty);
      expect(n.state.currentSong?.id, 'q50');
      expect(n.state.currentSong?.title, 'Tq50');
      expect(n.state.isPlaying, isFalse);
    });
  });

  group('this device has a saved queue of its own: the newer wins', () {
    final now = DateTime.now();

    for (final serverFirst in [true, false]) {
      final order = serverFirst ? 'server state first' : 'restore first';

      /// Opens the app with [s] on the server and waits for [ends], not for a time:
      /// the library lookup alone can take a second on a busy machine.
      Future<void> open(PlaybackState s, {required bool Function() ends, bool restores = true}) async {
        launch();
        if (serverFirst) {
          await Future<void>.delayed(Duration.zero);
        } else {
          await (restores ? reach(() => n.state.queue.isNotEmpty) : settle(300));
        }
        sync.emitSyncState(s);
        await reach(ends);
        await settle(200); // and it stays that way
      }

      bool serverShown() => n.state.queue.length == queue.length;

      test('the server is newer ($order)', () async {
        await saved(songs: ['a', 'b', 'c'], index: 1, at: now.subtract(const Duration(days: 3)));
        await open(server(at: now.subtract(const Duration(days: 2))), ends: serverShown);
        expect(n.state.currentSong?.id, 'q50');
        expect(ids(), queue);
        expect(sync.pushedUpdates, isEmpty);
      });

      test('a snapshot from an older version has no time: the server wins ($order)', () async {
        await saved(songs: ['a', 'b', 'c'], index: 1);
        await open(server(), ends: serverShown);
        expect(n.state.currentSong?.id, 'q50');
        expect(ids(), queue);
      });

      test('played here later, offline: kept, and the server is told once ($order)', () async {
        final at = now.subtract(const Duration(days: 1));
        await saved(songs: ['a', 'b', 'c'], index: 1, posMs: 42000, at: at);
        await open(server(at: now.subtract(const Duration(days: 2))), ends: () => sync.pushedUpdates.isNotEmpty);
        sync.emitSyncState(server(at: now.subtract(const Duration(days: 2))));
        await settle();
        expect(ids(), ['a', 'b', 'c']);
        expect(n.state.currentSong?.id, 'b');
        final push = sync.pushedUpdates.single;
        expect(push['track_id'], 'b');
        expect(push['position_ms'], 42000);
        expect(push['queue'], ['a', 'b', 'c']);
        expect(push['is_playing'], false);
        expect(push['as_of_ms'], at.millisecondsSinceEpoch);
        expect(sync.transferredDevices, isEmpty);
        expect(handler.plays, 0);
      });

      test('an older server is not told, it would take it for news ($order)', () async {
        await saved(songs: ['a', 'b', 'c'], index: 1, at: now.subtract(const Duration(days: 1)));
        await open(server(at: now.subtract(const Duration(days: 2)), queueRev: null), ends: () => n.state.queue.isNotEmpty);
        expect(n.state.currentSong?.id, 'b');
        expect(sync.pushedUpdates, isEmpty);
      });

      test('the saved queue of another account is not told to this one ($order)', () async {
        await saved(songs: ['a', 'b', 'c'], index: 1, at: now, who: 'https://music.example|other');
        await open(server(), ends: serverShown, restores: false);
        expect(n.state.currentSong?.id, 'q50');
        expect(sync.pushedUpdates, isEmpty);
      });
    }
  });

  // The two orders above decide who comes first; these hold one side halfway.
  group('the restore and the server cross each other', () {
    final now = DateTime.now();

    test('server first, its songs come slowly, the restore lands meanwhile: the server still wins', () async {
      await saved(songs: ['a', 'b', 'c'], index: 1, at: now.subtract(const Duration(days: 3)));
      subsonic.hold = Completer<void>();
      launch();
      await Future<void>.delayed(Duration.zero);
      sync.emitSyncState(server());
      await reach(() => n.state.queue.isNotEmpty && subsonic.calls.isNotEmpty);
      expect(ids(), ['a', 'b', 'c']);
      subsonic.hold!.complete();
      await whole();
      expect(ids(), queue);
      expect(n.state.currentSong?.id, 'q50');
      expect([for (final s in handler.currentQueue) s.id], queue);
      expect(handler.player.position.inMilliseconds, 60000);
      expect(sync.pushedUpdates, isEmpty);
    });

    for (final newer in [true, false]) {
      test('the server speaks while the saved queue is being loaded, and this device is ${newer ? 'newer' : 'older'}', () async {
        await saved(songs: ['a', 'b', 'c'], index: 1, posMs: 42000, at: now.subtract(Duration(days: newer ? 1 : 3)));
        handler.hold = Completer<void>();
        launch();
        await reach(() => handler.loads.isNotEmpty); // the restore is halfway
        sync.emitSyncState(server());
        await settle(100);
        handler.hold!.complete();
        await reach(() => newer ? sync.pushedUpdates.isNotEmpty : n.state.queue.length == queue.length);
        await settle(200);
        expect(ids(), newer ? ['a', 'b', 'c'] : queue);
        expect([for (final s in handler.currentQueue) s.id], ids());
        expect(handler.player.position.inMilliseconds, newer ? 42000 : 60000);
        expect(sync.pushedUpdates.length, newer ? 1 : 0);
        if (newer) expect(sync.pushedUpdates.single['position_ms'], 42000);
        expect(handler.plays, 0);
      });
    }
  });

  group('an idle device (item 6)', () {
    test('seeking and skipping in its own old song tells nobody', () async {
      launch();
      await settle();
      sync.emitSyncState(server(track: 'x', index: 3, ids: ['p', 'q', 'r', 'x']));
      await reach(() => n.state.queue.length == 4);
      sync.pushedUpdates.clear();
      await n.seek(const Duration(seconds: 5));
      await settle();
      expect(sync.pushedUpdates, isEmpty); // before: {position_ms: 5000, queue_index: 0}
      expect(handler.player.position.inSeconds, 5);
    });
  });

  group('the server still names this device', () {
    test('it was closed while playing: back paused at the last second, nothing starts', () async {
      launch();
      await settle();
      sync.emitSyncState(server(active: 'me', playing: true, at: DateTime.now().subtract(const Duration(seconds: 12))));
      await whole();
      expect(handler.plays, 0); // before: it started playing
      expect(n.state.isPlaying, isFalse);
      expect(n.state.currentSong?.id, 'q50');
      expect(ids(), queue);
      expect(handler.player.position.inMilliseconds, 60000);
      expect(sync.pushedUpdates.first['is_playing'], false);
      expect(sync.pushedUpdates.first['position_ms'], 60000);
    });

    test('paused during a short outage: it stays paused', () async {
      launch();
      await settle();
      sync.emitSyncState(server());
      await whole();
      await n.play();
      sync.emitSyncState(server(active: 'me', playing: true, epoch: 8));
      await settle();
      expect(n.state.syncMode, SyncMode.activeHere);
      sync.emitSyncState(const PlaybackState.initial().copyWith(syncUnknown: true));
      await settle();
      await n.pause();
      final plays = handler.plays;
      sync.pushedUpdates.clear();
      sync.emitSyncState(server(active: 'me', playing: true, epoch: 8, at: DateTime.now()));
      await settle();
      expect(handler.plays, plays); // before: one more
      expect(n.state.isPlaying, isFalse);
      expect(sync.pushedUpdates.last['is_playing'], false);
      expect(sync.pushedUpdates.last['queue'], queue);
    });

    for (final how in ['the pill', 'the devices sheet']) {
      test('"Play here" from $how while the link is down starts the other device’s song here, and takes the seat', () async {
        launch();
        await settle();
        final theirs = server(active: 'other', playing: true, at: DateTime.now());
        sync.emitSyncState(theirs);
        await settle();
        sync.emitSyncState(theirs.copyWith(syncUnknown: true));
        await settle();
        await (how == 'the pill' ? n.claimActiveDevice() : n.transferTo('me'));
        await whole();
        expect(handler.plays, 1);
        expect(n.state.isPlaying, isTrue);
        expect(n.state.currentSong?.id, 'q50');
        expect(handler.player.position.inSeconds, inInclusiveRange(60, 70));
        expect(sync.transferredDevices, ['me']);
        expect(sync.forcedClaims, [true]);
        // Back online the other device is still named; the claim is on its way.
        sync.emitSyncState(theirs);
        await settle();
        expect(n.state.isPlaying, isTrue);
        sync.emitSyncState(server(active: 'me', playing: true, epoch: 8, at: DateTime.now()));
        await settle();
        expect(n.state.syncMode, SyncMode.activeHere);
        expect(handler.plays, 1);
      });
    }

    test('music moved here by someone does play', () async {
      launch();
      await settle();
      sync.emitSyncState(server(active: 'other', playing: true));
      await settle();
      sync.emitSyncState(server(active: 'me', playing: true, epoch: 8, at: DateTime.now()));
      await whole();
      expect(handler.plays, 1);
      expect(n.state.isPlaying, isTrue);
      expect(n.state.syncMode, SyncMode.activeHere);
      expect(subsonic.calls.first, lessThanOrEqualTo(10));
      expect(sync.pushedUpdates.last['queue'], queue);
    });
  });

  group('closing (item 5)', () {
    test('quitting while playing tells song, second and queue, then leaves', () async {
      launch();
      await settle();
      sync.emitSyncState(server());
      await whole();
      await n.play();
      sync.emitSyncState(server(active: 'me', playing: true, epoch: 8));
      await settle();
      await handler.player.seek(const Duration(milliseconds: 71234));
      sync.pushedUpdates.clear();
      await n.leaveSession();
      final push = sync.pushedUpdates.last;
      expect(push['is_playing'], false);
      expect(push['position_ms'], 71234);
      expect(push['track_id'], 'q50');
      expect(push['queue'], queue);
      expect(sync.left, 1);
      expect(HiveBoxes.session.get(HiveBoxes.kLastPositionMs), 71234);
      expect(HiveBoxes.session.get(HiveBoxes.kLastPlayedAtMs), greaterThan(0));
    });

    test('hidden while paused lets go; while playing it does not', () async {
      launch();
      await settle();
      sync.emitSyncState(server());
      await whole();
      await n.play();
      sync.emitSyncState(server(active: 'me', playing: true, epoch: 8));
      await settle();
      n.releaseIfPaused();
      expect(sync.released, 0);
      await n.pause();
      n.releaseIfPaused();
      expect(sync.released, 1);
      expect(sync.pushedUpdates.last['queue'], queue);
    });
  });

  group('chooseSession', () {
    SessionChoice pick(String? s, int? sAt, String? l, int? lAt) =>
        chooseSession(serverTrack: s, serverAtMs: sAt, localTrack: l, localAtMs: lAt);
    test('the later one wins, a tie changes nothing', () {
      expect(pick(null, null, null, null), SessionChoice.keep);
      expect(pick(null, null, 'a', 1), SessionChoice.report);
      expect(pick(null, null, 'a', null), SessionChoice.keep);
      expect(pick('s', 10000, null, null), SessionChoice.adopt);
      expect(pick('s', 10000, 'a', null), SessionChoice.adopt);
      expect(pick('s', 10000, 'a', 20000), SessionChoice.report);
      expect(pick('s', 20000, 'a', 10000), SessionChoice.adopt);
      expect(pick('s', 10000, 's', 11500), SessionChoice.keep);
      expect(pick('s', 11500, 's', 10000), SessionChoice.keep);
    });
    test('missingAround finds the part that is not loaded', () {
      final m = missingAround(local: ['c', 'd'], localIndex: 0, server: ['a', 'b', 'c', 'd', 'e'], serverIndex: 2)!;
      expect(m.before, ['a', 'b']);
      expect(m.after, ['e']);
      expect(missingAround(local: ['c', 'x'], localIndex: 0, server: ['a', 'c', 'd'], serverIndex: 1), isNull);
      expect(missingAround(local: ['a', 'b', 'c'], localIndex: 0, server: ['a', 'b'], serverIndex: 0), isNull);
    });
  });
}
