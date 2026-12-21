import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/focus/navi_focus.dart';
import '../../../core/theme.dart';
import '../../../core/physical_instruments.dart';
import '../../../utils/platform_utils.dart';
import '../../../widgets/art/navi_icons.dart';
import '../../../widgets/instruments/instrument_adjust.dart';
import '../../../widgets/instruments/ridge_seismograph.dart';
import '../../../widgets/ui/controls.dart';
import '../../../widgets/ui/large_title_page.dart';
import '../../../widgets/ui/media.dart';
import '../../../widgets/ui/states.dart';
import '../data/trending_models.dart';
import '../logic/trending_providers.dart';
import '../../online_fetch/logic/online_fetch_providers.dart' show onlineFetchEnabledProvider;
import '../../online_fetch/ui/queue_playlist_button.dart';
import 'chart_actions.dart';
import 'widgets/chart_details.dart' show BillboardColumns;
import 'widgets/chart_row.dart';
import 'widgets/expandable_chart_row.dart';

/// The Trending page: the charts as pills, the picked chart's 50
/// songs ranked with their movement, and Play / Shuffle for the whole chart.
class TrendingScreen extends ConsumerWidget {
  const TrendingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(trendingChartsProvider);
    final charts = async.asData?.value;
    final chart = charts == null ? null : pickChart(charts, ref.watch(selectedChartProvider));
    return LargeTitlePage(
      title: 'Trending',
      header: chart == null ? null : ChartPills(charts: charts!, selected: chart.key),
      // The pills pad themselves to the gutter and scroll edge to edge.
      headerPadding: const EdgeInsets.symmetric(vertical: Space.xs),
      onRefresh: () => ref.refresh(trendingChartsProvider.future),
      slivers: [
        if (chart != null) ...[
          SliverToBoxAdapter(child: _ChartHeader(chart: chart)),
          SliverList.builder(
            itemCount: chart.entries.length,
            itemBuilder: (context, i) => ExpandableChartRow(
              // Open rows close when the chart changes.
              key: ValueKey('${chart.key}/${chart.entries[i].rank}'),
              entry: chart.entries[i],
              showSeparator: i < chart.entries.length - 1,
              onPlay: () => playFromChart(context, ref, chart, chart.entries[i]),
              onLongPress: () => showChartEntryMenu(context, ref, chart.entries[i]),
            ),
          ),
        ] else
          SliverToBoxAdapter(
            child: async.when(
              loading: () => const Padding(
                padding: EdgeInsets.only(top: Space.sm),
                child: TrackListSkeleton(rows: 10),
              ),
              error: (e, _) => MessageState.error(
                title: 'Charts didn’t load',
                message: '$e',
                onRetry: () => ref.invalidate(trendingChartsProvider),
              ),
              data: (_) => MessageState(
                icon: NaviGlyph.trending,
                art: EmptyArtKind.signal,
                title: 'No charts yet',
                message: PlatformUtils.isDesktop
                  ? 'The server collects today’s charts after 4 AM. Press F5 to check again.'
                  : 'The server collects today’s charts after 4 AM. Pull down to check again.',
              ),
            ),
          ),
      ],
    );
  }
}

/// The charts as filter pills (Home and the Trending page share the pick).
class ChartPills extends ConsumerWidget {
  final TrendingCharts charts;
  final String selected;
  const ChartPills({super.key, required this.charts, required this.selected});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FilterPills<String>(
      options: {for (final c in charts.withSongs) c.key: c.title},
      value: selected,
      onChanged: ref.read(selectedChartProvider.notifier).select,
    );
  }
}

/// What the chart is, when it was updated, how much of it is in the
/// library, then Play / Shuffle.
class _ChartHeader extends ConsumerWidget {
  final TrendingChart chart;
  const _ChartHeader({required this.chart});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final playable = chart.playableCount;
    final lines = [
      [chart.source, chartDateLine(chart.date)].where((s) => s.isNotEmpty).join(' · '),
      '$playable of ${chart.entries.length} in your library',
    ];
    final columns = chart.kind == ChartKind.billboard && MediaQuery.sizeOf(context).width >= ChartRow.columnsFrom;
    final desk = PlatformUtils.isDesktop;
    final ridge = physicalInstruments ? chartMovementRidge(chart.entries) : null;
    final g = desk ? pageGutter(context) : Space.gutter;
    // Windows: the buttons sit at the left under the text, not centred in the page.
    Widget lead(Widget w) => desk ? Align(alignment: Alignment.centerLeft, child: w) : Center(child: w);
    return Padding(
      padding: EdgeInsets.fromLTRB(g, Space.md, g, Space.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Billboard's chart week leads, as on billboard.com.
          if (chart.weekOf != null) ...[
            Text('Week of ${chart.weekOf}', style: t.headline),
            const SizedBox(height: Space.xxs),
          ],
          for (final l in lines) Text(l, style: t.footnote),
          if (chart.description != null) ...[
            const SizedBox(height: Space.xs),
            Text(chart.description!, style: t.footnote.copyWith(color: t.textMuted)),
          ],
          if (chart.note != null) ...[
            const SizedBox(height: Space.xs),
            Text(chart.note!, style: t.footnote.copyWith(color: t.textMuted)),
          ],
          // How the chart moved this week, collapsed behind one line on every
          // platform. Hidden when the source gives no movement.
          if (ridge != null) ...[
            const SizedBox(height: Space.md),
            _InstrumentDisclosure(
              label: 'Chart movement',
              summary: chartMovementSummary(chart.entries),
              child: ChartMovementRidge(entries: chart.entries, elevations: ridge),
            ),
          ],
          const SizedBox(height: Space.lg),
          lead(PlayShuffleButtons(
            onPlay: playable == 0 ? null : () => playChart(context, ref, chart),
            onShuffle: playable == 0 ? null : () => playChart(context, ref, chart, shuffle: true),
          )),
          if (chart.playlistLink != null && (ref.watch(onlineFetchEnabledProvider).asData?.value ?? false)) ...[
            const SizedBox(height: Space.md),
            lead(QueuePlaylistButton(link: chart.playlistLink!)),
          ],
          if (columns) ...[
            const SizedBox(height: Space.md),
            // Above the rows' LW · PEAK · WKS, clear of the chevron.
            const Align(
              alignment: Alignment.centerRight,
              child: Padding(padding: EdgeInsets.only(right: 22), child: BillboardColumns.header()),
            ),
          ],
        ],
      ),
    );
  }
}

/// One height per chart entry from its week-on-week movement: songs that
/// climbed sit above 0.5, songs that fell sit below, by how many places (up
/// to 10), and new or returning songs sit high. Null when the chart says
/// nothing about movement.
List<double>? chartMovementRidge(List<ChartEntry> entries) {
  if (!entries.any((e) => e.movement != null)) return null;
  double step(int change) => change.abs().clamp(1, 10) / 25.0;
  return [
    for (final e in entries)
      switch (e.movement) {
        ChartMovement.up => 0.5 + step(e.change),
        ChartMovement.down => 0.5 - step(e.change),
        ChartMovement.isNew || ChartMovement.reentry => 0.9,
        ChartMovement.same || null => 0.5,
      },
  ];
}

/// "No. 3 · Thaniye · up 2": the picked song on the chart-movement ridge.
String chartRidgeLine(ChartEntry e) =>
    ['No. ${e.rank}', e.title, movementLabel(e) ?? (e.movement == ChartMovement.same ? 'no change' : 'no movement given')].join(' · ');

/// The chart-movement ridge with its cursor: tap or drag along it, use the
/// arrow keys or D-pad, or step it with a screen reader, and the vernier
/// hairline marks that rank while its song and movement are written under
/// the ridge. Starts on No. 1.
class ChartMovementRidge extends StatefulWidget {
  final List<ChartEntry> entries;
  final List<double> elevations;
  const ChartMovementRidge({super.key, required this.entries, required this.elevations});

  @override
  State<ChartMovementRidge> createState() => _ChartMovementRidgeState();
}

class _ChartMovementRidgeState extends State<ChartMovementRidge> {
  int _picked = 0;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final n = widget.elevations.length;
    if (n == 0 || widget.entries.length != n) return const SizedBox.shrink();
    final picked = _picked.clamp(0, n - 1);
    void pick(int i) => setState(() => _picked = i.clamp(0, n - 1));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InstrumentAdjust(
          label: 'Chart movement',
          value: picked.toDouble(),
          min: 0,
          max: (n - 1).toDouble(),
          step: 1,
          valueText: (v) => chartRidgeLine(widget.entries[v.round().clamp(0, n - 1)]),
          onChanged: (v) => pick(v.round()),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Radii.cover),
            child: RidgeSeismograph(
              height: 48,
              elevations: widget.elevations,
              selectedIndex: picked,
              onSelect: pick,
              summary: chartMovementSummary(widget.entries),
            ),
          ),
        ),
        const SizedBox(height: Space.xxs),
        ExcludeSemantics(
          child: Text(
            chartRidgeLine(widget.entries[picked]),
            key: const ValueKey('ridge-picked-song'),
            style: t.footnote.copyWith(color: t.textPrimary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// "3 up, 2 down, 1 new or back, 14 same", leaving out the kinds with none.
String chartMovementSummary(List<ChartEntry> entries) {
  int count(bool Function(ChartMovement? m) test) => entries.where((e) => test(e.movement)).length;
  final parts = <String>[
    if (count((m) => m == ChartMovement.up) case final n when n > 0) '$n up',
    if (count((m) => m == ChartMovement.down) case final n when n > 0) '$n down',
    if (count((m) => m == ChartMovement.isNew || m == ChartMovement.reentry) case final n when n > 0) '$n new or back',
    if (count((m) => m == ChartMovement.same) case final n when n > 0) '$n same',
  ];
  return parts.isEmpty ? 'No movement' : parts.join(', ');
}

/// Decorative chart context stays available without taking vertical space
/// away from the ranked rows and their actions.
class _InstrumentDisclosure extends StatefulWidget {
  final String label;
  final String summary;
  final Widget child;

  const _InstrumentDisclosure({
    required this.label,
    required this.summary,
    required this.child,
  });

  @override
  State<_InstrumentDisclosure> createState() => _InstrumentDisclosureState();
}

class _InstrumentDisclosureState extends State<_InstrumentDisclosure> {
  // Phone: open from the start, so the drawing never hides behind a tap.
  // Desktop keeps it folded so the chart's rows stay in a 1000 px window.
  bool _open = !PlatformUtils.isDesktop;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          toggled: _open,
          label: '${widget.label}, ${_open ? 'expanded' : 'collapsed'}',
          child: NaviPressable(
            onTap: () => setState(() => _open = !_open),
            // A finger needs 48 px; a pointer is fine with less.
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: PlatformUtils.isDesktop ? 32 : 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${widget.label} · ${widget.summary}',
                        style: t.footnote.copyWith(color: t.textMuted),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _open ? 0.25 : 0,
                      duration: Motion.standard,
                      child: NaviIcon(NaviGlyph.chevron, size: 16, color: t.textMuted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: Motion.standard,
          curve: Curves.easeOut,
          child: _open
              ? Padding(
                  padding: const EdgeInsets.only(top: Space.xs),
                  child: widget.child,
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
