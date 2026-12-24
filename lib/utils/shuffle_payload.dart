import '../models/song.dart';

/// The titles a Smart Reshuffle sends as its candidate list: each title once
/// (the server matches by title, so a repeat adds bytes and nothing else), and
/// without the titles the same request bans through `excluded_titles`.
///
/// Never empty when [pool] is not: an empty list means "the whole library" to
/// the server, so if banning would empty it the banned titles stay in.
List<String> reshuffleCandidateTitles(Iterable<Song> pool, {Iterable<String> excluded = const []}) {
  final banned = excluded.toSet();
  final all = <String>{for (final s in pool) s.title};
  final kept = [for (final t in all) if (!banned.contains(t)) t];
  return kept.isEmpty ? all.toList() : kept;
}
