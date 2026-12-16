import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/peak_moments/logic/best_moments.dart';
import 'package:navivibe/features/peak_moments/logic/hotspots.dart';
import 'package:navivibe/features/peak_moments/ui/best_moments_screen.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';

class _FakeSubsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

BestMoments _best() => BestMoments(
      hotspots: [
        Hotspot(songId: 's0', startMs: 100000, count: 3, lastAtMs: 9),
        Hotspot(songId: 's1', startMs: 62000, count: 2, lastAtMs: 8),
      ],
      days: [
        PeakDay(day: DateTime(2026, 11, 8), plays: 41, seconds: 9400),
        PeakDay(day: DateTime(2026, 10, 25), plays: 33, seconds: 7300),
      ],
      sessions: [PeakSession(start: DateTime(2026, 11, 8, 21), songs: 28, seconds: 6900)],
    );

Widget _app() => ProviderScope(
      overrides: [
        bestMomentsProvider.overrideWith((ref) async => _best()),
        allSongsProvider.overrideWith((ref) async => [
              for (var i = 0; i < 2; i++)
                Song(id: 's$i', title: 'Song $i', artist: 'Artist', album: 'Album', coverArt: '', duration: 240, track: i + 1, year: 2024),
            ]),
        subsonicServiceProvider.overrideWithValue(_FakeSubsonic()),
      ],
      child: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: MaterialApp(
          theme: AppTheme.build(AppThemeTokens.fallback),
          home: Scaffold(body: BestMomentsScreen(now: DateTime(2026, 11, 22))),
        ),
      ),
    );

void _size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('hive_best_layout');
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    Hive.init(dir.path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });
  tearDownAll(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  testWidgets('a wide desktop window puts busiest days and sessions beside the replayed parts', (tester) async {
    PlatformUtils.debugDesktopOverride = true;
    _size(tester, const Size(1400, 900));
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    final replayed = tester.getTopLeft(find.text('Replayed Most'));
    final days = tester.getTopLeft(find.text('Busiest Days'));
    final sessions = tester.getTopLeft(find.text('Longest Sessions'));
    expect(days.dx, greaterThan(1400 / 2 - 1));
    expect(days.dy, closeTo(replayed.dy, 1), reason: 'the two columns start together');
    expect(sessions.dx, days.dx, reason: 'sessions follow days in the right column');
    expect(sessions.dy, greaterThan(days.dy));
  });

  testWidgets('a phone keeps one column, in the same order', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    _size(tester, const Size(390, 2000));
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    final replayed = tester.getTopLeft(find.text('Replayed Most'));
    final days = tester.getTopLeft(find.text('Busiest Days'));
    expect(days.dx, replayed.dx);
    expect(days.dy, greaterThan(tester.getTopLeft(find.text('Song 1')).dy));
  });
}
