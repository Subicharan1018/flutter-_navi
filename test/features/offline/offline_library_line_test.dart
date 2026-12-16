import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/local_library/logic/local_library_providers.dart';
import 'package:navivibe/models/album.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/pins_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/library_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';

/// Offline, the phone Library says so in one line above the sections and points
/// to Downloaded, the way Apple Music does.

class _FakeSettings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _FakeSettings() : super(const SettingsState(serverUrl: 'https://music.example', username: 'admin', password: 'p'));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeSubsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

class _Pins extends PinsNotifier {
  final List<Pin> initial;
  _Pins(this.initial);
  @override
  List<Pin> build() => initial;
}

Album album(String id, String name) =>
    Album(id: id, name: name, artist: 'Artist $id', coverArt: id, songCount: 8, duration: 1800, year: 2024);

Future<void> pump(WidgetTester tester, {required bool offline}) async {
  const pins = <Pin>[];
  tester.view.physicalSize = const Size(390, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox()); // a fresh screen each time
  await tester.pumpWidget(ProviderScope(
    overrides: [
      settingsProvider.overrideWith((ref) => _FakeSettings()),
      subsonicServiceProvider.overrideWithValue(_FakeSubsonic()),
      pinsProvider.overrideWith(() => _Pins(pins)),
      recentlyAddedAlbumsProvider.overrideWith((ref) async => [album('r1', 'Fresh One'), album('r2', 'Fresh Two')]),
      localFoldersProvider.overrideWith(() => LocalFoldersNotifier()),
      isOfflineProvider.overrideWithValue(offline),
    ],
    child: MaterialApp(
      builder: (c, w) => ThemeTokens(tokens: AppThemeTokens.fallback, child: w!),
      home: const LibraryScreen(),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 500));
}

const line = 'You’re offline. Downloaded has the music on this device.';

void main() {
  testWidgets('offline, one line above the sections says where the music is', (tester) async {
    await pump(tester, offline: true);
    expect(find.text(line), findsOneWidget);
    expect(tester.getTopLeft(find.text(line)).dy, lessThan(tester.getTopLeft(find.text('Playlists')).dy));
  });

  testWidgets('online there is no offline line', (tester) async {
    await pump(tester, offline: false);
    expect(find.text(line), findsNothing);
  });
}
