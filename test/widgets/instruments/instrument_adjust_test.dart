// The shared keyboard and screen-reader frame every adjustable instrument uses:
// arrows step, Shift+arrows step ten times, Home/End jump to the ends, the
// value is said in words, and a key-driven focus draws the ring.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/widgets/instruments/instrument_adjust.dart';

void main() {
  late double value;

  Future<void> pump(WidgetTester tester, {double start = 10}) async {
    value = start;
    await tester.pumpWidget(StatefulBuilder(
      builder: (context, setState) => MaterialApp(
        home: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: Scaffold(
            body: Center(
              child: InstrumentAdjust(
                label: 'Crossfade',
                value: value,
                min: 0,
                max: 12,
                step: 1,
                valueText: (v) => '${v.round()} seconds',
                onChanged: (v) => setState(() => value = v),
                child: const SizedBox(width: 20, height: 20),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }

  testWidgets('arrows step by one, Shift+arrows by ten, clamped to the range', (tester) async {
    await pump(tester, start: 5);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(value, 6);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(value, 5);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(value, 12);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(value, 2);
  });

  testWidgets('Home and End go to the ends', (tester) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(value, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(value, 12);
  });

  testWidgets('the value is said in words and can be stepped by a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, start: 4);
    final node = tester.getSemantics(find.byType(InstrumentAdjust));
    expect(node.label, contains('Crossfade'));
    expect(node.value, '4 seconds');
    expect(node.increasedValue, '5 seconds');
    expect(node.decreasedValue, '3 seconds');
    handle.dispose();
  });

  testWidgets('a key-driven focus draws the ring, and the target is at least 32 px', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('instrument-focus-ring')), findsOneWidget);
    final size = tester.getSize(find.byType(InstrumentAdjust));
    expect(size.width, greaterThanOrEqualTo(32));
    expect(size.height, greaterThanOrEqualTo(32));
  });
}
