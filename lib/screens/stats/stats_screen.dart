import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../features/ai_shuffle/data/models/contribution_graph_response.dart';
import '../../features/ai_shuffle/data/models/listening_stats_response.dart';
import '../../features/ai_shuffle/logic/shuffle_providers.dart';
import '../../features/everyday/history_logic.dart' show dayLabel;
import '../../features/wrapped/ui/wrapped_entry.dart';
import '../../providers/library_provider.dart' show artistCoverUrlProvider;
import '../../utils/format.dart' show compactCount;
import '../../utils/platform_utils.dart';
import '../../widgets/instruments/strata_timeline.dart';
import '../../widgets/ui/controls.dart';
import '../../widgets/ui/large_title_page.dart';
import '../../widgets/ui/sliver_width_builder.dart';
import '../../widgets/motion/reveal.dart';
import '../../widgets/ui/states.dart';
import 'widgets/fortnight_chart.dart';
import 'widgets/genre_mix.dart';
import 'widgets/hours_chart.dart';
import 'widgets/model_status.dart';
import 'widgets/summary_grid.dart';
import 'widgets/top_lists.dart';
import 'widgets/trend_chart.dart';
import 'widgets/year_grid.dart';

enum StatsPeriod {
  // The server's weekly and monthly periods are the calendar week (from
  // Monday) and month, not the last 7 and 30 days, so the page says so.
  week('This Week', 'weekly', 7, 'this week', 'Last week'),
  month('This Month', 'monthly', 30, 'this month', 'Last month'),
  all('All Time', 'all', 90, 'all time', null);

  /// The period before this one, for the hero's comparison line; null for All Time.
  final String? previousName;

  final String label;

  /// Key the stats server expects.
  final String apiValue;

  /// Days the trend chart covers.
  final int trendDays;

  /// Completes "65h listened …".
  final String phrase;
  const StatsPeriod(this.label, this.apiValue, this.trendDays, this.phrase, this.previousName);
}

/// Listening statistics, set straight on the page like Apple's Fitness and
/// Health summaries: a period switch, time listened as one big figure, then
/// one section per question (when, how often, who, what, how steadily). No
/// cards: type, space and the charts themselves carry the structure.
class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  StatsPeriod _period = StatsPeriod.week;

  /// The last response and the period it is for, kept on screen (dimmed, under
  /// its own name) while a newly picked one loads, so the page doesn't blank to
  /// a spinner on every switch. Its numbers are never labelled as another
  /// period's.
  ({StatsPeriod period, ListeningStatsResponse data})? _last;

  void _refresh() {
    ref.invalidate(listeningStatsProvider(_period.apiValue));
    ref.invalidate(modelStatusProvider);
    ref.invalidate(contributionGraphProvider);
  }

  @override
  Widget build(BuildContext context) {
    var stats = ref.watch(listeningStatsProvider(_period.apiValue));
    var shown = _period;
    var waiting = false;
    if (stats.hasValue) {
      _last = (period: _period, data: stats.requireValue);
    } else if (!stats.hasError && _last != null) {
      // Not `isLoading`: that stays true while a failed request is retried.
      waiting = true;
      shown = _last!.period;
      stats = AsyncData(_last!.data);
    } else if (stats.hasError) {
      stats = AsyncError(stats.error!, stats.stackTrace!);
    }
    final model = ref.watch(modelStatusProvider).asData?.value;
    final days = ref.watch(contributionGraphProvider).asData?.value.days ?? const <ContributionDay>[];

    final desk = PlatformUtils.isDesktop;
    final g = desk ? pageGutter(context) : Space.gutter; // one page margin on Windows
    return LargeTitlePage(
      title: 'Stats',
      onRefresh: () async => _refresh(),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(g, Space.sm, g, Space.xxl),
          sliver: SliverToBoxAdapter(
            // Windows: the period switch is a control at the left, not a page-wide bar.
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: desk ? 420 : double.infinity),
                    child: NaviSegmented<StatsPeriod>(
                      segments: {for (final p in StatsPeriod.values) p: p.label},
                      value: _period,
                      onChanged: (p) => setState(() => _period = p),
                    ),
                  ),
                ),
                if (waiting)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.sm),
                    child: Semantics(
                      liveRegion: true,
                      child: Row(
                        children: [
                          const CupertinoActivityIndicator(radius: 8),
                          const SizedBox(width: Space.sm),
                          Text('Loading ${_period.label}…', style: ThemeTokens.of(context).footnote),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        ...stats.when(
          loading: () => const [SliverToBoxAdapter(child: LoadingState())],
          error: (_, _) => [
            SliverFillRemaining(
              hasScrollBody: false,
              child: MessageState.error(
                title: 'Stats aren’t available',
                message: 'Stats come from your Smart Shuffle server. Check that it’s running, then try again.',
                onRetry: _refresh,
                illustration: 'analytics',
              ),
            ),
          ],
          data: (s) {
            final topName = s.topArtists.isEmpty ? null : s.topArtists.first['artist']?.toString();
            final now = DateTime.now();
            // One window for the figures, the sparkline and the day picker:
            // the server's week starts on Monday, its month on the 1st.
            final window = statsWindow(days, shown, now);
            // Early in a week (or month) with no plays yet, the card shows the
            // period before instead of no chart at all, and says so.
            final previous = previousWindow(days, shown, now);
            final thisPeriod = window.any((d) => d.$2 > 0);
            final shownDays = thisPeriod
                ? window
                : previous.any((d) => d.$2 > 0)
                    ? previous
                    : const <(DateTime, int)>[];
            final before = previousPeriodPlays(days, shown, now);
            // Each section eases in once, the first time it scrolls into view.
            final sections = <Widget>[
              for (final (i, w) in <Widget>[
                FortnightChart(days: days),
                ListeningClock(byHour: s.hourlyHeatmap),
                TrendChart(days: days, window: shown.trendDays, totalPlays: s.totalPlays),
                TopArtistsCard(artists: s.topArtists),
                TopSongsCard(tracks: s.topTracks),
                GenreMixCard(genres: s.genreBreakdown),
                YearGrid(days: days),
                if (model != null) ModelStatusCard(status: model),
              ].indexed)
                Reveal(key: ValueKey('${shown.name}-$i'), index: i < 2 ? i : 0, child: RepaintBoundary(child: w)),
            ];
            return [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(g, Space.sm, g, 0),
                sliver: SliverToBoxAdapter(
                  child: SummaryHero(
                    stats: s,
                    periodPhrase: shown.phrase,
                    history: days,
                    topArtist: topName,
                    topArtistCover: topName == null ? null : ref.watch(artistCoverUrlProvider(topName)).asData?.value,
                    dailyPlays: [for (final d in window) d.$2.toDouble()],
                    previousLine: before == null ? null : '${shown.previousName} · ${compactCount(before)} ${before == 1 ? 'play' : 'plays'}',
                    // Plays by day over the same window, as a day picker inside the card.
                    dayPicker: shownDays.isEmpty
                        ? null
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!thisPeriod && shown.previousName != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: Space.xs),
                                  child: Text(shown.previousName!, style: ThemeTokens.of(context).footnote),
                                ),
                              StrataDayPicker(
                                key: ValueKey('stats-strata-${shown.name}-$thisPeriod'),
                                days: [for (final d in shownDays) dayLabel(d.$1, now)],
                                counts: [for (final d in shownDays) d.$2],
                              ),
                            ],
                          ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: g),
                sliver: SliverToBoxAdapter(child: WrappedStatsRow(year: DateTime.now().year)),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: g),
                sliver: SliverWidthBuilder(builder: (context, width) {
                  if (width < 900) return SliverList.list(children: sections);
                  // Two columns once there's room, like Health on iPad.
                  return SliverToBoxAdapter(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final column in [0, 1]) ...[
                          if (column == 1) const SizedBox(width: Space.huge),
                          Expanded(
                            child: Column(
                              children: [for (var i = column; i < sections.length; i += 2) sections[i]],
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
              ),
            ];
          },
        ),
      ],
    );
  }
}

/// The last [count] days of the contribution graph for the strata, oldest
/// first, as (day name, plays). Days whose date can't be read are left out;
/// empty when no day in the window has a play, so the strata hides.
List<(String, int)> strataWindow(List<ContributionDay> days, int count, DateTime now) {
  final dated = <(DateTime, int)>[
    for (final d in days)
      if (DateTime.tryParse(d.date) case final at?) (DateTime(at.year, at.month, at.day), d.count),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final window = dated.length > count ? dated.sublist(dated.length - count) : dated;
  if (!window.any((d) => d.$2 > 0)) return const [];
  return [for (final d in window) (dayLabel(d.$1, now), d.$2)];
}

/// The first day of [period] as the server counts it: Monday for the week,
/// the 1st for the month, 89 days back for All Time.
DateTime periodStart(StatsPeriod period, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  return switch (period) {
    StatsPeriod.week => DateTime(today.year, today.month, today.day - (today.weekday - DateTime.monday)),
    StatsPeriod.month => DateTime(today.year, today.month, 1),
    StatsPeriod.all => DateTime(today.year, today.month, today.day - (period.trendDays - 1)),
  };
}

List<(DateTime, int)> _dated(List<ContributionDay> days) => <(DateTime, int)>[
      for (final d in days)
        if (DateTime.tryParse(d.date) case final at?) (DateTime(at.year, at.month, at.day), d.count),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

/// The days of [period] up to today, oldest first, as (day, plays): the same
/// window as the period's figures, so the sparkline and the day picker never
/// count other days than the big number above them.
List<(DateTime, int)> statsWindow(List<ContributionDay> days, StatsPeriod period, DateTime now) {
  final from = periodStart(period, now);
  final today = DateTime(now.year, now.month, now.day);
  return [
    for (final d in _dated(days))
      if (!d.$1.isBefore(from) && !d.$1.isAfter(today)) d,
  ];
}

/// The days of the period before this one (last week, last month), oldest
/// first; empty for All Time.
List<(DateTime, int)> previousWindow(List<ContributionDay> days, StatsPeriod period, DateTime now) {
  if (period == StatsPeriod.all) return const [];
  final end = periodStart(period, now);
  final start = switch (period) {
    StatsPeriod.week => DateTime(end.year, end.month, end.day - 7),
    _ => DateTime(end.year, end.month - 1, 1),
  };
  return [
    for (final d in _dated(days))
      if (!d.$1.isBefore(start) && d.$1.isBefore(end)) d,
  ];
}

/// Plays in the whole period before this one (last week, last month), from
/// the day history; null for All Time or with no history for those days.
int? previousPeriodPlays(List<ContributionDay> days, StatsPeriod period, DateTime now) {
  if (period == StatsPeriod.all) return null;
  final end = periodStart(period, now);
  final start = switch (period) {
    StatsPeriod.week => DateTime(end.year, end.month, end.day - 7),
    _ => DateTime(end.year, end.month - 1, 1),
  };
  final inRange = [
    for (final d in _dated(days))
      if (!d.$1.isBefore(start) && d.$1.isBefore(end)) d.$2,
  ];
  if (inRange.isEmpty) return null;
  return inRange.fold<int>(0, (a, b) => a + b);
}
