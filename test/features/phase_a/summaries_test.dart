// Desktop Phase A: Status keeps its summary line with the latest latency in
// words (no oscilloscope), Trending keeps the chart's movement behind one
// collapsed line, and neither changes on the phone.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/focus/navi_focus.dart' show NaviPressable;
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/database/app_database.dart';
import 'package:navivibe/features/status/logic/status_model.dart';
import 'package:navivibe/features/status/logic/status_providers.dart';
import 'package:navivibe/features/status/ui/status_screen.dart';
import 'package:navivibe/features/trending/data/trending_models.dart';
import 'package:navivibe/features/trending/logic/trending_providers.dart';
import 'package:navivibe/features/trending/ui/trending_screen.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/latency_oscilloscope.dart';
import 'package:navivibe/widgets/instruments/ridge_seismograph.dart';

import '../../helpers/test_utils.dart';
import '../../widgets/mini_player_fakes.dart' show FakePlayer, FakeSettings;

final _charts = TrendingCharts.fromJson({
  'charts': [
    {
      'key': 'tamil',
      'title': 'Tamil',
      'source': 'Test chart',
      'entries': [
        // Week-on-week movement: songs 1-3 climbed, 4-5 fell, 6 is new, the rest held.
        for (var i = 1; i <= 12; i++)
          {
            'rank': i,
            'title': 'Song $i',
            'artist': 'Artist $i',
            'song_id': 'nd$i',
            'status': 'available',
            'movement': i <= 3 ? 'up' : i <= 5 ? 'down' : i == 6 ? 'new' : 'same',
            'change': i <= 5 ? 2 : 0,
          },
      ],
    },
  ],
});

class _Subsonic extends Fake implements SubsonicService {
  @override
  Future<List<Song>> getSongs(List<String> ids) async => [for (final id in ids) makeSong(id: id)];
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

void main() {
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  group('Status summary', () {
    Future<void> pumpStatus(WidgetTester tester, {required bool desktop, required Size size}) async {
      PlatformUtils.debugDesktopOverride = desktop;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          statusAppVersionProvider.overrideWith((ref) async => '1.2.3 (45)'),
          statusClockProvider.overrideWithValue(() => DateTime.utc(2026, 1, 1, 12)),
          statusProbesProvider.overrideWithValue({
            for (final id in StatusIds.titles.keys)
              id: () async => id == StatusIds.fetcher
                  ? const ProbeResult(HealthLevel.down, 'Can’t reach the server')
                  : const ProbeResult(HealthLevel.ok, 'ok'),
          }),
        ],
        child: MaterialApp(home: ThemeTokens(tokens: AppThemeTokens.fallback, child: const StatusScreen())),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('desktop: latency is a line of text, the rows and actions fit a 1000 px tall window', (tester) async {
      await pumpStatus(tester, desktop: true, size: const Size(1280, 1000));
      expect(find.textContaining('Current latency'), findsOneWidget);
      expect(find.byType(LatencyOscilloscope), findsNothing);
      for (final key in ['retry-navidrome', 'retry-fetcher', 'refresh-all', 'copy-diagnostics']) {
        final box = tester.getRect(find.byKey(ValueKey(key)));
        expect(box.bottom, lessThanOrEqualTo(1000), reason: '$key is above the fold');
      }
    });

    testWidgets('phone: no summary line and no oscilloscope', (tester) async {
      await pumpStatus(tester, desktop: false, size: const Size(420, 3000));
      expect(find.textContaining('Current latency'), findsNothing);
      expect(find.byType(LatencyOscilloscope), findsNothing);
    });
  });

  group('Trending chart shape', () {
    Future<void> pumpTrending(WidgetTester tester, {required bool desktop, required Size size, TrendingCharts? charts}) async {
      PlatformUtils.debugDesktopOverride = desktop;
      final dir = Directory.systemTemp.createTempSync('hive_phase_a_trending');
      await tester.runAsync(() async {
        Hive.init(dir.path);
        HiveBoxes.prefs = await Hive.openBox('prefs');
        HiveBoxes.auth = await Hive.openBox('auth');
        HiveBoxes.session = await Hive.openBox('session');
        HiveBoxes.audio = await Hive.openBox('audio');
      });
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          trendingChartsProvider.overrideWith((ref) async => charts ?? _charts),
          appDatabaseProvider.overrideWithValue(db),
          subsonicServiceProvider.overrideWithValue(_Subsonic()),
          playerProvider.overrideWith((ref) => FakePlayer(false)),
          settingsProvider.overrideWith((ref) => FakeSettings()),
        ],
        child: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: const MaterialApp(home: Scaffold(body: TrendingScreen())),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('desktop: one collapsed line until opened, rows visible in a 1000 px tall window', (tester) async {
      await pumpTrending(tester, desktop: true, size: const Size(1280, 1000));
      expect(find.text('Chart movement · 3 up, 2 down, 1 new or back, 6 same'), findsOneWidget);
      expect(find.byType(RidgeSeismograph), findsNothing);
      expect(tester.getRect(find.text('Song 1')).bottom, lessThanOrEqualTo(1000));
      await tester.tap(find.text('Chart movement · 3 up, 2 down, 1 new or back, 6 same'));
      await tester.pumpAndSettle();
      expect(find.byType(RidgeSeismograph), findsOneWidget);
    });

    testWidgets('desktop: no line when the chart gives no movement', (tester) async {
      final still = TrendingCharts.fromJson({
        'charts': [
          {
            'key': 'tamil',
            'title': 'Tamil',
            'source': 'Test chart',
            'entries': [
              for (var i = 1; i <= 12; i++) {'rank': i, 'title': 'Song $i', 'artist': 'Artist $i', 'song_id': 'nd$i', 'status': 'available'},
            ],
          },
        ],
      });
      await pumpTrending(tester, desktop: true, size: const Size(1280, 1000), charts: still);
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.textContaining('Chart movement'), findsNothing);
      expect(find.byType(RidgeSeismograph), findsNothing);
    });

    testWidgets('phone: the line opens with the ridge showing, a finger-sized target folds it', (tester) async {
      await pumpTrending(tester, desktop: false, size: const Size(390, 2400));
      final line = find.text('Chart movement · 3 up, 2 down, 1 new or back, 6 same');
      expect(line, findsOneWidget);
      expect(find.byType(RidgeSeismograph), findsOneWidget);
      final target = find.ancestor(of: line, matching: find.byType(NaviPressable)).first;
      expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.byType(RidgeSeismograph), findsNothing);
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.byType(RidgeSeismograph), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
