/// Phone screenshots (390x844 @2x) of the screens whose instruments were
/// resized or moved, for a before/after comparison by eye. Not goldens:
/// nothing is compared. Runs only when INSTRUMENT_SHOTS_DIR names a folder:
///
///   INSTRUMENT_SHOTS_DIR=/tmp/shots flutter test test/goldens/instrument_shots_test.dart
@Tags(['golden'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/data/models/contribution_graph_response.dart';
import 'package:navivibe/features/ai_shuffle/data/models/listening_stats_response.dart';
import 'package:navivibe/features/ai_shuffle/logic/shuffle_providers.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_math.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_studio.dart';
import 'package:navivibe/features/equalizer/data/eq_engine.dart';
import 'package:navivibe/features/equalizer/logic/equalizer_service.dart';
import 'package:navivibe/features/equalizer/ui/equalizer_screen.dart';
import 'package:navivibe/features/exportify_import/data/exportify_api.dart';
import 'package:navivibe/features/exportify_import/data/exportify_models.dart';
import 'package:navivibe/features/exportify_import/logic/exportify_providers.dart';
import 'package:navivibe/features/exportify_import/ui/exportify_result_screen.dart';
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/social_providers.dart';
import 'package:navivibe/features/social/ui/blend_screens.dart';
import 'package:navivibe/features/status/logic/status_model.dart';
import 'package:navivibe/features/status/logic/status_providers.dart';
import 'package:navivibe/features/status/ui/status_screen.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/player/now_playing_style.dart';
import 'package:navivibe/player/queue_pane.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/settings_folders.dart';
import 'package:navivibe/screens/settings_screen.dart';
import 'package:navivibe/screens/stats/stats_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/format.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/isobar_wind_field.dart';
import 'package:navivibe/widgets/instruments/optical_sieve_field.dart';
import 'package:navivibe/widgets/instruments/phase_bridge_ribbon.dart';
import 'package:navivibe/widgets/ui/large_title_page.dart';

import 'golden_fonts.dart';

final _dir = Platform.environment['INSTRUMENT_SHOTS_DIR'];
const _phone = Size(390, 844);
const _dpr = 2.0;
final _key = GlobalKey();

class _Engine extends EqEngine {
  @override
  Future<void> apply(List<double>? gains) async {}
}

class _Settings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _Settings() : super(const SettingsState(serverUrl: 'https://x', username: 'u', password: 'p', crossfadeSeconds: 3));
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

Song _song(String id, String title, String artist, String composer) =>
    Song(id: id, title: title, artist: artist, composer: composer, album: 'Album', coverArt: '', duration: 240, track: 1, year: 2024);

final _queue = [
  _song('k', 'Kannukulla', 'Sai Abhyankkar • Adesh Krishna', 'Sai Abhyankkar'),
  _song('l', 'Loser', 'Tame Impala • Kevin Parker', 'Kevin Parker'),
  _song('v', 'Vaa Vasuki', 'D. Imman • Shivam Mahadevan', 'D. Imman'),
  _song('a', 'Aeroplane (From "Scene")', 'Sushin Shyam • Gana Bala • Vinayak Sasikumar', 'Sushin Shyam'),
  _song('h', 'Hangova (From "DC")', 'Anirudh Ravichander • Heisenberg', ''),
  for (var i = 0; i < 11; i++) _song('x$i', 'Song $i', 'Artist $i', ''),
];

class _Player extends StateNotifier<PlayerState> implements PlayerNotifier {
  _Player()
      : super(PlayerState(
          queue: _queue,
          currentIndex: 0,
          isPlaying: false,
          shuffleMode: true,
          autoplayMode: false,
          repeatMode: LoopMode.off,
          starredIds: const [],
          history: const [],
        ));
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

class _Subsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

TastePoint _point(int i) => TastePoint(
      id: 'p$i',
      title: 'Song $i',
      artist: 'Artist',
      score: .9 - i * .04,
      energy: .15 + (i * .37) % .8,
      valence: .1 + (i * .53) % .85,
      dance: .5,
    );

Future<void> _save(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 600));
  final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final ui.Image img = await boundary.toImage(pixelRatio: _dpr);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _pump(WidgetTester tester, Widget home, {List<Override> overrides = const []}) async {
  tester.view.physicalSize = _phone * _dpr;
  tester.view.devicePixelRatio = _dpr;
  addTearDown(tester.view.reset);
  final tokens = AppThemeTokens.fallback;
  await tester.pumpWidget(ProviderScope(
    retry: (_, _) => null,
    overrides: overrides,
    child: RepaintBoundary(
      key: _key,
      child: ThemeTokens(
        tokens: tokens,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(tokens),
          home: home,
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  late Directory hive;
  setUpAll(() async {
    await loadGoldenFonts();
    hive = Directory.systemTemp.createTempSync('shots_hive');
    Hive.init(hive.path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });
  tearDownAll(() {
    try {
      hive.deleteSync(recursive: true);
    } catch (_) {}
  });
  setUp(() => PlatformUtils.debugDesktopOverride = false);
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  final skip = _dir == null ? 'set INSTRUMENT_SHOTS_DIR to take the screenshots' : null;

  testWidgets('settings playback', skip: skip != null, (tester) async {
    await _pump(tester, const SettingsScreen(folder: SettingsFolder.playback), overrides: [
      settingsProvider.overrideWith((ref) => _Settings()),
    ]);
    await _save(tester, 'settings_playback');
  });

  testWidgets('equalizer, off and flat', skip: skip != null, (tester) async {
    final store = <String, Object?>{};
    final eq = EqualizerService(_Engine(), read: (k) => store[k], write: (k, v) async => store[k] = v)..load();
    await _pump(tester, LargeTitlePage(title: 'Equalizer', slivers: [SliverToBoxAdapter(child: EqualizerPanel(equalizer: eq))]));
    await _save(tester, 'equalizer');
  });

  testWidgets('import result', skip: skip != null, (tester) async {
    final summary = ExportifySummary.fromJson({
      'id': 7, 'name': 'Kadhoollll', 'rows': 350, 'unique': 347, 'duplicates': 3, 'skipped_rows': 0,
      'no_isrc': 1, 'maybe_owned': 0, 'playlist_id': 'pl1',
      'states': {'owned': 337, 'wishlist': 10}, 'owned': 337, 'wishlist': 10, 'wishlist_gb': 0.7, 'free_gb': 177,
      'plan': {'status': 'idle', 'priority': 'popularity', 'min_popularity': 0, 'per_night': 100, 'disk_floor_gb': 40.0, 'night_only': true, 'note': null},
    });
    await _pump(tester, ExportifyResultScreen(initial: summary), overrides: [
      exportifyApiProvider.overrideWithValue(ExportifyApi(Dio(BaseOptions(baseUrl: 'https://127.0.0.1:1')))),
    ]);
    await _save(tester, 'import_result');
  });

  testWidgets('smart shuffle, why these songs', skip: skip != null, (tester) async {
    await _pump(
      tester,
      Scaffold(
        body: ListView(children: [
          for (var i = 0; i < 3; i++) ListTile(title: Text('Song $i'), subtitle: const Text('Artist')),
          TasteStudio(
            points: [for (var i = 0; i < 15; i++) _point(i)],
            dial: null,
            onDial: (_) {},
            onResetDial: () {},
            onPlaySong: (_) {},
          ),
        ]),
      ),
    );
    await _save(tester, 'smart_shuffle');
  });

  testWidgets('stats, Monday morning', skip: skip != null, (tester) async {
    final now = DateTime.now();
    final days = [
      for (var ago = 20; ago >= 0; ago--)
        ContributionDay(date: isoDate(DateTime(now.year, now.month, now.day - ago)), count: ago == 0 ? 0 : (ago % 4 == 0 ? 4 : 30 + ago)),
    ];
    await _pump(tester, const StatsScreen(), overrides: [
      listeningStatsProvider.overrideWith((ref, period) async =>
          ListeningStatsResponse.fromJson({'total_plays': 0, 'total_minutes': 0, 'streak_days': 1})),
      contributionGraphProvider.overrideWith((ref) async => ContributionGraphResponse(days: days)),
      modelStatusProvider.overrideWith((ref) => Future.error('none')),
      artistCoverUrlProvider.overrideWith((ref, name) async => null),
    ]);
    await _save(tester, 'stats');
  });

  testWidgets('connection and status, first open', skip: skip != null, (tester) async {
    ProbeResult ok(String d, int ms) => ProbeResult(HealthLevel.ok, d, latency: Duration(milliseconds: ms));
    await _pump(tester, const StatusScreen(), overrides: [
      statusAppVersionProvider.overrideWith((ref) async => '2.0.0 (2303)'),
      statusProbesProvider.overrideWithValue({
        StatusIds.navidrome: () async => ok('120 ms · music.example.com', 120),
        StatusIds.shuffle: () async => ok('180 ms', 180),
        StatusIds.fetcher: () async => ok('262 ms · 0 queued', 262),
        StatusIds.downloads: () async => const ProbeResult(HealthLevel.ok, '0 queued · idle'),
      }),
    ]);
    await tester.pump(const Duration(seconds: 2));
    await _save(tester, 'status');
  });

  testWidgets('now playing queue', skip: skip != null, (tester) async {
    await _pump(
      tester,
      const Scaffold(
        backgroundColor: Color(0xFF2A1A16),
        body: QueuePane(style: NowPlayingStyle.onArtwork, showCurrent: false),
      ),
      overrides: [
        playerProvider.overrideWith((ref) => _Player()),
        settingsProvider.overrideWith((ref) => _Settings()),
        subsonicServiceProvider.overrideWithValue(_Subsonic()),
      ],
    );
    await _save(tester, 'queue');
  });

  testWidgets('instrument marks side by side', skip: skip != null, (tester) async {
    await _pump(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Flow'),
            const SizedBox(height: 8),
            const IsobarWindField(familiarShare: .5, freshShare: .5, exploreShare: 0, height: 84),
            const SizedBox(height: 24),
            const Text('Crossfade 3 s'),
            PhaseBridgeRibbon.crossfade(seconds: 3, height: 48, onChanged: (_) {}),
            const SizedBox(height: 16),
            const Text('Crossfade off'),
            PhaseBridgeRibbon.crossfade(seconds: 0, height: 48, onChanged: (_) {}),
            const SizedBox(height: 24),
            const Text('Import match'),
            const SizedBox(height: 8),
            const MatchSieve(matched: 337, total: 347, found: 'already in your library', label: 'Songs found', height: 40),
          ]),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await _save(tester, 'instrument_marks');
  });

  group('blend page', () {
    const songs = [
      ('k', 'Kannukulla', 'both'),
      ('l', 'Loser', 'u'),
      ('v', 'Vaa Vasuki', 'Bob'),
      ('a', 'Aeroplane (From "Scene")', 'both'),
      ('m', 'Matargashti', 'Bob'),
      ('n', 'New Person, Same Old Mistakes', 'u'),
      ('o', 'Oorum Blood', 'both'),
      ('p', 'Pasoori', 'Bob'),
    ];
    final blend = Blend(id: 'b1', withUser: 'Bob', status: 'active', matchPct: 72, refreshedOn: 'Monday', songs: [
      for (final s in songs) BlendSong(songId: s.$1, title: s.$2, from: s.$3),
    ]);
    final byId = {for (final s in songs) s.$1: _song(s.$1, s.$2, 'Artist ${s.$1.toUpperCase()}', '')};
    List<Override> overrides() => [
          settingsProvider.overrideWith((ref) => _Settings()),
          subsonicServiceProvider.overrideWithValue(_Subsonic()),
          blendDetailProvider.overrideWith((ref, id) async => blend),
          socialSongsProvider.overrideWith((ref, ids) async => byId),
        ];

    testWidgets('blend page, every song', skip: skip != null, (tester) async {
      await _pump(tester, const BlendScreen(id: 'b1'), overrides: overrides());
      await _save(tester, 'blend_page');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('blend page, only Bob\'s side', skip: skip != null, (tester) async {
      await _pump(tester, const BlendScreen(id: 'b1'), overrides: overrides());
      await tester.tap(find.byKey(const ValueKey('blend-side-theirs')));
      // Let the button's press fade finish before the picture.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await _save(tester, 'blend_page_bob_side');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
