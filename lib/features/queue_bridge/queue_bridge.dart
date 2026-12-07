/// Linux only: lets an external sidebar read the play queue (`queue.json`) and
/// steer it (`com.navivibe.Control`). Untested on Linux.
library;

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../providers/player_provider.dart';
import 'queue_control_dbus.dart';
import 'queue_covers.dart';
import 'queue_files.dart';
import 'queue_publisher.dart';

class _PlayerActions implements QueueActions {
  _PlayerActions(this._container);
  final ProviderContainer _container;
  PlayerNotifier get _player => _container.read(playerProvider.notifier);

  @override
  Future<void> goTo(int index) => _player.jumpTo(index);
  @override
  Future<void> remove(int index) => _player.removeFromQueue(index);
  @override
  Future<void> move(int from, int to) => _player.reorderQueue(from, to);
}

String loopName(LoopMode mode) => switch (mode) {
      LoopMode.off => 'none',
      LoopMode.one => 'track',
      LoopMode.all => 'playlist',
    };

class QueueBridge {
  QueueBridge._(this._publisher, this._client, this._subscription);

  final QueuePublisher _publisher;
  final DBusClient? _client;
  final ProviderSubscription<Object?> _subscription;

  /// Null when there is nowhere to write. [coverUrl] is the app's own cover
  /// address for an id (it may carry the login; it is only ever fetched).
  static Future<QueueBridge?> start(ProviderContainer container, {required CoverUrlFor coverUrl}) async {
    if (!Platform.isLinux) return null;
    final dir = queueBridgeDir(Platform.environment);
    if (dir == null) return null;

    final publisher = QueuePublisher(
      dir: dir,
      pid: pid,
      busName: 'org.mpris.MediaPlayer2.com.navivibe.audio.instance$pid',
      actions: _PlayerActions(container),
      read: () {
        final s = container.read(playerProvider);
        return QueueView(queue: s.queue, currentIndex: s.currentIndex, shuffle: s.shuffleMode, loop: loopName(s.repeatMode));
      },
    );
    publisher.covers = QueueCovers('$dir/covers', coverUrl, onReady: publisher.changed);

    final client = await serveQueueControl(publisher.run, log: debugPrint);
    if (client != null) publisher.controlBus = kControlName;

    // The queue list is replaced on every edit, so identity is enough.
    final subscription = container.listen(
      playerProvider.select((s) => (s.queue, s.currentIndex, s.shuffleMode, s.repeatMode)),
      (_, _) => publisher.changed(),
    );
    unawaited(publisher.write());
    return QueueBridge._(publisher, client, subscription);
  }

  Future<void> close() async {
    _subscription.close();
    await _client?.close();
    await _publisher.close();
  }
}
