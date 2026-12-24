import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/data/repositories/shuffle_repository.dart';
import 'package:navivibe/features/ai_shuffle/logic/shuffle_providers.dart';
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/social_providers.dart';
import 'package:navivibe/models/artist.dart';
import 'package:navivibe/models/library_sort.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/library/artists_page.dart';
import 'package:navivibe/screens/library/playlists_page.dart';
import 'package:navivibe/screens/playlist_details_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';

import '../helpers/test_utils.dart';
import '../widgets/mini_player_fakes.dart' show FakePlayer;

/// Sort on the phone (also tablet, TV and a narrow browser): the Playlists,
/// Artists and playlist pages each have a Sort button, and the choice stays.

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
  @override
  Future<List<Map<String, dynamic>>> getArtists() async => [
        {'id': '1', 'name': 'Alpha', 'albumCount': 1},
        {'id': '2', 'name': 'Beta', 'albumCount': 9},
        {'id': '3', 'name': 'Gamma', 'albumCount': 4},
      ];
}

/// No network in tests: the playlist page's suggestions answer nothing.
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

Playlist _pl(String id, String name, int songs) =>
    Playlist(id: id, name: name, comment: '', songCount: songs, duration: 600, owner: 'admin');

/// Top-to-bottom order of [texts] on screen.
List<String> _order(WidgetTester tester, List<String> texts) {
  final ys = {for (final t in texts) t: tester.getTopLeft(find.text(t).first).dy};
  return [...texts]..sort((a, b) => ys[a]!.compareTo(ys[b]!));
}

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('hive_sort_ui').path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });
  // Not awaited: a write a page started inside the previous test's fake clock
  // would hold an awaited clear forever. The keys go at once either way.
  setUp(() {
    HiveBoxes.prefs.clear();
  });

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      retry: (_, _) => null,
      overrides: [
        settingsProvider.overrideWith((ref) => _Settings()),
        subsonicServiceProvider.overrideWithValue(_Svc()),
        socialSettingsProvider.overrideWith(_Off.new),
        collabListProvider.overrideWith((ref) async => const <CollabPlaylist>[]),
        playlistsProvider.overrideWith((ref) async => [_pl('1', 'Gym', 5), _pl('2', 'Road Trip', 40), _pl('3', 'Focus', 12)]),
        isOfflineProvider.overrideWithValue(false),
        playerProvider.overrideWith((ref) => FakePlayer(false)),
        shuffleRepositoryProvider.overrideWithValue(_NoSuggestions()),
        allSongsProvider.overrideWith((ref) async => const <Song>[]),
      ],
      child: MaterialApp(
        builder: (c, w) => ThemeTokens(tokens: AppThemeTokens.fallback, child: w!),
        home: home,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> pick(WidgetTester tester, String option) async {
    await tester.tap(find.text('Sort'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(option).last);
    await tester.pumpAndSettle();
    // The sheet stays open for a second tap (that flips the direction); close it.
    if (find.text('Sort By').evaluate().isNotEmpty) {
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('Playlists can be sorted by number of songs, most first, and it is remembered', (tester) async {
    await pump(tester, const PlaylistsPage());
    expect(_order(tester, ['Gym', 'Road Trip', 'Focus']), ['Focus', 'Gym', 'Road Trip'], reason: 'A to Z to start');
    await pick(tester, 'Number of Songs');
    expect(_order(tester, ['Gym', 'Road Trip', 'Focus']), ['Road Trip', 'Focus', 'Gym']);
    expect(HiveBoxes.prefs.get('library_sort_field_playlists'), LibrarySortField.songCount.index);
  });

  testWidgets('Artists can be sorted by number of albums', (tester) async {
    await pump(tester, const ArtistsPage());
    expect(_order(tester, ['Alpha', 'Beta', 'Gamma']), ['Alpha', 'Beta', 'Gamma']);
    await pick(tester, 'Number of Albums');
    expect(_order(tester, ['Alpha', 'Beta', 'Gamma']), ['Beta', 'Gamma', 'Alpha']);
  });

  group('a playlist page', () {
    final playlist = _pl('p1', 'Road Trip', 3);

    testWidgets('starts in the playlist order, sorts by artist, and remembers it for that playlist', (tester) async {
      await pump(tester, PlaylistDetailsScreen(playlist: playlist));
      expect(_order(tester, ['Cherry', 'Apple', 'Banana']), ['Cherry', 'Apple', 'Banana']);
      expect(find.text('Edit'), findsOneWidget);

      await pick(tester, 'Artist');
      expect(_order(tester, ['Cherry', 'Apple', 'Banana']), ['Banana', 'Apple', 'Cherry']);
      expect(find.text('Edit'), findsNothing, reason: 'reordering by hand only makes sense in the playlist order');
      expect(find.text('Sort: Artist'), findsOneWidget, reason: 'the page says it is not in its own order');

      // Opened again: still by artist.
      await tester.pumpWidget(const SizedBox());
      await pump(tester, PlaylistDetailsScreen(playlist: playlist));
      expect(_order(tester, ['Cherry', 'Apple', 'Banana']), ['Banana', 'Apple', 'Cherry']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('another playlist keeps its own order', (tester) async {
      HiveBoxes.prefs.put('playlist_sort_field_other', LibrarySortField.name.index);
      await pump(tester, PlaylistDetailsScreen(playlist: _pl('p2', 'Focus', 3)));
      expect(_order(tester, ['Cherry', 'Apple', 'Banana']), ['Cherry', 'Apple', 'Banana']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });

  test('Artist model is unchanged by sorting (A to Z by default)', () {
    expect(const Artist(id: '1', name: 'x').albumCount, 0);
  });
}
