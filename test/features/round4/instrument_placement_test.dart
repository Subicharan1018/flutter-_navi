// Round 4: every instrument lives inside the card or row it explains, stays
// compact on a phone and only grows on desktop. Plus the defects found in the
// same review of the Android screenshots (Stats week, CRT on first open,
// queue header, credits, Smart Reshuffle glyph, stacked sheets).
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/data/models/contribution_graph_response.dart';
import 'package:navivibe/features/ai_shuffle/data/models/listening_stats_response.dart';
import 'package:navivibe/features/ai_shuffle/logic/shuffle_providers.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/energy_dial.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_math.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_studio.dart';
import 'package:navivibe/features/equalizer/data/eq_engine.dart';
import 'package:navivibe/features/equalizer/logic/equalizer_service.dart';
import 'package:navivibe/features/equalizer/ui/eq_curve.dart';
import 'package:navivibe/features/equalizer/ui/equalizer_screen.dart';
import 'package:navivibe/features/exportify_import/data/exportify_models.dart';
import 'package:navivibe/features/exportify_import/ui/exportify_result_screen.dart';
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/social_providers.dart';
import 'package:navivibe/features/social/ui/blend_screens.dart';
import 'package:navivibe/features/status/logic/status_model.dart';
import 'package:navivibe/features/status/logic/status_providers.dart';
import 'package:navivibe/features/status/ui/status_screen.dart';
import 'package:navivibe/models/composer.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/player/now_playing_style.dart';
import 'package:navivibe/player/playback_tuning_tiles.dart';
import 'package:navivibe/player/queue_pane.dart';
import 'package:navivibe/player/sleep_timer.dart';
import 'package:navivibe/providers/library_provider.dart' show artistCoverUrlProvider;
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/stats/stats_screen.dart';
import 'package:navivibe/screens/stats/widgets/summary_grid.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/format.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/art/generated_cover.dart';
import 'package:navivibe/widgets/art/navi_icons.dart';
import 'package:navivibe/widgets/instruments/chladni_plate.dart';
import 'package:navivibe/widgets/instruments/latency_oscilloscope.dart';
import 'package:navivibe/widgets/instruments/moire_blend_field.dart';
import 'package:navivibe/widgets/instruments/optical_sieve_field.dart';
import 'package:navivibe/widgets/instruments/phase_bridge_ribbon.dart';
import 'package:navivibe/widgets/instruments/strata_timeline.dart';
import 'package:navivibe/widgets/ui/grouped_list.dart';
import 'package:navivibe/widgets/ui/large_title_page.dart';

import 'package:navivibe/widgets/mini_player.dart';

import '../../widgets/mini_player_fakes.dart' show FakePlayer, FakeSettings, FakeSubsonic;

class _Engine extends EqEngine {
  @override
  Future<void> apply(List<double>? gains) async {}
}

class _Settings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _Settings() : super(const SettingsState(serverUrl: 'https://x', username: 'u', password: 'p', crossfadeSeconds: 3));
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

Song _song(String id, {String artist = 'Artist', String composer = ''}) =>
    Song(id: id, title: 'Title $id', artist: artist, composer: composer, album: 'Album', coverArt: '', duration: 200, track: 1, year: 2024);

class _Player extends StateNotifier<PlayerState> implements PlayerNotifier {
  _Player(List<Song> queue)
      : super(PlayerState(
          queue: queue,
          currentIndex: 0,
          isPlaying: true,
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

Widget _app(Widget child, {List<dynamic> overrides = const [], bool scroll = true}) => ProviderScope(
      overrides: [
        playerProvider.overrideWith((ref) => FakePlayer(true)),
        settingsProvider.overrideWith((ref) => _Settings()),
        ...overrides.cast(),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: Scaffold(body: scroll ? SingleChildScrollView(child: child) : child),
        ),
      ),
    );

Future<void> _phone(WidgetTester tester) async {
  PlatformUtils.debugDesktopOverride = false;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _desktop(WidgetTester tester) async {
  PlatformUtils.debugDesktopOverride = true;
  tester.view.physicalSize = const Size(1280, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PlatformUtils.debugTvOverride = null;
  });

  group('Crossfade ribbon', () {
    Widget tile() => GroupedSection(children: [CrossfadeInstrumentTile(row: const GroupedRow(title: 'Crossfade', value: '3 s'))]);

    testWidgets('phone: a slim ribbon inside the row, no second caption', (tester) async {
      await _phone(tester);
      await tester.pumpWidget(_app(tile()));
      expect(find.byType(PhaseBridgeRibbon), findsOneWidget);
      // One touch target tall (48), down from a 72 px block plus a caption.
      expect(tester.getSize(find.byType(PhaseBridgeRibbon)).height, lessThanOrEqualTo(48));
      expect(find.textContaining('Crossfade ·'), findsNothing);
      // Still reads its value to a screen reader.
      expect(find.bySemanticsLabel(RegExp('Crossfade')), findsWidgets);
    });

    testWidgets('desktop: keeps the full ribbon with its caption', (tester) async {
      await _desktop(tester);
      await tester.pumpWidget(_app(tile()));
      expect(find.text('Crossfade · 3 seconds'), findsOneWidget);
      expect(tester.getSize(find.byType(PhaseBridgeRibbon)).height, greaterThan(60));
    });
  });

  group('Equalizer plate', () {
    Future<void> pumpEq(WidgetTester tester) async {
      final store = <String, Object?>{};
      final eq = EqualizerService(_Engine(), read: (k) => store[k], write: (k, v) async => store[k] = v)..load();
      await tester.pumpWidget(_app(EqualizerPanel(equalizer: eq)));
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('phone: a plate big enough to read its pattern, beside its reading, above the curve', (tester) async {
      await _phone(tester);
      await pumpEq(tester);
      final plate = tester.getRect(find.byType(ChladniPlate));
      final curve = tester.getRect(find.byType(EqCurve));
      expect(plate.height, inInclusiveRange(100, 120));
      expect(plate.bottom, lessThanOrEqualTo(curve.top));
      expect(find.text('Equalizer off'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Smart Shuffle, Why These Songs', () {
    TastePoint p(int i) => TastePoint(id: 'p$i', title: 'T$i', artist: 'A', score: .9 - i * .05, energy: .1 + i * .08, valence: .5, dance: .5);
    Widget studio(List<TastePoint> points) => TasteStudio(
          points: points,
          dial: null,
          onDial: (_) {},
          onResetDial: () {},
          onPlaySong: (_) {},
        );

    for (final (name, setUp) in [('phone', _phone), ('desktop', _desktop)]) {
      testWidgets('$name: no brain; the energy dial sits right under the header', (tester) async {
        await setUp(tester);
        await tester.pumpWidget(_app(studio([for (var i = 0; i < 10; i++) p(i)])));
        expect(find.textContaining('brain'), findsNothing);
        expect(find.textContaining('neuron'), findsNothing);
        final header = tester.getRect(find.text('Why These Songs'));
        final dial = tester.getRect(find.byType(EnergyDial));
        expect(dial.top - header.bottom, lessThan(48), reason: 'no empty space where the brain was');
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('nothing to show (no energy spread, no song shape): the section is left out', (tester) async {
      await _phone(tester);
      final flat = [for (var i = 0; i < 5; i++) TastePoint(id: 'f$i', title: 'F$i', artist: 'A', score: .5, energy: 0, valence: 0, dance: 0)];
      expect(TasteStudio.hasContent(flat), isFalse);
      await tester.pumpWidget(_app(studio(flat)));
      expect(find.text('Why These Songs'), findsNothing);
      expect(tester.getSize(find.byType(TasteStudio)).height, 0);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Import result', () {
    ExportifySummary summary({int dup = 3, int skipped = 0, int noIsrc = 1}) => ExportifySummary.fromJson({
          'id': 7, 'name': 'Kadhoollll', 'rows': 350, 'unique': 347, 'duplicates': dup, 'skipped_rows': skipped,
          'no_isrc': noIsrc, 'maybe_owned': 0, 'playlist_id': 'pl1',
          'states': {'owned': 337, 'wishlist': 10}, 'owned': 337, 'wishlist': 10, 'wishlist_gb': 0.7, 'free_gb': 177,
          'plan': {'status': 'idle', 'priority': 'popularity', 'min_popularity': 0, 'per_night': 100, 'disk_floor_gb': 40.0, 'night_only': true, 'note': null},
        });

    test('notes leave out zero parts and agree in number', () {
      expect(notes(summary()), [
        '3 repeats were left out.',
        '1 song had no ISRC and was matched by title and artist.',
      ]);
      expect(notes(summary(dup: 0, skipped: 2, noIsrc: 4)), [
        '2 rows without a title were left out.',
        '4 songs had no ISRC and were matched by title and artist.',
      ]);
      expect(notes(summary(dup: 1, skipped: 1, noIsrc: 0)), ['1 repeat and 1 row without a title were left out.']);
    });

    testWidgets('phone: the figures lead, the sieve is a thin strip under them', (tester) async {
      await _phone(tester);
      await tester.pumpWidget(_app(ExportifyResultScreen(initial: summary()), scroll: false));
      await tester.pump(const Duration(milliseconds: 100));
      final sieve = tester.getRect(find.byType(MatchSieve));
      final lastFigure = tester.getRect(find.text('free on the server'));
      expect(sieve.top, greaterThan(lastFigure.bottom));
      expect(sieve.height, lessThanOrEqualTo(48));
      final count = tester.widget<Text>(find.text('347 songs'));
      expect(count.style!.fontSize!, lessThan(24));
    });
  });

  group('Stats week', () {
    final monday = DateTime(2026, 12, 21, 6);
    List<ContributionDay> days(DateTime now) => [
          for (var ago = 20; ago >= 1; ago--)
            ContributionDay(date: isoDate(DateTime(now.year, now.month, now.day - ago)), count: 10),
          ContributionDay(date: isoDate(now), count: 0),
        ];

    test('the day window is the same as the figures: Monday to today', () {
      expect(statsWindow(days(monday), StatsPeriod.week, monday).length, 1);
      final wednesday = DateTime(2026, 12, 23, 9);
      final w = statsWindow(days(wednesday), StatsPeriod.week, wednesday);
      expect(w.length, 3);
      expect(w.first.$1, DateTime(2026, 12, 21));
      final m = statsWindow(days(wednesday), StatsPeriod.month, wednesday);
      expect(m.first.$1, DateTime(2026, 12, 3)); // history starts 20 days back
      expect(m.length, 21);
    });

    test('last week is counted from the real day counts', () {
      expect(previousPeriodPlays(days(monday), StatsPeriod.week, monday), 70);
      expect(previousPeriodPlays(days(monday), StatsPeriod.all, monday), isNull);
    });

    testWidgets('early in the week, with no plays yet, the card shows last week\'s days, named so', (tester) async {
      await _phone(tester);
      tester.view.physicalSize = const Size(390, 2400);
      final now = DateTime.now();
      final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
      await tester.pumpWidget(ProviderScope(
        retry: (_, _) => null,
        overrides: [
          listeningStatsProvider.overrideWith((ref, period) async => ListeningStatsResponse.fromJson({'total_plays': 0, 'total_minutes': 0, 'streak_days': 1})),
          contributionGraphProvider.overrideWith((ref) async => ContributionGraphResponse(days: [
                // Plays only before this week began.
                for (var ago = 14; ago >= 1; ago--) ContributionDay(date: isoDate(DateTime(monday.year, monday.month, monday.day - ago)), count: 5),
                for (var d = monday; !d.isAfter(now); d = DateTime(d.year, d.month, d.day + 1)) ContributionDay(date: isoDate(d), count: 0),
              ])),
          modelStatusProvider.overrideWith((ref) => Future.error('none')),
          artistCoverUrlProvider.overrideWith((ref, name) async => null),
        ],
        child: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: MaterialApp(theme: AppTheme.build(AppThemeTokens.fallback), home: const StatsScreen()),
        ),
      ));
      await tester.pump(const Duration(seconds: 2));
      final picker = find.descendant(of: find.byType(SummaryHero), matching: find.byType(StrataDayPicker));
      expect(picker, findsOneWidget);
      expect(tester.widget<StrataDayPicker>(picker).counts, List.filled(7, 5));
      expect(find.text('Last week'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('phone: the day picker sits inside the hero card, and says last week', (tester) async {
      await _phone(tester);
      tester.view.physicalSize = const Size(390, 2400);
      final now = DateTime.now();
      await tester.pumpWidget(ProviderScope(
        retry: (_, _) => null,
        overrides: [
          listeningStatsProvider.overrideWith((ref, period) async => ListeningStatsResponse.fromJson({'total_plays': 5, 'total_minutes': 15, 'streak_days': 1})),
          contributionGraphProvider.overrideWith((ref) async => ContributionGraphResponse(days: [
                for (var ago = 20; ago >= 0; ago--) ContributionDay(date: isoDate(DateTime(now.year, now.month, now.day - ago)), count: 5),
              ])),
          modelStatusProvider.overrideWith((ref) => Future.error('none')),
          artistCoverUrlProvider.overrideWith((ref, name) async => null),
        ],
        child: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: MaterialApp(theme: AppTheme.build(AppThemeTokens.fallback), home: const StatsScreen()),
        ),
      ));
      await tester.pump(const Duration(seconds: 2));
      expect(find.descendant(of: find.byType(SummaryHero), matching: find.byType(StrataDayPicker)), findsOneWidget);
      expect(find.text('Last week · 35 plays'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('Connection & status', () {
    testWidgets('the reply-time scope shows from the first check', (tester) async {
      await _phone(tester);
      tester.view.physicalSize = const Size(390, 2400);
      ProbeResult ok(int ms) => ProbeResult(HealthLevel.ok, '$ms ms', latency: Duration(milliseconds: ms));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          statusAppVersionProvider.overrideWith((ref) async => '2.0.0'),
          statusClockProvider.overrideWithValue(() => DateTime.utc(2026, 1, 1, 12)),
          statusProbesProvider.overrideWithValue({
            StatusIds.navidrome: () async => ok(120),
            StatusIds.shuffle: () async => ok(180),
          }),
        ],
        child: MaterialApp(home: ThemeTokens(tokens: AppThemeTokens.fallback, child: const StatusScreen())),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(LatencyOscilloscope), findsOneWidget);
      expect(tester.getSize(find.byType(LatencyOscilloscope)).height, greaterThan(40));
    });
  });

  group('Queue', () {
    Future<void> pumpQueue(WidgetTester tester) async {
      await _phone(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          playerProvider.overrideWith((ref) => _Player([for (var i = 0; i < 16; i++) _song('s$i')])),
          settingsProvider.overrideWith((ref) => _Settings()),
          subsonicServiceProvider.overrideWithValue(_Subsonic()),
        ],
        child: const MaterialApp(home: Scaffold(body: QueuePane(style: NowPlayingStyle.onArtwork, showCurrent: false))),
      ));
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('phone: "Playing Next" is never cut short', (tester) async {
      await pumpQueue(tester);
      // The count no longer shares the title's line with the actions: it sits under it.
      final title = tester.getRect(find.text('Playing Next'));
      final count = tester.getRect(find.text('15 songs'));
      expect(count.top, greaterThanOrEqualTo(title.bottom - 1));
      expect(count.left, closeTo(title.left, 1));
      // The title has the whole row up to the actions.
      final save = tester.getRect(find.text('Save'));
      final p = tester.renderObject<RenderParagraph>(find.text('Playing Next'));
      expect(p.constraints.maxWidth, greaterThanOrEqualTo(save.left - title.left - 48));
    });

    testWidgets('Smart Reshuffle has its own glyph', (tester) async {
      await pumpQueue(tester);
      final glyphs = tester.widgetList<NaviIcon>(find.byType(NaviIcon)).map((i) => i.glyph).toList();
      expect(glyphs, contains(NaviGlyph.reshuffle));
    });
  });

  group('Credits', () {
    test('a composer already in the credit is not named twice', () {
      expect(songCreditLine(composer: 'Kevin Parker', artist: 'Tame Impala • Kevin Parker'), 'Kevin Parker · Tame Impala');
      expect(songCreditLine(composer: 'D. Imman', artist: 'D. Imman • Shivam Mahadevan'), 'D. Imman · Shivam Mahadevan');
      expect(songCreditLine(composer: 'Sushin Shyam', artist: 'Sushin Shyam • Gana Bala • Vinayak'), 'Sushin Shyam · Gana Bala • Vinayak');
      // Nothing to drop: the credit stays exactly as written.
      expect(songCreditLine(composer: 'Paul Simon', artist: 'Simon & Garfunkel'), 'Paul Simon · Simon & Garfunkel');
      expect(songCreditLine(composer: 'Anirudh', artist: 'Dhanush'), 'Anirudh · Dhanush');
    });
  });

  group('Sheets from the More sheet', () {
    testWidgets('Sleep timer replaces the More sheet instead of stacking on it', (tester) async {
      await _phone(tester);
      await tester.pumpWidget(_app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => const Column(mainAxisSize: MainAxisSize.min, children: [Text('More sheet'), SleepTimerTile()]),
            ),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sleep timer'));
      await tester.pumpAndSettle();
      expect(find.text('Stop playing in'), findsOneWidget);
      expect(find.text('More sheet'), findsNothing);
    });
  });

  group('Room for the player', () {
    testWidgets('every large-title page ends clear of the mini player and tab bar', (tester) async {
      await _phone(tester);
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          // The shell reports the dock (mini player + tab bar) as bottom padding.
          data: const MediaQueryData(size: Size(390, 844), padding: EdgeInsets.only(bottom: 140)),
          child: ThemeTokens(
            tokens: AppThemeTokens.fallback,
            child: LargeTitlePage(title: 'Connection & status', slivers: [
              SliverList.list(children: [for (var i = 0; i < 30; i++) SizedBox(height: 60, child: Text('Row $i'))]),
            ]),
          ),
        ),
      ));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -6000));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Row 29')).bottom, lessThanOrEqualTo(844 - 140));
    });
  });

  group('Mini player swipe down', () {
    Future<FakePlayer> pumpMini(WidgetTester tester) async {
      await _phone(tester);
      final player = FakePlayer(true);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          playerProvider.overrideWith((ref) => player),
          settingsProvider.overrideWith((ref) => FakeSettings()),
          subsonicServiceProvider.overrideWithValue(FakeSubsonic()),
        ],
        child: MaterialApp(
          home: ThemeTokens(
            tokens: AppThemeTokens.fallback,
            child: const Scaffold(body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer())),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      return player;
    }

    testWidgets('a short pull springs back; the player stays', (tester) async {
      final player = await pumpMini(tester);
      await tester.drag(find.text('Thaniye'), const Offset(0, 24));
      await tester.pumpAndSettle();
      expect(find.text('Thaniye'), findsOneWidget);
      expect(player.toggles, 0);
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 16));
      }
    });

    testWidgets('a full swipe down pauses and closes it; the next play brings it back', (tester) async {
      final player = await pumpMini(tester);
      await tester.drag(find.text('Thaniye'), const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(player.toggles, 1); // paused
      expect(find.text('Thaniye'), findsNothing);
      // Playback starts again (here, or from the notification): it comes back.
      player.state = player.state.copyWith(isPlaying: false);
      await tester.pump();
      player.state = player.state.copyWith(isPlaying: true);
      await tester.pumpAndSettle();
      expect(find.text('Thaniye'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 16));
      }
    });
  });

  group('Blend radial', () {
    const blend = Blend(id: 'b1', withUser: 'Bob', status: 'active', matchPct: 72, refreshedOn: 'Monday', songs: [
      BlendSong(songId: 's1', title: 'Both song', from: 'both'),
      BlendSong(songId: 's2', title: 'My song', from: 'u'),
      BlendSong(songId: 's3', title: 'Bob song', from: 'Bob'),
    ]);

    Future<void> pumpBlend(WidgetTester tester, Blend b) async {
      await tester.pumpWidget(ProviderScope(
        retry: (_, _) => null,
        overrides: [
          playerProvider.overrideWith((ref) => FakePlayer(true)),
          settingsProvider.overrideWith((ref) => _Settings()),
          subsonicServiceProvider.overrideWithValue(_Subsonic()),
          blendDetailProvider.overrideWith((ref, id) async => b),
          socialSongsProvider.overrideWith((ref, ids) async => const <String, Song>{}),
        ],
        child: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: MaterialApp(theme: AppTheme.build(AppThemeTokens.fallback), home: const BlendScreen(id: 'b1')),
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> done(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    }

    testWidgets('phone: the rings take the cover square\'s place, beside the match percentage', (tester) async {
      await _phone(tester);
      await pumpBlend(tester, blend);
      final radial = find.byType(MoireBlendField);
      expect(radial, findsOneWidget); // once only: no second row of rings
      expect(find.byType(GeneratedCover), findsNothing);
      final match = tester.getRect(find.text('72% match'));
      final r = tester.getRect(radial);
      expect(r.width, r.height); // a square, like the cover it replaces
      expect(r.width, inInclusiveRange(96, 120));
      expect(r.right, lessThanOrEqualTo(match.left)); // to the left of the figure
      // Level with the figure: centred on the header row, as the cover was.
      expect(r.top, lessThan(match.center.dy));
      expect(r.bottom, greaterThan(match.bottom));
      // The side words sit under the header, before the songs.
      final words = tester.getRect(find.byKey(const ValueKey('blend-side-both')));
      expect(words.top, greaterThanOrEqualTo(r.bottom));
      expect(words.bottom, lessThan(tester.getRect(find.text('Both song')).top));
      expect(tester.takeException(), isNull);
      await done(tester);
    });

    test('the rings fit inside a square at any match, and keep their size on a wide strip', () {
      for (final pct in [0, 30, 72, 100]) {
        const sq = Size(104, 104);
        final r = blendRingRadius(sq, pct);
        final sep = r * (1.28 - pct / 100 * 0.96);
        expect(sep / 2 + r, lessThanOrEqualTo(sq.width / 2), reason: '$pct%');
        expect(r, greaterThan(sq.width * 0.27), reason: 'big enough to read at $pct%');
      }
      expect(blendRingRadius(const Size(400, 180), 72), closeTo(180 * 0.43, 0.01));
    });

    testWidgets('tapping a side\'s words keeps only that side\'s songs', (tester) async {
      await _phone(tester);
      await pumpBlend(tester, blend);
      expect(find.text('From you'), findsWidgets);
      expect(find.text('You both'), findsWidgets);
      expect(find.text('From Bob'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('blend-side-theirs')));
      await tester.pump();
      expect(find.text('Bob song'), findsOneWidget);
      expect(find.text('My song'), findsNothing);
      expect(find.text('Both song'), findsNothing);
      expect(tester.widget<MoireBlendField>(find.byType(MoireBlendField)).filter, BlendFilterSide.theirs);
      // The picked side reads brighter than the others, never dimmer.
      Color colorOf(String text) => tester.widget<Text>(find.descendant(of: find.byType(CupertinoButton), matching: find.text(text))).style!.color!;
      expect(colorOf('From Bob'), AppThemeTokens.fallback.textPrimary);
      expect(colorOf('From you'), AppThemeTokens.fallback.textSecondary);

      // Tapping the same side again shows everything.
      await tester.tap(find.byKey(const ValueKey('blend-side-theirs')));
      await tester.pump();
      expect(find.text('My song'), findsOneWidget);
      expect(find.text('Both song'), findsOneWidget);

      // The words pick a side; the rings show which one is picked.
      await tester.tap(find.byKey(const ValueKey('blend-side-yours')));
      await tester.pump();
      expect(find.text('My song'), findsOneWidget);
      expect(find.text('Bob song'), findsNothing);
      expect(tester.widget<MoireBlendField>(find.byType(MoireBlendField)).filter, BlendFilterSide.yours);
      await done(tester);
    });

    testWidgets('no match figure yet: the cover stays, no rings guessed', (tester) async {
      await _phone(tester);
      await pumpBlend(tester, const Blend(id: 'b1', withUser: 'Bob', status: 'active', songs: [BlendSong(songId: 's1', title: 'Both song', from: 'both')]));
      expect(find.byType(MoireBlendField), findsNothing);
      expect(find.byType(GeneratedCover), findsOneWidget); // the cover stays
      expect(find.text('Both song'), findsOneWidget);
      await done(tester);
    });
  });

  group('Each instrument its own look', () {
    test('import tally: filled cells follow the share found, never rounding to all or none', () {
      expect(tallyFilled(matched: 337, total: 347, cells: 48), 46);
      expect(tallyFilled(matched: 0, total: 10, cells: 48), 0);
      expect(tallyFilled(matched: 1, total: 1000, cells: 48), 1);
      expect(tallyFilled(matched: 999, total: 1000, cells: 48), 47);
      expect(tallyFilled(matched: 10, total: 10, cells: 48), 48);
    });

    test('import tally stays quieter than the numbers it explains', () {
      expect(tallyFillAlpha, lessThanOrEqualTo(0.5));
    });

    testWidgets('import result: a tally of cells, not a dot cloud', (tester) async {
      await _phone(tester);
      await tester.pumpWidget(_app(const MatchSieve(matched: 337, total: 347, found: 'already in your library', label: 'Songs found', height: 40)));
      expect(find.byType(OpticalSieveField), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Songs found')), findsOneWidget);
    });
  });
}
