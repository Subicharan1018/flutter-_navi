import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../models/download_state.dart';
import '../providers/download_provider.dart';
import '../utils/platform_utils.dart';
import 'art/navi_icons.dart';

/// A song's download state as one small glyph: a ring while it waits or
/// downloads, the filled download mark once it is on the device, an alert when
/// it failed, nothing otherwise. Shared by the phone row and the desktop table.
///
/// Watches only [songId]'s state, so another song's progress never rebuilds it.
class DownloadBadge extends ConsumerWidget {
  final String songId;

  /// Space around the glyph; takes no room while there is no glyph.
  final EdgeInsetsGeometry padding;
  const DownloadBadge({super.key, required this.songId, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(downloadStateProvider.select((m) => m[songId]));
    if (state == null || state.status == SongDownloadStatus.notDownloaded) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final desktop = PlatformUtils.isDesktop;

    final (label, glyph) = switch (state.status) {
      // On a desktop a waiting song shows a still ring: a window can hold dozens
      // of them, and only the ones downloading should move.
      SongDownloadStatus.queued => ('Waiting to download', _ring(t, desktop ? 0 : null, track: desktop)),
      SongDownloadStatus.downloading => ('Downloading', _ring(t, state.progress > 0 ? state.progress : null, track: desktop)),
      SongDownloadStatus.failed => ('Download failed', NaviIcon(NaviGlyph.alert, size: 15, color: t.danger)),
      _ => ('Downloaded', NaviIcon(NaviGlyph.downloadCircle, size: 15, color: t.textSecondary, filled: true)),
    };

    Widget badge = Semantics(label: label, excludeSemantics: true, child: glyph);
    // A tooltip is for a mouse; on a phone it would take the row's long-press.
    if (desktop) badge = Tooltip(message: label, excludeFromSemantics: true, child: badge);
    return Padding(padding: padding, child: badge);
  }

  Widget _ring(AppThemeTokens t, double? value, {required bool track}) => SizedBox(
    width: 14,
    height: 14,
    child: CircularProgressIndicator(
      value: value,
      strokeWidth: 1.6,
      color: t.textSecondary,
      backgroundColor: track ? t.textSecondary.withValues(alpha: 0.35) : null,
    ),
  );
}
