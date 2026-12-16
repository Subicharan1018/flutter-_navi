import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:navivibe/core/theme.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/buffer_instruments.dart';
import 'package:navivibe/widgets/instruments/collaboration_loom.dart';
import 'package:navivibe/widgets/instruments/instrument_canvas.dart';
import 'package:navivibe/widgets/instruments/latency_oscilloscope.dart';
import 'package:navivibe/widgets/instruments/optical_sieve_field.dart';
import 'package:navivibe/widgets/instruments/ridge_seismograph.dart';
import 'package:navivibe/widgets/instruments/strata_timeline.dart';
import 'package:navivibe/widgets/instruments/strobe_flywheel.dart';
import 'package:navivibe/widgets/instruments/tension_queue_spine.dart';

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

  testWidgets('StrobeFlywheel renders and updates speed on drag', (tester) async {
    var speed = 1.0;
    await tester.pumpWidget(_wrap(StatefulBuilder(
      builder: (context, setState) => StrobeFlywheel(
        speed: speed,
        onChanged: (v) => setState(() => speed = v),
      ),
    )));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.dragFrom(
      tester.getCenter(find.byType(StrobeFlywheel)) + const Offset(0, -60),
      const Offset(48, 24),
    );
    await tester.pump();
    expect(speed, greaterThan(1.0));
  });

  testWidgets('OpticalSieveField renders under full and reduced motion', (tester) async {
    await tester.pumpWidget(_wrap(const OpticalSieveField(gateCount: 3, isOrGroup: false, matchRatio: 0.42)));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpWidget(_wrap(
      const OpticalSieveField(gateCount: 2, isOrGroup: true, matchRatio: 0.65),
      reduceMotion: true,
    ));
    await tester.pump();
    expect(find.byType(OpticalSieveField), findsOneWidget);
  });

  testWidgets('RidgeSeismograph and CollaborationLoom handle tap selection', (tester) async {
    int? chartIdx;
    int? filmIdx;
    await tester.pumpWidget(_wrap(Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        RidgeSeismograph(
          elevations: List<double>.generate(20, (i) => (20 - i) / 20.0),
          selectedIndex: chartIdx,
          onSelect: (i) => chartIdx = i,
        ),
        CollaborationLoom(
          filmSongCounts: const [6, 4, 3, 2, 1],
          selectedFilm: filmIdx,
          onSelectFilm: (i) => filmIdx = i,
        ),
      ],
    )));
    await tester.tapAt(tester.getTopLeft(find.byType(RidgeSeismograph)) + const Offset(90, 60));
    await tester.tapAt(tester.getTopLeft(find.byType(CollaborationLoom)) + const Offset(40, 24));
    await tester.pump();
    expect(chartIdx, isNotNull);
    expect(filmIdx, isNotNull);
  });

  testWidgets('TensionQueueSpine, LatencyOscilloscope, buffers, and StrataTimeline render', (tester) async {
    int? day;
    await tester.pumpWidget(_wrap(Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const TensionQueueSpine(historyCount: 6, upNextCount: 14),
        const LatencyOscilloscope(traces: [
          ServiceTrace(label: 'Navidrome', samples: [140, 120]),
          ServiceTrace(label: 'Shuffle', samples: [1500, 1650]),
          ServiceTrace(label: 'Lyrics', samples: [300, null]),
        ]),
        const NocturnalHorizonArc(nightFrom: 2, nightTo: 6, queuedCount: 9, size: 72),
        const CacheSedimentStrip(usedRatio: 0.62),
        StrataTimeline(dayCounts: const [3, 8, 2, 12, 5, 9], onSelectDay: (i) => day = i),
      ],
    )));
    await tester.tapAt(tester.getTopLeft(find.byType(StrataTimeline)) + const Offset(150, 20));
    await tester.pump();
    expect(day, isNotNull);
  });

  testWidgets('InstrumentTicker gates on TickerMode, reduced motion, and off-screen visibility', (tester) async {
    late InstrumentTicker captured;
    Widget host({bool tickerEnabled = true, bool reduceMotion = false, Offset offset = Offset.zero}) => _wrap(
          TickerMode(
            enabled: tickerEnabled,
            child: Transform.translate(
              offset: offset,
              child: _TickerProbe(onCreated: (c) => captured = c),
            ),
          ),
          reduceMotion: reduceMotion,
        );

    await tester.pumpWidget(host());
    await tester.pump(const Duration(milliseconds: 120));
    expect(captured.isRunning, isTrue);
    final e1 = captured.elapsed;
    expect(e1, greaterThan(0));

    // Disabling TickerMode pauses ticking immediately.
    await tester.pumpWidget(host(tickerEnabled: false));
    await tester.pump(const Duration(milliseconds: 120));
    expect(captured.isRunning, isFalse);
    expect(captured.elapsed, e1);

    // Off-screen visibility check stops ticking once viewport bounds are missed.
    await tester.pumpWidget(host(offset: const Offset(0, 5000)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(captured.isRunning, isFalse);

    // Reduced motion keeps ticker stopped.
    await tester.pumpWidget(host(reduceMotion: true));
    await tester.pump(const Duration(milliseconds: 120));
    expect(captured.isRunning, isFalse);
  });
}

class _TickerProbe extends StatefulWidget {
  final ValueChanged<InstrumentTicker> onCreated;
  const _TickerProbe({required this.onCreated});

  @override
  State<_TickerProbe> createState() => _TickerProbeState();
}

class _TickerProbeState extends State<_TickerProbe> with SingleTickerProviderStateMixin {
  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 2),
  );

  @override
  void initState() {
    super.initState();
    widget.onCreated(_clock);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 40, height: 40);
}
