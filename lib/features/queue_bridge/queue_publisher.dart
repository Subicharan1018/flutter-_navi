/// Writes `queue.json` when the queue changes and carries out the sidebar's
/// commands. Knows nothing of Riverpod or D-Bus, so it runs in tests.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../models/song.dart';
import 'queue_commands.dart';
import 'queue_covers.dart';
import 'queue_files.dart';
import 'queue_snapshot.dart';

/// The parts of the player the sidebar sees.
class QueueView {
  final List<Song> queue;
  final int currentIndex;
  final bool shuffle;

  /// "none", "track" or "playlist".
  final String loop;
  const QueueView({required this.queue, required this.currentIndex, required this.shuffle, required this.loop});
}

abstract class QueueActions {
  Future<void> goTo(int index);
  Future<void> remove(int index);
  Future<void> move(int from, int to);
}

class QueuePublisher {
  QueuePublisher({
    required this.dir,
    required this.read,
    required this.actions,
    required this.pid,
    required this.busName,
    this.covers,
    this.debounce = const Duration(milliseconds: 100),
  });

  final String dir;
  final QueueView Function() read;
  final QueueActions actions;
  final int pid;
  final String busName;
  final Duration debounce;

  /// Set when the control name was won.
  String? controlBus;
  QueueCovers? covers;

  String get path => '$dir/queue.json';

  Timer? _timer;
  Future<void> _writing = Future.value();
  String? _lastBody;
  List<String> _writtenIds = const [];
  int _offset = 0;
  bool _closed = false;

  void changed() {
    if (_closed) return;
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(write()));
  }

  /// One write at a time; skipped when only the timestamp would differ.
  Future<void> write() => _writing = _writing.then((_) => _write()).catchError((Object e) {
        debugPrint('[QueueBridge] write failed (${e.runtimeType})');
      });

  Future<void> _write() async {
    if (_closed) return;
    final view = read();
    final window = QueueWindow.of(view.queue, view.currentIndex);
    final body = queueBody(
      window: window,
      shuffle: view.shuffle,
      loop: view.loop,
      pid: pid,
      busName: busName,
      controlBus: controlBus,
      coverPath: covers?.pathFor,
    );
    final same = jsonEncode(body);
    if (same != _lastBody) {
      await ensurePrivateDir(dir);
      await writePrivateAtomic(path, utf8.encode(encodeQueueFile(body, DateTime.now().millisecondsSinceEpoch)));
      _lastBody = same;
      _writtenIds = [for (final s in window.songs) s.id];
      _offset = window.offset;
    }
    final from = window.currentIndex < 0 ? 0 : window.currentIndex;
    unawaited(covers?.update(window.songs.sublist(from.clamp(0, window.songs.length)), view.queue));
  }

  /// Bad indices and songs that have left the queue are ignored.
  Future<void> run(QueueCommand command) async {
    final live = [for (final s in read().queue) s.id];
    int? at(int i) => liveIndexFor(i, writtenIds: _writtenIds, offset: _offset, liveIds: live);
    final index = at(command.index);
    if (index == null) return;
    try {
      switch (command.op) {
        case QueueOp.goTo:
          await actions.goTo(index);
        case QueueOp.remove:
          await actions.remove(index);
        case QueueOp.move:
          final to = at(command.to);
          if (to != null && to != index) await actions.move(index, to);
      }
    } catch (e) {
      debugPrint('[QueueBridge] ${command.op.name} failed (${e.runtimeType})');
    }
  }

  /// On a clean exit: no file, no covers.
  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    covers?.close();
    await _writing;
    for (final f in [File(path), File('$path.tmp')]) {
      if (await f.exists()) await f.delete();
    }
    final folder = Directory('$dir/covers');
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}
