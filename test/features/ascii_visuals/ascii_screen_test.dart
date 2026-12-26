// The full-screen ASCII view: its controls and every way out.
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ascii_visuals/ascii_screen.dart';
import 'package:navivibe/features/ascii_visuals/ascii_sources.dart';
import 'package:navivibe/features/ascii_visuals/ascii_words.dart';
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
import 'package:navivibe/features/live_sonar/live_sonar_feed.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/widgets/instruments/live_sonar.dart';

class _Player extends StateNotifier<PlayerState> implements PlayerNotifier {
  int toggles = 0;
  _Player()
      : super(PlayerState(
          queue: [Song(id: 's', title: 'The Title', artist: 'The Artist', album: 'B', coverArt: 's', duration: 200, track: 1, year: 2024)],
          currentIndex: 0,
          isPlaying: true,
          shuffleMode: false,
          autoplayMode: false,
          repeatMode: LoopMode.off,
          starredIds: const [],
        ));
  @override
  Future<void> togglePlay() async => toggles++;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  late _Player player;

  Future<ProviderContainer> open(WidgetTester tester) async {
    player = _Player();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playerProvider.overrideWith((ref) => player),
        visualStoreProvider.overrideWithValue(MapVisualStore({})),
        sonarFeedProvider.overrideWithValue(ValueNotifier(SonarFrame.silent)),
        asciiCoverProvider.overrideWith((ref) async => null),
        asciiWordsProvider.overrideWithValue(AsciiWords.line('The Title')),
      ],
      child: ThemeTokens(
        tokens: AppThemeTokens.fromPalette(AlbumPalette.fallback),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(child: TextButton(onPressed: () => openAsciiScreen(context), child: const Text('open'))),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AsciiScreen), findsOneWidget);
    return ProviderScope.containerOf(tester.element(find.byType(AsciiScreen)));
  }

  double shown(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.ancestor(of: find.text('The Artist'), matching: find.byType(AnimatedOpacity)).first)
      .opacity;

  Future<void> expectClosed(WidgetTester tester, ProviderContainer c) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AsciiScreen), findsNothing);
    expect(c.read(asciiScreenOpenProvider), isFalse);
    expect(tester.takeException(), isNull);
  }

  final ways = <String, Future<void> Function(WidgetTester)>{
    'the close button': (t) => t.tap(find.bySemanticsLabel(RegExp('^Close full screen'))),
    'Back (gesture, button, TV remote)': (t) async => t.binding.handlePopRoute(),
    'Esc': (t) => t.sendKeyEvent(LogicalKeyboardKey.escape),
    'a swipe down': (t) => t.drag(find.byType(Scaffold).last, const Offset(0, 260)),
  };
  for (final way in ways.entries) {
    testWidgets('closes with ${way.key}', (tester) async {
      final c = await open(tester);
      expect(c.read(asciiScreenOpenProvider), isTrue);
      await way.value(tester);
      await expectClosed(tester, c);
    });
    if (way.key.startsWith('the close')) continue;
    testWidgets('closes with ${way.key} after the controls have faded', (tester) async {
      final c = await open(tester);
      await tester.pump(AsciiScreen.controlsStay);
      await tester.pump(const Duration(milliseconds: 500));
      expect(shown(tester), 0);
      await way.value(tester);
      await expectClosed(tester, c);
    });
  }

  testWidgets('controls fade by themselves; a tap brings them back and puts them away', (tester) async {
    await open(tester);
    expect(shown(tester), 1);
    expect(find.text('The Title'), findsOneWidget);
    await tester.pump(AsciiScreen.controlsStay);
    await tester.pump(const Duration(milliseconds: 500));
    expect(shown(tester), 0);
    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 500));
    expect(shown(tester), 1);
    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 500));
    expect(shown(tester), 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('moving the mouse brings them back', (tester) async {
    await open(tester);
    await tester.pump(AsciiScreen.controlsStay);
    await tester.pump(const Duration(milliseconds: 500));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(200, 200));
    await tester.pump();
    expect(shown(tester), 0, reason: 'a mouse that lies still is no reason');
    await mouse.moveTo(const Offset(240, 220));
    await tester.pump();
    expect(shown(tester), 1);
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a TV remote: the first press only shows the controls, the next one acts', (tester) async {
    await open(tester);
    await tester.pump(AsciiScreen.controlsStay);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 100));
    expect(shown(tester), 1);
    expect(player.toggles, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(player.toggles, 1, reason: 'play/pause has the focus');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Space plays and pauses, the names and a swipe change the scene', (tester) async {
    final c = await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.toggles, 1);
    expect(c.read(asciiSceneProvider), AsciiSceneKind.relief);
    await tester.tap(find.text('Tunnel'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.read(asciiSceneProvider), AsciiSceneKind.tunnel);
    await tester.drag(find.byType(Scaffold).last, const Offset(-200, 0));
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.read(asciiSceneProvider), AsciiSceneKind.words);
    await tester.pumpWidget(const SizedBox());
  });
}
