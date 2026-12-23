/// One labelled phone picture (390 wide @2x) of every instrument, at the size
/// and in the host its phone screen uses, so they can be looked over together.
/// Not goldens: nothing is compared. Runs only when INSTRUMENT_GALLERY_DIR is set:
///
///   INSTRUMENT_GALLERY_DIR=/tmp/all flutter test test/goldens/instrument_gallery_test.dart
@Tags(['golden'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/equalizer/data/eq_engine.dart';
import 'package:navivibe/features/equalizer/logic/equalizer_service.dart';
import 'package:navivibe/features/equalizer/ui/equalizer_screen.dart';
import 'package:navivibe/player/playback_tuning_tiles.dart';
import 'package:navivibe/player/sleep_timer.dart' show dialSize;
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/buffer_instruments.dart';
import 'package:navivibe/widgets/instruments/collaboration_loom.dart';
import 'package:navivibe/widgets/instruments/harmonograph_view.dart';
import 'package:navivibe/widgets/instruments/isobar_wind_field.dart';
import 'package:navivibe/widgets/instruments/latency_oscilloscope.dart';
import 'package:navivibe/widgets/instruments/moire_blend_field.dart';
import 'package:navivibe/widgets/instruments/optical_sieve_field.dart';
import 'package:navivibe/widgets/instruments/phase_bridge_ribbon.dart';
import 'package:navivibe/widgets/instruments/ridge_seismograph.dart';
import 'package:navivibe/widgets/instruments/sonar_membrane.dart';
import 'package:navivibe/widgets/instruments/strata_timeline.dart';
import 'package:navivibe/widgets/instruments/strobe_flywheel.dart';
import 'package:navivibe/widgets/instruments/temporal_instruments.dart';
import 'package:navivibe/widgets/instruments/tension_queue_spine.dart';
import 'package:navivibe/widgets/ui/grouped_list.dart';

import 'golden_fonts.dart';

final _dir = Platform.environment['INSTRUMENT_GALLERY_DIR'];
const double _w = 390;
const double _dpr = 2;
final _key = GlobalKey();

class _Engine extends EqEngine {
  @override
  Future<void> apply(List<double>? gains) async {}
}

class _Settings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _Settings(int crossfade) : super(SettingsState(serverUrl: 'https://x', username: 'u', password: 'p', crossfadeSeconds: crossfade));
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

/// name, screen on the phone, the instrument as its host shows it, height.
typedef _Shot = (String file, String name, String where, Widget Function() build, double height);

EqualizerService _eq({bool on = false}) {
  final store = <String, Object?>{};
  final eq = EqualizerService(_Engine(), read: (k) => store[k], write: (k, v) async => store[k] = v)..load();
  if (on) {
    eq.setEnabled(true);
    eq.setBand(0, 5);
    eq.setBand(1, 3);
    eq.setBand(4, -2);
  }
  return eq;
}

final List<_Shot> _shots = [
  ('01_crossfade_3s', 'Crossfade', 'Settings › Playback › Crossfade row (3 s)', () => GroupedSection(children: [
        CrossfadeInstrumentTile(row: const GroupedRow(title: 'Crossfade', value: '3 s')),
      ]), 110),
  ('02_crossfade_off', 'Crossfade, off', 'Settings › Playback › Crossfade row (Off)', () => GroupedSection(children: [
        CrossfadeInstrumentTile(row: const GroupedRow(title: 'Crossfade', value: 'Off')),
      ]), 110),
  ('03_trim', 'Trim ribbon', 'Song menu › Trim', () => PhaseBridgeRibbon(
        seed: 'song',
        durationSeconds: 270,
        startSeconds: 12,
        endSeconds: 241,
        hotspotRatios: const [.32, .61],
        onChanged: (_, _) {},
      ), 110),
  ('04_eq_off', 'Equalizer plate, off', 'Settings › Playback › Equalizer', () => EqualizerPanel(equalizer: _eq()), 540),
  ('05_eq_on', 'Equalizer plate, on', 'Settings › Playback › Equalizer', () => EqualizerPanel(equalizer: _eq(on: true)), 540),
  ('06_flywheel', 'Flywheel (playback speed)', 'Now Playing › More › Playback speed', () => Center(
        child: StrobeFlywheel(speed: 1.25, onChanged: (_) {}, size: 164),
      ), 190),
  ('07_sleep_dial', 'Sleep dial', 'Now Playing › More › Sleep timer', () => Align(
        alignment: Alignment.centerLeft,
        child: EclipseDial(minutes: 25, remainingFraction: 25 / 90, onChanged: (_) {}, size: dialSize(_w)),
      ), 150),
  ('08_queue_strip', 'Queue strip', 'Now Playing › Queue, under Playing Next', () => const TensionQueueSpine(
        historyCount: 4,
        upNextCount: 15,
      ), 60),
  ('09_song_shape', 'Song shape (DNA)', 'Shuffle tab › tap a song in Why These Songs', () => const HarmonographView(
        energy: .72,
        valence: .55,
        acousticness: .2,
        danceability: .66,
        tempo: 118,
        height: 168,
      ), 180),
  ('10_import_tally', 'Import match', 'Import result, Spotify import, History import, Data Queue', () => const MatchSieve(
        matched: 337,
        total: 347,
        found: 'already in your library',
        label: 'Songs found',
        height: 40,
      ), 50),
  ('11_rule_sieve', 'Rule sieve', 'Library › Smart playlist › Edit rules', () => const OpticalSieveField(
        gateCount: 2,
        isOrGroup: false,
        matchRatio: .38,
        summary: '2 rules, all must match, 412 of 4,831 songs',
      ), 150),
  ('12_stats_strata', 'Plays by day (Stats strata)', 'Stats › top card', () => const StrataDayPicker(
        days: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Yesterday', 'Today'],
        counts: [22, 41, 37, 18, 30, 4, 12],
      ), 130),
  ('13_core_ribbon', 'Core ribbon (history strata)', 'Home › Recently played › See all', () => const StrataTimeline(
        dayCounts: [3, 8, 12, 0, 5, 14, 9, 22, 17, 6, 11, 4, 19, 8],
      ), 110),
  ('14_terrain', 'Chart terrain', 'Home › Trending › a chart, Chart movement', () => RidgeSeismograph(
        height: 48,
        elevations: const [.4, .9, -.6, 0, .2, -.3, 1, -1, .5, .1, -.2, .7],
        selectedIndex: 6,
        onSelect: (_) {},
        summary: '5 up, 4 down, 1 new or back, 2 same',
      ), 110),
  ('15_isobar', 'Isobar (Flow mix)', 'Home › Flow, while it plays', () => const IsobarWindField(
        familiarShare: .5,
        freshShare: .5,
        exploreShare: 0,
        height: 84,
      ), 130),
  ('16_sonar', 'Live sonar', 'Search › Identify, while listening', () => const Center(
        child: SonarMembrane(listening: true, amplitude: .5, size: 168),
      ), 190),
  ('17_crt', 'CRT (reply times)', 'Settings › About › Connection & status', () => const LatencyOscilloscope(traces: [
        ServiceTrace(label: 'Navidrome', samples: [231, 198, 240]),
        ServiceTrace(label: 'Smart Shuffle server', samples: [229, 260, 215]),
        ServiceTrace(label: 'Social & Jam', samples: [1200, 900, 640]),
      ]), 180),
  ('18_memory_blocks', 'Memory blocks (cached songs)', 'Settings › Downloads & storage › Cached songs', () => const CacheSedimentStrip(
        usedRatio: .985,
        usedText: '985 MB used',
      ), 50),
  ('19_credits_map', 'Credits map', 'A composer or singer page, bottom', () => const CollaborationLoom(
        filmSongCounts: [6, 4, 3, 2, 2, 1],
      ), 210),
  ('20_jam_ring', 'Jam sync ring', 'Jam › a live room, as a guest while playing', () => const Align(
        alignment: Alignment.centerLeft,
        child: VernierSyncRing(driftMs: 140, size: 56),
      ), 70),
  ('21_quiet_hours', 'Quiet-hours arc', 'Settings › Social & Jam › Quiet hours', () => const Align(
        alignment: Alignment.centerLeft,
        child: NocturnalHorizonArc(nightFrom: 23, nightTo: 7, queuedCount: 0, size: 72, label: 'Quiet hours', value: 'Quiet from 11 PM to 7 AM'),
      ), 90),
  ('22_overnight_arc', 'Overnight arc', 'Library › an album › Overnight', () => const Align(
        alignment: Alignment.centerLeft,
        child: NocturnalHorizonArc(nightFrom: 1, nightTo: 6, queuedCount: 12, size: 78),
      ), 95),
  ('23_blend_radial', 'Blend radial (not on any screen yet)', 'Built for Jam › a Blend, never placed there', () => const MoireBlendField(
        matchPct: 72,
      ), 200),
];

Future<void> _shoot(WidgetTester tester, _Shot s, {int crossfade = 3}) async {
  final (file, name, where, build, height) = s;
  final total = height + 64;
  tester.view.physicalSize = Size(_w * _dpr, total * _dpr);
  tester.view.devicePixelRatio = _dpr;
  addTearDown(tester.view.reset);
  final tokens = AppThemeTokens.fallback;
  await tester.pumpWidget(ProviderScope(
    overrides: [settingsProvider.overrideWith((ref) => _Settings(file.contains('off') ? 0 : crossfade))],
    child: RepaintBoundary(
      key: _key,
      child: ThemeTokens(
        tokens: tokens,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(tokens),
          home: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, style: tokens.headline),
                    Text(where, style: tokens.footnote, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: file.startsWith('0') && (file.contains('crossfade') || file.contains('eq')) ? 0 : 16),
                    child: SingleChildScrollView(physics: const NeverScrollableScrollPhysics(), child: build()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(seconds: 2));
  final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final ui.Image img = await boundary.toImage(pixelRatio: _dpr);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/$file.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUpAll(loadGoldenFonts);
  setUp(() => PlatformUtils.debugDesktopOverride = false);
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  for (final s in _shots) {
    testWidgets(s.$1, skip: _dir == null, (tester) => _shoot(tester, s));
  }
}
