// The choice of what the art on Now Playing shows: plain cover, live sonar or
// ASCII. (Replaces sonar_toggle_test.dart: the on/off button became a choice.)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ascii_visuals/ascii_sources.dart';
import 'package:navivibe/features/ascii_visuals/ascii_view.dart';
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
import 'package:navivibe/features/live_sonar/live_sonar_feed.dart';
import 'package:navivibe/player/art_visuals.dart';
import 'package:navivibe/player/artwork.dart';
import 'package:navivibe/widgets/instruments/live_sonar.dart';

class _NoArt extends NowPlayingArtworkNotifier {
  @override
  ArtworkData? build() => null;
}

void main() {
  NowPlayingVisual readFrom(Map<String, Object?> store) {
    final c = ProviderContainer(overrides: [visualStoreProvider.overrideWithValue(MapVisualStore(store))]);
    addTearDown(c.dispose);
    return c.read(nowPlayingVisualProvider);
  }

  test('starts as the plain cover', () => expect(readFrom({}), NowPlayingVisual.cover));

  test('whoever had the sonar on keeps it, whoever had it off keeps the cover', () {
    expect(readFrom({'now_playing_sonar': true}), NowPlayingVisual.sonar);
    expect(readFrom({'now_playing_sonar': false}), NowPlayingVisual.cover);
  });

  test('a choice made since then wins over the old switch', () {
    expect(readFrom({'now_playing_sonar': true, 'now_playing_visual': 'cover'}), NowPlayingVisual.cover);
    expect(readFrom({'now_playing_sonar': true, 'now_playing_visual': 'ascii'}), NowPlayingVisual.ascii);
  });

  test('an unknown saved value falls back safely', () {
    expect(readFrom({'now_playing_visual': 'hologram'}), NowPlayingVisual.cover);
  });

  test('visual and scene are kept on the device', () {
    final store = <String, Object?>{};
    final a = ProviderContainer(overrides: [visualStoreProvider.overrideWithValue(MapVisualStore(store))]);
    a.read(nowPlayingVisualProvider.notifier).choose(NowPlayingVisual.ascii);
    a.read(asciiSceneProvider.notifier).move(-1); // wraps to the last
    a.dispose();
    final b = ProviderContainer(overrides: [visualStoreProvider.overrideWithValue(MapVisualStore(store))]);
    expect(b.read(nowPlayingVisualProvider), NowPlayingVisual.ascii);
    expect(b.read(asciiSceneProvider), AsciiSceneKind.words);
    b.dispose();
  });

  Future<void> pump(WidgetTester tester, {Map<String, Object?>? store}) => tester.pumpWidget(ProviderScope(
        overrides: [
          visualStoreProvider.overrideWithValue(MapVisualStore(store ?? {})),
          sonarFeedProvider.overrideWithValue(ValueNotifier(SonarFrame.silent)),
          nowPlayingArtworkProvider.overrideWith(_NoArt.new),
          asciiCoverProvider.overrideWith((ref) async => null),
        ],
        child: ThemeTokens(
          tokens: AppThemeTokens.fromPalette(AlbumPalette.fallback),
          child: const MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox.square(
                  dimension: 320,
                  child: Stack(children: [
                    Positioned.fill(child: ArtVisuals(running: true, sonarCentre: Offset(160, 160), sonarSide: 300)),
                    Positioned(right: 10, top: 10, child: ArtVisualPicker(maxWidth: 300)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ));

  Future<void> choose(WidgetTester tester, String label) async {
    await tester.tap(find.bySemanticsLabel(RegExp('^Visuals:')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('the picker shows one visual at a time, and says which', (tester) async {
    await pump(tester);
    expect(find.bySemanticsLabel('Visuals: Cover'), findsOneWidget);
    expect(find.byType(LiveSonar), findsNothing);
    expect(find.byType(AsciiView), findsNothing);

    await choose(tester, 'ASCII');
    expect(find.bySemanticsLabel('Visuals: ASCII'), findsOneWidget);
    expect(find.byType(AsciiView), findsOneWidget);
    expect(find.byType(LiveSonar), findsNothing);
    expect(find.bySemanticsLabel('Full-screen ASCII'), findsOneWidget);

    await choose(tester, 'Sonar');
    expect(find.byType(LiveSonar), findsOneWidget);
    expect(find.byType(AsciiView), findsNothing);

    await choose(tester, 'Cover');
    expect(find.byType(LiveSonar), findsNothing);
    expect(find.byType(AsciiView), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a tap elsewhere closes the picker without changing anything', (tester) async {
    await pump(tester, store: {'now_playing_sonar': true});
    await tester.tap(find.bySemanticsLabel('Visuals: Sonar'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ASCII'), findsOneWidget);
    await tester.tapAt(const Offset(20, 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ASCII'), findsNothing);
    expect(find.byType(LiveSonar), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
