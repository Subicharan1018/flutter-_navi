import 'package:flutter/material.dart' show TextButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/physical_instruments.dart';
import '../../../core/theme.dart';
import '../../../providers/download_provider.dart';
import '../../../services/cache_settings_service.dart';
import '../../../services/play_cache.dart';
import '../../../widgets/art/navi_icons.dart';
import '../../../widgets/desktop_dialogs.dart' show showPlatformSheet;
import '../../../widgets/instruments/buffer_instruments.dart';
import '../../../widgets/ui/action_sheet.dart';
import '../../../widgets/ui/grouped_list.dart';

/// Bytes the played-songs cache uses; refreshes when files come or go.
final playCacheBytesProvider = FutureProvider.autoDispose<int>((ref) {
  final cache = PlayCache.instance;
  void listener() => ref.invalidateSelf();
  cache.revision.addListener(listener);
  ref.onDispose(() => cache.revision.removeListener(listener));
  return cache.sizeBytes();
});

/// The strip needs both numbers: no strip while the size is loading or with
/// no limit to measure against.
bool showCacheStrip({required int? usedBytes, required int limitMb}) => usedBytes != null && limitMb > 0;

/// Desktop storage row: the sediment strip, "600 MB of 1 GB" beside it, and
/// the Clear action at the end of the same row.
class CacheUsageRow extends StatelessWidget {
  const CacheUsageRow({
    super.key,
    required this.usedBytes,
    required this.limitMb,
    required this.usedText,
    required this.limitText,
    required this.onClear,
  });

  final int usedBytes;
  final int limitMb;
  final String usedText;
  final String limitText;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final amount = '$usedText of $limitText';
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.sm, Space.sm),
      child: Row(
        children: [
          Expanded(
            child: CacheSedimentStrip(
              usedRatio: (usedBytes / (limitMb * 1024 * 1024)).clamp(0.0, 1.0),
              usedText: '$amount used',
            ),
          ),
          const SizedBox(width: Space.md),
          ExcludeSemantics(
            child: Text(amount, style: t.footnote.copyWith(color: t.textPrimary, fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          const SizedBox(width: Space.sm),
          TextButton(
            onPressed: onClear,
            style: TextButton.styleFrom(foregroundColor: t.danger, minimumSize: const Size(56, 36)),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }
}

/// "Cached songs": how much room recently played songs take, the limit, and
/// a button to clear them. Downloads are separate and never touched here.
class PlayCacheSection extends ConsumerStatefulWidget {
  const PlayCacheSection({super.key});

  @override
  ConsumerState<PlayCacheSection> createState() => _PlayCacheSectionState();
}

class _PlayCacheSectionState extends ConsumerState<PlayCacheSection> {
  int _limitMb = CacheSettingsService().getMusicCacheMaxMb();
  bool _clearing = false;

  static String _label(int mb) => mb >= 1000 ? '${mb ~/ 1000} GB' : '$mb MB';

  Future<void> _chooseLimit() async {
    final pick = await showPlatformSheet<int>(
      context: context,
      title: 'Cache Limit',
      builder: (ctx) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SheetGroup(children: [
          for (final mb in CacheSettingsService.musicCacheSizeChoicesMb)
            SheetAction(
              label: _label(mb),
              icon: mb == _limitMb ? NaviGlyph.check : null,
              onTap: () => Navigator.of(ctx).pop(mb),
              keepOpen: true,
            ),
        ]),
      ),
    );
    if (pick == null) return;
    await CacheSettingsService().setMusicCacheMaxMb(pick);
    if (!mounted) return;
    setState(() => _limitMb = pick);
    await PlayCache.instance.evict(); // a lower limit takes effect now
  }

  Future<void> _clear() async {
    setState(() => _clearing = true);
    await PlayCache.instance.clear();
    if (!mounted) return;
    setState(() => _clearing = false);
    showToast(context, 'Cached songs cleared');
  }

  @override
  Widget build(BuildContext context) {
    final bytes = ref.watch(playCacheBytesProvider).asData?.value;
    final size = bytes == null ? '—' : ref.read(offlineServiceProvider).formatSize(bytes);
    final strip = physicalInstruments && showCacheStrip(usedBytes: bytes, limitMb: _limitMb);
    final clear = _clearing || (bytes ?? 0) == 0 ? null : _clear;
    return GroupedSection(
      header: 'Cached Songs',
      footer: 'Songs you play are kept so going back to them needs no data. '
          'The oldest are removed first when the limit is reached.',
      children: [
        // Desktop: one row holds the strip, the amount and Clear.
        if (strip)
          CacheUsageRow(
            usedBytes: bytes!,
            limitMb: _limitMb,
            usedText: size,
            limitText: _label(_limitMb),
            onClear: clear,
          )
        else
          GroupedRow(title: 'Cache Size', icon: NaviGlyph.signal, value: size, showChevron: false),
        GroupedRow(title: 'Cache Limit', icon: NaviGlyph.signal, value: _label(_limitMb), onTap: _chooseLimit),
        if (!strip)
          GroupedRow(
            title: 'Clear Cached Songs',
            destructive: true,
            showChevron: false,
            onTap: clear,
          ),
      ],
    );
  }
}
