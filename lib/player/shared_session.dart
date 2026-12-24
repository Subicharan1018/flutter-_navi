/// What a paused device does with the session the server holds while nobody is
/// playing: the last song, second and queue of whichever device played last.
enum SessionChoice {
  /// Both tell the same story (or there is nothing to tell).
  keep,

  /// Another device played after this one: show its song here, paused.
  adopt,

  /// This device played after the others (offline, say): tell the server.
  report,
}

/// Two stamps of one stop, taken by two clocks, are never exactly equal.
const int _sameMomentMs = 2000;

/// The session that played last wins. All times are server-clock milliseconds;
/// [localAtMs] is null when this device never noted it (a queue saved by an
/// older version), and then the server's session wins.
SessionChoice chooseSession({
  required String? serverTrack,
  required int? serverAtMs,
  required String? localTrack,
  required int? localAtMs,
}) {
  if (serverTrack == null) {
    return localTrack == null || localAtMs == null ? SessionChoice.keep : SessionChoice.report;
  }
  if (localTrack == null || localAtMs == null) return SessionChoice.adopt;
  if (serverAtMs == null) return SessionChoice.keep;
  final ahead = localAtMs - serverAtMs;
  if (localTrack == serverTrack && ahead.abs() <= _sameMomentMs) return SessionChoice.keep;
  return ahead > 0 ? SessionChoice.report : SessionChoice.adopt;
}

/// How [server]'s queue relates to the [local] one when both are on the same
/// song: the ids to add before and after to make them equal, or null when they
/// differ (or [local] holds more), so the queue has to be loaded anew.
({List<String> before, List<String> after})? missingAround({
  required List<String> local,
  required int localIndex,
  required List<String> server,
  required int serverIndex,
}) {
  if (localIndex < 0 || localIndex >= local.length || serverIndex < 0 || serverIndex >= server.length) return null;
  final start = serverIndex - localIndex;
  if (start < 0 || start + local.length > server.length) return null;
  for (var i = 0; i < local.length; i++) {
    if (local[i] != server[start + i]) return null;
  }
  return (before: server.sublist(0, start), after: server.sublist(start + local.length));
}
