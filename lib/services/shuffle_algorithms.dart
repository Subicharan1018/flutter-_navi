// ---------------------------------------------------------------------------
// shuffle_algorithms.dart
//
// Single source of truth for all shuffle isolate workers used in production
// by NaviAudioHandler (via compute()) and exercised directly by tests.
//
// ISOLATE RULES:
//   1. All functions MUST be top-level — no closures, no instance methods.
//   2. Song contains only plain value types → isolate-safe.
//   3. ShufflePreference is passed as its raw index (int).
//   4. dart:math is available in bare isolates.
// ---------------------------------------------------------------------------

import 'dart:math';
import '../models/song.dart';
import '../providers/settings_provider.dart' show ShufflePreference;

// ---------------------------------------------------------------------------
// SHARED WEIGHT HELPER
// ---------------------------------------------------------------------------

/// Computes the shuffle weight for [song].
///
/// Formula:
///   w = dynamicWeight.clamp(0.1, 10.0)
///   × 2.0   if starred
///   + (rating − 1) / 4.0   if rated  (0–1 additive bonus)
///   + (playCount / 100).clamp(0, 1)   (0–1 additive bonus)
double songWeight(Song song) {
  double w = song.dynamicWeight.clamp(0.1, 10.0);
  if (song.starred) w *= 2.0;
  if (song.rating > 0) w += (song.rating - 1) / 4.0;
  w += (song.playCount / 100.0).clamp(0.0, 1.0);
  return w;
}

// ---------------------------------------------------------------------------
// ALGORITHM 1 — Standard Fisher-Yates
// ---------------------------------------------------------------------------

/// Shuffles [rest] using a standard Fisher-Yates pass.
List<Song> standardShuffleIsolate(List<Song> rest) {
  final list = List<Song>.from(rest);
  list.shuffle();
  return list;
}

// ---------------------------------------------------------------------------
// ALGORITHM 2 — Dithered Position Shuffle
// ---------------------------------------------------------------------------

/// Worker for dithered position shuffle.
/// Args map keys:
///   'songs' → `List<Song>`
///   'pref'  → int  (ShufflePreference.index)
List<Song> ditheredPositionShuffleIsolate(Map<String, dynamic> args) {
  final songs = List<Song>.from(args['songs'] as List);
  final prefIndex = args['pref'] as int;
  final preference = ShufflePreference.values[prefIndex];
  final random = Random();
  final int total = songs.length;

  // Group songs by key (genre or composer).
  // Null is used for empty keys to avoid colliding with a real value named "Unknown".
  final Map<String?, List<Song>> groups = {};
  for (final song in songs) {
    final key = preference == ShufflePreference.composer
        ? song.composer
        : song.genre;
    groups.putIfAbsent(key.isNotEmpty ? key : null, () => []).add(song);
  }

  // Shuffle within each group so internal order is also random.
  for (final list in groups.values) {
    list.shuffle(random);
  }

  // Assign a floating-point position score to every song.
  final List<MapEntry<Song, double>> scored = [];

  for (final bucket in groups.values) {
    final double spacing = total / bucket.length.toDouble();
    final double offset = random.nextDouble() * spacing;

    for (int i = 0; i < bucket.length; i++) {
      final double dither = (random.nextDouble() - 0.5) * spacing * 0.1;
      final double position = offset + (i * spacing) + dither;
      scored.add(MapEntry(bucket[i], position));
    }
  }

  scored.sort((a, b) => a.value.compareTo(b.value));
  return scored.map((e) => e.key).toList();
}

// ---------------------------------------------------------------------------
// ALGORITHM 3 — Merge-Shuffle  (Ruud van Asseldonk, 2023)
// ---------------------------------------------------------------------------

/// Interleaves [smaller] into [larger] at evenly distributed positions.
/// This is the core primitive of merge-shuffle.
List<Song> interleave(List<Song> larger, List<Song> smaller, Random random) {
  if (larger.length < smaller.length) {
    return interleave(smaller, larger, random);
  }
  if (smaller.isEmpty) return larger;
  if (larger.isEmpty) return smaller;

  final int n = larger.length;
  final int m = smaller.length;
  final result = List<Song>.filled(n + m, larger.first, growable: true);
  final partSize = n / (m + 1);
  var start = 0;
  for (var i = 0; i < m; i++) {
    final end = ((i + 1) * partSize).round();
    result.setRange(start + i, end + i, larger, start);
    result[end + i] = smaller[i];
    start = end;
  }
  result.setRange(start + m, n + m, larger, start);
  return result;
}

/// Worker for merge-shuffle.
/// Args map keys:
///   'songs' → `List<Song>`
///   'pref'  → int  (ShufflePreference.index)
List<Song> mergeShuffleIsolate(Map<String, dynamic> args) {
  final songs = List<Song>.from(args['songs'] as List);
  final prefIndex = args['pref'] as int;
  final preference = ShufflePreference.values[prefIndex];
  final random = Random();

  // Group and shuffle internally.
  // Null is used for empty keys to avoid colliding with a real value named "Unknown".
  final Map<String?, List<Song>> groups = {};
  for (final song in songs) {
    final key = preference == ShufflePreference.composer
        ? song.composer
        : song.genre;
    groups.putIfAbsent(key.isNotEmpty ? key : null, () => []).add(song);
  }
  for (final list in groups.values) {
    list.shuffle(random);
  }

  // Sort groups ascending by size.
  final buckets = groups.values.toList()
    ..sort((a, b) => a.length.compareTo(b.length));

  if (buckets.isEmpty) return songs;

  // A few linear merges are cheaper than building the index.
  if (buckets.length <= 8) {
    return buckets.reduce((left, right) => interleave(left, right, random));
  }
  return _mergeBuckets(buckets, songs.length);
}

/// Undo the merges from last to first. At each step the remaining slots
/// represent the prefix up to that bucket. Fill in descending rank so that
/// removing a slot does not change the ranks still needed by this bucket.
/// This keeps interleave's exact rounding without repeatedly copying prefixes.
List<Song> _mergeBuckets(List<List<Song>> buckets, int length) {
  final slots = _FreeSlots(length);
  final result = List<Song>.filled(length, buckets.first.first, growable: true);
  var remaining = length;
  for (final bucket in buckets.reversed) {
    remaining -= bucket.length;
    if (bucket.length <= remaining) {
      final step = remaining / (bucket.length + 1);
      for (var i = bucket.length - 1; i >= 0; i--) {
        final rank = i + ((i + 1) * step).round();
        result[slots.take(rank)] = bucket[i];
      }
    } else {
      // interleave swaps its arguments when the new group is larger.
      // Count how many prefix insertions precede this song instead.
      final step = bucket.length / (remaining + 1);
      var before = remaining;
      for (var i = bucket.length - 1; i >= 0; i--) {
        while (before > 0 && (before * step).round() > i) {
          before--;
        }
        result[slots.take(i + before)] = bucket[i];
      }
    }
  }
  return result;
}

/// A one-based Fenwick tree over initially empty positions. Finding and
/// consuming the zero-based rank takes one O(log n) descent.
class _FreeSlots {
  final List<int> _counts;
  final int _highestBit;

  _FreeSlots(int n)
      : _counts = List.generate(n + 1, (i) => i & -i, growable: false),
        _highestBit = 1 << (n.bitLength - 1);

  int take(int rank) {
    var index = 0;
    for (var bit = _highestBit; bit > 0; bit >>= 1) {
      final next = index + bit;
      if (next >= _counts.length) continue;
      if (_counts[next] <= rank) {
        rank -= _counts[next];
        index = next;
      } else {
        // This block includes the slot we are about to consume.
        _counts[next]--;
      }
    }
    return index;
  }
}

// ---------------------------------------------------------------------------
// ALGORITHM 4 — Weighted Shuffle  (O(n log n) — Efraimidis-Spirakis)
// ---------------------------------------------------------------------------

/// Worker for weighted shuffle — O(n log n).
/// Receives [pool] (all songs except current) and returns them in weighted
/// random order using the Efraimidis-Spirakis key trick.
List<Song> weightedShuffleIsolate(List<Song> pool) {
  final random = Random();

  final keyed = pool.map((song) {
    final w = songWeight(song);
    final r = random.nextDouble().clamp(1e-10, 1.0);
    // Log-space key: log(r)/w == log(r^(1/w)); monotonic with exp(...), so
    // sort order is identical but distinct keys avoid underflow to 0.0.
    final key = log(r) / w;
    return MapEntry(song, key);
  }).toList();

  keyed.sort((a, b) => b.value.compareTo(a.value));
  return keyed.map((e) => e.key).toList();
}

// ---------------------------------------------------------------------------
// ALGORITHM 5 — Album-Aware Shuffle
// ---------------------------------------------------------------------------

/// Worker for album-aware shuffle.
/// Args map keys:
///   'songs'         → `List<Song>`
///   'shuffleTracks' → bool  (shuffle tracks within each album if true)
List<Song> albumAwareShuffleIsolate(Map<String, dynamic> args) {
  final songs = List<Song>.from(args['songs'] as List);
  final shuffleTracks = args['shuffleTracks'] as bool? ?? false;
  final random = Random();

  // Group by album name.
  // Null is used for empty album to avoid colliding with a real album named "Unknown".
  final Map<String?, List<Song>> albums = {};
  for (final song in songs) {
    albums.putIfAbsent(song.album.isNotEmpty ? song.album : null, () => []).add(song);
  }

  for (final list in albums.values) {
    if (shuffleTracks) {
      list.shuffle(random);
    } else {
      list.sort((a, b) => a.track.compareTo(b.track));
    }
  }

  final albumKeys = albums.keys.toList()..shuffle(random);

  return albumKeys.expand((key) => albums[key]!).toList();
}

// ---------------------------------------------------------------------------
// ALGORITHM 6 — Recency-Dampened Weighted Shuffle
// ---------------------------------------------------------------------------

/// Worker for recency-dampened weighted shuffle.
/// Args map keys:
///   'songs'     → `List<Song>`
///   'recentIds' → `List<String>`  (song IDs played recently in this session)
List<Song> recencyDampenedShuffleIsolate(Map<String, dynamic> args) {
  final songs = List<Song>.from(args['songs'] as List);
  final recentIds = Set<String>.from(args['recentIds'] as List);
  final random = Random();

  final keyed = songs.map((song) {
    double w = songWeight(song);
    if (recentIds.contains(song.id)) w *= 0.1;
    w = w.clamp(0.01, 100.0);
    final r = random.nextDouble().clamp(1e-10, 1.0);
    // Log-space key: log(r)/w == log(r^(1/w)); monotonic with exp(...), so
    // sort order is identical but distinct keys avoid underflow to 0.0.
    final key = log(r) / w;
    return MapEntry(song, key);
  }).toList();

  keyed.sort((a, b) => b.value.compareTo(a.value));
  return keyed.map((e) => e.key).toList();
}
