/// What `queue.json` holds, as pure functions so it can be tested anywhere.
library;

import 'dart:convert';

import '../../models/song.dart';

const int kQueueFileVersion = 1;

/// The most tracks the file carries.
const int kMaxQueueTracks = 500;

/// How many already-played tracks a cut window keeps before the current one.
const int kHistoryKept = 20;

/// The slice of the queue that is written: a queue longer than
/// [kMaxQueueTracks] is cut to a window that starts [kHistoryKept] tracks
/// before the current one, so "up next" is always in it.
class QueueWindow {
  /// Index in the live queue of the first written track.
  final int offset;
  final List<Song> songs;

  /// Index into [songs], -1 when nothing is current.
  final int currentIndex;
  const QueueWindow(this.offset, this.songs, this.currentIndex);

  factory QueueWindow.of(List<Song> queue, int currentIndex) {
    final current = currentIndex >= 0 && currentIndex < queue.length ? currentIndex : -1;
    var offset = 0;
    if (queue.length > kMaxQueueTracks) {
      offset = (current - kHistoryKept).clamp(0, queue.length - kMaxQueueTracks);
    }
    final end = (offset + kMaxQueueTracks).clamp(0, queue.length);
    return QueueWindow(offset, queue.sublist(offset, end), current < 0 ? -1 : current - offset);
  }
}

/// Nothing that could be an address or carry a login ever goes in the file.
String? _safeId(String? id) =>
    id == null || id.isEmpty || id.contains('://') || id.startsWith('/') || id.contains('?') ? null : id;

/// The file's content without `updatedAt`, so "nothing changed" can be told.
Map<String, Object?> queueBody({
  required QueueWindow window,
  required bool shuffle,
  required String loop,
  required int pid,
  required String busName,
  String? controlBus,
  String? Function(Song song)? coverPath,
}) =>
    {
      'version': kQueueFileVersion,
      'pid': pid,
      'busName': busName,
      'controlBus': ?controlBus,
      'currentIndex': window.currentIndex,
      'shuffle': shuffle,
      'loop': loop,
      'tracks': [
        for (final s in window.songs)
          {
            'id': s.id,
            'title': s.title,
            'artist': s.artist,
            'album': s.album,
            'durationMs': s.duration * 1000,
            'coverArtId': ?_safeId(s.coverArt),
            'coverPath': ?coverPath?.call(s),
          },
      ],
    };

String encodeQueueFile(Map<String, Object?> body, int updatedAtMs) =>
    jsonEncode({'updatedAt': updatedAtMs, ...body});
