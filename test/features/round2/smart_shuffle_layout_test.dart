// Smart Shuffle layout: on a wide desktop window the page uses two columns
// (songs on the left, Describe and the brain on the right); everywhere else
// it is one column with the songs above the brain.
import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/database/app_database.dart';
import 'package:navivibe/features/ai_shuffle/data/models/health_response.dart';
import 'package:navivibe/features/ai_shuffle/data/models/predict_response.dart';
import 'package:navivibe/features/ai_shuffle/data/models/recommended_song.dart';
import 'package:navivibe/features/ai_shuffle/data/repositories/shuffle_repository.dart';
import 'package:navivibe/features/ai_shuffle/logic/shuffle_providers.dart';
import 'package:navivibe/features/ai_shuffle/ui/ai_shuffle_screen.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/describe_mix_field.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_studio.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/utils/platform_utils.dart';

class _FakeRepo extends Fake implements ShuffleRepository {}

class _FakePredict extends PredictQueueNotifier {
  _FakePredict(PredictQueueState initial) : super(_FakeRepo()) {
    state = initial;
  }

  void replaceSongs(List<RecommendedSong> songs) => state = PredictQueueState(status: PredictStatus.loaded, songs: songs, context: _context);

  @override
  Future<void> fetchPredict({required PredictMode mode}) async {}
}

Song _song(int i) => Song(
      id: 's$i',
      title: 'Song $i',
      artist: 'Artist $i',
      album: 'Album $i',
      genre: 'Film',
      composer: 'Artist $i',
      coverArt: '',
      duration: 200 + i * 13,
      track: i + 1,
      year: 2008,
    );

RecommendedSong _rec(int i) => RecommendedSong(
      rank: i + 1,
      title: 'Song $i',
      filePath: 'p/$i.mp3',
      genreBucket: 'Film',
      composer: 'Artist $i',
      audio: AudioFeatures(energy: .15 + i * .15, valence: .2 + (i * .37) % .7, acousticness: .3, danceability: .3 + i * .1),
      scores: SongScores(contextHistory: .9, audioFit: .8, composerLoyalty: .7, finalScore: .92 - i * .1),
      why: 'fits',
      artist: 'Artist $i',
      album: 'Album $i',
    );

const _context = PredictContext(
  bucket: 'late_morning__summer__cloudy',
  fallbackLevel: 0,
  nInProfile: 412,
  weatherMood: 'cloudy',
  temperatureC: 28.4,
  timestampIst: '2026-11-21T10:40:00+05:30',
);

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('hive_ss_layout');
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

  Future<void> pump(WidgetTester tester, Size size, {required bool desktop}) async {
    PlatformUtils.debugDesktopOverride = desktop;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final tokens = AppThemeTokens.fallback;
    await tester.pumpWidget(ProviderScope(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        isOfflineProvider.overrideWithValue(false),
        serverHealthProvider.overrideWith((ref) => Completer<HealthResponse>().future),
        predictQueueProvider.overrideWith((ref) => _FakePredict(PredictQueueState(
              status: PredictStatus.loaded,
              songs: [for (var i = 0; i < 6; i++) _rec(i)],
              context: _context,
            ))),
        allSongsProvider.overrideWith((ref) async => [for (var i = 0; i < 6; i++) _song(i)]),
      ],
      child: ThemeTokens(
        tokens: tokens,
        child: MaterialApp(
          theme: AppTheme.build(tokens),
          home: Scaffold(backgroundColor: tokens.bgBase, body: const AiShuffleScreen()),
        ),
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  for (final desktop in [true, false]) {
    testWidgets('mood shortcuts, drag and reset change the actual mix (desktop=$desktop)', (tester) async {
      await pump(tester, desktop ? const Size(1600, 1200) : const Size(390, 2600), desktop: desktop);
      await tester.tap(find.text('Joyful'));
      await tester.pumpAndSettle();
      expect(find.text('Song 0'), findsNothing);
      expect(find.text('Song 3'), findsWidgets);
      expect(find.text('Song 5'), findsWidgets);
      expect(find.text('2 of 6 songs'), findsOneWidget);
      final field = tester.getRect(find.byKey(const ValueKey('mood-field')));
      final drag = await tester.startGesture(field.center);
      await drag.moveBy(const Offset(-30, 20));
      await drag.moveTo(field.bottomLeft + const Offset(15, -15));
      await tester.pump();
      expect(find.text('1 of 6 songs'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.text('Song 0'), findsWidgets);
      expect(find.text('Song 5'), findsNothing);
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        expect(find.text('Song $i'), findsWidgets);
      }
    });
  }

  testWidgets('a sparse refresh never drops the selected filter', (tester) async {
    await pump(tester, const Size(1600, 1200), desktop: true);
    await tester.tap(find.text('Joyful'));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(AiShuffleScreen)));
    final predict = container.read(predictQueueProvider.notifier) as _FakePredict;
    predict.replaceSongs([_rec(0)]);
    await tester.pumpAndSettle();
    expect(find.text('Song 0'), findsNothing);
    expect(find.text('0 of 1 songs'), findsOneWidget);
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(find.text('Song 0'), findsWidgets);
  });

  testWidgets('wide desktop: songs on the left, Describe and the brain on the right, all in the first screen', (tester) async {
    await pump(tester, const Size(1600, 1000), desktop: true);
    final song = tester.getRect(find.text('Song 0').first);
    final brain = tester.getRect(find.byType(TasteStudio));
    final describe = tester.getRect(find.byType(DescribeMixField));
    expect(brain.left, greaterThan(song.right), reason: 'the brain sits in a column beside the songs');
    expect(describe.left, greaterThan(song.right));
    expect(song.bottom, lessThan(1000), reason: 'the first song is in the first screen');
    expect(brain.top, lessThan(1000), reason: 'the brain is in the first screen');
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow desktop: one column, songs above the brain', (tester) async {
    await pump(tester, const Size(1000, 3000), desktop: true);
    final song = tester.getRect(find.text('Song 5').first);
    final brain = tester.getRect(find.byType(TasteStudio));
    expect(brain.top, greaterThan(song.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: songs above the brain, which stays inline at the bottom', (tester) async {
    await pump(tester, const Size(390, 3000), desktop: false);
    final song = tester.getRect(find.text('Song 5').first);
    final brain = tester.getRect(find.byType(TasteStudio));
    expect(brain.top, greaterThan(song.bottom));
    expect(tester.takeException(), isNull);
  });
}
