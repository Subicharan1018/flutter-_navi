// Round 2: an instrument is a 48 x 48 target on touch screens (32 on desktop),
// and on Android TV the D-pad's up and down move focus on, so they never get
// stuck changing a value; left and right still adjust it.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/instrument_adjust.dart';

void main() {
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PlatformUtils.debugTvOverride = null;
  });

  double value = 5;
  Widget host() => MaterialApp(
        home: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, set) => InstrumentAdjust(
                  label: 'Level',
                  value: value,
                  min: 0,
                  max: 10,
                  step: 1,
                  valueText: (v) => '${v.round()}',
                  onChanged: (v) => set(() => value = v),
                  child: const SizedBox(width: 10, height: 10),
                ),
              ),
            ),
          ),
        ),
      );

  Future<void> focus(WidgetTester tester) async {
    Focus.of(tester.element(find.byType(SizedBox).last)).requestFocus();
    await tester.pump();
  }

  testWidgets('touch: at least 48 x 48', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    await tester.pumpWidget(host());
    final size = tester.getSize(find.byType(InstrumentAdjust));
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });

  testWidgets('desktop: at least 32 x 32, as before', (tester) async {
    PlatformUtils.debugDesktopOverride = true;
    await tester.pumpWidget(host());
    expect(tester.getSize(find.byType(InstrumentAdjust)), const Size(32, 32));
  });

  testWidgets('TV: up and down are left to focus moves; left and right adjust', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    PlatformUtils.debugTvOverride = true;
    value = 5;
    await tester.pumpWidget(host());
    await focus(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(value, 5);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(value, 6);
  });

  testWidgets('desktop: up and down still step', (tester) async {
    PlatformUtils.debugDesktopOverride = true;
    value = 5;
    await tester.pumpWidget(host());
    await focus(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(value, 6);
  });
}
