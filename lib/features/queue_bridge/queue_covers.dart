/// Small local cover files for the sidebar: the current track and the next
/// [kCoversAhead], made in the background one at a time.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../core/net/shared_http.dart';

import '../../models/song.dart';
import 'queue_files.dart';

const int kCoversAhead = 50;
const int kCoverPx = 128;

/// The app's own cover address for a song: a `file://` copy it already has, or
/// a server address with the login in it (used here, never written down).
typedef CoverUrlFor = String Function(String coverArtId);

class QueueCovers {
  QueueCovers(this.dir, this.urlFor, {required this.onReady, http.Client? client, Future<Uint8List> Function(Uint8List)? shrink})
      : _client = client ?? sharedHttpClient(),
        _shrink = shrink ?? shrinkCover;

  /// The `covers` folder.
  final String dir;
  final CoverUrlFor urlFor;

  /// A new file exists: the queue file should be written again.
  final VoidCallback onReady;
  final http.Client _client;
  final Future<Uint8List> Function(Uint8List) _shrink;

  final Map<String, String> _ready = {}; // coverArtId -> path
  List<String> _wanted = const [];
  bool _working = false;
  bool _closed = false;

  String? pathFor(Song song) => _ready[song.coverArt];

  static String fileStem(String coverArtId) => sha1.convert(coverArtId.codeUnits).toString();

  /// [upcoming] is the current track and what follows; [queue] is everything
  /// still listed, whose files are kept.
  Future<void> update(List<Song> upcoming, List<Song> queue) async {
    _wanted = [
      for (final s in upcoming.take(kCoversAhead + 1))
        if (s.coverArt.isNotEmpty) s.coverArt,
    ];
    await _prune({for (final s in queue) s.coverArt});
    if (_working) return;
    _working = true;
    try {
      final failed = <String>{};
      while (!_closed) {
        final id = _wanted.where((id) => !_ready.containsKey(id) && !failed.contains(id)).firstOrNull;
        if (id == null) break;
        final path = await _make(id);
        if (path == null) {
          failed.add(id); // offline, or no cover: tried again on the next change
        } else {
          _ready[id] = path;
          onReady();
        }
      }
    } finally {
      _working = false;
    }
  }

  Future<String?> _make(String id) async {
    try {
      final url = urlFor(id);
      if (url.isEmpty) return null;
      Uint8List bytes;
      final uri = Uri.parse(url);
      if (uri.scheme == 'file') {
        bytes = await _shrink(await File.fromUri(uri).readAsBytes());
      } else if (uri.scheme == 'http' || uri.scheme == 'https') {
        final res = await _client.get(uri).timeout(const Duration(seconds: 15));
        if (res.statusCode != 200 || !(res.headers['content-type'] ?? '').startsWith('image/')) return null;
        bytes = res.bodyBytes; // asked for at kCoverPx
      } else {
        return null;
      }
      if (_closed) return null;
      await ensurePrivateDir(dir);
      final png = bytes.length > 3 && bytes[0] == 0x89 && bytes[1] == 0x50;
      final path = '$dir/${fileStem(id)}.${png ? 'png' : 'jpg'}';
      await writePrivateAtomic(path, bytes);
      return path;
    } catch (e) {
      // Never log the address: it can carry the login.
      debugPrint('[QueueBridge] a cover could not be made (${e.runtimeType})');
      return null;
    }
  }

  Future<void> _prune(Set<String> keepIds) async {
    _ready.removeWhere((id, _) => !keepIds.contains(id));
    final folder = Directory(dir);
    if (!await folder.exists()) return;
    final keep = {for (final id in keepIds) fileStem(id)};
    await for (final f in folder.list()) {
      final name = f.uri.pathSegments.where((p) => p.isNotEmpty).last;
      if (!keep.contains(name.split('.').first)) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }

  void close() {
    _closed = true;
    _client.close();
  }
}

/// A saved cover (often 600 px) as a [kCoverPx] wide PNG.
Future<Uint8List> shrinkCover(Uint8List source) async {
  final codec = await ui.instantiateImageCodec(source, targetWidth: kCoverPx);
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
  frame.image.dispose();
  codec.dispose();
  return data!.buffer.asUint8List();
}
