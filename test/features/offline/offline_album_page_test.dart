import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/models/album.dart';
import 'package:navivibe/models/download_state.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/offline_service.dart';
import 'package:navivibe/providers/download_provider.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/album_details_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';

import '../../widgets/mini_player_fakes.dart' show FakePlayer, FakeSettings;

Song _s(String id, String title, int track, {String albumId = 'al1'}) =>
    Song(id: id, title: title, artist: 'Band', album: 'Live', albumId: albumId, coverArt: 'al1', duration: 200, track: track, year: 2020);

class _OneDownloaded extends DownloadStateNotifier {
  @override
  Map<String, SongDownloadState> build() => {'b': const SongDownloadState(songId: 'b', status: SongDownloadStatus.downloaded)};
}

class _Offline extends Fake implements OfflineService {
  @override
  final coversChanged = ValueNotifier<int>(0);
  @override
  Future<List<Song>> getDownloadedSongsMetadata() async => [_s('b', 'Second song', 2), _s('z', 'Other album', 1, albumId: 'al9')];
}

class _Svc extends Fake implements SubsonicService {
  @override
  Future<({Album album, List<Song> songs})> getAlbumDetails(String id) async => throw const SocketException('offline');
  @override
  Future<List<Album>> getArtistAlbums(String artistId) async => const [];
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('hive_offline_al').path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });

  testWidgets('offline, an album opens from its downloaded songs and says how many are here', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      retry: (_, _) => null,
      overrides: [
        isOfflineProvider.overrideWithValue(true),
        subsonicServiceProvider.overrideWithValue(_Svc()),
        offlineServiceProvider.overrideWithValue(_Offline()),
        downloadStateProvider.overrideWith(_OneDownloaded.new),
        playerProvider.overrideWith((ref) => FakePlayer(false)),
        settingsProvider.overrideWith((ref) => FakeSettings()),
      ],
      child: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: MaterialApp(
          home: AlbumDetailsScreen(album: Album(id: 'al1', name: 'Live', artist: 'Band', coverArt: 'al1', songCount: 10, duration: 2000)),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Couldn’t load this album'), findsNothing);
    expect(find.text('Second song'), findsOneWidget);
    expect(find.text('Other album'), findsNothing);
    expect(find.text('Showing 1 of 10 songs, the ones on this device'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
