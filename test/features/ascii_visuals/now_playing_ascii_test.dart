// What the characters on Now Playing must never show, read from the drawn
// pixels: the photo behind the title, a seam where they end, or a busy status
// bar. The cover is bright and detailed to its very edges, because a dark,
// simple one hides all three.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/ascii_visuals/ascii_screen.dart';
import 'package:navivibe/features/ascii_visuals/ascii_view.dart';
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
import 'package:navivibe/player/full_bleed_art.dart';
import 'package:navivibe/screens/now_playing_screen.dart';
import 'package:navivibe/widgets/mini_player.dart';

import '../../goldens/ascii_harness.dart';
import '../../goldens/golden_fonts.dart';

const _phone = AsciiRig.phone;

double _luma(Color c) => c.computeLuminance();

/// The strip left of the title's text, from the title down to the scrubber:
/// nothing is laid out there, so it shows the page and only the page.
Rect _besideTitle(WidgetTester tester) => Rect.fromLTRB(
    2, tester.getTopLeft(find.text('Afterglow').first).dy, 24, tester.getTopLeft(find.text('1:11')).dy - 24);

/// How far [area] strays from the page's own tint, at worst (0..255).
Future<double> _stray(AsciiRig rig, Rect area) async {
  final px = await rig.look();
  var worst = 0.0;
  for (var y = area.top; y < area.bottom; y += 0.5) {
    final page = nowPlayingTintAt(rig.palette, y / _phone.height);
    for (var x = area.left; x < area.right; x += 1) {
      final c = px.at(x, y);
      for (final d in [c.r - page.r, c.g - page.g, c.b - page.b]) {
        worst = math.max(worst, d.abs() * 255);
      }
    }
  }
  return worst;
}

void main() {
  setUpAll(loadGoldenFonts);

  Future<AsciiRig> open(WidgetTester tester, {Tone tone = Tone.festival, bool next = false, bool playing = true, NowPlayingVisual visual = NowPlayingVisual.ascii, Duration? surpriseAt, bool reduced = false}) async {
    final rig = await AsciiRig.mount(tester,
        size: _phone, home: const NowPlayingScreen(), tone: tone, credits: true, next: next, playing: playing, visual: visual, surpriseAt: surpriseAt, reduced: reduced);
    await rig.run(0, 1.6);
    return rig;
  }

  testWidgets('the plain cover does reach behind the title, so these tests can fail', (tester) async {
    final rig = await open(tester, visual: NowPlayingVisual.cover);
    expect(await _stray(rig, _besideTitle(tester)), greaterThan(12));
    await rig.close();
  });

  testWidgets('behind the title there is only the page', (tester) async {
    final rig = await open(tester);
    expect(await _stray(rig, _besideTitle(tester)), lessThan(4));
    rig.playing(false);
    await rig.run(1.6, 4);
    expect(await _stray(rig, _besideTitle(tester)), lessThan(4), reason: 'paused');
    await rig.close();
  });

  testWidgets('with reduced motion too', (tester) async {
    final rig = await open(tester, reduced: true);
    expect(await _stray(rig, _besideTitle(tester)), lessThan(4));
    await rig.close();
  });

  testWidgets('the characters end without a seam', (tester) async {
    final rig = await open(tester);
    final area = _besideTitle(tester);
    final px = await rig.look();
    // The ground between the characters: the darkest pixel of each row.
    double ground(double y) {
      var least = 9.0;
      for (var x = 0.0; x < _phone.width; x += 0.5) {
        least = math.min(least, _luma(px.at(x, y)));
      }
      return least;
    }

    var last = ground(area.top - 160);
    for (var y = area.top - 159.5; y < area.top - 1; y += 0.5) {
      final now = ground(y);
      expect((now - last).abs(), lessThan(0.006), reason: 'a step in the ground at $y');
      last = now;
    }
    await rig.close();
  });

  testWidgets('nor while a finger swipes, or as the next song arrives', (tester) async {
    final rig = await open(tester, next: true);
    final area = _besideTitle(tester);
    final finger = await tester.startGesture(const Offset(300, 300));
    for (var i = 0; i < 12; i++) {
      await finger.moveBy(const Offset(-14, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(await _stray(rig, area), lessThan(4), reason: 'mid-swipe');
    await finger.up();
    for (var i = 0; i < 6; i++) {
      await rig.run(2 + i * 0.1, 2.1 + i * 0.1);
      await rig.settleImages();
      expect(await _stray(rig, area), lessThan(4), reason: 'step $i after letting go');
    }
    expect(find.text('Paper Boats'), findsWidgets);
    await rig.close();
  });

  testWidgets('choosing characters fades the photo out, never back; choosing the cover brings it back', (tester) async {
    final rig = await open(tester, visual: NowPlayingVisual.cover);
    final area = _besideTitle(tester);
    var last = await _stray(rig, area);
    rig.scope.read(nowPlayingVisualProvider.notifier).choose(NowPlayingVisual.ascii);
    final steps = <double>[];
    for (var i = 0; i < 8; i++) {
      await rig.run(2 + i / 15, 2 + (i + 1) / 15);
      steps.add(await _stray(rig, area));
      expect(steps.last, lessThanOrEqualTo(last + 0.5));
      last = steps.last;
    }
    expect(steps.first, greaterThan(4), reason: 'a fade, not a jump');
    expect(last, lessThan(4));
    rig.scope.read(nowPlayingVisualProvider.notifier).choose(NowPlayingVisual.sonar);
    await rig.run(3, 4);
    expect(await _stray(rig, area), greaterThan(12), reason: 'the sonar sits on the photo');
    rig.scope.read(nowPlayingVisualProvider.notifier).choose(NowPlayingVisual.ascii);
    await rig.run(4, 5);
    expect(await _stray(rig, area), lessThan(4));
    await rig.close();
  });

  testWidgets('Lyrics open and close: the photo comes with the flying cover and leaves again', (tester) async {
    final rig = await open(tester);
    final area = _besideTitle(tester);
    await tester.tap(find.bySemanticsLabel('Lyrics'));
    // The first frames, before the cover has moved off: no photo pops in.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(await _stray(rig, area), lessThan(8));
    await rig.run(2, 3.5);
    await rig.settleImages();
    // The header shows the real cover.
    final px = await rig.look();
    final vivid = px.within(const Rect.fromLTWH(28, 90, 44, 44)).where((c) => HSVColor.fromColor(c).saturation > 0.4 && _luma(c) > 0.08);
    expect(vivid.length, greaterThan(1500));
    await tester.tap(find.bySemanticsLabel('Lyrics'));
    await rig.run(4, 5.5);
    expect(await _stray(rig, area), lessThan(4));
    await rig.close();
  });

  testWidgets('arriving from the mini player, the flying photo is gone before it lands', (tester) async {
    final rig = await AsciiRig.mount(tester,
        size: _phone,
        home: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: Builder(builder: (context) => const MiniPlayer()))),
        tone: Tone.festival,
        credits: true);
    openNowPlaying(tester.element(find.byType(MiniPlayer)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 425)); // of 440
    await rig.settleImages();
    final arriving = await _stray(rig, _besideTitle(tester));
    await rig.run(1, 2);
    expect(await _stray(rig, _besideTitle(tester)), lessThan(4));
    expect(arriving, lessThan(14), reason: 'nothing left to vanish on landing');
    await rig.close();
  });

  testWidgets('the status bar stays calm over any cover', (tester) async {
    for (final tone in [Tone.festival, Tone.bright, Tone.pale]) {
      final rig = await open(tester, tone: tone);
      final px = await rig.look();
      double brightest(Rect r) => px.within(r).map(_luma).reduce(math.max);
      // White text on this keeps at least 4.5:1.
      expect(brightest(Rect.fromLTWH(0, 0, _phone.width, AsciiRig.statusBar)), lessThan(0.18), reason: tone.name);
      expect(brightest(Rect.fromLTWH(0, 110, 200, 120)), greaterThan(0.5), reason: '${tone.name}: full strength below');
      await rig.close();
    }
  });

  testWidgets('a colourful cover looks colourful; a grey one stays white', (tester) async {
    Future<double> colourful(Tone tone) async {
      final rig = await open(tester, tone: tone);
      final px = await rig.look();
      final lit = px.within(const Rect.fromLTWH(0, 110, 390, 220)).where((c) => _luma(c) > 0.08).toList();
      await rig.close();
      return lit.where((c) => HSVColor.fromColor(c).saturation > 0.3).length / lit.length;
    }

    expect(await colourful(Tone.festival), greaterThan(0.6));
    expect(await colourful(Tone.sunset), greaterThan(0.35));
    expect(await colourful(Tone.grey), lessThan(0.02));
  });

  testWidgets('the words are made of characters only: no filled letters, whole or blown apart', (tester) async {
    final rig = await AsciiRig.mount(tester, size: AsciiRig.wide, home: const AsciiScreen(), scene: AsciiSceneKind.words);
    for (final (from, to) in [(0.0, 3.9), (3.9, 4.15)]) {
      await rig.run(from, to);
      final px = await rig.look();
      var lit = 0;
      // Every patch the size of a character or so shows the ground somewhere.
      for (var y = 140.0; y < 660; y += 26) {
        for (var x = 80.0; x < 1200; x += 26) {
          final patch = px.within(Rect.fromLTWH(x, y, 26, 26)).map(_luma).toList();
          if (patch.reduce(math.max) > 0.12) lit++;
          expect(patch.reduce(math.min), lessThan(0.01), reason: 'filled at $x, $y');
        }
      }
      expect(lit, greaterThan(100), reason: 'the words are there');
    }
    await rig.close();
  });

  testWidgets('a favourite: no photo behind the title once it has turned, and back to it after', (tester) async {
    final rig = await open(tester, surpriseAt: const Duration(milliseconds: 2400));
    final area = _besideTitle(tester);
    expect(await _stray(rig, area), lessThan(4));
    rig.surprise!.hold(const Duration(milliseconds: 2400), left: const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byType(AsciiStage), findsOneWidget);
    rig.surprise!.clear();
    await tester.pump();
    expect(find.byType(AsciiStage), findsNothing);
    expect(await _stray(rig, area), greaterThan(12));
    await rig.close();
  });

  testWidgets('a favourite skipped: its characters ride off with its cover, the next cover is clean', (tester) async {
    final rig = await open(tester, surpriseAt: const Duration(milliseconds: 2400), next: true);
    rig.surprise!.hold(const Duration(milliseconds: 2400), left: const Duration(milliseconds: 100));
    rig.skip();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final stage = find.byType(AsciiStage);
    expect(stage, findsOneWidget);
    expect(tester.getCenter(stage).dx, lessThan(_phone.width / 2 - 5), reason: 'moving away with the old cover');
    rig.surprise!.clear();
    await rig.run(2, 3);
    expect(find.byType(AsciiStage), findsNothing);
    await rig.close();
  });
}
