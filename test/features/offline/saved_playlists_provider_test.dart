import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';

class _Settings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _Settings(String server) : super(SettingsState(serverUrl: server, username: 'u', password: 'p'));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Svc extends Fake implements SubsonicService {
  bool reachable = true;
  @override
  Future<List<Playlist>> getPlaylists() async {
    if (!reachable) throw const SocketException('no route');
    return [Playlist(id: 'p1', name: 'Road trip', comment: '', songCount: 12, duration: 3000)];
  }
}

void main() {
  setUp(() async {
    final dir = Directory.systemTemp.createTempSync('hive_saved_playlists');
    Hive.init(dir.path);
    HiveBoxes.prefs = await Hive.openBox('prefs_saved_playlists');
    await HiveBoxes.prefs.clear();
  });
  tearDown(() async => Hive.close());

  ProviderContainer make(_Svc svc, {String server = 'https://m.example'}) {
    final c = ProviderContainer(retry: (_, _) => null, overrides: [
      settingsProvider.overrideWith((ref) => _Settings(server)),
      subsonicServiceProvider.overrideWithValue(svc),
    ]);
    addTearDown(c.dispose);
    final sub = c.listen(playlistsProvider, (_, _) {});
    addTearDown(sub.close);
    return c;
  }

  test('when the server can\'t be reached, the last list it gave is shown', () async {
    final svc = _Svc();
    final online = make(svc);
    expect((await online.read(playlistsProvider.future)).map((p) => p.name), ['Road trip']);

    svc.reachable = false;
    final offline = make(svc);
    expect((await offline.read(playlistsProvider.future)).map((p) => p.name), ['Road trip']);
  });

  test('with nothing kept for this account, the error still shows', () async {
    final svc = _Svc();
    await make(svc).read(playlistsProvider.future);
    svc.reachable = false;
    final other = make(svc, server: 'https://other.example');
    await expectLater(other.read(playlistsProvider.future), throwsA(anything));
  });
}
