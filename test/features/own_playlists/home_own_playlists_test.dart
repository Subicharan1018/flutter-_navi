import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/jam_controller.dart';
import 'package:navivibe/features/social/logic/social_providers.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:navivibe/models/album.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/home_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';

/// Home's Your Playlists shelf shows only the signed-in person's own playlists.
/// Navidrome lists every user's playlists to an admin; other people's stay in
/// the Library's "Shared with you" section.

class _Subsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

class _Jam extends JamController {
  final JamUiState initial;
  _Jam(this.initial);
  @override
  JamUiState build() => initial;
  @override
  Future<void> restore() async {}
}

// No network in tests.
class _SocialOff extends SocialSettingsNotifier {
  @override
  Future<SocialSettings> build() async => const SocialSettings(enabled: false);
}

class _Settings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _Settings() : super(const SettingsState(serverUrl: 'https://music.example', username: 'admin', password: ''));
  // No password: nothing on Home reaches a server in this test.
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

Playlist _pl(String id, String name, String? owner) =>
    Playlist(id: id, name: name, comment: '', songCount: 5, duration: 900, owner: owner);

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('hive_own_home').path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });

  for (final desktop in [false, true]) {
    testWidgets('Your Playlists on Home lists only your own (${desktop ? 'desktop' : 'phone'})', (tester) async {
      PlatformUtils.debugDesktopOverride = desktop;
      addTearDown(() => PlatformUtils.debugDesktopOverride = null);
      tester.view.physicalSize = desktop ? const Size(1400, 9000) : const Size(390, 9000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        retry: (_, _) => null,
        overrides: [
          settingsProvider.overrideWith((ref) => _Settings()),
          subsonicServiceProvider.overrideWithValue(_Subsonic()),
          jamControllerProvider.overrideWith(() => _Jam(const JamUiState())),
          socialSettingsProvider.overrideWith(_SocialOff.new),
          invitationCountProvider.overrideWithValue(0),
          recentlyPlayedAlbumsProvider.overrideWith((ref) async => const <Album>[]),
          recentlyPlayedSongsProvider.overrideWith((ref) async => const []),
          recentlyAddedAlbumsProvider.overrideWith((ref) async => const []),
          playlistsProvider.overrideWith((ref) async => [
                _pl('1', 'Admin Gym', 'admin'),
                _pl('2', 'Maya Road Trip', 'maya'),
                _pl('3', 'Admin Focus', 'Admin'),
                _pl('4', 'Dev Chill', 'dev'),
              ]),
        ],
        child: MaterialApp(
          builder: (c, w) => ThemeTokens(tokens: AppThemeTokens.fallback, child: w!),
          home: const HomeScreen(),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Your Playlists'), findsOneWidget);
      expect(find.text('Admin Gym'), findsOneWidget);
      expect(find.text('Admin Focus'), findsOneWidget);
      expect(find.text('Maya Road Trip'), findsNothing);
      expect(find.text('Dev Chill'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  }
}
