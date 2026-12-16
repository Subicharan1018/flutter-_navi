import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/offline/logic/offline_library.dart';
import 'package:navivibe/features/offline/logic/offline_providers.dart';
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/social_providers.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/library/playlists_page.dart';
import 'package:navivibe/services/subsonic_service.dart';

/// Offline, the Playlists page lists only playlists that hold songs on this
/// device, as Apple Music does, and says so in one line.

class _FakeSettings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _FakeSettings() : super(const SettingsState(serverUrl: 'https://music.example', username: 'admin', password: 'p'));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeSubsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

// No network in tests: social is off and lists nothing.
class _Off extends SocialSettingsNotifier {
  @override
  Future<SocialSettings> build() async => const SocialSettings(enabled: false);
}

Playlist pl(String id, String name) => Playlist(id: id, name: name, comment: '', songCount: 12, duration: 600, owner: 'admin');

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('hive_offline_list');
    Hive.init(dir.path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });

  final server = [pl('1', 'Gym'), pl('2', 'Road Trip'), pl('3', 'Focus')];
  final lib = DownloadedLibrary(playlists: [PlaylistDownloads(server[1], 4, 12)], albums: const [], artists: const [], songs: const []);

  Future<void> pump(WidgetTester tester, {required bool offline}) async {
    tester.view.physicalSize = const Size(400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        settingsProvider.overrideWith((ref) => _FakeSettings()),
        subsonicServiceProvider.overrideWithValue(_FakeSubsonic()),
        socialSettingsProvider.overrideWith(_Off.new),
        collabListProvider.overrideWith((ref) async => const <CollabPlaylist>[]),
        sortedPlaylistsProvider.overrideWithValue(AsyncData(server)),
        isOfflineProvider.overrideWithValue(offline),
        downloadedLibraryProvider.overrideWith((ref) async => lib),
      ],
      child: MaterialApp(
        builder: (c, w) => ThemeTokens(tokens: AppThemeTokens.fallback, child: w!),
        home: const PlaylistsPage(),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('offline, only playlists with downloaded songs are listed', (tester) async {
    await pump(tester, offline: true);
    expect(find.text('Road Trip'), findsOneWidget);
    expect(find.text('Gym'), findsNothing);
    expect(find.text('Focus'), findsNothing);
    expect(find.text('You’re offline. Showing playlists with songs on this device.'), findsOneWidget);
  });

  testWidgets('online, every playlist is listed and there is no offline line', (tester) async {
    await pump(tester, offline: false);
    expect(find.text('Road Trip'), findsOneWidget);
    expect(find.text('Gym'), findsOneWidget);
    expect(find.text('Focus'), findsOneWidget);
    expect(find.textContaining('You’re offline'), findsNothing);
  });
}
