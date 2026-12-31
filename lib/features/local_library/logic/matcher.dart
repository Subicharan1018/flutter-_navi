/// A song as the matcher sees it: just what identifies a recording.
class MatchKey {
  final String id;
  final String title;
  final String artist;
  final int durationSec;
  const MatchKey(this.id, this.title, this.artist, this.durationSec);
}

/// How far apart two copies of a song may be in length (rips and encoders
/// trim or pad a second or two).
const matchDurationToleranceSec = 3;

const _accents = {
  'àáâãäå': 'a', 'ç': 'c', 'èéêë': 'e', 'ìíîï': 'i', 'ñ': 'n', 'òóôõö': 'o', 'ùúûü': 'u', 'ýÿ': 'y', //
};

final _brackets = RegExp(r'\(.*?\)|\[.*?\]');
final _featured = RegExp(r'\s(feat|ft|featuring)\.?\s.*$');
final _fold = {
  for (final entry in _accents.entries)
    for (final unit in entry.key.codeUnits) unit: entry.value.codeUnitAt(0),
};

/// Fold accents and discard ASCII punctuation, bracketed text and guest credits.
/// Preserve non-ASCII code units, including combining marks and surrogate pairs.
String normalizeForMatch(String s) {
  var text = s.toLowerCase();
  if (text.contains('(') || text.contains('[')) text = text.replaceAll(_brackets, ' ');
  if (text.contains('f')) text = text.replaceAll(_featured, '');
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit >= 128) {
      out.writeCharCode(_fold[unit] ?? unit);
    } else if ((unit >= 97 && unit <= 122) || (unit >= 48 && unit <= 57)) {
      out.writeCharCode(unit);
    }
  }
  return out.toString();
}

bool _artistsMatch(String a, String b) {
  if (a.isEmpty || b.isEmpty) return a == b;
  if (a == b) return true;
  // "A & B" on one side and "A" on the other is the same recording.
  return a.contains(b) || b.contains(a);
}

/// Pairs each local song with the server song it is a copy of: same title and
/// artist (after normalising) and a duration within
/// [matchDurationToleranceSec]. Returns local id → server id. When several
/// server songs qualify the closest duration wins; each server song is used
/// once, so two local files never share a server copy.
Map<String, String> matchLocalToServer(List<MatchKey> local, List<MatchKey> server) {
  if (local.isEmpty || server.isEmpty) return {};
  // Repeated artists and identical titles share work only for this scan.
  final normalized = <String, String>{};
  String key(String text) => normalized[text] ??= normalizeForMatch(text);

  final byTitle = <String, List<(MatchKey, String)>>{};
  for (final s in server) {
    final t = key(s.title);
    if (t.isEmpty) continue;
    byTitle.putIfAbsent(t, () => []).add((s, key(s.artist)));
  }

  final result = <String, String>{};
  final taken = <String>{};
  for (final l in local) {
    final candidates = byTitle[key(l.title)];
    if (candidates == null) continue;
    final artist = key(l.artist);
    MatchKey? best;
    var bestGap = 1 << 30;
    for (final (s, sArtist) in candidates) {
      if (taken.contains(s.id) || !_artistsMatch(artist, sArtist)) continue;
      final bothKnown = l.durationSec > 0 && s.durationSec > 0;
      final gap = bothKnown ? (l.durationSec - s.durationSec).abs() : 0;
      if (gap > matchDurationToleranceSec) continue;
      if (gap < bestGap) {
        best = s;
        bestGap = gap;
        if (gap == 0) break;
      }
    }
    if (best != null) {
      result[l.id] = best.id;
      taken.add(best.id);
    }
  }
  return result;
}
