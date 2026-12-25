import 'dart:math' as math;
import 'dart:typed_data';

import '../../widgets/instruments/instrument_canvas.dart' show hash01;
import '../../widgets/instruments/live_sonar.dart' show SonarFrame, SonarMode;

/// One wave crossing the characters, started by a kick.
class AsciiRipple {
  double age = double.infinity;
  double strength = 0;

  /// Where it started, as a fraction of the picture (0..1).
  double x = 0.5, y = 0.5;

  static const double life = 1.7;

  bool get alive => age < life;

  /// How far it has travelled, in picture sides.
  double get radius => age * 0.78;

  /// 1 at the start, 0 when spent.
  double get fade {
    final p = 1 - age / life;
    return p <= 0 ? 0 : p * math.sqrt(p) * strength;
  }
}

/// What the ASCII scenes move to: the sound feed, smoothed, with kicks picked
/// out as ripples. One per view; every scene reads it.
///
/// - Following a song: bands and loudness are its own (live, or its beat).
/// - A song with nothing to follow: slow breathing, and a faint ripple now and
///   then. It never pretends to be a beat.
/// - Paused: [energy] eases to 0 and takes everything with it, so the picture
///   comes to rest instead of freezing. [settled] says it is there.
class AsciiPulse {
  final Float32List bands = Float32List(SonarFrame.bandCount);
  final List<AsciiRipple> ripples = List.generate(5, (_) => AsciiRipple());

  /// 0 paused .. 1 playing, eased.
  double energy = 0;

  /// Seconds of movement; slows to a stop with [energy].
  double time = 0;

  double level = 0;

  /// Loudness over the last couple of seconds: tells a verse from a drop.
  double swell = 0;
  double bass = 0, treble = 0;

  /// 1 on a kick, gone in about a third of a second.
  double kick = 0;

  /// Goes up by one on every kick, with its strength in [kickStrength].
  int kicks = 0;
  double kickStrength = 0;

  double _clock = 0, _lastKick = -9, _bassAvg = 0;
  int _nextRipple = 0;

  bool get settled => energy <= 0.004;

  void step(SonarFrame f, double dt, {required bool playing}) {
    _clock += dt;
    energy += ((playing ? 1.0 : 0.0) - energy) * (1 - math.exp(-dt * (playing ? 3.2 : 3.6)));
    if (!playing && energy <= 0.004) energy = 0;
    time += dt * energy;

    final following = playing && f.live;
    // Fast attack, slower release: hits read, flicker doesn't.
    final up = 1 - math.exp(-dt * 30), down = 1 - math.exp(-dt * 7);
    var low = 0.0, high = 0.0;
    for (var i = 0; i < bands.length; i++) {
      final double v = following
          ? f.bands[i]
          : playing
              ? 0.24 + 0.12 * math.sin(time * 0.9 - i * 0.35) + 0.05 * math.sin(time * 0.37 + i)
              : 0;
      bands[i] += (v - bands[i]) * (v > bands[i] ? up : down);
      if (i < 7) low += v;
      if (i >= 21) high += bands[i];
    }
    low /= 7;
    treble = high / (bands.length - 21);
    final loud = following ? f.level : (playing ? 0.26 + 0.06 * math.sin(time * 0.8) : 0.0);
    level += (loud - level) * (loud > level ? up : down);
    // A beat alone can't tell a verse from a drop: it counts as in between,
    // or the scenes would treat every such song as a quiet one.
    final weight = following && f.mode == SonarMode.beat ? 0.48 : loud;
    swell += (weight - swell) * (1 - math.exp(-dt * 1.3));
    bass += (low - bass) * (low > bass ? up : down);
    kick *= math.exp(-dt * 8);

    for (final r in ripples) {
      r.age += dt;
      // On pause the waves die away where they are.
      if (!playing) r.strength *= math.exp(-dt * 5);
    }
    if (following) {
      final jump = low - _bassAvg;
      if (jump > 0.10 && low > 0.22 && _clock - _lastKick > 0.2) _hit((jump * 2.4).clamp(0.35, 1.0));
    } else if (playing && _clock - _lastKick > 4.6) {
      _ripple(0.3);
      _lastKick = _clock;
    }
    _bassAvg += (low - _bassAvg) * (1 - math.exp(-dt * 4));
  }

  void _hit(double strength) {
    _lastKick = _clock;
    kick = strength;
    kickStrength = strength;
    kicks++;
    _ripple(strength);
  }

  void _ripple(double strength) {
    final n = kicks + _nextRipple * 7;
    ripples[_nextRipple]
      ..age = 0
      ..strength = strength
      // Never twice from the same spot, always well inside the picture.
      ..x = 0.5 + (hash01(n * 17 + 3) - 0.5) * 0.56
      ..y = 0.5 + (hash01(n * 29 + 11) - 0.5) * 0.56;
    _nextRipple = (_nextRipple + 1) % ripples.length;
  }

  /// The resting state, at once (reduced motion).
  void rest() {
    energy = level = swell = bass = treble = kick = 0;
    bands.fillRange(0, bands.length, 0);
    for (final r in ripples) {
      r.age = double.infinity;
    }
  }

  /// Band value at 0 (lowest) .. 1 (highest), blended between neighbours.
  @pragma('vm:prefer-inline')
  double bandAt(double f) {
    final p = f * (SonarFrame.bandCount - 1);
    final i = p.toInt();
    if (i >= SonarFrame.bandCount - 1) return bands[SonarFrame.bandCount - 1];
    final t = p - i;
    return bands[i] + (bands[i + 1] - bands[i]) * t;
  }
}
