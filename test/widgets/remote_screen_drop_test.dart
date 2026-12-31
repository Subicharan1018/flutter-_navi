// The remote screen through a short drop of the link: the other device's song
// stays, the banner says it is reconnecting, and no button starts music here.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/database/app_database.dart';
import 'package:navivibe/player/outage_hold.dart';
import 'package:navivibe/player/play_notices.dart';
import 'package:navivibe/player/remote_view.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/session_sync_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/now_playing_screen.dart';
import 'package:navivibe/services/session_sync_service.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/user_activity.dart';

import '../providers/player_provider_sync_test.dart'
    show ControlledNaviAudioHandler, FakeSessionSyncService, MockListeningEventCollector;

class _Subsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

const _theirs = PlaybackState(
  activeDevice: 'pc',
  activeDeviceName: 'Windows PC',
  trackId: 't1',
  trackTitle: 'Their song',
  artist: 'Somebody',
  durationS: 200,
  positionMs: 10000,
  isPlaying: true,
  epoch: 1,
  version: 1,
);

void main() {
  testWidgets('it stays through a drop, its buttons mean the other device, and it gives way after the limit', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    addTearDown(() => UserActivity.debugSet(null));

    final sync = FakeSessionSyncService();
    final handler = ControlledNaviAudioHandler();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() => tester.runAsync(() async {
          sync.dispose();
          await db.close();
        }));
    final tokens = AppThemeTokens.fallback;
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sessionSyncServiceProvider.overrideWithValue(sync),
        appDatabaseProvider.overrideWithValue(db),
        subsonicServiceProvider.overrideWithValue(_Subsonic()),
        playerProvider.overrideWith((ref) => PlayerNotifier(
              ref,
              handler,
              _Subsonic(),
              MockListeningEventCollector(),
              deviceIdProvider: () async => 'me',
              ownsAudioHandler: false,
            )),
      ],
      child: ThemeTokens(
        tokens: tokens,
        child: MaterialApp(
          navigatorKey: nav,
          theme: AppTheme.build(tokens),
          home: const Scaffold(body: PlayNotices(child: Text('home'))),
        ),
      ),
    ));
    final c = ProviderScope.containerOf(tester.element(find.text('home')));
    c.read(playerProvider);
    await tester.pump();
    sync.emitSyncState(_theirs);
    await tester.pump();
    nav.currentState!.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const NowPlayingScreen()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RemoteControlView), findsOneWidget);
    expect(find.text('Playing on Windows PC'), findsOneWidget);

    sync.emitSyncState(_theirs.copyWith(syncUnknown: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(find.byType(RemoteControlView), findsOneWidget);
    expect(find.text('Their song'), findsOneWidget);
    expect(find.text('Reconnecting to Windows PC…'), findsOneWidget);

    UserActivity.debugSet(DateTime.now());
    await tester.tap(find.bySemanticsLabel('Pause'));
    await tester.pump();
    expect(sync.sentCommands, ['pause']);
    expect(handler.player.playing, isFalse);
    expect(find.bySemanticsLabel('Play'), findsOneWidget, reason: 'it answers at once');

    // It could not be delivered: the button goes back, and it is said here, once.
    sync.emitResult(const CommandResult(ok: false, action: 'pause', reason: 'offline', cmdId: 'cmd-1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.bySemanticsLabel('Pause'), findsOneWidget);
    expect(find.textContaining('Can’t reach your other devices'), findsOneWidget);

    await tester.pump(OutageHold.limit);
    await tester.pump(const Duration(seconds: 1)); // the toast fades
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RemoteControlView), findsNothing);
    expect(c.read(playerProvider).syncMode, SyncMode.standalone);
    expect(find.textContaining('Can’t reach your other devices'), findsNothing);
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Can’t reach your other devices'), findsNothing, reason: 'not said again on the way back');

    // The link is back: the remote is too.
    sync.emitSyncState(_theirs);
    await tester.pump();
    expect(c.read(playerProvider).syncMode, SyncMode.passive);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
