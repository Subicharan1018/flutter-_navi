import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/hive_boxes.dart';
import '../../core/web_session.dart';
import '../../providers/settings_provider.dart';
import '../listenbrainz/listenbrainz_link.dart' show navidromeLoginToken;
import 'playlist_image_api.dart';

/// Navidrome's own sign-in token for the saved account (the browser already
/// holds one and never keeps the password).
final navidromeJwtProvider = Provider.autoDispose<Future<String> Function()>((ref) {
  final s = ref.watch(settingsProvider);
  final base = WebSession.navidromeBase(s.serverUrl);
  return () async => WebSession.jwt ?? await navidromeLoginToken(base: base, username: s.username, password: s.password);
});

final playlistImageApiProvider = Provider.autoDispose<PlaylistImageApi>((ref) => PlaylistImageApi(
      base: WebSession.navidromeBase(ref.watch(settingsProvider).serverUrl),
      jwt: ref.watch(navidromeJwtProvider),
    ));

/// Hive key: playlist id → has a picture of its own, the last answer seen.
const playlistOwnImagesKey = 'playlist_own_images_v1';

Map<String, bool> _storedOwnImages() {
  try {
    final raw = HiveBoxes.prefs.get(playlistOwnImagesKey);
    if (raw is Map) return {for (final e in raw.entries) e.key.toString(): e.value == true};
  } catch (_) {}
  return const {};
}

/// Which playlists have a picture of their own on the server (uploaded, or
/// set in the playlist file). Asked once per session for all playlists; the
/// last answer is kept on the device so a cover doesn't flip while offline.
class PlaylistOwnImagesNotifier extends AsyncNotifier<Map<String, bool>> {
  @override
  Future<Map<String, bool>> build() async {
    // Watched so a change of server or account asks again.
    final api = ref.watch(playlistImageApiProvider);
    final got = await api.ownImages();
    if (got == null) return _storedOwnImages();
    _store(got);
    return got;
  }

  /// A picture was just uploaded ([has] true) or removed in the app.
  void mark(String playlistId, bool has) {
    final next = {...?state.asData?.value, playlistId: has};
    state = AsyncData(next);
    _store(next);
  }

  void _store(Map<String, bool> m) {
    try {
      HiveBoxes.prefs.put(playlistOwnImagesKey, m);
    } catch (_) {}
  }
}

final playlistOwnImagesProvider =
    AsyncNotifierProvider<PlaylistOwnImagesNotifier, Map<String, bool>>(PlaylistOwnImagesNotifier.new);

/// Whether one playlist shows its own picture rather than a mood cover.
final playlistHasOwnImageProvider = Provider.family<bool, String>((ref, id) {
  final live = ref.watch(playlistOwnImagesProvider).asData?.value;
  return (live ?? _storedOwnImages())[id] ?? false;
});
