import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/offline/logic/offline_library.dart';
import 'package:navivibe/features/offline/logic/offline_providers.dart';
import 'package:navivibe/features/offline/ui/downloaded_screen.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';

/// Downloaded › Playlists: your own first; other people's under "Shared with
/// you", the way the Library separates them.

class _Settings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _Settings() : super(const SettingsState(serverUrl: 'https://music.example', username: 'admin', password: ''));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Svc extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

Playlist _pl(String id, String name, String? owner) =>
    Playlist(id: id, name: name, comment: '', songCount: 5, duration: 900, owner: owner);

void main() {
  Future<void> pump(WidgetTester tester, List<PlaylistDownloads> playlists) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lib = DownloadedLibrary(playlists: playlists, albums: const [], artists: const [], songs: const []);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        settingsProvider.overrideWith((ref) => _Settings()),
        subsonicServiceProvider.overrideWithValue(_Svc()),
        downloadedLibraryProvider.overrideWith((ref) async => lib),
      ],
      child: ThemeTokens(tokens: AppThemeTokens.fallback, child: const MaterialApp(home: DownloadedPlaylistsPage())),
    ));
    await tester.pumpAndSettle();
  }

  double y(WidgetTester t, String s) => t.getTopLeft(find.text(s)).dy;

  testWidgets('yours first, then Shared with you', (tester) async {
    await pump(tester, [
      PlaylistDownloads(_pl('2', 'Maya Road Trip', 'maya'), 2, 5),
      PlaylistDownloads(_pl('1', 'Admin Gym', 'admin'), 5, 5),
    ]);
    expect(y(tester, 'Admin Gym'), lessThan(y(tester, 'Shared with you')));
    expect(y(tester, 'Shared with you'), lessThan(y(tester, 'Maya Road Trip')));
  });

  testWidgets('with only your own there is no Shared header', (tester) async {
    await pump(tester, [PlaylistDownloads(_pl('1', 'Admin Gym', 'admin'), 5, 5)]);
    expect(find.text('Shared with you'), findsNothing);
  });
}
