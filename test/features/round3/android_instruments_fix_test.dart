// The five instruments that were missing on an Android phone: the Jam sync
// ring in the phone room, the strata day picker on Stats and History, the
// match sieve on imports and the Data Queue, the quiet-hours arc and the
// Trending ridge cursor. Each shows real data only, keeps its reading in
// words and its keyboard/D-pad control, and hides on a low-memory device.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/data/models/contribution_graph_response.dart';
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/jam_controller.dart';
import 'package:navivibe/features/social/logic/jam_hints.dart';
import 'package:navivibe/features/social/logic/social_providers.dart';
import 'package:navivibe/features/social/ui/jam/jam_room.dart';
import 'package:navivibe/features/social/ui/jam/jam_tab.dart';
import 'package:navivibe/features/social/ui/social_settings_section.dart';
import 'package:navivibe/features/trending/data/trending_models.dart';
import 'package:navivibe/features/trending/ui/trending_screen.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/stats/stats_screen.dart' show strataWindow;
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/buffer_instruments.dart';
import 'package:navivibe/widgets/instruments/optical_sieve_field.dart';
import 'package:navivibe/widgets/instruments/ridge_seismograph.dart';
import 'package:navivibe/widgets/instruments/strata_timeline.dart';
import 'package:navivibe/widgets/instruments/temporal_instruments.dart';

import '../../goldens/golden_fonts.dart';

Widget _wrap(Widget child) => MaterialApp(
      theme: ThemeData.dark(),
      home: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: Scaffold(body: Center(child: SizedBox(width: 360, child: child))),
      ),
    );

String? _value(WidgetTester tester, String label) => tester.getSemantics(find.bySemanticsLabel(label)).value;

Future<void> _phone(WidgetTester tester, {double height = 844}) async {
  PlatformUtils.debugDesktopOverride = false;
  tester.view.physicalSize = Size(390, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

// ── Jam fakes ───────────────────────────────────────────────────────────────

class _FakeSettings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _FakeSettings() : super(const SettingsState(serverUrl: 'https://music.example', username: 'maya', password: 'p'));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeSubsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

class _FakeJam extends JamController {
  final JamUiState initial;
  _FakeJam(this.initial);
  @override
  JamUiState build() => initial;
  @override
  Future<void> restore() async {}
}

class _MemHints implements HintStore {
  final _seen = <String>{};
  @override
  bool seen(String key) => _seen.contains(key);
  @override
  void markSeen(String key) => _seen.add(key);
}

class _FakeSocial extends SocialSettingsNotifier {
  @override
  Future<SocialSettings> build() async => const SocialSettings(enabled: true);
}

JamState _jam({required bool host}) => JamState.fromJson({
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
        {'id': 1, 'song_id': 's1', 'title': 'Thaniye', 'artist': 'Anirudh', 'added_by': 'Arjun', 'duration_s': 200},
      ],
      'index': 0,
      'playing': true,
      'position_ms': 1000,
      'server_ms': 1000000,
    });

Widget _jamApp(JamUiState state) => ProviderScope(
      overrides: [
        hintStoreProvider.overrideWithValue(_MemHints()),
        settingsProvider.overrideWith((ref) => _FakeSettings()),
        subsonicServiceProvider.overrideWithValue(_FakeSubsonic()),
        jamControllerProvider.overrideWith(() => _FakeJam(state)),
        socialSettingsProvider.overrideWith(_FakeSocial.new),
      ],
      child: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: MaterialApp(theme: AppTheme.build(AppThemeTokens.fallback), home: const JamTabScreen()),
      ),
    );

ChartEntry _entry(int rank, String title, ChartMovement? m, {int change = 0}) =>
    ChartEntry(rank: rank, title: title, artist: 'A', movement: m, change: change);

void main() {
  // Real font widths, so the phone room lays out as it does on a phone.
  setUpAll(loadGoldenFonts);
  setUp(() {
    PlatformUtils.debugDesktopOverride = true;
    PlatformUtils.debugTvOverride = false;
    PlatformUtils.debugLowRamOverride = null;
  });
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PlatformUtils.debugTvOverride = null;
    PlatformUtils.debugLowRamOverride = null;
  });

  group('Jam sync ring in the phone room', () {
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    testWidgets('a guest in a playing room sees the ring and the drift beside the sync pill', (tester) async {
      await _phone(tester, height: 1400);
      await tester.pumpWidget(_jamApp(JamUiState(jam: _jam(host: false), driftMs: 220)));
      await settle(tester);
      expect(find.byType(SyncLine), findsOneWidget);
      expect(find.byType(VernierSyncRing), findsOneWidget);
      expect(find.text('220 ms'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the host gets the plain pill', (tester) async {
      await _phone(tester, height: 1400);
      await tester.pumpWidget(_jamApp(JamUiState(jam: _jam(host: true), driftMs: 220)));
      await settle(tester);
      expect(find.byType(SyncPill), findsOneWidget);
      expect(find.byType(VernierSyncRing), findsNothing);
    });
  });

  group('Quiet hours arc', () {
    test('reads the window in words', () {
      expect(quietHoursSentence(22 * 60, 7 * 60), 'Alerts stay quiet from 10 pm to 7 am.');
      expect(quietHoursSentence(0, 9 * 60), 'Alerts stay quiet from midnight to 9 am.');
      expect(quietHoursSentence(23 * 60 + 30, 8 * 60), 'Alerts stay quiet from 11:30 pm to 8 am.');
    });

    testWidgets('a phone shows the arc with the window beside it, read as quiet hours', (tester) async {
      await _phone(tester);
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(const QuietHoursArc(fromMin: 22 * 60, toMin: 7 * 60)));
      await tester.pump();
      expect(find.byType(NocturnalHorizonArc), findsOneWidget);
      expect(find.text('Alerts stay quiet from 10 pm to 7 am.'), findsOneWidget);
      expect(_value(tester, 'Quiet hours'), 'Alerts stay quiet from 10 pm to 7 am.');
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testWidgets('a low-memory device shows nothing', (tester) async {
      PlatformUtils.debugLowRamOverride = true;
      await tester.pumpWidget(_wrap(const QuietHoursArc(fromMin: 22 * 60, toMin: 7 * 60)));
      expect(find.byType(NocturnalHorizonArc), findsNothing);
    });

    testWidgets('the overnight arc keeps its own reading', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(const NocturnalHorizonArc(nightFrom: 1, nightTo: 6, queuedCount: 3)));
      expect(_value(tester, 'Overnight fetch'), 'Between 1 am and 6 am, 3 tracks waiting');
      handle.dispose();
    });
  });

  group('Match sieve on imports and the Data Queue', () {
    test('reads the real counts', () {
      expect(matchSieveSummary(matched: 1200, total: 4000, found: 'found in your library'),
          '1,200 of 4,000 songs found in your library');
      expect(matchSieveSummary(matched: 1, total: 1, found: 'matched on Spotify'), '1 of 1 song matched on Spotify');
    });

    testWidgets('a phone shows it with its reading; no songs or low memory hides it', (tester) async {
      await _phone(tester);
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(const MatchSieve(matched: 30, total: 40, found: 'matched on Spotify', label: 'Batch match')));
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('Songs found|Batch match')), findsOneWidget);
      expect(_value(tester, 'Batch match'), '30 of 40 songs matched on Spotify');
      await tester.pumpWidget(_wrap(const MatchSieve(matched: 0, total: 0, found: 'x', label: 'Batch match')));
      expect(find.bySemanticsLabel(RegExp('Songs found|Batch match')), findsNothing);
      PlatformUtils.debugLowRamOverride = true;
      await tester.pumpWidget(_wrap(const MatchSieve(matched: 3, total: 4, found: 'x', label: 'Batch match')));
      expect(find.bySemanticsLabel(RegExp('Songs found|Batch match')), findsNothing);
      handle.dispose();
    });
  });

  group('Strata day picker on Stats and History', () {
    test('Stats takes the period window from the graph, oldest first, and hides with no plays', () {
      final now = DateTime(2026, 12, 20, 12);
      final days = [
        for (var i = 10; i >= 0; i--)
          ContributionDay(date: DateTime(2026, 12, 20 - i).toIso8601String().substring(0, 10), count: i == 0 ? 5 : i),
      ];
      final w = strataWindow(days, 7, now);
      expect(w, hasLength(7));
      expect(w.last, ('Today', 5));
      expect(w[w.length - 2], ('Yesterday', 1));
      expect(strataWindow([const ContributionDay(date: '2026-12-19', count: 0)], 7, now), isEmpty);
      expect(strataWindow([const ContributionDay(date: 'not a date', count: 4)], 7, now), isEmpty);
    });

    testWidgets('starts on the newest day, and a tap, drag or arrow key picks another, written as text', (tester) async {
      await _phone(tester);
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(const StrataDayPicker(days: ['Nov 3', 'Monday', 'Yesterday', 'Today'], counts: [2, 0, 7, 4])));
      await tester.pump();
      expect(find.text('Today · 4 plays'), findsOneWidget);
      expect(_value(tester, 'Plays by day'), 'Today · 4 plays');

      final box = tester.getRect(find.byType(StrataTimeline));
      await tester.tapAt(Offset(box.left + 4, box.center.dy - 10));
      await tester.pump();
      expect(find.text('Nov 3 · 2 plays'), findsOneWidget);

      // Keyboard: focus the picker, jump to the oldest day and step right.
      Focus.of(tester.element(find.byType(StrataTimeline))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(find.text('Nov 3 · 2 plays'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('Monday · 0 plays'), findsOneWidget);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testWidgets('no plays or low memory shows nothing', (tester) async {
      await tester.pumpWidget(_wrap(const StrataDayPicker(days: ['Today'], counts: [0])));
      expect(find.byType(StrataTimeline), findsNothing);
      PlatformUtils.debugLowRamOverride = true;
      await tester.pumpWidget(_wrap(const StrataDayPicker(days: ['Today'], counts: [3])));
      expect(find.byType(StrataTimeline), findsNothing);
    });
  });

  group('Trending ridge cursor', () {
    final entries = [
      _entry(1, 'Thaniye', ChartMovement.up, change: 2),
      _entry(2, 'Espresso', ChartMovement.isNew),
      _entry(3, 'Alone', ChartMovement.down, change: 1),
      _entry(4, 'Hangova', ChartMovement.same),
    ];

    test('reads the picked rank, song and movement', () {
      expect(chartRidgeLine(entries[0]), 'No. 1 · Thaniye · up 2');
      expect(chartRidgeLine(entries[1]), 'No. 2 · Espresso · new entry');
      expect(chartRidgeLine(entries[3]), 'No. 4 · Hangova · no change');
    });

    testWidgets('starts on No. 1; a tap or arrow key moves the cursor to that rank', (tester) async {
      await _phone(tester);
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(ChartMovementRidge(entries: entries, elevations: chartMovementRidge(entries)!)));
      await tester.pump();
      expect(find.text('No. 1 · Thaniye · up 2'), findsOneWidget);
      expect(tester.widget<RidgeSeismograph>(find.byType(RidgeSeismograph)).selectedIndex, 0);
      expect(_value(tester, 'Chart movement'), 'No. 1 · Thaniye · up 2');

      final box = tester.getRect(find.byType(RidgeSeismograph));
      await tester.tapAt(Offset(box.right - 4, box.center.dy));
      await tester.pump();
      expect(find.text('No. 4 · Hangova · no change'), findsOneWidget);
      expect(tester.widget<RidgeSeismograph>(find.byType(RidgeSeismograph)).selectedIndex, 3);

      Focus.of(tester.element(find.byType(RidgeSeismograph))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(find.text('No. 3 · Alone · down 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });
  });
}
