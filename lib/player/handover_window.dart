/// Where [trackId] sits in [queue]: at [queueIndex] when that is it (a song can be
/// queued twice), else its first place, else [queueIndex] pulled into range.
int sessionIndex({required List<String> queue, required String? trackId, required int queueIndex}) {
  if (queueIndex >= 0 && queueIndex < queue.length && queue[queueIndex] == trackId) return queueIndex;
  final at = trackId == null ? -1 : queue.indexOf(trackId);
  return at >= 0 ? at : queueIndex.clamp(0, queue.isEmpty ? 0 : queue.length - 1);
}

/// What a device loads first when playback is handed to it: the playing song
/// and the next few ([first]), so it can say "ready" inside the server's few
/// seconds; the other upcoming songs ([rest]) are added once playback has moved.
/// Songs before the playing one are history and are not carried over.
({List<String> first, List<String> rest}) handoverWindow({
  required List<String> queue,
  required String? trackId,
  required int queueIndex,
  int window = 10,
}) {
  if (queue.isEmpty) {
    return (first: [?trackId], rest: const []);
  }
  final upcoming = queue.sublist(sessionIndex(queue: queue, trackId: trackId, queueIndex: queueIndex));
  final n = window < 1 ? 1 : window;
  return (first: upcoming.take(n).toList(), rest: upcoming.skip(n).toList());
}
