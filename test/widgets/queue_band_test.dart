// Desktop Phase A: the queue inspector reads header and summary, one spine,
// then one control band (Save, Recent, Clear, shuffle, repeat, autoplay).
// The phone keeps its own layout: actions in the header, no spine, no band.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/models/song.dart';
import 'package:navivibe/player/now_playing_style.dart';
import 'package:navivibe/player/queue_pane.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/tension_queue_spine.dart';

Song _s(String id) => Song(id: id, title: 'Title $id', artist: 'Artist', album: 'Album', coverArt: '', duration: 200, track: 1, year: 2024);

class _LocalPlayer extends StateNotifier<PlayerState> implements PlayerNotifier {
  _LocalPlayer(List<Song> queue)
      : super(PlayerState(
          queue: queue,
          currentIndex: 0,
          isPlaying: true,
          shuffleMode: false,
          autoplayMode: true,
          repeatMode: LoopMode.off,
          starredIds: const [],
          history: [_s('h1')],
        ));

  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

class _FakeSettings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _FakeSettings() : super(const SettingsState(serverUrl: 'https://x', username: 'u', password: 'p'));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeSubsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

void main() {
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  Future<void> pumpPane(WidgetTester tester, {required bool desktop, List<Song>? queue}) async {
    PlatformUtils.debugDesktopOverride = desktop;
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playerProvider.overrideWith((ref) => _LocalPlayer(queue ?? [_s('a'), _s('b'), _s('c')])),
        settingsProvider.overrideWith((ref) => _FakeSettings()),
        subsonicServiceProvider.overrideWithValue(_FakeSubsonic()),
      ],
      child: const MaterialApp(home: Scaffold(body: QueuePane(style: NowPlayingStyle.onArtwork, showCurrent: true))),
    ));
    await tester.pumpAndSettle();
  }

  final band = find.byKey(const ValueKey('queue-control-band'));

  testWidgets('desktop: exactly one spine, under the Playing Next summary', (tester) async {
    await pumpPane(tester, desktop: true);
    expect(find.byType(TensionQueueSpine), findsOneWidget);
    expect(tester.getTopLeft(find.byType(TensionQueueSpine)).dy, greaterThan(tester.getTopLeft(find.text('Playing Next')).dy));
    expect(tester.getTopLeft(band).dy, greaterThan(tester.getTopLeft(find.byType(TensionQueueSpine)).dy));
  });

  testWidgets('desktop: one band runs Save, Clear, then shuffle, repeat and autoplay', (tester) async {
    await pumpPane(tester, desktop: true);
    expect(band, findsOneWidget);
    double x(Finder f) => tester.getCenter(find.descendant(of: band, matching: f)).dx;
    final save = x(find.text('Save'));
    final clear = x(find.text('Clear'));
    final shuffle = x(find.bySemanticsLabel(RegExp('Shuffle')).first);
    final repeat = x(find.bySemanticsLabel(RegExp('^Repeat')));
    final autoplay = x(find.bySemanticsLabel(RegExp('Autoplay')));
    expect(save, lessThan(clear));
    expect(clear, lessThan(shuffle));
    expect(shuffle, lessThan(repeat));
    expect(repeat, lessThan(autoplay));
    // Save and Clear are not repeated beside the header.
    expect(find.text('Save'), findsOneWidget);
  });

  testWidgets('desktop: an empty queue keeps no spine and no gap where it would be', (tester) async {
    await pumpPane(tester, desktop: true, queue: const []);
    expect(find.byType(TensionQueueSpine), findsNothing);
    expect(find.text('Save'), findsNothing);
    expect(find.text('Clear'), findsNothing);
  });

  testWidgets('phone: actions stay in the header, one spine under it, no band', (tester) async {
    await pumpPane(tester, desktop: false);
    expect(band, findsNothing);
    expect(find.byType(TensionQueueSpine), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Clear'), findsWidgets);
    expect(tester.getTopLeft(find.byType(TensionQueueSpine)).dy,
        greaterThan(tester.getBottomLeft(find.text('Playing Next')).dy));
    expect(tester.takeException(), isNull);
  });
}
