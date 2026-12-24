import 'dart:convert';

import 'package:http/http.dart' as http;
import '../../core/net/shared_http.dart';

class PlaylistImageException implements Exception {
  final String message;
  const PlaylistImageException(this.message);
  @override
  String toString() => message;
}

/// A playlist's picture, stored by Navidrome itself (its native API; the
/// Subsonic API has no call for it), so every device and platform shows it.
class PlaylistImageApi {
  final String base;
  final Future<String> Function() jwt;
  final http.Client _client;

  PlaylistImageApi({required this.base, required this.jwt, http.Client? client}) : _client = client ?? sharedHttpClient();

  /// Whether the playlist has a picture of its own on the server: one someone
  /// uploaded (`uploadedImage`, Navidrome 0.61+) or one set in its playlist
  /// file (`externalImageUrl`). The Subsonic API can't say: it gives the same
  /// cover id for an upload and for Navidrome's automatic collage.
  ///
  /// null when the answer is unknown (no connection, refused, not Navidrome).
  /// A server older than 0.61 has neither field, so it answers false.
  Future<bool?> hasOwnImage(String playlistId) async {
    try {
      final res = await _client.get(
        Uri.parse('$base/api/playlist/${Uri.encodeComponent(playlistId)}'),
        headers: {'X-ND-Authorization': 'Bearer ${await jwt()}'},
      ).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body);
      if (body is! Map) return null;
      return _hasPicture(body);
    } catch (_) {
      return null;
    }
  }

  /// [hasOwnImage] for every playlist the account can see, in one call:
  /// playlist id → has a picture of its own. null when unknown.
  Future<Map<String, bool>?> ownImages() async {
    try {
      final res = await _client.get(
        Uri.parse('$base/api/playlist'),
        headers: {'X-ND-Authorization': 'Bearer ${await jwt()}'},
      ).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body);
      if (body is! List) return null;
      return {
        for (final p in body)
          if (p is Map && p['id'] != null) p['id'].toString(): _hasPicture(p),
      };
    } catch (_) {
      return null;
    }
  }

  static bool _hasPicture(Map p) {
    bool set(Object? v) => v is String && v.trim().isNotEmpty;
    return set(p['uploadedImage']) || set(p['externalImageUrl']);
  }

  Uri _url(String id) => Uri.parse('$base/api/playlist/${Uri.encodeComponent(id)}/image');

  Future<void> upload(String playlistId, List<int> bytes, String filename) async {
    final req = http.MultipartRequest('POST', _url(playlistId))
      ..headers['X-ND-Authorization'] = 'Bearer ${await jwt()}'
      ..files.add(http.MultipartFile.fromBytes('image', bytes, filename: filename));
    await _send(req);
  }

  Future<void> remove(String playlistId) async {
    final req = http.Request('DELETE', _url(playlistId))..headers['X-ND-Authorization'] = 'Bearer ${await jwt()}';
    await _send(req);
  }

  Future<void> _send(http.BaseRequest req) async {
    http.StreamedResponse res;
    try {
      res = await _client.send(req).timeout(const Duration(seconds: 60));
      await res.stream.drain<void>();
    } catch (_) {
      throw const PlaylistImageException('Couldn’t reach your server. Check your connection and try again.');
    }
    final code = res.statusCode;
    if (code == 401 || code == 403) {
      throw const PlaylistImageException('You can only change the picture of your own playlists.');
    }
    if (code == 404) throw const PlaylistImageException('This server can’t store playlist pictures. Update Navidrome.');
    if (code >= 300) throw PlaylistImageException('The server answered $code. Try again later.');
  }
}
