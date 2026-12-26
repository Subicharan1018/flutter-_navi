import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/motion.dart';
import 'package:navivibe/features/ascii_visuals/ascii_cover.dart';
import 'package:navivibe/features/ascii_visuals/ascii_view.dart';
import 'package:navivibe/features/ascii_visuals/surprise_state.dart';
import 'package:navivibe/features/ascii_visuals/surprise_widgets.dart';

/// A surprise for song 'a' whose time the test sets.
class _Set extends SurpriseController {
  int paints = 0;
  Duration at = Duration.zero, left = Duration.zero;
  static final _cover = AsciiCover.record('a');

  @override
  SurpriseState? build() => _make(shown: false);

  SurpriseState _make({bool shown = true, bool running = true, bool leaving = false}) => SurpriseState(
        trackId: 'a',
        cover: _cover,
        shown: shown,
        running: running && !leaving,
        leaving: leaving,
        elapsed: () => at,
        left: () => left,
      );

  @override
  void seen(String trackId) {
    paints++;
    state = _make();
  }

  void pause() => state = _make(running: false);
  void play() => state = _make();
  void leave() => state = _make(leaving: true);
  void gone() => state = null;
}

void main() {
  const text = 'Starlight \u2728 \u0bb5\u0bbe\u0ba9\u0bae\u0bcd';
  const title = ValueKey('title'), art = ValueKey('art');

  Widget host(_Set surprise, {bool hidden = false, bool motion = true, String song = 'a', VoidCallback? tap, bool carry = true}) => ProviderScope(
        overrides: [surpriseProvider.overrideWith(() => surprise)],
        child: MaterialApp(
          home: MotionScope(
            full: motion,
            child: Offstage(
              offstage: hidden,
              child: TickerMode(
                enabled: !hidden,
                child: Row(
                  children: [
                    SurpriseCover(
                      trackId: song,
                      compact: true,
                      carry: carry,
                      child: GestureDetector(
                        onTap: tap,
                        child: const SizedBox.square(key: art, dimension: 48, child: ColoredBox(color: Colors.black)),
                      ),
                    ),
                    SurpriseTitle(key: title, trackId: song, text: text, style: const TextStyle(fontSize: 16, color: Colors.white), marquee: false),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  bool scrambling(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.descendant(of: find.byKey(title), matching: find.byType(CustomPaint)))
      .any((p) => p.foregroundPainter != null);

  testWidgets('counts as seen once, and only when painted', (tester) async {
    final s = _Set();
    await tester.pumpWidget(host(s, hidden: true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(s.paints, 0);
    await tester.pumpWidget(host(s));
    await tester.pump();
    expect(s.paints, 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(s.paints, 1);
    s.gone();
    await tester.pump();
  });

  testWidgets('nothing moves, the cover still answers, and the title is read as it is', (tester) async {
    final semantics = tester.ensureSemantics();
    final s = _Set();
    var taps = 0;
    await tester.pumpWidget(host(s, tap: () => taps++));
    final places = (tester.getRect(find.byKey(title)), tester.getRect(find.byKey(art)));
    await tester.pump();
    for (final ms in [100, 500, 900, 1150, 1700, 2100]) {
      s.at = Duration(milliseconds: ms);
      await tester.pump(const Duration(milliseconds: 40));
      expect((tester.getRect(find.byKey(title)), tester.getRect(find.byKey(art))), places);
      expect(scrambling(tester), ms > 200 && ms < 1200, reason: '$ms ms');
      expect(find.bySemanticsLabel(text), findsOneWidget);
      await tester.tap(find.byKey(art));
    }
    expect(taps, 6);
    s.leave();
    await tester.pump();
    expect(scrambling(tester), isFalse, reason: 'the title scrambles once, not on the way back');
    s.gone();
    await tester.pump();
    expect(find.byType(AsciiStage), findsNothing);
    expect((tester.getRect(find.byKey(title)), tester.getRect(find.byKey(art))), places);
    semantics.dispose();
  });

  testWidgets('asks for no frames once turned, paused, or out of sight', (tester) async {
    final s = _Set();
    await tester.pumpWidget(host(s));
    await tester.pump();
    s.at = const Duration(milliseconds: 600);
    await tester.pump(const Duration(milliseconds: 40));
    expect(tester.binding.hasScheduledFrame, isTrue);

    s.pause();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'paused');
    expect(find.byType(AsciiStage), findsOneWidget, reason: 'frozen, not gone');

    s.play();
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpWidget(host(s, hidden: true));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'hidden');

    await tester.pumpWidget(host(s));
    s.at = const Duration(seconds: 3);
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'a thumbnail is still once it is there');
  });

  testWidgets('a skip dissolves the old characters over the new cover, or drops them where the cover slides', (tester) async {
    for (final carry in [true, false]) {
      final s = _Set();
      await tester.pumpWidget(host(s, carry: carry));
      await tester.pump();
      s.at = const Duration(seconds: 3);
      await tester.pump(const Duration(milliseconds: 40));
      s.leave();
      await tester.pumpWidget(host(s, song: 'b', carry: carry));
      expect(find.byType(AsciiStage), carry ? findsOneWidget : findsNothing);
      s.gone();
      await tester.pump();
      expect(find.byType(AsciiStage), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('another song shows none of it', (tester) async {
    final s = _Set();
    await tester.pumpWidget(host(s, song: 'b'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(s.paints, 0);
    expect(find.byType(AsciiStage), findsNothing);
  });

  testWidgets('reduced motion leaves everything as it was', (tester) async {
    final s = _Set();
    await tester.pumpWidget(host(s, motion: false));
    await tester.pump(const Duration(milliseconds: 100));
    expect(s.paints, 0);
    expect(find.byType(AsciiStage), findsNothing);
    expect(scrambling(tester), isFalse);
    expect(find.text(text), findsOneWidget);
  });
}
