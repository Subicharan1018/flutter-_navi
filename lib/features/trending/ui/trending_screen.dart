import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/focus/navi_focus.dart';
import '../../../core/theme.dart';
import '../../../core/desktop_instruments.dart';
import '../../../utils/platform_utils.dart';
import '../../../widgets/art/navi_icons.dart';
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
          // Desktop only: the chart's shape, collapsed behind one line.
          if (desktopInstruments) ...[
          const SizedBox(height: Space.md),
          _InstrumentDisclosure(
            label: 'Chart shape',
            summary: 'Rank signal',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Radii.cover),
              child: RidgeSeismograph(
                height: desk ? 48 : 148,
                elevations: [
                  for (final e in chart.entries)
                    (1.0 - (e.rank - 1) / 50.0).clamp(0.1, 1.0),
                ],
              ),
            ),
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
  bool _open = false;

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
