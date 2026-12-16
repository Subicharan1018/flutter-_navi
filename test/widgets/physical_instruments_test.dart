import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:navivibe/core/theme.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/chladni_plate.dart';
import 'package:navivibe/widgets/instruments/harmonograph_view.dart';
import 'package:navivibe/widgets/instruments/isobar_wind_field.dart';
import 'package:navivibe/widgets/instruments/moire_blend_field.dart';
import 'package:navivibe/widgets/instruments/phase_bridge_ribbon.dart';
import 'package:navivibe/widgets/instruments/sonar_membrane.dart';
import 'package:navivibe/widgets/instruments/temporal_instruments.dart';

Widget _wrap(Widget child, {bool reduceMotion = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: Scaffold(
            backgroundColor: AppThemeTokens.fallback.bgBase,
            body: Center(child: SizedBox(width: 360, child: child)),
          ),
        ),
      ),
    );

void main() {
  setUp(() {
    PlatformUtils.debugDesktopOverride = true;
    PlatformUtils.debugTvOverride = false;
  });
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PlatformUtils.debugTvOverride = null;
  });

  testWidgets('ChladniPlate renders and responds to EQ gain changes', (tester) async {
    await tester.pumpWidget(_wrap(const SizedBox(
      height: 220,
      child: ChladniPlate(gains: [6, 3, -1, 0, 2.5, 5], enabled: true, peakBoostDb: 6),
    )));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.pumpWidget(_wrap(const SizedBox(
      height: 220,
      child: ChladniPlate(gains: [0, 0, 4, 6, 0, -2], enabled: true, activeBand: 3, peakBoostDb: 6),
    )));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(ChladniPlate), findsOneWidget);
  });

  testWidgets('HarmonographView renders and handles phase drag', (tester) async {
    await tester.pumpWidget(_wrap(const HarmonographView(
      energy: 0.78,
      valence: 0.42,
      acousticness: 0.65,
      danceability: 0.72,
      tempo: 118,
    )));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.drag(find.byType(HarmonographView), const Offset(48, -24));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(HarmonographView), findsOneWidget);
  });

  testWidgets('MoireBlendField toggles filter on tap', (tester) async {
    var filter = BlendFilterSide.all;
    await tester.pumpWidget(_wrap(StatefulBuilder(
      builder: (context, setState) => MoireBlendField(
        matchPct: 78,
        filter: filter,
        onFilterChanged: (f) => setState(() => filter = f),
      ),
    )));
    await tester.tapAt(tester.getTopLeft(find.byType(MoireBlendField)) + const Offset(30, 80));
    await tester.pump();
    expect(filter, BlendFilterSide.yours);
  });

  testWidgets('PhaseBridgeRibbon updates trim and crossfade', (tester) async {
    double start = 10;
    double end = 180;
    await tester.pumpWidget(_wrap(StatefulBuilder(
      builder: (context, setState) => PhaseBridgeRibbon(
        seed: 'test-song',
        durationSeconds: 200,
        startSeconds: start,
        endSeconds: end,
        hotspotRatios: const [0.35, 0.72],
        onChanged: (s, e) => setState(() {
          start = s;
          end = e;
        }),
      ),
    )));
    await tester.dragFrom(
      tester.getTopLeft(find.byType(PhaseBridgeRibbon)) + const Offset(18, 52),
      const Offset(54, 0),
    );
    await tester.pump();
    expect(start, greaterThan(10));

    int cf = 4;
    await tester.pumpWidget(_wrap(StatefulBuilder(
      builder: (context, setState) => PhaseBridgeRibbon.crossfade(
        seconds: cf,
        onChanged: (s) => setState(() => cf = s),
      ),
    )));
    await tester.tapAt(tester.getTopRight(find.byType(PhaseBridgeRibbon)) - const Offset(16, -40));
    await tester.pump();
    expect(cf, greaterThan(4));
  });

  testWidgets('IsobarWindField, SonarMembrane, and temporal instruments render with reduced motion', (tester) async {
    await tester.pumpWidget(_wrap(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const IsobarWindField(familiarShare: 0.4, freshShare: 0.35, exploreShare: 0.25, height: 84),
          const SonarMembrane(listening: true, amplitude: 0.6, size: 120),
          EclipseDial(minutes: 45, remainingFraction: 0.65, onChanged: (_) {}, size: 110),
          const VernierSyncRing(driftMs: 220, size: 64),
          HalfLifeOrbit(until: DateTime.now().add(const Duration(days: 10)), size: 28),
        ],
      ),
      reduceMotion: true,
    ));
    await tester.pump();
    expect(find.byType(IsobarWindField), findsOneWidget);
    expect(find.byType(SonarMembrane), findsOneWidget);
    expect(find.byType(EclipseDial), findsOneWidget);
    expect(find.byType(VernierSyncRing), findsOneWidget);
    expect(find.byType(HalfLifeOrbit), findsOneWidget);
  });
}
