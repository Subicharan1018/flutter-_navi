import 'dart:convert';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navivibe/features/queue_bridge/queue_commands.dart';
import 'package:navivibe/features/queue_bridge/queue_covers.dart';
import 'package:navivibe/features/queue_bridge/queue_files.dart';
import 'package:navivibe/features/queue_bridge/queue_publisher.dart';
import 'package:navivibe/features/queue_bridge/queue_snapshot.dart';
import 'package:navivibe/models/song.dart';

Song song(int n, {String? cover}) => Song(
      id: 'id$n',
      title: 'Title $n',
      artist: 'Artist $n',
      album: 'Album $n',
      duration: 200 + n,
      coverArt: cover ?? 'mf-id${n}_ab$n',
      track: n,
      year: 2020,
    );

List<Song> songs(int n) => [for (var i = 0; i < n; i++) song(i)];

class FakeActions implements QueueActions {
  final calls = <String>[];
  @override
  Future<void> goTo(int index) async => calls.add('goTo $index');
  @override
  Future<void> remove(int index) async => calls.add('remove $index');
  @override
  Future<void> move(int from, int to) async => calls.add('move $from $to');
}

final secrets = RegExp(r'u=|[?&]t=|[?&]s=|token|password|https?://');

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('qb'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('queue file', () {
    test('matches the schema, in the order the player holds', () {
      final shuffled = [song(2), song(0), song(1)];
      final json = jsonDecode(encodeQueueFile(
        queueBody(
            window: QueueWindow.of(shuffled, 1),
            shuffle: true,
            loop: 'playlist',
            pid: 42,
            busName: 'org.mpris.MediaPlayer2.com.navivibe.audio.instance42',
            controlBus: 'com.navivibe.Control'),
        123,
      )) as Map<String, dynamic>;
      expect(json.keys,
          containsAll(['version', 'updatedAt', 'pid', 'busName', 'controlBus', 'currentIndex', 'shuffle', 'loop', 'tracks']));
      expect(json['version'], 1);
      expect(json['currentIndex'], 1);
      expect([for (final t in json['tracks'] as List) t['id']], ['id2', 'id0', 'id1']);
      expect(json['tracks'][0], {
        'id': 'id2',
        'title': 'Title 2',
        'artist': 'Artist 2',
        'album': 'Album 2',
        'durationMs': 202000,
        'coverArtId': 'mf-id2_ab2',
      });
    });

    test('never carries an address or a login', () {
      final text = encodeQueueFile(
        queueBody(
          window: QueueWindow.of([
            song(0, cover: 'https://music.example/rest/getCoverArt?id=1&u=bob&t=abc&s=def'),
            song(1, cover: 'file:///home/bob/cover.jpg'),
          ], 0),
          shuffle: false,
          loop: 'none',
          pid: 1,
          busName: 'x',
        ),
        1,
      );
      expect(secrets.hasMatch(text), isFalse, reason: text);
      expect(text, isNot(contains('coverArtId')));
      expect(text, isNot(contains('controlBus')));
    });

    test('a long queue is cut to a window around the current track', () {
      final queue = songs(1200);
      final early = QueueWindow.of(queue, 3);
      expect((early.offset, early.songs.length, early.currentIndex), (0, 500, 3));
      final middle = QueueWindow.of(queue, 700);
      expect((middle.offset, middle.songs.length, middle.currentIndex), (680, 500, 20));
      final end = QueueWindow.of(queue, 1199);
      expect((end.offset, end.songs.length, end.currentIndex), (700, 500, 499));
      expect(QueueWindow.of(queue, -1).currentIndex, -1);
      expect(QueueWindow.of(const [], 0).currentIndex, -1);
    });

    test('the folder is XDG_RUNTIME_DIR, else ~/.cache', () {
      expect(queueBridgeDir({'XDG_RUNTIME_DIR': '/run/user/1000', 'HOME': '/home/a'}), '/run/user/1000/navivibe');
      expect(queueBridgeDir({'HOME': '/home/a'}), '/home/a/.cache/navivibe');
      expect(queueBridgeDir({}), isNull);
    });
  });

  group('commands', () {
    test('D-Bus calls are parsed; wrong types and names are refused', () {
      const i = DBusInt32(3);
      expect(parseQueueCall('GoToIndex', [i]), const QueueCommand(QueueOp.goTo, 3));
      expect(parseQueueCall('RemoveAt', [i]), const QueueCommand(QueueOp.remove, 3));
      expect(parseQueueCall('Move', [i, const DBusInt32(5)]), const QueueCommand(QueueOp.move, 3, 5));
      expect(parseQueueCall('GoToIndex', [const DBusString('3')]), isNull);
      expect(parseQueueCall('GoToIndex', []), isNull);
      expect(parseQueueCall('Move', [i]), isNull);
      expect(parseQueueCall('Nope', [i]), isNull);
    });

    test('an index means the track that was written there', () {
      int? at(int i, List<String> live, {int offset = 0}) =>
          liveIndexFor(i, writtenIds: ['a', 'b', 'c'], offset: offset, liveIds: live);
      expect(at(1, ['a', 'b', 'c']), 1);
      expect(at(1, ['x', 'a', 'b', 'c']), 2); // the queue moved under the sidebar
      expect(at(1, ['a', 'c']), isNull); // that song left
      expect(at(-1, ['a']), isNull);
      expect(at(3, ['a', 'b', 'c']), isNull);
      expect(at(0, ['p', 'q', 'a'], offset: 2), 2);
    });
  });

  group('publisher', () {
    late List<Song> queue;
    late int current;
    late FakeActions actions;
    late QueuePublisher publisher;
    setUp(() {
      queue = songs(5);
      current = 0;
      actions = FakeActions();
      publisher = QueuePublisher(
        dir: '${tmp.path}/navivibe',
        pid: 7,
        busName: 'bus',
        actions: actions,
        read: () => QueueView(queue: queue, currentIndex: current, shuffle: false, loop: 'none'),
      );
    });
    Map<String, dynamic> onDisk() => jsonDecode(File(publisher.path).readAsStringSync()) as Map<String, dynamic>;

    test('writes, leaves an unchanged queue alone, rewrites a change, removes on close', () async {
      await publisher.write();
      final first = File(publisher.path).readAsStringSync();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await publisher.write();
      expect(File(publisher.path).readAsStringSync(), first);
      current = 2;
      await publisher.write();
      expect(onDisk()['currentIndex'], 2);
      expect(File('${publisher.path}.tmp').existsSync(), isFalse);
      await publisher.close();
      expect(File(publisher.path).existsSync(), isFalse);
    });

    test('carries commands out on the live queue and ignores bad ones', () async {
      await publisher.write();
      await publisher.run(const QueueCommand(QueueOp.goTo, 3));
      await publisher.run(const QueueCommand(QueueOp.remove, 1));
      await publisher.run(const QueueCommand(QueueOp.move, 4, 2));
      await publisher.run(const QueueCommand(QueueOp.goTo, 99));
      await publisher.run(const QueueCommand(QueueOp.move, 0, -4));
      expect(actions.calls, ['goTo 3', 'remove 1', 'move 4 2']);
    });
  });

  group('covers', () {
    test('makes files for the queue, keeps logins out of the names, prunes what left', () async {
      final asked = <Uri>[];
      var ready = 0;
      final covers = QueueCovers(
        '${tmp.path}/covers',
        (id) => 'https://music.example/rest/getCoverArt?id=$id&u=bob&t=secret&size=128',
        onReady: () => ready++,
        client: MockClient((req) async {
          asked.add(req.url);
          return http.Response.bytes([0xff, 0xd8, 1, 2], 200, headers: {'content-type': 'image/jpeg'});
        }),
      );
      final queue = songs(60);
      await covers.update(queue, queue);
      expect(asked.length, kCoversAhead + 1);
      expect(ready, kCoversAhead + 1);
      final path = covers.pathFor(queue.first)!;
      expect(File(path).existsSync(), isTrue);
      expect(secrets.hasMatch(path), isFalse);
      await covers.update([queue[1]], [queue[1]]);
      expect(File(path).existsSync(), isFalse);
      expect(covers.pathFor(queue.first), isNull);
      expect(Directory('${tmp.path}/covers').listSync().length, 1);
    });

    test('offline, a track simply has no cover', () async {
      final covers = QueueCovers('${tmp.path}/covers', (id) => 'https://x.example/?id=$id',
          onReady: () {}, client: MockClient((_) async => throw const SocketException('offline')));
      await covers.update([song(1)], [song(1)]);
      expect(covers.pathFor(song(1)), isNull);
    });
  });
}
