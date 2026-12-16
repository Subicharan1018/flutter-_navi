import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme.dart';
import '../../../utils/platform_utils.dart';
import '../../../widgets/art/navi_icons.dart';
import '../../../widgets/instruments/latency_oscilloscope.dart';
import '../../../widgets/ui/action_sheet.dart' show showToast;
import '../../../widgets/ui/grouped_list.dart';
import '../../../widgets/ui/large_title_page.dart';
import '../../../widgets/ui/navi_icon_button.dart';
import '../logic/latency_history.dart';
import '../logic/status_model.dart';
import '../logic/status_providers.dart';

/// Settings > About > Connection & status: every service the app leans on,
/// checked when the page opens and again on request. Phone and Windows share
/// this page; [GroupedSection] switches to flat desktop rows by itself.
class StatusScreen extends ConsumerWidget {
  const StatusScreen({super.key});

  Future<void> _copy(BuildContext context, WidgetRef ref) async {
    final text = buildDiagnostics(
      rows: ref.read(statusControllerProvider),
      appVersion: ref.read(statusAppVersionProvider).asData?.value ?? 'unknown',
      platform: statusPlatform(),
      now: ref.read(statusClockProvider)(),
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showToast(context, 'Diagnostics copied');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final rows = ref.watch(statusControllerProvider);
    final version = ref.watch(statusAppVersionProvider).asData?.value ?? '…';
    final now = ref.read(statusClockProvider)();
    final ctl = ref.read(statusControllerProvider.notifier);
    final checking = rows.any((r) => r.busy);
    final latencies = [
      for (final row in rows)
        if (row.latency != null) row.latency!,
    ];
    final currentLatency = latencies.isEmpty
        ? null
        : latencies.reduce((a, b) => a >= b ? a : b);
    // Reply times measured in this run of the app; a service shows on the
    // scope once it has been checked twice (one point is not a line).
    final history = ref.watch(latencyHistoryProvider);
    final traces = [
      for (final r in rows)
        if ((history[r.id]?.length ?? 0) >= 2) ServiceTrace(label: r.title, samples: history[r.id]!),
    ];
    final summary = checking
        ? 'Checking services…'
        : currentLatency == null
            ? 'Current latency unavailable'
            : 'Current latency ${formatLatency(currentLatency)}';

    return LargeTitlePage(
      title: 'Connection & status',
      clearPlayer: false,
      // Desktop: the page's two actions sit beside the title, so they stay in
      // view however many services are listed.
      trailing: PlatformUtils.isDesktop
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                NaviIconButton(
                  key: const ValueKey('refresh-all'),
                  glyph: NaviGlyph.signal,
                  tooltip: checking ? 'Checking…' : 'Check everything again',
                  onTap: checking ? null : ctl.refreshAll,
                ),
                NaviIconButton(
                  key: const ValueKey('copy-diagnostics'),
                  glyph: NaviGlyph.doc,
                  tooltip: 'Copy diagnostics',
                  onTap: () => _copy(context, ref),
                ),
              ],
            )
          : null,
      onRefresh: ctl.refreshAll,
      slivers: [
        SliverList.list(children: [
          if (PlatformUtils.isDesktop)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.gutter, Space.sm, Space.gutter, Space.xs),
              child: Semantics(
                header: true,
                label: summary,
                child: Text(summary, style: t.footnote.copyWith(color: t.textMuted)),
              ),
            ),
          if (traces.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.gutter, Space.xs, Space.gutter, Space.sm),
              child: LatencyOscilloscope(traces: traces),
            ),
          GroupedSection(
            header: 'Services',
            footer: 'Checked when this page opens, and when you refresh or retry. Nothing runs in the background.',
            children: [
              for (final r in rows)
                GroupedRow(
                  key: ValueKey('status-${r.id}'),
                  title: r.title,
                  subtitle: [
                    if (r.detail.isNotEmpty) r.detail,
                    'Checked ${formatAgo(r.checkedAt, now)}',
                  ].join('\n'),
                  value: r.level.label,
                  valueColor: switch (r.level) {
                    HealthLevel.ok => t.positive,
                    HealthLevel.slow => t.warning,
                    HealthLevel.down => t.danger,
                    _ => null,
                  },
                  trailing: CupertinoButton(
                    key: ValueKey('retry-${r.id}'),
                    padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                    minimumSize: const Size(44, 36),
                    onPressed: r.busy ? null : () => ctl.retry(r.id),
                    child: Text('Retry', style: t.body.copyWith(color: r.busy ? t.textMuted : t.accent)),
                  ),
                ),
            ],
          ),
          GroupedSection(
            header: 'This app',
            children: [
              GroupedRow(title: 'Version', value: version),
              if (!PlatformUtils.isDesktop)
              GroupedRow(
                key: const ValueKey('refresh-all'),
                title: checking ? 'Checking…' : 'Check everything again',
                icon: NaviGlyph.signal,
                onTap: checking ? null : ctl.refreshAll,
                showChevron: false,
              ),
              if (!PlatformUtils.isDesktop)
                GroupedRow(
                  key: const ValueKey('copy-diagnostics'),
                  title: 'Copy diagnostics',
                  subtitle: 'A report for support. Passwords and tokens are never included.',
                  icon: NaviGlyph.doc,
                  onTap: () => _copy(context, ref),
                  showChevron: false,
                ),
            ],
          ),
        ]),
      ],
    );
  }
}
