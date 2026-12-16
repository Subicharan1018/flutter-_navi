import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/offline/logic/offline_library.dart';
import 'package:navivibe/features/offline/logic/offline_providers.dart';
import 'package:navivibe/features/offline/ui/downloaded_screen.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';

import '../../widgets/mini_player_fakes.dart' show FakePlayer, FakeSettings;

Song _s(String id, {String album = 'Live', String albumId = 'al1', String artist = 'Band'}) =>
    Song(id: id, title: 'Song $id', artist: artist, album: album, albumId: albumId, coverArt: '', duration: 200, track: 1, year: 2020);

class _Svc extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

void main() {
  final songs = [_s('1'), _s('2', album: 'Studio', albumId: 'al2', artist: 'Solo')];
  final lib = DownloadedLibrary(
    playlists: [
      PlaylistDownloads(Playlist(id: 'p1', name: 'Road trip', comment: '', songCount: 5, duration: 900), 2, 5),
    ],
    albums: downloadedAlbums(songs),
    artists: downloadedArtists(songs),
    songs: songs,
  );

  Future<void> pump(WidgetTester tester, Widget home, {int downloading = 0}) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        downloadedLibraryProvider.overrideWith((ref) async => lib),
        downloadingCountProvider.overrideWithValue(downloading),
        subsonicServiceProvider.overrideWithValue(_Svc()),
        playerProvider.overrideWith((ref) => FakePlayer(false)),
        settingsProvider.overrideWith((ref) => FakeSettings()),
      ],
      child: ThemeTokens(tokens: AppThemeTokens.fallback, child: MaterialApp(home: home)),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Downloaded lists Playlists, Artists, Albums and Songs with their counts', (tester) async {
    await pump(tester, const DownloadedScreen());
    expect(find.text('Playlists · 1'), findsOneWidget);
    expect(find.text('Artists · 2'), findsOneWidget);
    expect(find.text('Albums · 2'), findsOneWidget);
    expect(find.text('Songs · 2'), findsOneWidget);
    expect(find.textContaining('Downloading'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a Downloading row shows while songs are still coming in', (tester) async {
    await pump(tester, const DownloadedScreen(), downloading: 3);
    expect(find.text('Downloading · 3 songs'), findsOneWidget);
  });

  testWidgets('Downloaded Playlists says how many of each playlist are here', (tester) async {
    await pump(tester, const DownloadedPlaylistsPage());
    expect(find.text('Road trip'), findsOneWidget);
    expect(find.text('2 of 5 songs downloaded'), findsOneWidget);
  });
}
