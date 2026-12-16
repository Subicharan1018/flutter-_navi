// Desktop Phase D: explanatory visuals. Each reads its data in words, writes
// it as text, hides without real data, and never shows up on a phone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/trending/data/trending_models.dart';
import 'package:navivibe/features/trending/ui/trending_screen.dart' show chartMovementRidge, chartMovementSummary;
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/collaboration_loom.dart';
import 'package:navivibe/widgets/instruments/isobar_wind_field.dart';
import 'package:navivibe/widgets/instruments/ridge_seismograph.dart';
import 'package:navivibe/widgets/instruments/strata_timeline.dart';

Widget _wrap(Widget child) => MaterialApp(
      theme: ThemeData.dark(),
      home: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: Scaffold(body: Center(child: SizedBox(width: 480, child: child))),
      ),
    );

String? _value(WidgetTester tester, String label) => tester.getSemantics(find.bySemanticsLabel(label)).value;

ChartEntry _e(int rank, ChartMovement? m, [int change = 0]) =>
    ChartEntry(rank: rank, title: 'Song $rank', artist: 'A', movement: m, change: change);

void main() {
  setUp(() {
    PlatformUtils.debugDesktopOverride = true;
    PlatformUtils.debugTvOverride = false;
  });
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PlatformUtils.debugTvOverride = null;
  });

  group('IsobarWindField', () {
    testWidgets('reads the Flow mix in words and never grows past 160 px', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(const IsobarWindField(
        familiarShare: 0.5,
        freshShare: 0.3,
        exploreShare: 0.2,
        height: 300,
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(_value(tester, 'Flow mix'), '50 percent familiar, 30 percent fresh, 20 percent in a new language');
      expect(tester.getSize(find.byType(IsobarWindField)).height, lessThanOrEqualTo(160));
      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });
  });

  group('StrataTimeline', () {
    testWidgets('reads and writes the plays per day, oldest on the left', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(const StrataTimeline(dayCounts: [2, 7, 3])));
      expect(_value(tester, 'Plays by day'), '3 listening days, 12 plays, busiest day 7 plays');
      expect(find.text('12 plays over 3 listening days'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('hides with no days and on a low-memory device; a phone shows it', (tester) async {
      await tester.pumpWidget(_wrap(const StrataTimeline(dayCounts: [])));
      expect(tester.getSize(find.byType(StrataTimeline)).height, 0);
      PlatformUtils.debugDesktopOverride = false;
      await tester.pumpWidget(_wrap(const StrataTimeline(dayCounts: [2, 7, 3])));
      expect(find.text('12 plays over 3 listening days'), findsOneWidget);
      PlatformUtils.debugLowRamOverride = true;
      addTearDown(() => PlatformUtils.debugLowRamOverride = null);
      await tester.pumpWidget(_wrap(const StrataTimeline(dayCounts: [2, 7, 4])));
      expect(find.textContaining('plays over'), findsNothing);
    });
  });

  group('RidgeSeismograph on Trending', () {
    test('the ridge follows real movement, and is absent without it', () {
      final entries = [
        _e(1, ChartMovement.up, 4),
        _e(2, ChartMovement.down, 2),
        _e(3, ChartMovement.isNew),
        _e(4, ChartMovement.same),
        _e(5, ChartMovement.reentry),
      ];
      final ridge = chartMovementRidge(entries)!;
      expect(ridge.length, 5);
      expect(ridge[0], greaterThan(ridge[3])); // up sits above same
      expect(ridge[1], lessThan(ridge[3])); // down sits below same
      expect(chartMovementSummary(entries), '1 up, 1 down, 2 new or back, 1 same');
      expect(chartMovementRidge([_e(1, null), _e(2, null)]), isNull);
      expect(chartMovementRidge(const []), isNull);
    });

    testWidgets('reads the movement summary it is given', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(const RidgeSeismograph(
        elevations: [0.7, 0.4, 0.95],
        summary: '1 up, 1 down, 1 new or back',
        height: 48,
      )));
      await tester.pump(const Duration(milliseconds: 50));
      expect(_value(tester, 'Chart movement'), '1 up, 1 down, 1 new or back');
      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });
  });

  group('CollaborationLoom', () {
    testWidgets('reads and writes films and credited songs', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_wrap(const CollaborationLoom(filmSongCounts: [12, 6, 3])));
      await tester.pump(const Duration(milliseconds: 50));
      expect(_value(tester, 'Credits map'), '3 films, 21 credited songs, up to 12 in one film');
      expect(find.text('21 songs across 3 films'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      handle.dispose();
    });

    testWidgets('hides with fewer than two films', (tester) async {
      await tester.pumpWidget(_wrap(const CollaborationLoom(filmSongCounts: [12])));
      expect(tester.getSize(find.byType(CollaborationLoom)).height, 0);
    });
  });
}
