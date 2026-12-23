// Desktop Phase B hosts: where each instrument sits, and that the standard
// control stays beside it. Round 2: the phone gets the instruments too, with
// its standard controls kept at full touch size.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/equalizer/data/eq_engine.dart';
import 'package:navivibe/features/equalizer/logic/equalizer_service.dart';
import 'package:navivibe/features/equalizer/ui/eq_curve.dart';
import 'package:navivibe/features/equalizer/ui/equalizer_screen.dart';
import 'package:navivibe/features/everyday/song_trim_sheet.dart';
import 'package:navivibe/player/playback_tuning_tiles.dart';
import 'package:navivibe/player/sleep_timer.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/chladni_plate.dart';
import 'package:navivibe/widgets/instruments/phase_bridge_ribbon.dart';
import 'package:navivibe/widgets/instruments/strobe_flywheel.dart';
import 'package:navivibe/widgets/instruments/temporal_instruments.dart';
import 'package:navivibe/widgets/ui/grouped_list.dart';

import '../../widgets/mini_player_fakes.dart' show FakePlayer, FakeSettings, miniSong;

class _Settings extends FakeSettings {
  @override
  Future<void> setPlaybackSpeed(double speed) async => state = state.copyWith(playbackSpeed: speed);
  @override
  Future<void> setCrossfadeSeconds(int seconds) async => state = state.copyWith(crossfadeSeconds: seconds);
}

class _Engine extends EqEngine {
  @override
  Future<void> apply(List<double>? gains) async {}
}

Widget _app(Widget child, {List<dynamic> overrides = const []}) => ProviderScope(
      overrides: [
        playerProvider.overrideWith((ref) => FakePlayer(true)),
        settingsProvider.overrideWith((ref) => _Settings()),
        ...overrides.cast(),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );

void _desktop(bool on) {
  PlatformUtils.debugDesktopOverride = on;
  PlatformUtils.debugTvOverride = false;
}

void main() {
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PlatformUtils.debugTvOverride = null;
  });

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> bigWindow(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  group('Sleep timer sheet', () {
    Future<ProviderContainer> open(WidgetTester tester) async {
      await bigWindow(tester);
      await tester.pumpWidget(_app(const SleepTimerTile()));
      await tester.tap(find.text('Sleep timer'));
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(SleepTimerTile)));
    }

    testWidgets('desktop: the dial reads Off, a key starts the timer, presets stay', (tester) async {
      _desktop(true);
      final handle = tester.ensureSemantics();
      final c = await open(tester);
      expect(find.byType(EclipseDial), findsOneWidget);
      expect(find.text('Off'), findsWidgets);
      expect(find.text('15 minutes'), findsOneWidget);
      final dialText = find.descendant(of: find.byType(EclipseDial), matching: find.text('Off'));
      Focus.of(tester.element(dialText)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(c.read(sleepTimerProvider).endsAt, isNotNull);
      expect(find.text('5 min'), findsOneWidget);
      c.read(sleepTimerProvider.notifier).cancel();
      handle.dispose();
    });

    testWidgets('phone: a smaller dial beside the same presets, and the sheet still fits', (tester) async {
      _desktop(false);
      await phone(tester);
      await tester.pumpWidget(_app(const SleepTimerTile()));
      await tester.tap(find.text('Sleep timer'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(EclipseDial), findsOneWidget);
      expect(tester.getSize(find.byType(EclipseDial)).width, lessThanOrEqualTo(132));
      for (final p in ['5 minutes', '15 minutes', '30 minutes', '45 minutes', '1 hour', '1 hour 30 minutes', 'End of this song']) {
        expect(find.text(p), findsOneWidget);
        expect(tester.getRect(find.text(p)).right, lessThanOrEqualTo(390), reason: '$p is on screen');
      }
    });
  });

  group('Playback speed sheet', () {
    testWidgets('desktop: the flywheel, with the slider kept small underneath', (tester) async {
      _desktop(true);
      await bigWindow(tester);
      await tester.pumpWidget(_app(const PlaybackSpeedTile()));
      await tester.tap(find.text('Playback speed'));
      await tester.pumpAndSettle();
      expect(find.byType(StrobeFlywheel), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
      expect(tester.getSize(find.byType(Slider)).height, lessThanOrEqualTo(32));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('phone: the flywheel, with the slider kept at full touch size', (tester) async {
      _desktop(false);
      await phone(tester);
      await tester.pumpWidget(_app(const PlaybackSpeedTile()));
      await tester.tap(find.text('Playback speed'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(StrobeFlywheel), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
      expect(tester.getSize(find.byType(Slider)).height, greaterThan(32));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Crossfade tile', () {
    Widget row() => const GroupedRow(title: 'Crossfade', value: 'Off');

    testWidgets('desktop: the ribbon sits in the crossfade tile and sets the setting', (tester) async {
      _desktop(true);
      await bigWindow(tester);
      await tester.pumpWidget(_app(GroupedSection(children: [CrossfadeInstrumentTile(row: row())])));
      expect(find.text('Crossfade'), findsOneWidget); // the row: still opens the list
      expect(find.text('Crossfade · Off, songs play gapless'), findsOneWidget);
      final c = ProviderScope.containerOf(tester.element(find.byType(CrossfadeInstrumentTile)));
      Focus.of(tester.element(find.descendant(of: find.byType(PhaseBridgeRibbon), matching: find.byType(RepaintBoundary)).first))
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      expect(c.read(settingsProvider).crossfadeSeconds, 12);
      expect(find.text('Crossfade · 12 seconds'), findsOneWidget);
    });

    testWidgets('phone: a slim ribbon joins the row, which already says the value', (tester) async {
      _desktop(false);
      await phone(tester);
      await tester.pumpWidget(_app(GroupedSection(children: [CrossfadeInstrumentTile(row: row())])));
      expect(find.text('Crossfade'), findsOneWidget);
      expect(find.byType(PhaseBridgeRibbon), findsOneWidget);
      expect(find.text('Crossfade · Off, songs play gapless'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Trim sheet', () {
    testWidgets('desktop: the ribbon, with the range slider kept small underneath', (tester) async {
      _desktop(true);
      await bigWindow(tester);
      await tester.pumpWidget(_app(SongTrimSheet(song: miniSong)));
      expect(find.bySemanticsLabel('Trim start'), findsOneWidget);
      expect(find.byType(RangeSlider), findsOneWidget);
      expect(tester.getSize(find.byType(RangeSlider)).height, lessThanOrEqualTo(32));
    });

    testWidgets('phone: the ribbon, with the range slider kept at full touch size', (tester) async {
      _desktop(false);
      await phone(tester);
      await tester.pumpWidget(_app(SongTrimSheet(song: miniSong)));
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Trim start'), findsOneWidget);
      expect(find.byType(RangeSlider), findsOneWidget);
      expect(tester.getSize(find.byType(RangeSlider)).height, greaterThan(32));
    });
  });

  group('Equalizer', () {
    Future<EqualizerService> pumpEq(WidgetTester tester) async {
      final store = <String, Object?>{};
      final eq = EqualizerService(_Engine(), read: (k) => store[k], write: (k, v) async => store[k] = v)..load();
      await eq.setEnabled(true);
      eq.setBand(3, 6);
      await tester.pumpWidget(MaterialApp(
        home: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: Scaffold(body: SingleChildScrollView(child: EqualizerPanel(equalizer: eq))),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      return eq;
    }

    testWidgets('desktop: one plate beside the curve, right of the bands, with its value as text', (tester) async {
      _desktop(true);
      await bigWindow(tester);
      await pumpEq(tester);
      expect(find.byType(ChladniPlate), findsOneWidget);
      final plate = tester.getRect(find.byType(ChladniPlate));
      final curve = tester.getRect(find.byType(EqCurve));
      expect(plate.left, greaterThanOrEqualTo(curve.right));
      expect(find.descendant(of: find.byType(EqCurve), matching: find.byType(ChladniPlate)), findsNothing);
      expect(find.text('Peak +6 dB at 1KHz'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('phone: a small plate at the end of its reading, above the curve', (tester) async {
      _desktop(false);
      await phone(tester);
      await pumpEq(tester);
      expect(find.byType(ChladniPlate), findsOneWidget);
      final plate = tester.getRect(find.byType(ChladniPlate));
      final curve = tester.getRect(find.byType(EqCurve));
      expect(plate.bottom, lessThanOrEqualTo(curve.top));
      expect(plate.height, inInclusiveRange(100, 120));
      expect(plate.right, lessThanOrEqualTo(390));
      expect(find.text('Peak +6 dB at 1KHz'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
