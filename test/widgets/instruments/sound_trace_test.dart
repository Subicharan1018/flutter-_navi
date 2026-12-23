import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/recognize/data/mic_recorder.dart'
    show soundLevelFromDbfs;
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/sound_trace.dart';

Widget _wrap(Widget child, {bool reduceMotion = false}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reduceMotion),
  child: MaterialApp(
    theme: ThemeData.dark(),
    home: ThemeTokens(
      tokens: AppThemeTokens.fallback,
      child: Scaffold(body: Center(child: child)),
    ),
  ),
);

String? _value(WidgetTester tester) =>
    tester.getSemantics(find.bySemanticsLabel('Song recognition')).value;

void main() {
  group('soundLevelFromDbfs', () {
    test('maps the useful range of a phone microphone to 0..1', () {
      expect(soundLevelFromDbfs(-160, max: -150), 0);
      expect(soundLevelFromDbfs(-60, max: -55), 0);
      expect(soundLevelFromDbfs(-10, max: -5), 1);
      expect(soundLevelFromDbfs(-35, max: -30), closeTo(0.5, 0.001));
      expect(soundLevelFromDbfs(3, max: 3), 1);
    });

    test(
      'treats the all-zero reading of an unsupported platform as no data',
      () {
        expect(soundLevelFromDbfs(0, max: 0), isNull);
      },
    );
  });

  group('SoundTraceRecording', () {
    test('writes the level into every slot the clock has passed', () {
      final r = SoundTraceRecording(slots: 10);
      r.record(0.35, 0.8);
      expect(r.written, 3);
      expect(r.samples.take(3), everyElement(closeTo(0.8, 1e-6)));
      r.record(0.5, 0.2);
      expect(r.written, 5);
      expect(r.samples[3], closeTo(0.2, 1e-6));
      expect(r.samples[4], closeTo(0.2, 1e-6));
    });

    test('never goes backwards and stops at a full turn', () {
      final r = SoundTraceRecording(slots: 10);
      r.record(0.6, 0.5);
      r.record(0.2, 0.9);
      expect(r.written, 6);
      expect(r.samples[0], closeTo(0.5, 1e-6));
      r.record(1.7, 0.4);
      expect(r.written, 10);
      expect(r.progress, 1);
    });

    test('reset clears the clip for another try', () {
      final r = SoundTraceRecording(slots: 10)..record(1, 1);
      r.reset();
      expect(r.written, 0);
      expect(r.samples, everyElement(0));
    });

    test('average of the last part of the clip tells a quiet room', () {
      final r = SoundTraceRecording(slots: 100);
      r.record(0.3, 0.02);
      expect(r.recentAverage(0.27), lessThan(0.05));
      r.record(0.6, 0.7);
      expect(r.recentAverage(0.27), greaterThan(0.5));
      expect(SoundTraceRecording(slots: 10).recentAverage(0.5), 0);
    });
  });

  group('SoundTrace widget', () {
    setUp(() => PlatformUtils.debugDesktopOverride = false);
    tearDown(() => PlatformUtils.debugDesktopOverride = null);

    testWidgets('draws the room as it hears it and says so', (tester) async {
      final levels = StreamController<double>();
      final rec = SoundTraceRecording();
      await tester.pumpWidget(
        _wrap(
          SoundTrace(
            recording: rec,
            levels: levels.stream,
            listenFor: const Duration(seconds: 2),
            center: const SizedBox(width: 84, height: 84),
          ),
        ),
      );
      expect(_value(tester), 'Listening');
      levels.add(0.8);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(rec.written, greaterThan(0));
      expect(rec.samples.first, greaterThan(0.3));
      expect(_value(tester), 'Listening, hearing music');
      expect(tester.takeException(), isNull);
      await levels.close();
    });

    testWidgets('a quiet room reads as quiet, not as music', (tester) async {
      final levels = StreamController<double>();
      final rec = SoundTraceRecording();
      await tester.pumpWidget(
        _wrap(
          SoundTrace(
            recording: rec,
            levels: levels.stream,
            listenFor: const Duration(seconds: 2),
          ),
        ),
      );
      levels.add(0.01);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(_value(tester), 'Listening, very quiet');
      await levels.close();
    });

    testWidgets('identifying keeps the captured shape', (tester) async {
      final rec = SoundTraceRecording(slots: 10)..record(1, 0.6);
      await tester.pumpWidget(
        _wrap(SoundTrace(recording: rec, identifying: true)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(rec.written, 10);
      expect(_value(tester), 'Identifying the recording');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'reduced motion still writes the trace, without the head moving every frame',
      (tester) async {
        final levels = StreamController<double>();
        final rec = SoundTraceRecording();
        await tester.pumpWidget(
          _wrap(
            SoundTrace(
              recording: rec,
              levels: levels.stream,
              listenFor: const Duration(seconds: 2),
            ),
            reduceMotion: true,
          ),
        );
        levels.add(0.5);
        await tester.pump(const Duration(milliseconds: 600));
        expect(rec.written, greaterThan(0));
        expect(tester.takeException(), isNull);
        await levels.close();
      },
    );
  });
}
