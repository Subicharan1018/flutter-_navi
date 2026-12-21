// Round 2: the latency oscilloscope draws only real measurements. Each status
// check's reply time is kept in memory for this run of the app, and the scope
// appears once a service has been checked at least twice.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/status/logic/latency_history.dart';
import 'package:navivibe/features/status/logic/status_model.dart';
import 'package:navivibe/features/status/logic/status_providers.dart';
import 'package:navivibe/features/status/ui/status_screen.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/latency_oscilloscope.dart';

void main() {
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  group('history', () {
    test('keeps the newest samples per service, a failed check as a gap', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final h = c.read(latencyHistoryProvider.notifier);
      for (var i = 0; i < kLatencySamples + 5; i++) {
        h.record('navidrome', Duration(milliseconds: i));
      }
      h.record('navidrome', null);
      final s = c.read(latencyHistoryProvider)['navidrome']!;
      expect(s.length, kLatencySamples);
      expect(s.last, isNull);
      expect(s[s.length - 2], kLatencySamples + 4);
    });

    test('a failure before any reply is not a sample (nothing was measured yet)', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(latencyHistoryProvider.notifier).record('lyrics', null);
      expect(c.read(latencyHistoryProvider)['lyrics'], isNull);
    });
  });

  group('status screen', () {
    var replies = <int>[];
    Future<void> pump(WidgetTester tester) async {
      PlatformUtils.debugDesktopOverride = true;
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var n = 0;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          statusAppVersionProvider.overrideWith((ref) async => '1.2.3 (45)'),
          statusClockProvider.overrideWithValue(() => DateTime.utc(2026, 1, 1, 12)),
          statusProbesProvider.overrideWithValue({
            for (final id in StatusIds.titles.keys)
              id: () async => id == StatusIds.navidrome
                  ? ProbeResult(HealthLevel.ok, 'ok', latency: Duration(milliseconds: replies[n++ % replies.length]))
                  : const ProbeResult(HealthLevel.ok, 'ok'),
          }),
        ],
        child: MaterialApp(home: ThemeTokens(tokens: AppThemeTokens.fallback, child: const StatusScreen())),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('the first check already shows (one dot); a second draws the two real replies', (tester) async {
      replies = [120, 80];
      await pump(tester);
      expect(find.byType(LatencyOscilloscope), findsOneWidget);
      expect(tester.widget<LatencyOscilloscope>(find.byType(LatencyOscilloscope)).traces.single.samples, [120]);
      await tester.tap(find.byKey(const ValueKey('refresh-all')));
      await tester.pumpAndSettle();
      expect(find.byType(LatencyOscilloscope), findsOneWidget);
      final traces = tester.widget<LatencyOscilloscope>(find.byType(LatencyOscilloscope)).traces;
      expect(traces.map((t) => t.label), ['Navidrome']);
      expect(traces.single.samples, [120, 80]);
    });
  });

  group('scope', () {
    Widget scope(List<ServiceTrace> traces) => MaterialApp(
          home: ThemeTokens(
            tokens: AppThemeTokens.fallback,
            child: Scaffold(body: Center(child: SizedBox(width: 600, child: LatencyOscilloscope(traces: traces)))),
          ),
        );

    testWidgets('says the newest reply in words, and the arrow keys read back earlier checks', (tester) async {
      PlatformUtils.debugDesktopOverride = true;
      await tester.pumpWidget(scope(const [
        ServiceTrace(label: 'Navidrome', samples: [120, null, 80]),
        ServiceTrace(label: 'Smart Shuffle', samples: [300, 280]),
      ]));
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel(RegExp('Reply times')), findsOneWidget);
      final value = tester.getSemantics(find.bySemanticsLabel(RegExp('Reply times'))).value;
      expect(value, contains('Navidrome: 80 ms'));
      expect(value, contains('Smart Shuffle: 280 ms'));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      final back = tester.getSemantics(find.bySemanticsLabel(RegExp('Reply times'))).value;
      expect(back, contains('Navidrome: no reply'));
      expect(back, contains('Smart Shuffle: 300 ms'));
      handle.dispose();
    });
  });
}
