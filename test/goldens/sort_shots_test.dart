/// Screenshots of the sort options (phone 390x844 @2x, desktop 1280x800 @1.5x),
/// for a look by eye. Not goldens: nothing is compared. Runs only when
/// SORT_SHOTS_DIR names a folder:
///
///   SORT_SHOTS_DIR=/tmp/shots flutter test test/goldens/sort_shots_test.dart
@Tags(['golden'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/pointer_anchor.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/data/repositories/shuffle_repository.dart';
import 'package:navivibe/features/ai_shuffle/logic/shuffle_providers.dart';
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/social_providers.dart';
import 'package:navivibe/features/updates/logic/update_providers.dart' show updateCheckProvider;
import 'package:navivibe/models/album.dart';
import 'package:navivibe/models/library_sort.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/library/albums_page.dart';
import 'package:navivibe/screens/library/artists_page.dart';
import 'package:navivibe/screens/library/desktop_library_page.dart';
import 'package:navivibe/screens/library/playlists_page.dart';
import 'package:navivibe/screens/playlist_details_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/shell/desktop/desktop_layout.dart';

import 'golden_fonts.dart';

final _dir = Platform.environment['SORT_SHOTS_DIR'];
final _key = GlobalKey();

class _Settings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _Settings() : super(const SettingsState(serverUrl: 'https://music.example', username: 'me', password: 'p'));
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

class _Player extends StateNotifier<PlayerState> implements PlayerNotifier {
  _Player()
      : super(const PlayerState(
          queue: [],
          currentIndex: -1,
          isPlaying: false,
          shuffleMode: false,
          autoplayMode: false,
          repeatMode: LoopMode.off,
          starredIds: [],
          history: [],
        ));
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

Song _song(String id, String title, String artist, String album, int dur, DateTime added, {int plays = 0, DateTime? played}) => Song(
      id: id,
      title: title,
      artist: artist,
      album: album,
      coverArt: '',
      duration: dur,
      track: 1,
      year: 2020,
      created: added,
      playCount: plays,
      lastPlayed: played,
    );

final _songs = [
  _song('1', 'Northern Lights', 'Aurora Vale', 'Polar Nights', 245, DateTime(2025, 3, 2), plays: 14),
  _song('2', 'Coastline', 'Marlow', 'Tides', 198, DateTime(2026, 11, 20), plays: 3),
  _song('3', 'Paper Planes', 'June & The Kites', 'Sky Notes', 212, DateTime(2024, 6, 9), plays: 30),
  _song('4', 'Afterglow', 'Bright Static', 'Neon Rain', 301, DateTime(2026, 2, 14), plays: 8),
  _song('5', 'Wildflower', 'Aurora Vale', 'Meadow', 176, DateTime(2023, 9, 1), plays: 21),
  _song('6', 'Quiet Hours', 'Marlow', 'Tides', 264, DateTime(2025, 12, 5), plays: 1),
];

class _Svc extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
  @override
  Future<List<Song>> getPlaylistSongs(String id, {bool forceRefresh = false}) async => _songs;
  @override
  Future<List<Map<String, dynamic>>> getArtists() async => [
        {'id': '1', 'name': 'Aurora Vale', 'albumCount': 4},
        {'id': '2', 'name': 'Bright Static', 'albumCount': 2},
        {'id': '3', 'name': 'June & The Kites', 'albumCount': 7},
        {'id': '4', 'name': 'Marlow', 'albumCount': 3},
      ];
}

class _NoSuggestions extends Fake implements ShuffleRepository {
  @override
  Future<List<({String id, String why})>> getPlaylistSuggestions(List<String> songIds,
          {int limit = 10, List<String> exclude = const []}) async =>
      const [];
}

class _Off extends SocialSettingsNotifier {
  @override
  Future<SocialSettings> build() async => const SocialSettings(enabled: false);
}

Playlist _pl(String id, String name, int songs, int dur, DateTime made, DateTime changed) =>
    Playlist(id: id, name: name, comment: '', songCount: songs, duration: dur, owner: 'me', created: made, changed: changed);

final _playlists = [
  _pl('1', 'Morning Run', 24, 5400, DateTime(2024, 1, 4), DateTime(2026, 12, 18)),
  _pl('2', 'Road Trip', 61, 14400, DateTime(2025, 6, 1), DateTime(2026, 8, 2)),
  _pl('3', 'Focus', 40, 9000, DateTime(2023, 3, 9), DateTime(2026, 12, 21)),
  _pl('4', 'Rainy Sunday', 12, 2700, DateTime(2026, 10, 30), DateTime(2026, 11, 1)),
];

Album _al(String id, String name, String artist, int year, DateTime added, {int plays = 0, DateTime? played}) =>
    Album(id: id, name: name, artist: artist, coverArt: '', songCount: 10, duration: 2600, year: year, created: added, playCount: plays, lastPlayed: played);

final _albums = [
  _al('a1', 'Polar Nights', 'Aurora Vale', 2019, DateTime(2024, 2, 1), plays: 40, played: DateTime(2026, 12, 20)),
  _al('a2', 'Tides', 'Marlow', 2022, DateTime(2026, 11, 20), plays: 6, played: DateTime(2026, 12, 2)),
  _al('a3', 'Sky Notes', 'June & The Kites', 2016, DateTime(2023, 5, 5), plays: 88),
  _al('a4', 'Neon Rain', 'Bright Static', 2025, DateTime(2026, 2, 14), plays: 12, played: DateTime(2026, 10, 9)),
];

final _overrides = [
  settingsProvider.overrideWith((ref) => _Settings()),
  playerProvider.overrideWith((ref) => _Player()),
  subsonicServiceProvider.overrideWithValue(_Svc()),
  socialSettingsProvider.overrideWith(_Off.new),
  collabListProvider.overrideWith((ref) async => const <CollabPlaylist>[]),
  invitationCountProvider.overrideWithValue(0),
  updateCheckProvider.overrideWith((ref) async => null),
  playlistsProvider.overrideWith((ref) async => _playlists),
  libraryAlbumsProvider.overrideWith((ref) async => _albums),
  isOfflineProvider.overrideWithValue(false),
  shuffleRepositoryProvider.overrideWithValue(_NoSuggestions()),
  allSongsProvider.overrideWith((ref) async => const <Song>[]),
];

Future<void> _save(WidgetTester tester, String name, double dpr) async {
  await tester.pump(const Duration(milliseconds: 600));
  final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final ui.Image img = await boundary.toImage(pixelRatio: dpr);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _pump(WidgetTester tester, Widget home, {required Size size, required double dpr, bool scaffold = false}) async {
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
  final tokens = AppThemeTokens.fallback;
  await tester.pumpWidget(PointerAnchor(
    child: ProviderScope(
      retry: (_, _) => null,
      overrides: _overrides,
      child: RepaintBoundary(
        key: _key,
        child: ThemeTokens(
          tokens: tokens,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.build(tokens),
            home: scaffold ? Scaffold(body: home) : home,
          ),
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  late Directory hive;
  setUpAll(() async {
    await loadGoldenFonts();
    hive = Directory.systemTemp.createTempSync('sort_shots_hive');
    Hive.init(hive.path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  final skip = _dir == null;
  const phone = Size(390, 844);
  const desktop = Size(1280, 800);

  Future<void> openSort(WidgetTester tester) async {
    await tester.tap(find.text('Sort'));
    await tester.pumpAndSettle();
  }

  group('phone', () {
    setUp(() => PlatformUtils.debugDesktopOverride = false);

    testWidgets('playlists', skip: skip, (tester) async {
      HiveBoxes.prefs.put('library_sort_field_playlists', LibrarySortField.updated.index);
      HiveBoxes.prefs.put('library_sort_dir_playlists', LibrarySortDirection.desc.index);
      await _pump(tester, const PlaylistsPage(), size: phone, dpr: 2);
      await _save(tester, 'phone_1_playlists_recently_updated', 2);
      await openSort(tester);
      await _save(tester, 'phone_2_playlists_sort_sheet', 2);
    });

    testWidgets('artists', skip: skip, (tester) async {
      await _pump(tester, const ArtistsPage(), size: phone, dpr: 2);
      await openSort(tester);
      await _save(tester, 'phone_3_artists_sort_sheet', 2);
    });

    testWidgets('albums', skip: skip, (tester) async {
      await _pump(tester, const AlbumsPage(), size: phone, dpr: 2);
      await openSort(tester);
      await _save(tester, 'phone_4_albums_sort_sheet', 2);
    });

    testWidgets('a playlist', skip: skip, (tester) async {
      final p = _playlists[1];
      await _pump(tester, PlaylistDetailsScreen(playlist: p), size: phone, dpr: 2);
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -380));
      await tester.pumpAndSettle();
      await _save(tester, 'phone_5_playlist_in_playlist_order', 2);
      await openSort(tester);
      await _save(tester, 'phone_6_playlist_sort_sheet', 2);
      await tester.tap(find.text('Artist').last);
      await tester.pumpAndSettle();
      await _save(tester, 'phone_7_playlist_by_artist', 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });

  group('desktop', () {
    setUp(() {
      PlatformUtils.debugDesktopOverride = true;
      DesktopLayout.debugReset();
      DesktopLayout.setLibraryGrid(false);
    });

    testWidgets('library albums', skip: skip, (tester) async {
      await _pump(tester, const DesktopLibraryPage(), size: desktop, dpr: 1.5, scaffold: true);
      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Library order'));
      await tester.pumpAndSettle();
      await _save(tester, 'desktop_1_library_albums_sort_menu', 1.5);
      await tester.tap(find.text('Recently added'));
      await tester.pumpAndSettle();
      await _save(tester, 'desktop_2_library_albums_recently_added', 1.5);
    });

    testWidgets('library playlists', skip: skip, (tester) async {
      await _pump(tester, const DesktopLibraryPage(), size: desktop, dpr: 1.5, scaffold: true);
      await tester.tap(find.text('Library order'));
      await tester.pumpAndSettle();
      await _save(tester, 'desktop_3_library_playlists_sort_menu', 1.5);
    });

    testWidgets('a playlist', skip: skip, (tester) async {
      await _pump(tester, PlaylistDetailsScreen(playlist: _playlists[2]), size: desktop, dpr: 1.5, scaffold: true);
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Playlist Order'));
      await tester.pumpAndSettle();
      await _save(tester, 'desktop_4_playlist_sort_menu', 1.5);
      await tester.tap(find.text('Recently Added').last);
      await tester.pumpAndSettle();
      await _save(tester, 'desktop_5_playlist_recently_added', 1.5);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });
}
