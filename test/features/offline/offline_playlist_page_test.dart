import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/models/download_state.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/download_provider.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/playlist_details_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';

import '../../helpers/test_utils.dart';
import '../../widgets/mini_player_fakes.dart' show FakePlayer, FakeSettings;

class _OneDownloaded extends DownloadStateNotifier {
  @override
  Map<String, SongDownloadState> build() => {'b': const SongDownloadState(songId: 'b', status: SongDownloadStatus.downloaded)};
}

class _Svc extends Fake implements SubsonicService {
  @override
  Stream<String> get playlistUpdates => const Stream.empty();
  @override
  Future<List<Song>> getPlaylistSongs(String id, {bool forceRefresh = false}) async =>
      [makeSong(id: 'a', title: 'Not here'), makeSong(id: 'b', title: 'On the phone'), makeSong(id: 'c', title: 'Also not here')];
  @override
  Future<List<Playlist>> getPlaylists() async => throw const SocketException('offline');
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('hive_offline_pl').path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });

  Future<void> pump(WidgetTester tester, {required bool offline}) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      retry: (_, _) => null,
      overrides: [
        isOfflineProvider.overrideWithValue(offline),
        subsonicServiceProvider.overrideWithValue(_Svc()),
        downloadStateProvider.overrideWith(_OneDownloaded.new),
        playerProvider.overrideWith((ref) => FakePlayer(false)),
        settingsProvider.overrideWith((ref) => FakeSettings()),
      ],
      child: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: MaterialApp(
          home: PlaylistDetailsScreen(playlist: Playlist(id: 'p1', name: 'Road trip', comment: '', songCount: 3, duration: 540)),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('offline, a playlist shows only its songs on this device, and says so', (tester) async {
    await pump(tester, offline: true);
    expect(find.text('On the phone'), findsOneWidget);
    expect(find.text('Not here'), findsNothing);
    expect(find.text('Also not here'), findsNothing);
    expect(find.text('Showing 1 of 3 songs, the ones on this device'), findsOneWidget);
    expect(find.text('Edit'), findsNothing, reason: 'changes can\'t be saved offline');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('online, every song shows as before', (tester) async {
    await pump(tester, offline: false);
    expect(find.text('Not here'), findsOneWidget);
    expect(find.text('On the phone'), findsOneWidget);
    expect(find.textContaining('on this device'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
