// The remote's buttons: they answer at once, then settle on what the host says.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/remote_playback_provider.dart';
import 'package:navivibe/providers/remote_queue_provider.dart';
import 'package:navivibe/providers/session_sync_provider.dart';
import 'package:navivibe/services/session_sync_service.dart';

import '../helpers/fake_queue_sync.dart';

Song _s(String id) => Song(id: id, title: 'Title $id', artist: 'Artist $id', album: 'B', coverArt: 'c$id', duration: 200, track: 1, year: 2024);

PlaybackState _host({String track = 'a', int index = 0, bool playing = true, int pos = 60000, int version = 1, String device = 'pc', String? title}) =>
    PlaybackState(
      activeDevice: device,
      activeDeviceName: 'Windows PC',
      trackId: track,
      trackTitle: title ?? 'Title $track',
      durationS: 200,
      positionMs: pos,
      isPlaying: playing,
      queue: const ['a', 'b', 'c'],
      queueIndex: index,
      epoch: 1,
      version: version,
      positionAtServerMs: DateTime.now().millisecondsSinceEpoch,
    );

void main() {
  void scenario(String name, void Function(FakeAsync async, FakeQueueSync sync, ProviderContainer c, PlaybackState Function() shown) body) =>
      test(name, () => fakeAsync((async) {
            final sync = FakeQueueSync(_host());
            final c = ProviderContainer(overrides: [
              sessionSyncServiceProvider.overrideWithValue(sync),
              remoteSongResolverProvider.overrideWithValue((ids) async => [for (final id in ids) _s(id)]),
            ]);
            c.listen(remotePlaybackProvider, (_, _) {});
            c.listen(remoteQueueProvider, (_, _) {});
            async.elapse(const Duration(milliseconds: 10));
            body(async, sync, c, () => c.read(remotePlaybackProvider));
            c.dispose();
            sync.close();
            async.flushTimers();
          }));

  void tap(ProviderContainer c, String action, String id, {int? positionMs}) =>
      c.read(remotePlaybackProvider.notifier).expect(action, cmdId: id, positionMs: positionMs);

  scenario('pause shows at once, survives a tick from before it, and settles on the host', (async, sync, c, shown) {
    tap(c, 'pause', '1');
    expect(shown().isPlaying, isFalse);
    expect(shown().positionMs, closeTo(60000, 500));
    sync.emit(_host(version: 2, pos: 61000)); // sent before the host heard of it
    async.flushMicrotasks();
    expect(shown().isPlaying, isFalse);
    sync.answer('1', ok: true, action: 'pause');
    expect(shown().isPlaying, isFalse);
    sync.emit(_host(version: 3, pos: 61200, playing: false));
    async.flushMicrotasks();
    expect((shown().isPlaying, shown().positionMs), (false, 61200));
    sync.emit(_host(version: 4, pos: 61200)); // played again over there
    async.flushMicrotasks();
    expect(shown().isPlaying, isTrue);
  });

  scenario('refused: the button goes back', (async, sync, c, shown) {
    tap(c, 'pause', '1');
    sync.answer('1', ok: false, reason: 'offline', action: 'pause');
    expect(shown().isPlaying, isTrue);
  });

  scenario('a host that took the order and never reported: its last word counts after a while', (async, sync, c, shown) {
    tap(c, 'pause', '1');
    sync.answer('1', ok: true, action: 'pause');
    async.elapse(const Duration(seconds: 4));
    expect(shown().isPlaying, isFalse);
    async.elapse(const Duration(seconds: 2));
    expect(shown().isPlaying, isTrue);
  });

  scenario('pause then play: the late report of the pause does not flip the button', (async, sync, c, shown) {
    tap(c, 'pause', '1');
    tap(c, 'play', '2');
    sync.answer('1', ok: true, action: 'pause');
    sync.emit(_host(version: 2, playing: false));
    async.flushMicrotasks();
    expect(shown().isPlaying, isTrue);
  });

  scenario('next names the next song at once; twice goes two on', (async, sync, c, shown) {
    tap(c, 'next', '1');
    expect((shown().trackId, shown().trackTitle, shown().artist, shown().coverArtId), ('b', 'Title b', 'Artist b', 'cb'));
    expect((shown().positionMs, shown().durationS, shown().queueIndex), (0, 200, 1));
    tap(c, 'next', '2');
    expect(shown().trackId, 'c');
    sync.answer('1', ok: true, action: 'next');
    sync.answer('2', ok: true, action: 'next');
    sync.emit(_host(version: 2, track: 'b', index: 1, pos: 0)); // on its way through
    async.flushMicrotasks();
    expect(shown().trackId, 'c');
    sync.emit(_host(version: 3, track: 'c', index: 2, pos: 0, title: 'C by the host'));
    async.flushMicrotasks();
    expect(shown().trackTitle, 'C by the host');
  });

  scenario('the host went somewhere else: that is shown', (async, sync, c, shown) {
    tap(c, 'next', '1');
    sync.answer('1', ok: true, action: 'next');
    sync.emit(_host(version: 2, track: 'z', pos: 0));
    async.flushMicrotasks();
    expect(shown().trackId, 'z');
  });

  scenario('next on the last song promises nothing', (async, sync, c, shown) {
    sync.emit(_host(version: 2, track: 'c', index: 2));
    async.flushMicrotasks();
    tap(c, 'next', '1');
    expect(shown().trackId, 'c');
  });

  scenario('previous restarts a song that is under way, and goes back at its start', (async, sync, c, shown) {
    sync.emit(_host(version: 2, track: 'b', index: 1));
    async.flushMicrotasks();
    tap(c, 'prev', '1');
    expect((shown().trackId, shown().positionMs), ('b', 0));
    tap(c, 'prev', '2');
    expect(shown().trackId, 'a');
  });

  scenario('seek moves at once and holds against a tick from before it', (async, sync, c, shown) {
    tap(c, 'seek', '1', positionMs: 150000);
    expect(shown().positionMs, 150000);
    sync.answer('1', ok: true, action: 'seek');
    sync.emit(_host(version: 2, pos: 61000));
    async.flushMicrotasks();
    expect(shown().positionMs, 150000);
    sync.emit(_host(version: 3, pos: 150300));
    async.flushMicrotasks();
    expect(shown().positionMs, 150300);
  });

  scenario('playback moved to another device: nothing expected of the old one stays', (async, sync, c, shown) {
    tap(c, 'pause', '1');
    sync.emit(_host(version: 2, device: 'tv'));
    async.flushMicrotasks();
    expect(shown().isPlaying, isTrue);
  });
}
