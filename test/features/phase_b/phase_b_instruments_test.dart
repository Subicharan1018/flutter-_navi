// Desktop Phase B: the instruments that replace a plain slider or dial.
// Each one reads its value in words to a screen reader, shows it as text,
// moves with the keyboard (arrows, Shift ×10, Home/End). Round 2: they show
// on a phone too, and are hidden only on a low-memory device.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/chladni_plate.dart';
import 'package:navivibe/widgets/instruments/phase_bridge_ribbon.dart';
import 'package:navivibe/widgets/instruments/strobe_flywheel.dart';
import 'package:navivibe/widgets/instruments/temporal_instruments.dart';

Widget _wrap(Widget child) => MaterialApp(
      theme: ThemeData.dark(),
      home: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: Scaffold(body: Center(child: SizedBox(width: 420, child: child))),
      ),
    );

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key, {bool shift = false}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
}

Future<void> _focusFirst(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
}

void main() {
  setUp(() {
    PlatformUtils.debugDesktopOverride = true;
    PlatformUtils.debugTvOverride = false;
  });
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PlatformUtils.debugTvOverride = null;
  });

  group('EclipseDial', () {
    Future<List<int?>> pumpDial(WidgetTester tester, int? start) async {
      final seen = <int?>[start];
      await tester.pumpWidget(_wrap(StatefulBuilder(
        builder: (context, setState) => EclipseDial(
          minutes: seen.last,
          onChanged: (m) => setState(() => seen.add(m)),
          size: 140,
        ),
      )));
      await _focusFirst(tester);
      return seen;
    }

    testWidgets('reads and shows its minutes, and keys move it', (tester) async {
      final handle = tester.ensureSemantics();
      final seen = await pumpDial(tester, 30);
      expect(find.text('30 min'), findsOneWidget);
      expect(find.bySemanticsLabel('Sleep timer'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Sleep timer')).value, '30 minutes');

      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(seen.last, 31);
      await _key(tester, LogicalKeyboardKey.arrowUp, shift: true);
      expect(seen.last, 41);
      await _key(tester, LogicalKeyboardKey.home);
      expect(seen.last, 5);
      await _key(tester, LogicalKeyboardKey.end);
      expect(seen.last, 90);
      expect(find.text('90 min'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('with no timer it says Off, and a key starts it at 5 minutes', (tester) async {
      final handle = tester.ensureSemantics();
      final seen = await pumpDial(tester, null);
      expect(find.text('Off'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Sleep timer')).value, 'Off');
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(seen.last, 5);
      handle.dispose();
    });

    testWidgets('shows on a phone, and is hidden only on a low-memory device', (tester) async {
      PlatformUtils.debugDesktopOverride = false;
      addTearDown(() => PlatformUtils.debugLowRamOverride = null);
      PlatformUtils.debugLowRamOverride = false;
      await tester.pumpWidget(_wrap(EclipseDial(minutes: 30, onChanged: (_) {})));
      expect(find.text('30 min'), findsOneWidget);
      PlatformUtils.debugLowRamOverride = true;
      await tester.pumpWidget(_wrap(EclipseDial(key: const ValueKey('again'), minutes: 30, onChanged: (_) {})));
      expect(find.text('30 min'), findsNothing);
    });
  });

  group('StrobeFlywheel', () {
    testWidgets('reads and shows the speed, and keys move it by 0.05', (tester) async {
      final handle = tester.ensureSemantics();
      final seen = <double>[1.0];
      await tester.pumpWidget(_wrap(StatefulBuilder(
        builder: (context, setState) => StrobeFlywheel(
          speed: seen.last,
          onChanged: (v) => setState(() => seen.add(v)),
          size: 150,
        ),
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('1×'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Playback speed')).value, 'Normal speed');
      await _focusFirst(tester);

      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(seen.last, 1.05);
      await _key(tester, LogicalKeyboardKey.arrowRight, shift: true);
      expect(seen.last, 1.55);
      expect(find.text('1.55×'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Playback speed')).value, '1.55 times');
      await _key(tester, LogicalKeyboardKey.home);
      expect(seen.last, 0.5);
      await _key(tester, LogicalKeyboardKey.end);
      expect(seen.last, 2.0);
      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });
  });

  group('PhaseBridgeRibbon', () {
    testWidgets('crossfade reads and shows its seconds, and keys move it', (tester) async {
      final handle = tester.ensureSemantics();
      final seen = <int>[4];
      await tester.pumpWidget(_wrap(StatefulBuilder(
        builder: (context, setState) => PhaseBridgeRibbon.crossfade(
          seconds: seen.last,
          onChanged: (s) => setState(() => seen.add(s)),
        ),
      )));
      expect(find.text('Crossfade · 4 seconds'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Crossfade')).value, '4 seconds');
      await _focusFirst(tester);

      await _key(tester, LogicalKeyboardKey.arrowLeft);
      expect(seen.last, 3);
      await _key(tester, LogicalKeyboardKey.arrowRight, shift: true);
      expect(seen.last, 12);
      await _key(tester, LogicalKeyboardKey.home);
      expect(seen.last, 0);
      expect(find.text('Crossfade · Off, songs play gapless'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Crossfade')).value, 'Off, songs play gapless');
      handle.dispose();
    });

    testWidgets('trim has two handles that keep at least 5 seconds between them', (tester) async {
      final handle = tester.ensureSemantics();
      var range = (20.0, 100.0);
      await tester.pumpWidget(_wrap(StatefulBuilder(
        builder: (context, setState) => PhaseBridgeRibbon(
          seed: 'song-1',
          durationSeconds: 200,
          startSeconds: range.$1,
          endSeconds: range.$2,
          onChanged: (s, e) => setState(() => range = (s, e)),
        ),
      )));
      expect(tester.getSemantics(find.bySemanticsLabel('Trim start')).value, '0:20');
      expect(tester.getSemantics(find.bySemanticsLabel('Trim end')).value, '1:40');

      await _focusFirst(tester); // start handle
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(range, (21.0, 100.0));
      await _key(tester, LogicalKeyboardKey.arrowRight, shift: true);
      expect(range, (31.0, 100.0));
      await _key(tester, LogicalKeyboardKey.end);
      expect(range, (95.0, 100.0));

      await _focusFirst(tester); // end handle
      await _key(tester, LogicalKeyboardKey.home);
      expect(range, (95.0, 100.0)); // already at the 5 s minimum
      await _key(tester, LogicalKeyboardKey.end);
      expect(range, (95.0, 200.0));
      handle.dispose();
    });

    testWidgets('the ribbon draws no made-up waveform: two songs look the same', (tester) async {
      Future<void> paint(String seed) => tester.pumpWidget(_wrap(PhaseBridgeRibbon(
            key: ValueKey(seed),
            seed: seed,
            durationSeconds: 200,
            startSeconds: 0,
            endSeconds: 200,
            onChanged: (_, _) {},
          )));
      await paint('song-a');
      final a = await _ribbonPixels(tester);
      await paint('song-b');
      final b = await _ribbonPixels(tester);
      expect(a, b);
    });
  });

  group('ChladniPlate summary', () {
    test('names the biggest change in words', () {
      expect(chladniSummary(const [0, 0, 4, 6, 0, -2], enabled: true), 'Peak +6 dB at 1KHz');
      expect(chladniSummary(const [0, -8, 0, 0, 3, 0], enabled: true), 'Deepest cut -8 dB at 150Hz');
      // The plate sits under the preset name, which can also read "Flat".
      expect(chladniSummary(const [0, 0, 0, 0, 0, 0], enabled: true), 'No boost or cut');
      expect(chladniSummary(const [0, 0, 4, 6, 0, -2], enabled: false), 'Equalizer off');
    });

    testWidgets('shows its summary as text and reads it', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(const SizedBox(
        width: 160,
        height: 200,
        child: ChladniPlate(gains: [0, 0, 4, 6, 0, -2], enabled: true, peakBoostDb: 6, showSummary: true),
      )));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Peak +6 dB at 1KHz'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Equalizer plate')).value, 'Peak +6 dB at 1KHz');
      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });
  });
}

Future<List<int>> _ribbonPixels(WidgetTester tester) async {
  final box = tester.renderObject<RenderRepaintBoundary>(
    find.descendant(of: find.byType(PhaseBridgeRibbon), matching: find.byType(RepaintBoundary)).first,
  );
  final image = await tester.runAsync(() => box.toImage());
  final data = await tester.runAsync(() => image!.toByteData());
  return data!.buffer.asUint8List().toList();
}
