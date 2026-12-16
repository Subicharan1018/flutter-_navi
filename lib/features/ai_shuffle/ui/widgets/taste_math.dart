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

/// True when the picks differ enough in energy for a dial to mean something
/// (a server that sends no audio features gives every song 0).
bool hasEnergySpread(Iterable<TastePoint> points) {
  if (points.length < 3) return false;
  var lo = 1.0, hi = 0.0;
  for (final p in points) {
    lo = math.min(lo, p.energy);
    hi = math.max(hi, p.energy);
  }
  return hi - lo >= 0.08;
}

/// Mean energy of the picks, where the dial rests before it is touched.
double meanEnergy(Iterable<TastePoint> points) {
  if (points.isEmpty) return 0.5;
  return points.fold<double>(0, (a, p) => a + p.energy) / points.length;
}

/// The mix re-ordered toward [dial] (0 calm … 1 lively): the songs whose energy
/// is nearest first. Stable: equal distances keep the server's order, and songs
/// with no known energy are treated as middling. Null dial = untouched.
List<Song> reshapeByEnergy(List<Song> songs, Map<String, double> energyById, double? dial) {
  if (dial == null || songs.length < 2) return songs;
  final keyed = <(double, Song)>[
    for (var i = 0; i < songs.length; i++)
      ((( energyById[songs[i].id] ?? 0.5) - dial).abs() + i * 0.002, songs[i]),
  ];
  keyed.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final k in keyed) k.$2];
}

/// The word for a dial position.
String energyWord(double v) {
  if (v < 0.2) return 'Calm';
  if (v < 0.4) return 'Easy';
  if (v < 0.6) return 'Steady';
  if (v < 0.8) return 'Upbeat';
  return 'Lively';
}
