// Desktop Phase C: state summaries. Each reads its state in words, shows it
// as text, hides when its data is missing, and never shows up on a phone.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/play_cache/ui/play_cache_section.dart';
import 'package:navivibe/features/recognize/logic/recognize_controller.dart';
import 'package:navivibe/features/recognize/ui/recognize_sheet.dart';
import 'package:navivibe/features/smart_playlists/ui/rule_editor_screen.dart'
    show sieveSummary;
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/jam_controller.dart'
    show driftWorthShowing;
import 'package:navivibe/features/social/ui/jam/jam_room.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/buffer_instruments.dart';
import 'package:navivibe/widgets/instruments/sound_trace.dart';
import 'package:navivibe/widgets/instruments/temporal_instruments.dart';
import 'package:navivibe/widgets/instruments/tension_queue_spine.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData.dark(),
  home: ThemeTokens(
    tokens: AppThemeTokens.fallback,
    child: Scaffold(
      body: Center(child: SizedBox(width: 480, child: child)),
    ),
  ),
);

String? _value(WidgetTester tester, String label) =>
    tester.getSemantics(find.bySemanticsLabel(label)).value;

JamState _jam({required bool host, bool playing = true}) => JamState.fromJson({
  'code': 'K7QX2M',
  'version': 9,
  'mode': 'jam',
  'host': host ? 'maya' : 'Arjun',
  'you_are_host': host,
  'members': [
    {'username': 'Arjun', 'is_host': !host},
    {'username': 'maya', 'is_host': host},
  ],
  'queue': [
    {'id': 'a', 'title': 'Thaniye', 'artist': 'Anirudh', 'added_by': 'Arjun'},
  ],
  'index': 0,
  'playing': playing,
  'position_ms': 1000,
  'updated_ms': 1000,
});

class _Fixed extends RecognizeController {
  _Fixed(this.phase);
  final RecognizePhase phase;
  @override
  RecognizeState build() => RecognizeState(phase);
  @override
  Future<void> start() async {}
  @override
  Future<void> cancel() async {}
  @override
  Stream<double> levels() => const Stream.empty();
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

  group('TensionQueueSpine', () {
    testWidgets('reads and shows played, playing and up next', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrap(const TensionQueueSpine(historyCount: 3, upNextCount: 18)),
      );
      expect(
        _value(tester, 'Queue position'),
        '3 played, 1 playing, 18 up next',
      );
      expect(find.text('3 played · 18 up next'), findsOneWidget);
      final h = tester.getSize(find.byType(TensionQueueSpine)).height;
      expect(h, inInclusiveRange(48, 64));
      handle.dispose();
    });

    testWidgets('makes no claim about songs being prepared', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrap(
          const TensionQueueSpine(
            historyCount: 0,
            upNextCount: 4,
            playing: false,
          ),
        ),
      );
      expect(_value(tester, 'Queue position'), '0 played, 4 up next');
      expect(_value(tester, 'Queue position'), isNot(contains('prepared')));
      handle.dispose();
    });

    testWidgets(
      'hides with an empty queue; a phone shows it, a low-memory device does not',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            const TensionQueueSpine(
              historyCount: 0,
              upNextCount: 0,
              playing: false,
            ),
          ),
        );
        expect(tester.getSize(find.byType(TensionQueueSpine)).height, 0);
        PlatformUtils.debugDesktopOverride = false;
        await tester.pumpWidget(
          _wrap(const TensionQueueSpine(historyCount: 3, upNextCount: 18)),
        );
        expect(find.text('3 played · 18 up next'), findsOneWidget);
        PlatformUtils.debugLowRamOverride = true;
        await tester.pumpWidget(
          _wrap(const TensionQueueSpine(historyCount: 3, upNextCount: 19)),
        );
        expect(find.text('3 played · 19 up next'), findsNothing);
        PlatformUtils.debugLowRamOverride = null;
      },
    );
  });

  group('VernierSyncRing in Jam', () {
    testWidgets('reads the drift in words, and hides with no drift', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrap(const VernierSyncRing(driftMs: 220, size: 56)),
      );
      expect(
        _value(tester, 'Jam sync'),
        'Clock drift 220 milliseconds, in sync',
      );
      await tester.pumpWidget(
        _wrap(const VernierSyncRing(driftMs: 3200, size: 56)),
      );
      expect(
        _value(tester, 'Jam sync'),
        'Clock drift 3200 milliseconds, catching up',
      );
      await tester.pumpWidget(
        _wrap(const VernierSyncRing(driftMs: null, size: 56)),
      );
      expect(tester.getSize(find.byType(VernierSyncRing)).height, 0);
      handle.dispose();
    });

    testWidgets(
      'desktop: the ring sits beside the sync line with the drift as text',
      (tester) async {
        await tester.pumpWidget(
          _wrap(SyncLine(jam: _jam(host: false), driftMs: 220)),
        );
        expect(find.byType(SyncPill), findsOneWidget);
        expect(find.text('220 ms'), findsOneWidget);
        final ring = tester.getRect(find.byType(VernierSyncRing));
        expect(ring.height, inInclusiveRange(48, 64));
        expect(
          ring.right,
          lessThanOrEqualTo(tester.getRect(find.byType(SyncPill)).left),
        );
      },
    );

    testWidgets(
      'the admin, a paused room and no drift get the plain sync line',
      (tester) async {
        for (final (jam, drift) in [
          (_jam(host: true), 220),
          (_jam(host: false, playing: false), 220),
          (_jam(host: false), null),
        ]) {
          await tester.pumpWidget(_wrap(SyncLine(jam: jam, driftMs: drift)));
          expect(find.byType(VernierSyncRing), findsNothing);
          expect(find.byType(SyncPill), findsOneWidget);
        }
      },
    );

    testWidgets('a phone shows the ring beside the sync line too', (
      tester,
    ) async {
      PlatformUtils.debugDesktopOverride = false;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _wrap(SyncLine(jam: _jam(host: false), driftMs: 220)),
      );
      expect(find.byType(VernierSyncRing), findsOneWidget);
      expect(find.text('220 ms'), findsOneWidget);
      expect(
        tester.getRect(find.byType(VernierSyncRing)).right,
        lessThanOrEqualTo(tester.getRect(find.byType(SyncPill)).left),
      );
      expect(tester.takeException(), isNull);
    });

    test(
      'drift is published in 100 ms steps where the ring shows, else only on a band change',
      () {
        expect(driftWorthShowing(220, 260, fine: true), isFalse);
        expect(driftWorthShowing(220, 320, fine: true), isTrue);
        expect(driftWorthShowing(220, 1400, fine: false), isFalse);
        expect(driftWorthShowing(220, 1600, fine: false), isTrue);
        expect(driftWorthShowing(null, 200, fine: false), isTrue);
        expect(driftWorthShowing(200, null, fine: true), isTrue);
      },
    );
  });

  group('CacheSedimentStrip in Storage', () {
    testWidgets('the strip, its value and Clear sit in one row', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      var cleared = 0;
      await tester.pumpWidget(
        _wrap(
          CacheUsageRow(
            usedBytes: 600 * 1024 * 1024,
            limitMb: 1000,
            usedText: '600 MB',
            limitText: '1 GB',
            onClear: () => cleared++,
          ),
        ),
      );
      expect(_value(tester, 'Cached songs'), '600 MB of 1 GB used, 60 percent');
      expect(find.text('600 MB of 1 GB'), findsOneWidget);
      final strip = tester.getRect(find.byType(CacheSedimentStrip));
      final clear = tester.getRect(find.widgetWithText(TextButton, 'Clear'));
      expect(clear.left, greaterThan(strip.right));
      expect(clear.height, greaterThanOrEqualTo(32));
      await tester.tap(find.text('Clear'));
      expect(cleared, 1);
      handle.dispose();
    });

    test('the section only shows the strip when it knows both numbers', () {
      expect(showCacheStrip(usedBytes: null, limitMb: 1000), isFalse);
      expect(showCacheStrip(usedBytes: 10, limitMb: 0), isFalse);
      expect(showCacheStrip(usedBytes: 0, limitMb: 1000), isTrue);
    });
  });

  group('NocturnalHorizonArc', () {
    testWidgets('reads the overnight window and tracks waiting in words', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrap(
          const NocturnalHorizonArc(
            nightFrom: 1,
            nightTo: 6,
            queuedCount: 12,
            size: 78,
          ),
        ),
      );
      expect(
        _value(tester, 'Overnight fetch'),
        'Between 1 am and 6 am, 12 tracks waiting',
      );
      await tester.pumpWidget(
        _wrap(
          const NocturnalHorizonArc(
            nightFrom: 23,
            nightTo: 0,
            queuedCount: 1,
            size: 78,
          ),
        ),
      );
      expect(
        _value(tester, 'Overnight fetch'),
        'Between 11 pm and 12 am, 1 track waiting',
      );
      handle.dispose();
    });
  });

  group('SoundTrace in Recognize', () {
    Future<void> pump(WidgetTester tester, RecognizePhase phase) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox()); // a fresh scope per phase
      await tester.pumpWidget(
        ProviderScope(
          overrides: [recognizeProvider.overrideWith(() => _Fixed(phase))],
          child: _wrap(
            Builder(builder: (context) => RecognizeSheet(hostContext: context)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('desktop: sonar while listening and identifying, words stay', (
      tester,
    ) async {
      await pump(tester, RecognizePhase.listening);
      expect(find.byType(SoundTrace), findsOneWidget);
      expect(
        tester.widget<SoundTrace>(find.byType(SoundTrace)).identifying,
        isFalse,
      );
      expect(find.text('Listening…'), findsOneWidget);
      await pump(tester, RecognizePhase.identifying);
      expect(
        tester.widget<SoundTrace>(find.byType(SoundTrace)).identifying,
        isTrue,
      );
      expect(find.text('Identifying…'), findsOneWidget);
      await pump(tester, RecognizePhase.notFound);
      expect(find.byType(SoundTrace), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('phone: the sound trace shows too, with the hint kept', (
      tester,
    ) async {
      PlatformUtils.debugDesktopOverride = false;
      await pump(tester, RecognizePhase.listening);
      expect(find.byType(SoundTrace), findsOneWidget);
      expect(find.text('Hold your phone near the music'), findsOneWidget);
      await pump(tester, RecognizePhase.identifying);
      expect(
        tester.widget<SoundTrace>(find.byType(SoundTrace)).identifying,
        isTrue,
      );
      expect(find.text('Identifying…'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('low-memory device: the ripple and the spinner as before', (
      tester,
    ) async {
      PlatformUtils.debugDesktopOverride = false;
      PlatformUtils.debugLowRamOverride = true;
      addTearDown(() => PlatformUtils.debugLowRamOverride = null);
      await pump(tester, RecognizePhase.listening);
      expect(find.byType(SoundTrace), findsNothing);
      expect(find.text('Hold your phone near the music'), findsOneWidget);
      await pump(tester, RecognizePhase.identifying);
      expect(find.byType(SoundTrace), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('OpticalSieveField summary', () {
    test(
      'says the rules and the real match count, or nothing without data',
      () {
        expect(
          sieveSummary(rules: 3, matchAll: true, matched: 120, total: 2400),
          '3 rules, all must match, 120 of 2400 songs',
        );
        expect(
          sieveSummary(rules: 1, matchAll: false, matched: 5, total: 10),
          '1 rule, any can match, 5 of 10 songs',
        );
      },
    );
  });
}
