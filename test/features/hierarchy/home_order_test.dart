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
import 'package:navivibe/models/album.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/home_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';

/// Home on a phone, tablet and TV leads with something to play: Top Picks and
/// Recently Played come before the rest. The "Start a Jam" invite waits lower
/// down; a live Jam is news and stays on top.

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

JamState _live() => JamState.fromJson({
      'code': 'K7QX2M',
      'version': 1,
      'mode': 'jam',
      'host': 'maya',
      'you_are_host': true,
      'members': [
        {'username': 'maya', 'is_host': true},
      ],
      'queue': <Object>[],
      'index': 0,
      'playing': false,
      'position_ms': 0,
      'server_ms': 0,
    });

Album _album(String id) => Album(id: id, name: 'Album $id', artist: 'Artist', coverArt: id, songCount: 8, duration: 1800, year: 2024);

void main() {
  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('hive_home_order').path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.audio = await Hive.openBox('audio');
  });

  Future<void> pump(WidgetTester tester, {required Size size, JamUiState jam = const JamUiState()}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      retry: (_, _) => null,
      overrides: [
        subsonicServiceProvider.overrideWithValue(_Subsonic()),
        jamControllerProvider.overrideWith(() => _Jam(jam)),
        socialSettingsProvider.overrideWith(_SocialOff.new),
        invitationCountProvider.overrideWithValue(0),
        recentlyPlayedAlbumsProvider.overrideWith((ref) async => [_album('1'), _album('2')]),
        recentlyPlayedSongsProvider.overrideWith((ref) async => const []),
        recentlyAddedAlbumsProvider.overrideWith((ref) async => const []),
      ],
      child: MaterialApp(
        builder: (c, w) => ThemeTokens(tokens: AppThemeTokens.fallback, child: w!),
        home: const HomeScreen(),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  double y(WidgetTester t, String s) => t.getTopLeft(find.text(s).first).dy;

  for (final (label, size) in const [('phone', Size(390, 9000)), ('tablet', Size(1024, 9000))]) {
    testWidgets('$label: Top Picks and Recently Played come before the Jam invite', (tester) async {
      await pump(tester, size: size);
      expect(y(tester, 'Top Picks for You'), lessThan(y(tester, 'Start a Jam')));
      expect(y(tester, 'Recently Played'), lessThan(y(tester, 'Start a Jam')));
      expect(y(tester, 'Top Picks for You'), lessThan(y(tester, 'Recently Played')));
      await close(tester);
    });
  }

  testWidgets('TV: the same order', (tester) async {
    PlatformUtils.debugTvOverride = true;
    addTearDown(() => PlatformUtils.debugTvOverride = null);
    await pump(tester, size: const Size(1280, 9000));
    expect(y(tester, 'Top Picks for You'), lessThan(y(tester, 'Start a Jam')));
    await close(tester);
  });

  testWidgets('a live Jam stays first, above Top Picks', (tester) async {
    await pump(tester, size: const Size(390, 9000), jam: JamUiState(jam: _live()));
    expect(find.text('Jam is live'), findsOneWidget);
    expect(find.text('Start a Jam'), findsNothing);
    expect(y(tester, 'Jam is live'), lessThan(y(tester, 'Top Picks for You')));
    await close(tester);
  });
}
