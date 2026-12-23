import 'dart:math' as math;
import 'dart:typed_data';

import '../../widgets/instruments/live_sonar.dart';

/// Lowest and highest band edges: below 40 Hz is rumble, above 16 kHz most
/// files carry nothing.
const double _lowHz = 40;
const double _highHz = 16000;

/// Magnitude of a full-scale 8-bit complex bin (|128 + 128i|).
const double _fullScale = 181.0;

/// Bands read 0 at this many dB below full scale.
const double _floorDb = 48;

/// Turns Android `Visualizer` FFT bytes into a [SonarFrame].
///
/// The bytes are `[dc, nyquist, re1, im1, re2, im2, …]`, 8-bit. The 32 bands
/// are spaced logarithmically (as hearing is) from 40 Hz to 16 kHz; each
/// takes its loudest bin, read in decibels so quiet detail still shows.
SonarFrame spectrumFromFft(Int8List fft, {required double samplingRateHz}) {
  final bins = fft.length ~/ 2; // complex bins, 0 = DC
  final binHz = samplingRateHz / fft.length;
  final bands = Float32List(SonarFrame.bandCount);
  final ratio = math.pow(_highHz / _lowHz, 1 / SonarFrame.bandCount).toDouble();
  var sumSq = 0.0;
  for (var b = 0; b < SonarFrame.bandCount; b++) {
    final lo = _lowHz * math.pow(ratio, b);
    final hi = lo * ratio;
    var first = (lo / binHz).ceil();
    var last = (hi / binHz).floor();
    if (last < first) first = last = ((lo + hi) / 2 / binHz).round(); // narrower than a bin
    first = first.clamp(1, bins - 1);
    last = last.clamp(first, bins - 1);
    var peak = 0.0;
    for (var k = first; k <= last; k++) {
      final re = fft[2 * k].toDouble(), im = fft[2 * k + 1].toDouble();
      final m = math.sqrt(re * re + im * im);
      if (m > peak) peak = m;
    }
    final v = peak <= 0 ? 0.0 : ((20 * math.log(peak / _fullScale) / math.ln10 + _floorDb) / _floorDb).clamp(0.0, 1.0);
    bands[b] = v;
    sumSq += v * v;
  }
  final level = math.sqrt(sumSq / SonarFrame.bandCount).clamp(0.0, 1.0);
  return SonarFrame(level: level, bands: bands, mode: SonarMode.live);
}

/// A frame timed to the song's tempo, for platforms without the live sound:
/// the bass swells on every beat and fades before the next, the highs tick
/// on the off-beat. Null when the song has no tempo.
SonarFrame? beatFrame({required Duration position, required double? bpm, double? beatOffset}) {
  if (bpm == null || bpm <= 0) return null;
  final t = position.inMicroseconds / 1e6 - (beatOffset ?? 0);
  final beats = t * bpm / 60;
  final phase = beats - beats.floorToDouble(); // 0 on the beat
  final pulse = math.exp(-phase * 5);
  final offPhase = (phase + 0.5) % 1.0;
  final tick = math.exp(-offPhase * 8);
  final bands = Float32List(SonarFrame.bandCount);
  for (var i = 0; i < bands.length; i++) {
    final f = i / (bands.length - 1);
    final shape = 0.85 - 0.55 * f;
    final drive = f < 0.4 ? 0.4 + 0.6 * pulse : 0.5 + 0.3 * tick;
    // A little per-band movement so the outline never sits still.
    final wobble = 0.9 + 0.1 * math.sin(beats * 1.7 + i * 0.9);
    bands[i] = (shape * drive * wobble).clamp(0.0, 1.0);
  }
  return SonarFrame(level: (0.22 + 0.55 * pulse).clamp(0.0, 1.0), bands: bands, mode: SonarMode.beat);
}
