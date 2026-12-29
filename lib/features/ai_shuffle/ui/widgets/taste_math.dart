import 'dart:math' as math;

import '../../../../models/song.dart';
import '../../data/models/recommended_song.dart';
import '../../logic/pick_why.dart';

/// One pick as the taste field sees it: where it sits (closeness, mood) and
/// how it sounds (energy, danceability). Plain numbers, so the maths is testable
/// without a widget.
class TastePoint {
  final String id;
  final String title;
  final String artist;

  /// Server's overall fit for this moment, 0..1 (higher = closer).
  final double score;
  final double energy;
  final double valence;
  final double dance;

  /// Acousticness and tempo (BPM), only when the server measured them and
  /// the other three features: null otherwise, never a stand-in 0.
  final double? acousticness;
  final double? tempo;

  /// Why the server picked it, in words (see [pickWhy]).
  final PickWhy why;

  /// Every number the song shape (harmonograph) draws from is real.
  bool get hasShape => acousticness != null && tempo != null;

  const TastePoint({
    required this.id,
    required this.title,
    required this.artist,
    required this.score,
    required this.energy,
    required this.valence,
    required this.dance,
    this.acousticness,
    this.tempo,
    this.why = PickWhy.generic,
  });

  factory TastePoint.of(Song song, RecommendedSong rec) => TastePoint(
    id: song.id,
    title: song.title,
    artist: song.artist,
    score: rec.scores.finalScore,
    energy: rec.audio.energy.clamp(0.0, 1.0),
    valence: rec.audio.valence.clamp(0.0, 1.0),
    dance: rec.audio.danceability.clamp(0.0, 1.0),
    acousticness: rec.audio.complete ? rec.audio.acousticness.clamp(0.0, 1.0) : null,
    tempo: rec.audio.complete && (rec.tempo ?? 0) > 0 ? rec.tempo : null,
    why: pickWhy(rec),
  );
}

typedef Mood = ({double energy, double valence});

bool hasMoodSpread(List<TastePoint> points) {
  if (points.length < 3) return false;
  var left = 1.0, right = 0.0, low = 1.0, high = 0.0;
  for (final p in points) {
    left = math.min(left, p.energy);
    right = math.max(right, p.energy);
    low = math.min(low, p.valence);
    high = math.max(high, p.valence);
  }
  return right - left >= 0.08 || high - low >= 0.08;
}

Mood meanMood(List<TastePoint> points) => (
  energy: points.fold<double>(0, (sum, p) => sum + p.energy) / points.length,
  valence: points.fold<double>(0, (sum, p) => sum + p.valence) / points.length,
);

/// The dial selects a neighbourhood, not the entire list sorted by distance.
/// Strong left/right or top/bottom choices never cross the opposite axis.
bool inMood(TastePoint point, Mood target) {
  bool sameSide(double actual, double aim) =>
      aim < .4 ? actual <= .5 : aim > .6 ? actual >= .5 : true;
  final dx = point.energy - target.energy;
  final dy = point.valence - target.valence;
  return sameSide(point.energy, target.energy) &&
      sameSide(point.valence, target.valence) &&
      dx * dx + dy * dy <= .32 * .32;
}

List<Song> moodMix(List<Song> songs, Map<String, TastePoint> points, Mood target) {
  final matches = songs.where((song) {
    final p = points[song.id];
    return p != null && inMood(p, target);
  }).toList();
  return reshapeByMood(matches, points, target);
}

/// Both axes use 0..1. Keep the original order for ties and unknown tracks.
List<Song> reshapeByMood(List<Song> songs, Map<String, TastePoint> points, Mood? target) {
  if (target == null || songs.length < 2) return songs;
  double distance(Song song) {
    final point = points[song.id];
    if (point == null) return double.infinity;
    final x = point.energy - target.energy;
    final y = point.valence - target.valence;
    return x * x + y * y;
  }

  final ranked = [for (final (i, song) in songs.indexed) (distance(song), i, song)];
  ranked.sort((a, b) => a.$1 == b.$1 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1));
  return [for (final item in ranked) item.$3];
}

/// The word for a dial position.
String energyWord(double v) {
  if (v < 0.2) return 'Calm';
  if (v < 0.4) return 'Easy';
  if (v < 0.6) return 'Steady';
  if (v < 0.8) return 'Upbeat';
  return 'Lively';
}
