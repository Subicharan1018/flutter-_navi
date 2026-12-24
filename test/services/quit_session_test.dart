import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/services/desktop_tray.dart';
import 'package:navivibe/services/linux_shutdown.dart';
import 'package:tray_manager/tray_manager.dart';

/// Every way out of the desktop app says goodbye to the session first, and none
/// waits for it longer than about a second.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final did = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    did.clear();
    messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (c) async {
      did.add('window.${c.method}');
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('tray_manager'), (c) async => null);
  });

  test('Windows tray: closing the window tells the player, Quit leaves the session, then closes', () async {
    final never = Completer<void>();
    final tray = DesktopTray.instance;
    await tray.init(PlaybackTransport(
      playPause: () {},
      next: () {},
      previous: () {},
      isPlaying: () => false,
      onHidden: () => did.add('hidden'),
      onQuit: () {
        did.add('leave');
        return never.future; // the network is gone
      },
    ));
    expect(tray.ready, isTrue);
    did.clear();
    tray.onWindowClose(); // keep in tray is on by default
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(did, ['window.hide', 'hidden']);

    did.clear();
    final watch = Stopwatch()..start();
    tray.onTrayMenuItemClick(MenuItem(key: 'quit', label: 'Quit'));
    tray.onTrayMenuItemClick(MenuItem(key: 'quit', label: 'Quit')); // twice is once
    while (!did.contains('window.close') && watch.elapsedMilliseconds < 5000) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(did, ['window.hide', 'leave', 'window.setPreventClose', 'window.close']);
    // ignore: avoid_print
    print('MEASURE quit with a dead network closes after ${watch.elapsedMilliseconds} ms');
    expect(watch.elapsedMilliseconds, lessThan(2000));
  }, skip: DesktopTray.supported ? false : 'the tray exists on Windows only');

  test('Linux: the goodbye runs before the process ends, and a hanging one does not hold it', () async {
    final done = Completer<void>();
    final shutdown = LinuxShutdown(
      [
        () async => did.add('save'),
        () {
          did.add('leave');
          return Completer<void>().future;
        },
        () async => did.add('player'),
      ],
      stepTimeout: const Duration(milliseconds: 50),
      quit: (code) {
        did.add('exit $code');
        done.complete();
      },
    );
    unawaited(shutdown.run());
    await done.future.timeout(const Duration(seconds: 2));
    expect(did, ['save', 'leave', 'player', 'exit 0']);
  });
}
