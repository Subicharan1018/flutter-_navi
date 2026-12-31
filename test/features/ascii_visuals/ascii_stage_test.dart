// How the ASCII visuals move, rest and change, without the rest of the app.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/motion.dart';
import 'package:navivibe/features/ascii_visuals/ascii_cover.dart';
import 'package:navivibe/features/ascii_visuals/ascii_pulse.dart';
import 'package:navivibe/features/ascii_visuals/ascii_words.dart';
import 'package:navivibe/features/ascii_visuals/ascii_view.dart';
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
import 'package:navivibe/features/ascii_visuals/scenes/cover_scene.dart';
import 'package:navivibe/features/ascii_visuals/scenes/relief_scene.dart';
import 'package:navivibe/features/ascii_visuals/scenes/tunnel_scene.dart';
import 'package:navivibe/features/ascii_visuals/scenes/words_scene.dart';
import 'package:navivibe/features/live_sonar/sonar_sources.dart' show beatFrame;
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/live_sonar.dart';

import '../../goldens/golden_fonts.dart';

AsciiCover _cover(String key, {bool flip = false}) {
  const n = 64;
  final px = Uint8List(n * n * 4);
  for (var i = 0; i < n * n; i++) {
    final v = ((flip ? n - 1 - i % n : i % n) / (n - 1) * 255).round();
    px[i * 4] = v;
    px[i * 4 + 1] = v ~/ 2;
    px[i * 4 + 3] = 255;
  }
  return AsciiCover.fromRgba(key, px, n);
}

SonarFrame _beat(double seconds) =>
    beatFrame(position: Duration(microseconds: (seconds * 1e6).round()), bpm: 120)!;

void main() {
  setUpAll(loadGoldenFonts);
  group('the pulse', () {
    void run(AsciiPulse p, double seconds, {bool playing = true, SonarFrame Function(double)? sound}) {
      for (var t = 0.0; t < seconds; t += 1 / 30) {
        p.step(sound?.call(t) ?? SonarFrame.silent, 1 / 30, playing: playing);
      }
    }

    test('hears a kick on each beat', () {
      final p = AsciiPulse();
      run(p, 4, sound: _beat);
      expect(p.kicks, inInclusiveRange(7, 9)); // 4 s at 120 bpm
    });

    test('a song with no tempo breathes and ripples now and then, but claims no beat', () {
      final p = AsciiPulse();
      var ripples = 0;
      final levels = <double>[];
      for (var i = 0; i < 30 * 12; i++) {
        p.step(SonarFrame.silent, 1 / 30, playing: true);
        if (p.ripples.any((r) => r.age == 0)) ripples++;
        if (i > 60) levels.add(p.level);
      }
      expect(p.kicks, 0);
      expect(ripples, inInclusiveRange(1, 3));
      expect(levels.reduce(math.max) - levels.reduce(math.min), greaterThan(0.05));
      expect(p.energy, greaterThan(0.95));
    });

    test('pausing comes to rest instead of freezing', () {
      final p = AsciiPulse();
      run(p, 3, sound: _beat);
      final wave = p.ripples.map((r) => r.fade).reduce(math.max);
      expect(wave, greaterThan(0.1));
      run(p, 0.4, playing: false);
      expect(p.settled, isFalse, reason: 'it eases, it does not cut');
      run(p, 2, playing: false);
      expect(p.settled, isTrue);
      expect(p.ripples.map((r) => r.fade).reduce(math.max), lessThan(0.001));
      expect(p.level, lessThan(0.01));
      final t = p.time;
      run(p, 1, playing: false);
      expect(p.time, t);
    });
  });

  group('the stage', () {
    final feed = ValueNotifier<SonarFrame>(SonarFrame.silent);
    final key = GlobalKey<AsciiStageState>();
    final a = _cover('a'), b = _cover('b', flip: true);

    Widget host({AsciiSceneKind? scene, bool playing = true, AsciiCover? cover, String? words, bool full = true, bool on = true}) =>
        Directionality(
          textDirection: TextDirection.ltr,
          child: MotionScope(
            full: full,
            child: TickerMode(
              enabled: on,
              child: Center(
                child: SizedBox(
                  width: 300,
                  height: 300,
                  child: AsciiStage(key: key, scene: scene, playing: playing, feed: feed, cover: cover ?? a, words: words == null ? null : AsciiWords.line(words)),
                ),
              ),
            ),
          ),
        );

    Future<void> run(WidgetTester tester, double seconds) async {
      for (var t = 0.0; t < seconds; t += 0.034) {
        feed.value = _beat(t);
        await tester.pump(const Duration(milliseconds: 34));
      }
    }

    testWidgets('does not request display frames between timer updates', (tester) async {
      await tester.pumpWidget(host());
      await tester.pump(const Duration(milliseconds: 34));
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(milliseconds: 10));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('every scene moves while playing, settles after a pause, then stops its clock', (tester) async {
      for (final scene in [null, ...AsciiSceneKind.values]) {
        await tester.pumpWidget(host(scene: scene, words: 'Hello there'));
        await run(tester, 2);
        expect(key.currentState!.moving, isTrue, reason: '$scene');
        final before = key.currentState!.pulse.time;
        await run(tester, 0.5);
        expect(key.currentState!.pulse.time, greaterThan(before + 0.3), reason: '$scene');

        await tester.pumpWidget(host(scene: scene, playing: false, words: 'Hello there'));
        await run(tester, 0.3);
        expect(key.currentState!.moving, isTrue, reason: '$scene is still settling');
        await run(tester, 5);
        expect(key.currentState!.moving, isFalse, reason: '$scene costs nothing at rest');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('covered by another page, it stops', (tester) async {
      await tester.pumpWidget(host());
      await run(tester, 0.5);
      await tester.pumpWidget(host(on: false));
      expect(key.currentState!.moving, isFalse);
      await tester.pumpWidget(host());
      await tester.pump();
      expect(key.currentState!.moving, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('in the background it stops; an unfocused window keeps moving', (tester) async {
      await tester.pumpWidget(host());
      await run(tester, 0.3);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(key.currentState!.moving, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(key.currentState!.moving, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(key.currentState!.moving, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('reduced motion: a still picture, and a new song is simply there', (tester) async {
      for (final scene in [null, ...AsciiSceneKind.values]) {
        await tester.pumpWidget(host(scene: scene, full: false, words: 'One'));
        await run(tester, 0.5);
        final s = key.currentState!;
        expect(s.moving, isFalse, reason: '$scene');
        expect(s.pulse.time, 0);
        await tester.pumpWidget(host(scene: scene, full: false, cover: b, words: 'Two'));
        await tester.pump();
        expect(s.moving, isFalse);
        final drawn = s.scene;
        if (drawn is CoverScene) expect((drawn.cover!.key, drawn.morph), ('b', 1.0));
        if (drawn is ReliefScene) expect(drawn.morph, 1.0);
        if (drawn is WordsScene) expect((drawn.words.sung, drawn.disorder), ('Two', 0.0));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a new song morphs from one cover to the next, even while paused', (tester) async {
      await tester.pumpWidget(host());
      await run(tester, 2);
      final scene = key.currentState!.scene as CoverScene;
      expect(scene.morph, 1);
      await tester.pumpWidget(host(cover: b));
      await run(tester, 0.4);
      expect(scene.morph, inExclusiveRange(0, 1));
      await run(tester, 1.2);
      expect(scene.morph, 1);

      await tester.pumpWidget(host(cover: b, playing: false));
      await run(tester, 4);
      expect(key.currentState!.moving, isFalse);
      await tester.pumpWidget(host(cover: a, playing: false));
      await run(tester, 0.4);
      expect(scene.morph, inExclusiveRange(0, 1));
      await run(tester, 3);
      expect(scene.morph, 1);
      expect(key.currentState!.moving, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('words come together, are knocked loose by a kick, and come back', (tester) async {
      feed.value = SonarFrame.silent;
      await tester.pumpWidget(host(scene: AsciiSceneKind.words, words: 'Loud'));
      final scene = key.currentState!.scene as WordsScene;
      await tester.pump(const Duration(milliseconds: 34));
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 34));
      }
      expect(scene.disorder, lessThan(0.3));
      var worst = 0.0;
      for (var t = 0.0; t < 3; t += 0.034) {
        feed.value = _beat(t);
        await tester.pump(const Duration(milliseconds: 34));
        worst = math.max(worst, scene.disorder);
      }
      expect(worst, greaterThan(0.8));
      await tester.pumpWidget(host(scene: AsciiSceneKind.words, words: 'Loud', playing: false));
      await run(tester, 4);
      expect(scene.disorder, lessThan(0.26));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a line can be read within a quarter of a second, and all through the kicks', (tester) async {
      Widget show(AsciiWords words) => Directionality(
            textDirection: TextDirection.ltr,
            child: AsciiStage(key: key, scene: AsciiSceneKind.words, playing: true, feed: feed, cover: a, words: words),
          );
      WordsScene scene() => key.currentState!.scene as WordsScene;
      await tester.pumpWidget(show(AsciiWords.line('One')));
      await run(tester, 1);
      for (final seconds in [6.0, 0.9]) {
        await tester.pumpWidget(show(AsciiWords.line('For $seconds', seconds: seconds)));
        expect(scene().legible, lessThan(0.2));
        await run(tester, 0.24);
        expect(scene().legible, greaterThan(0.98), reason: '$seconds');
        expect(scene().disorder, seconds > 2 ? greaterThan(1) : lessThan(6), reason: 'only an unhurried line flies in');
        for (var i = 0; i < 40; i++) {
          await run(tester, 0.034);
          expect(scene().legible, 1);
        }
      }
      // Within a block the sung line moves on and nothing is set anew.
      const lines = ['Run', 'Run now', 'Run away'];
      await tester.pumpWidget(show(const AsciiWords(lines, seconds: 3)));
      await run(tester, 0.3);
      await tester.pumpWidget(show(const AsciiWords(lines, from: 1, to: 1, seconds: 3)));
      expect(scene().legible, 1);
      expect(scene().words.sung, 'Run now');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a word is never broken in two', (tester) async {
      // The type follows the height here, so a word comes to every share of the
      // width, a hair under all of it too.
      for (var height = 150.0; height < 270; height += 0.5) {
        final scene = WordsScene(maxCells: 600)..resize(Size(390, height), 1);
        for (final word in ['Lanternlight', 'Morning', 'வானம்', 'நினைவுகளும்', 'பாடல்களும்']) {
          scene.setWords(AsciiWords.line(word), animate: false);
          expect(scene.rows, 1, reason: '$word at $height');
        }
        scene.dispose();
      }
    });

    testWidgets('the background fades towards the words, with no box round them', (tester) async {
      for (final size in const [Size(390, 844), Size(1280, 800), Size(800, 360)]) {
        for (final text in ['Oh', 'Hold the night open', 'Until the morning finds us by the water and the lanterns drift away', 'தனியே']) {
          final scene = WordsScene(maxCells: 5000)..resize(size, 2);
          scene.setWords(AsciiWords.line(text, next: 'After'), animate: false);
          final (cols, strength) = scene.hush;
          expect(strength.reduce(math.min), greaterThanOrEqualTo(0.39), reason: 'never empty');
          expect(strength.reduce(math.max), 1);
          for (var i = 0; i < strength.length; i++) {
            if (i % cols > 0) expect((strength[i] - strength[i - 1]).abs(), lessThan(0.2), reason: '$text at $size');
            if (i >= cols) expect((strength[i] - strength[i - cols]).abs(), lessThan(0.32), reason: '$text at $size');
          }
          scene.dispose();
        }
      }
    });

    testWidgets('the tunnel flies faster when it is louder', (tester) async {
      await tester.pumpWidget(host(scene: AsciiSceneKind.tunnel));
      final scene = key.currentState!.scene as TunnelScene;
      double flown = 0;
      Future<double> over(double level) async {
        feed.value = SonarFrame(level: level, bands: Float32List(SonarFrame.bandCount)..fillRange(0, 32, level));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 34));
        }
        flown = scene.travel;
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 34));
        }
        return scene.travel - flown;
      }

      final quiet = await over(0.1);
      expect(await over(0.9), greaterThan(quiet * 1.8));
      await tester.pumpWidget(const SizedBox());
    });
  });

  test('a TV and a weak phone draw fewer characters', () {
    addTearDown(() => PlatformUtils.debugTvOverride = null);
    for (final scene in [null, ...AsciiSceneKind.values]) {
      PlatformUtils.debugTvOverride = false;
      final usual = asciiCellBudget(scene);
      PlatformUtils.debugTvOverride = true;
      expect(asciiCellBudget(scene), lessThan(usual));
    }
  });
}
