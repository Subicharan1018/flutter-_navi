import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../models/catalog.dart';
import '../../moods/data/mood_labels.dart';

// =============================================================================
// A playlist's mood, worked out from its songs' Smart Shuffle labels and BPM.
//
// Each song's first label counts 1 and its second 0.5; labels the listener
// marked "Not this mood" are left out. A playlist needs at least 40% of its
// songs labelled (and two labelled songs) before it has a mood at all: with less,
// the cover draws a neutral palette rather than guess from a few songs.
// =============================================================================

/// How much each mood moves, 0..1, used when a song has no BPM.
const moodEnergy = <String, double>{
  'energetic': 0.9,
  'angry': 0.85,
  'happy': 0.7,
  'romantic': 0.45,
  'devotional': 0.35,
  'calm': 0.2,
  'sad': 0.15,
};

/// The share of songs that must carry a label before a playlist has a mood.
const minMoodCoverage = 0.4;

/// A second mood counts as part of the picture when it holds this share.
const mixedShare = 0.3;

@immutable
class PlaylistMood {
  /// Mood → its share of all label weight (sums to 1); empty without a mood.
  final Map<String, double> shares;

  /// Labelled songs / all songs.
  final double coverage;

  /// Middle BPM of the songs that have one.
  final double? medianBpm;

  /// One value per song in play order, 0 (still) .. 1 (driving).
  final List<double> energy;

  const PlaylistMood({
    this.shares = const {},
    this.coverage = 0,
    this.medianBpm,
    this.energy = const [],
  });

  static const none = PlaylistMood();

  bool get hasMood => shares.isNotEmpty;

  /// Moods, largest share first.
  List<String> get ordered {
    final keys = shares.keys.toList()
      ..sort((a, b) {
        final c = shares[b]!.compareTo(shares[a]!);
        return c != 0 ? c : moodLabels.indexOf(a).compareTo(moodLabels.indexOf(b));
      });
    return keys;
  }

  String? get lead => hasMood ? ordered.first : null;

  /// Two moods each hold a real part of the playlist.
  bool get isMixed {
    final o = ordered;
    return o.length > 1 && shares[o[1]]! >= mixedShare;
  }

  /// Average energy of the whole playlist, 0..1.
  double get averageEnergy => energy.isEmpty ? 0.5 : energy.reduce((a, b) => a + b) / energy.length;

  @override
  bool operator ==(Object other) =>
      other is PlaylistMood &&
      mapEquals(other.shares, shares) &&
      other.coverage == coverage &&
      other.medianBpm == medianBpm &&
      listEquals(other.energy, energy);

  @override
  int get hashCode => Object.hash(Object.hashAllUnordered(shares.entries.map((e) => '${e.key}${e.value}')),
      coverage, medianBpm, Object.hashAll(energy));
}

/// BPM to 0..1: 60 or slower is still, 180 or faster is flat out.
double bpmEnergy(double bpm) => ((bpm - 60) / 120).clamp(0.0, 1.0);

PlaylistMood summarisePlaylistMood({
  required List<String> songIds,
  required Map<String, CatalogSong> catalog,
  Map<String, Set<String>> notThese = const {},
}) {
  if (songIds.isEmpty) return PlaylistMood.none;

  final weights = <String, double>{};
  var labelled = 0;
  final bpms = <double>[];
  final energy = List<double?>.filled(songIds.length, null);

  for (var i = 0; i < songIds.length; i++) {
    final song = catalog[songIds[i]];
    if (song == null) continue;
    final moods = effectiveMoods(song.moods, notThese[song.id])
        .where(moodLabels.contains)
        .take(maxSongMoods)
        .toList();
    if (moods.isNotEmpty) {
      labelled++;
      for (var k = 0; k < moods.length; k++) {
        weights[moods[k]] = (weights[moods[k]] ?? 0) + (k == 0 ? 1.0 : 0.5);
      }
    }
    final bpm = song.bpm;
    if (bpm != null && bpm > 0) {
      bpms.add(bpm);
      energy[i] = bpmEnergy(bpm);
    } else if (moods.isNotEmpty) {
      energy[i] = moodEnergy[moods.first];
    }
  }

  final coverage = labelled / songIds.length;
  final total = weights.values.fold<double>(0, (a, b) => a + b);
  final hasMood = coverage >= minMoodCoverage && labelled >= 2 && total > 0;

  return PlaylistMood(
    shares: hasMood ? {for (final e in weights.entries) e.key: e.value / total} : const {},
    coverage: coverage,
    medianBpm: _median(bpms),
    energy: _fillGaps(energy),
  );
}

double? _median(List<double> v) {
  if (v.isEmpty) return null;
  final s = [...v]..sort();
  final mid = s.length ~/ 2;
  return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}

/// Unknown songs take the line between their known neighbours; with nothing
/// known the line sits in the middle.
List<double> _fillGaps(List<double?> v) {
  final known = [for (var i = 0; i < v.length; i++) if (v[i] != null) i];
  if (known.isEmpty) return List<double>.filled(v.length, 0.5);
  final out = List<double>.filled(v.length, 0);
  for (var i = 0; i < v.length; i++) {
    final x = v[i];
    if (x != null) {
      out[i] = x;
      continue;
    }
    final before = known.lastWhere((k) => k < i, orElse: () => -1);
    final after = known.firstWhere((k) => k > i, orElse: () => -1);
    if (before < 0) {
      out[i] = v[after]!;
    } else if (after < 0) {
      out[i] = v[before]!;
    } else {
      final t = (i - before) / (after - before);
      out[i] = v[before]! + (v[after]! - v[before]!) * t;
    }
  }
  return [for (final e in out) math.min(1.0, math.max(0.0, e))];
}
