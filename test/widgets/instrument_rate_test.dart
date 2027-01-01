import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/motion.dart';
import 'package:navivibe/widgets/instruments/instrument_canvas.dart';

void main() {
  testWidgets('24 Hz samples less often but advances at the same speed as 30 Hz', (tester) async {
    for (final fps in [30, 24]) {
      var ticks = 0;
      final clock = InstrumentTicker(awakeFor: null, timerFps: fps, onTick: (_) => ticks++);
      try {
        await tester.pumpWidget(MotionScope(
          full: true,
          child: TickerMode(
            enabled: true,
            child: Builder(builder: (context) {
              clock.syncDependencies(context);
              return const SizedBox.expand();
            }),
          ),
        ));
        for (var i = 0; i < 120; i++) {
          await tester.pump(const Duration(microseconds: 8334));
        }
        expect(ticks, fps);
        expect(clock.elapsed, closeTo(1, 0.01));
      } finally {
        clock.dispose();
      }
    }
  });
}
