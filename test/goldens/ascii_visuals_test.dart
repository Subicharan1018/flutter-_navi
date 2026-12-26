// The ASCII visuals at fixed moments of a made-up song: on Now Playing (phone,
// square cover, wide) and full screen (every scene, phone and wide). The song
// is a 120 bpm beat stepped by the fake clock, so every run draws the same
// characters in the same places.
//
//   flutter test test/goldens/ascii_visuals_test.dart --update-goldens

@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/ascii_visuals/ascii_screen.dart';
import 'package:navivibe/features/ascii_visuals/ascii_view.dart';
import 'package:navivibe/features/ascii_visuals/ascii_words.dart';
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
import 'package:navivibe/screens/now_playing_screen.dart';
import 'package:navivibe/services/mini_player.dart' as window;
import 'package:navivibe/widgets/mini_player.dart';
import 'package:navivibe/widgets/shell/desktop/player_bar.dart';
import 'package:navivibe/widgets/shell/mini_player_view.dart';

import 'ascii_harness.dart';
import 'golden_fonts.dart';

void main() {
  setUpAll(loadGoldenFonts);

  Future<void> shot(
    WidgetTester tester,
    String name, {
    required Size size,
    required Widget home,
    AsciiSceneKind scene = AsciiSceneKind.relief,
    double seconds = 3.1, // just after a beat
    bool playing = true,
    Tone tone = Tone.sunset,
    bool credits = false,
    Duration? surpriseAt,
    AsciiWords? words,
    bool popout = false,
    Future<void> Function()? then,
  }) async {
    final rig = await AsciiRig.mount(tester,
        size: size,
        home: home,
        scene: scene,
        playing: playing,
        tone: tone,
        credits: credits,
        surpriseAt: surpriseAt,
        words: words,
        popout: popout);
    await rig.run(0, seconds);
    if (then != null) {
      await then();
      await rig.run(seconds, seconds + 0.5);
    }
    try {
      if (surpriseAt != null) {
        expect(find.byType(AsciiStage), findsOneWidget);
        expect(rig.scope.read(nowPlayingVisualProvider), NowPlayingVisual.cover);
      }
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('ascii/$name.png'));
    } finally {
      await rig.close();
    }
  }

  const player = NowPlayingScreen();
  const phone = AsciiRig.phone, wide = AsciiRig.wide;
  testWidgets('on the art, phone, on a beat', (t) => shot(t, 'np_phone', size: phone, home: player));
  testWidgets('on the art, phone, between beats', (t) => shot(t, 'np_phone_later', size: phone, home: player, seconds: 3.45));
  for (final tone in Tone.values.skip(1)) {
    testWidgets('on the art, phone, ${tone.name} cover',
        (t) => shot(t, 'np_phone_${tone.name}', size: phone, home: player, tone: tone, credits: true));
  }
  testWidgets('on the art, square cover',
      (t) => shot(t, 'np_square', size: const Size(412, 700), home: player, tone: Tone.festival));
  testWidgets('on the art, paused and at rest', (t) => shot(t, 'np_phone_paused', size: phone, home: player, playing: false));
  testWidgets('on the art, wide', (t) => shot(t, 'np_wide', size: wide, home: player, tone: Tone.festival));
  testWidgets('the picker open, phone', (t) => shot(t, 'picker_phone', size: phone, home: player, then: () => t.tap(find.bySemanticsLabel('Visuals: ASCII'))));
  testWidgets('the picker open, wide', (t) => shot(t, 'picker_wide', size: wide, home: player, then: () => t.tap(find.bySemanticsLabel('Visuals: ASCII'))));

  for (final scene in AsciiSceneKind.values) {
    testWidgets('full screen, ${scene.name}, phone, with its controls',
        (t) => shot(t, 'full_${scene.name}_phone', size: phone, home: const AsciiScreen(), scene: scene, tone: Tone.festival));
    testWidgets('full screen, ${scene.name}, wide, controls gone',
        (t) => shot(t, 'full_${scene.name}_wide', size: wide, home: const AsciiScreen(), scene: scene, tone: Tone.festival, seconds: 4.6));
  }
  for (final (format, size) in [('phone', phone), ('wide', wide)]) {
    testWidgets('full screen, quick lines together, $format', (t) => shot(t, 'full_words_block_$format',
        size: size, home: const AsciiScreen(), scene: AsciiSceneKind.words, tone: Tone.festival, seconds: 4.6,
        words: const AsciiWords(['Run', 'Run now', 'Run away'], from: 1, to: 1, next: 'Stay', seconds: 3)));
  }
  testWidgets('full screen, wide, with its controls', (t) => shot(t, 'full_controls_wide', size: wide, home: const AsciiScreen()));

  const half = Duration(milliseconds: 1000), there = Duration(milliseconds: 2400);
  for (final (format, size) in [('phone', phone), ('desktop', wide)]) {
    for (final (phase, at) in [('turning', half), ('there', there)]) {
      testWidgets('a favourite on $format, $phase', (t) => shot(t, 'favourite_${format}_$phase',
          size: size, home: player, tone: Tone.festival, surpriseAt: at, seconds: at.inMilliseconds / 1000));
    }
  }
  testWidgets('a favourite in the mini player', (t) => shot(t, 'favourite_mini',
      size: const Size(390, 84), home: const Scaffold(body: Center(child: MiniPlayer())), tone: Tone.festival, surpriseAt: there));
  testWidgets('a favourite in the desktop bar', (t) => shot(t, 'favourite_bar',
      size: const Size(1280, DesktopPlayerBar.height),
      home: Scaffold(body: DesktopPlayerBar(panel: null, onTogglePanel: (_) {})),
      tone: Tone.festival,
      surpriseAt: there));
  for (final mode in window.MiniMode.values) {
    testWidgets('a favourite in the pop-out, ${mode.name}', (t) {
      final controller = window.MiniPlayer()..mode.value = mode;
      return shot(t, 'favourite_window_${mode.name}',
          size: window.MiniPlayer.sizeFor(mode), popout: true, tone: Tone.festival, surpriseAt: there,
          home: Scaffold(body: MiniPlayerView(controller: controller, onReturn: () {})));
    });
  }
}
