import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/motion.dart';
import 'package:navivibe/widgets/motion/ambient_loop.dart';

Widget _host({required bool full, bool tickers = true, double offset = 0}) => MotionScope(
  full: full,
  child: MaterialApp(
    home: Scaffold(
      body: TickerMode(
        enabled: tickers,
        child: Stack(
          children: [
            Positioned(
              top: offset,
              left: 0,
              width: 100,
              height: 100,
              child: AmbientLoop(period: const Duration(seconds: 1), builder: (context, phase, _) => Text('$phase')),
            ),
          ],
        ),
      ),
    ),
  ),
);

AmbientLoopState _state(WidgetTester t) => t.state<AmbientLoopState>(find.byType(AmbientLoop));

void main() {
  setUp(() => AmbientLoop.debugForceRun = true);
  tearDown(() => AmbientLoop.debugForceRun = false);

  testWidgets('the static cover builds once while the transform keeps changing', (tester) async {
    var covers = 0, transforms = 0;
    await tester.pumpWidget(MotionScope(
      full: true,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: AmbientLoop(
          builder: (_, phase, child) {
            transforms++;
            return Transform.translate(offset: Offset(phase, 0), child: child);
          },
          child: Builder(builder: (_) {
            covers++;
            return const SizedBox.expand();
          }),
        ),
      ),
    ));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 34));
    }
    expect(transforms, greaterThan(25));
    expect(covers, 1);
  });

  testWidgets('15 fps runs one complete cycle and stays on the same phase until re-entry', (tester) async {
    final phases = <double>[];
    Widget host(bool visible) => MotionScope(
      full: true,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(
          enabled: visible,
          child: AmbientLoop(
            period: const Duration(seconds: 24),
            fps: 15,
            once: true,
            builder: (_, phase, _) {
              phases.add(phase);
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pumpWidget(host(true));
    for (var i = 0; i < 360; i++) {
      await tester.pump(const Duration(microseconds: 66667));
    }
    expect(phases, hasLength(361));
    expect(phases.last, phases.first);
    expect((phases.last - phases[359]).abs(), lessThan(0.003));
    expect(_state(tester).running, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(phases, hasLength(361));
    await tester.pumpWidget(host(false));
    await tester.pumpWidget(host(true));
    await tester.pump(const Duration(milliseconds: 70));
    expect(_state(tester).running, isTrue);
    expect(phases.last, greaterThan(phases.first));
  });

  testWidgets('does not request display frames between timer updates', (tester) async {
    await tester.pumpWidget(_host(full: true));
    await tester.pump(const Duration(milliseconds: 34));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(milliseconds: 10));
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('runs while visible and Motion is Full', (tester) async {
    await tester.pumpWidget(_host(full: true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_state(tester).running, isTrue);
  });

  testWidgets('stays still under Reduced motion', (tester) async {
    await tester.pumpWidget(_host(full: false));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_state(tester).running, isFalse);
  });

  testWidgets('stops when Motion is switched to Reduced', (tester) async {
    await tester.pumpWidget(_host(full: true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_state(tester).running, isTrue);
    await tester.pumpWidget(_host(full: false));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_state(tester).running, isFalse);
  });

  testWidgets('stops when its route stops ticking', (tester) async {
    await tester.pumpWidget(_host(full: true));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(_host(full: true, tickers: false));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_state(tester).running, isFalse);
  });

  testWidgets('stops when scrolled off screen', (tester) async {
    await tester.pumpWidget(_host(full: true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_state(tester).running, isTrue);
    await tester.pumpWidget(_host(full: true, offset: 5000));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_state(tester).running, isFalse);
  });

  testWidgets('stops when the app goes to the background', (tester) async {
    await tester.pumpWidget(_host(full: true));
    await tester.pump(const Duration(milliseconds: 500));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 500));
    expect(_state(tester).running, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 500));
    expect(_state(tester).running, isTrue);
  });

  testWidgets('repaints at about 30 fps, not every frame', (tester) async {
    await tester.pumpWidget(_host(full: true));
    var changes = 0;
    var last = '';
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final now = (tester.widget(find.byType(Text)) as Text).data!;
      if (now != last) changes++;
      last = now;
    }
    expect(changes, lessThanOrEqualTo(34));
    expect(changes, greaterThan(15));
  });
}
