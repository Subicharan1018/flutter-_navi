import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/pointer_anchor.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/data/repositories/shuffle_repository.dart';
import 'package:navivibe/features/ai_shuffle/logic/shuffle_providers.dart';
import 'package:navivibe/features/social/data/social_models.dart' show CollabPlaylist;
import 'package:navivibe/features/social/logic/social_providers.dart' show collabListProvider, invitationCountProvider;
import 'package:navivibe/features/updates/logic/update_providers.dart' show updateCheckProvider;
import 'package:navivibe/models/album.dart';
import 'package:navivibe/models/artist.dart';
import 'package:navivibe/models/library_sort.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/library/artists_page.dart' show libraryArtistsProvider;
import 'package:navivibe/screens/library/desktop_library_page.dart';
import 'package:navivibe/screens/playlist_details_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/shell/desktop/desktop_layout.dart';

import '../helpers/test_utils.dart';
import '../widgets/mini_player_fakes.dart' show FakePlayer;

/// Sort on desktop (Windows, Linux, macOS and a wide browser): the Library page
/// and a playlist page remember their sort, and offer the dates the server keeps.

class _Settings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _Settings() : super(const SettingsState(serverUrl: 'https://music.example', username: 'admin', password: 'p'));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Svc extends Fake implements SubsonicService {
  @override
  Stream<String> get playlistUpdates => const Stream.empty();
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
  @override
  Future<List<Song>> getPlaylistSongs(String id, {bool forceRefresh = false}) async => [
        makeSong(id: 'a', title: 'Cherry', artist: 'Zed'),
        makeSong(id: 'b', title: 'Apple', artist: 'Mia'),
        makeSong(id: 'c', title: 'Banana', artist: 'Ann'),
      ];
}

class _NoSuggestions extends Fake implements ShuffleRepository {
  @override
  Future<List<({String id, String why})>> getPlaylistSuggestions(List<String> songIds,
          {int limit = 10, List<String> exclude = const []}) async =>
      const [];
}

Album _al(String id, String name, DateTime created) =>
    Album(id: id, name: name, artist: 'X', coverArt: id, songCount: 10, duration: 2400, year: 2016, created: created);

List<String> _order(WidgetTester tester, List<String> texts) {
  final ys = {for (final t in texts) t: tester.getTopLeft(find.text(t).first).dy};
  return [...texts]..sort((a, b) => ys[a]!.compareTo(ys[b]!));
}

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('hive_desktop_sort').path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });
  setUp(() {
    PlatformUtils.debugDesktopOverride = true;
    DesktopLayout.debugReset();
    DesktopLayout.setLibraryGrid(false);
  });

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PointerAnchor(
      child: ProviderScope(
        retry: (_, _) => null,
        overrides: [
          settingsProvider.overrideWith((ref) => _Settings()),
          playerProvider.overrideWith((ref) => FakePlayer(false)),
          updateCheckProvider.overrideWith((ref) async => null),
          invitationCountProvider.overrideWithValue(0),
          collabListProvider.overrideWith((ref) async => const <CollabPlaylist>[]),
          subsonicServiceProvider.overrideWithValue(_Svc()),
          playlistsProvider.overrideWith((ref) async => <Playlist>[]),
          libraryAlbumsProvider.overrideWith((ref) async => [
                _al('a1', 'Middle', DateTime(2025)),
                _al('a2', 'Newest', DateTime(2026)),
                _al('a3', 'Oldest', DateTime(2020)),
              ]),
          libraryArtistsProvider.overrideWith((ref) async => const <Artist>[]),
          isOfflineProvider.overrideWithValue(false),
          shuffleRepositoryProvider.overrideWithValue(_NoSuggestions()),
          allSongsProvider.overrideWith((ref) async => const <Song>[]),
        ],
        child: MaterialApp(
          theme: AppTheme.build(AppThemeTokens.fallback),
          builder: (c, w) => ThemeTokens(tokens: AppThemeTokens.fallback, child: w!),
          home: Scaffold(body: home),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('Library: albums by date added, newest first, and it is still so next time', (tester) async {
    await pump(tester, const DesktopLibraryPage());
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Library order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recently added'));
    await tester.pumpAndSettle();
    expect(_order(tester, ['Middle', 'Newest', 'Oldest']), ['Newest', 'Middle', 'Oldest']);
    expect(find.text('Recently added'), findsOneWidget, reason: 'the button says the sort in words');

    await tester.pumpWidget(const SizedBox());
    await pump(tester, const DesktopLibraryPage());
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    expect(_order(tester, ['Middle', 'Newest', 'Oldest']), ['Newest', 'Middle', 'Oldest']);
  });

  testWidgets('a playlist: a sort button above the table, headers follow it, remembered', (tester) async {
    final playlist = Playlist(id: 'dp1', name: 'Road Trip', comment: '', songCount: 3, duration: 600, owner: 'admin');
    await pump(tester, PlaylistDetailsScreen(playlist: playlist));
    expect(find.text('Playlist Order'), findsOneWidget);
    expect(_order(tester, ['Cherry', 'Apple', 'Banana']), ['Cherry', 'Apple', 'Banana']);

    await tester.tap(find.text('Title'));
    await tester.pumpAndSettle();
    expect(_order(tester, ['Cherry', 'Apple', 'Banana']), ['Apple', 'Banana', 'Cherry']);
    expect(HiveBoxes.prefs.get('playlist_sort_field_dp1'), LibrarySortField.name.index);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, PlaylistDetailsScreen(playlist: playlist));
    expect(_order(tester, ['Cherry', 'Apple', 'Banana']), ['Apple', 'Banana', 'Cherry']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
