// The playlist header's download button and the phone row's download mark.
// The desktop table's marks are in song_table_test.dart.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/models/download_state.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/download_provider.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/art/navi_icons.dart';
import 'package:navivibe/widgets/download_badge.dart';
import 'package:navivibe/widgets/ui/collection_hero.dart';

import '../helpers/test_utils.dart';

class _Downloads extends DownloadStateNotifier {
  final asked = <String>[];
  @override
  Map<String, SongDownloadState> build() => const {};
  void put(Map<String, SongDownloadStatus> all) =>
      state = {for (final e in all.entries) e.key: SongDownloadState(songId: e.key, status: e.value)};
  @override
  Future<void> downloadPlaylist(List<Song> songs) async => asked.addAll([for (final s in songs) s.id]);
}

void main() {
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  Future<_Downloads> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [downloadStateProvider.overrideWith(_Downloads.new)],
      child: MaterialApp(
        theme: AppTheme.build(AppThemeTokens.fallback),
        builder: (c, child) => ThemeTokens(tokens: AppThemeTokens.fallback, child: child!),
        home: Scaffold(body: Center(child: child)),
      ),
    ));
    return ProviderScope.containerOf(tester.element(find.byType(Center).first)).read(downloadStateProvider.notifier) as _Downloads;
  }

  Finder glyph(NaviGlyph g) => find.byWidgetPredicate((w) => w is NaviIcon && w.glyph == g);

  testWidgets('the header button goes arrow, ring, check, and back to a working arrow when songs failed', (tester) async {
    final d = await pump(tester, CollectionDownloadButton(songs: [makeSong(id: 'a'), makeSong(id: 'b')]));
    expect(glyph(NaviGlyph.download), findsOneWidget);

    d.put({'a': SongDownloadStatus.downloaded, 'b': SongDownloadStatus.downloading});
    await tester.pump();
    expect(tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).value, 0.75);

    d.put({'a': SongDownloadStatus.downloaded, 'b': SongDownloadStatus.downloaded});
    await tester.pump();
    expect(glyph(NaviGlyph.check), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    d.put({'a': SongDownloadStatus.downloaded, 'b': SongDownloadStatus.failed});
    await tester.pump();
    await tester.tap(glyph(NaviGlyph.download));
    await tester.pump(const Duration(seconds: 1));
    expect(d.asked, ['a', 'b']);
  });

  testWidgets('on a phone the mark has no tooltip (a long-press opens the song menu), but is read out', (tester) async {
    PlatformUtils.debugDesktopOverride = false;
    final d = await pump(tester, const DownloadBadge(songId: 'a'));
    expect(tester.getSize(find.byType(DownloadBadge)), Size.zero);
    d.put({'a': SongDownloadStatus.downloaded});
    await tester.pump();
    expect(glyph(NaviGlyph.downloadCircle), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);
    expect(find.bySemanticsLabel('Downloaded'), findsOneWidget);
    d.put({'a': SongDownloadStatus.queued});
    await tester.pump();
    expect(tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).value, isNull);
  });
}
