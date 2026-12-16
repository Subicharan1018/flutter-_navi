// Search results: what the search names exactly leads as the Top Result, and
// the songs show a short list first so the albums and artists below are in reach.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/local_library/logic/local_library_providers.dart';
import 'package:navivibe/features/online_fetch/logic/online_fetch_providers.dart';
import 'package:navivibe/lyrics/controllers/lyrics_search_provider.dart';
import 'package:navivibe/models/album.dart';
import 'package:navivibe/models/artist.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/search_results.dart';
import 'package:navivibe/providers/composer_provider.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/search_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/search_screen.dart';
import 'package:navivibe/utils/platform_utils.dart';

import '../../helpers/test_utils.dart';
import '../../widgets/mini_player_fakes.dart' show FakeSettings, FakeSubsonic;

Playlist _list(String id, String name) => Playlist(id: id, name: name, comment: '', songCount: 3, duration: 600);

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('hive_search_top').path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  Future<void> pump(WidgetTester tester, String query, SearchResults results, {bool desktop = false}) async {
    PlatformUtils.debugDesktopOverride = desktop;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(desktop ? 1200 : 390, 9000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        searchQueryProvider.overrideWith((ref) => query),
        searchProvider.overrideWith((ref, q) async => results),
        composerSearchProvider.overrideWith((ref, q) => const []),
        lyricsSearchProvider.overrideWith((ref, q) async => const []),
        localSearchProvider.overrideWith((ref, q) async => const []),
        onlineFetchEnabledProvider.overrideWith((ref) async => false),
        playlistsProvider.overrideWith((ref) async => [_list('p1', 'Monsoon Drive'), _list('p2', 'Gym')]),
        subsonicServiceProvider.overrideWithValue(FakeSubsonic()),
        settingsProvider.overrideWith((ref) => FakeSettings()),
      ],
      child: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: MaterialApp(theme: AppTheme.build(AppThemeTokens.fallback), home: const SearchScreen()),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  double y(WidgetTester t, String s) => t.getTopLeft(find.text(s).first).dy;

  final many = [for (var i = 0; i < 30; i++) makeSong(id: 's$i', title: 'Anirudh song $i')];
  final artist = Artist(id: 'r1', name: 'Anirudh', albumCount: 4);
  final album = Album(id: 'a1', name: 'Leo', artist: 'Anirudh', coverArt: 'a1', songCount: 12, duration: 2400, year: 2023);

  testWidgets('an artist named exactly leads as the Top Result, above the songs', (tester) async {
    await pump(tester, 'anirudh', SearchResults(songs: many, albums: [album], artists: [artist]));
    expect(find.text('Top Result'), findsOneWidget);
    expect(y(tester, 'Top Result'), lessThan(y(tester, 'Songs')));
    // The artist is the top result's row, right under its header.
    expect(y(tester, 'Anirudh'), lessThan(y(tester, 'Songs')));
    await close(tester);
  });

  testWidgets('with no exact name, there is no Top Result and songs lead', (tester) async {
    await pump(tester, 'anir', SearchResults(songs: many, albums: [album], artists: [artist]));
    expect(find.text('Top Result'), findsNothing);
    await close(tester);
  });

  testWidgets('a long song list shows 8 first, with Show all', (tester) async {
    await pump(tester, 'anir', SearchResults(songs: many, albums: [album], artists: [artist]));
    expect(find.text('Anirudh song 7'), findsOneWidget);
    expect(find.text('Anirudh song 8'), findsNothing);
    expect(find.text('Show all 30 songs'), findsOneWidget);
    // The albums and artists are now within reach, right below the short list.
    expect(y(tester, 'Albums'), lessThan(y(tester, 'Show all 30 songs') + 200));
    await tester.tap(find.text('Show all 30 songs'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Anirudh song 29'), findsOneWidget);
    expect(find.text('Show all 30 songs'), findsNothing);
    await close(tester);
  });

  testWidgets('desktop shows 10 songs first', (tester) async {
    await pump(tester, 'anir', SearchResults(songs: many, albums: [album], artists: [artist]), desktop: true);
    expect(find.text('Anirudh song 9'), findsOneWidget);
    expect(find.text('Anirudh song 10'), findsNothing);
    expect(find.text('Show all 30 songs'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a short song list has no Show all', (tester) async {
    await pump(tester, 'anir', SearchResults(songs: many.take(5).toList(), albums: const [], artists: const []));
    expect(find.textContaining('Show all'), findsNothing);
    await close(tester);
  });
}
