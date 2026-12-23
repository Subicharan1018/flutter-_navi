import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/live_sonar/sonar_sources.dart';
import 'package:navivibe/widgets/instruments/live_sonar.dart';

/// Android Visualizer FFT bytes: [dc, nyquist, re1, im1, re2, im2, ...].
Int8List fftWithTone(int size, int bin, int amplitude) {
  final b = Int8List(size);
  b[2 * bin] = amplitude;
  b[2 * bin + 1] = 0;
  return b;
}

void main() {
  group('spectrumFromFft', () {
    const rate = 44100.0;
    test('silence reads as level 0 and flat bands', () {
      final f = spectrumFromFft(Int8List(1024), samplingRateHz: rate);
      expect(f.level, 0);
      expect(f.bands.every((v) => v == 0), isTrue);
      expect(f.mode, SonarMode.live);
    });

    test('a bass tone lights the low bands, not the high ones', () {
      // bin k is k * rate / size Hz: bin 2 of 1024 ≈ 86 Hz.
      final f = spectrumFromFft(fftWithTone(1024, 2, 100), samplingRateHz: rate);
      final low = f.bands.sublist(0, 8).reduce(math.max);
      final high = f.bands.sublist(24).reduce(math.max);
      expect(low, greaterThan(0.4));
      expect(high, lessThan(0.05));
      expect(f.level, greaterThan(0));
    });

    test('a treble tone lights the high bands', () {
      // bin 300 of 1024 ≈ 12.9 kHz.
      final f = spectrumFromFft(fftWithTone(1024, 300, 100), samplingRateHz: rate);
      final low = f.bands.sublist(0, 8).reduce(math.max);
      final high = f.bands.sublist(24).reduce(math.max);
      expect(high, greaterThan(0.4));
      expect(low, lessThan(0.05));
    });

    test('every value stays within 0..1 at full scale', () {
      final b = Int8List(1024);
      for (var i = 0; i < b.length; i++) {
        b[i] = i.isEven ? 127 : -128;
      }
      final f = spectrumFromFft(b, samplingRateHz: rate);
      expect(f.level, inInclusiveRange(0, 1));
      expect(f.bands.every((v) => v >= 0 && v <= 1), isTrue);
    });
  });

  group('beatFrame', () {
    test('no tempo, no beat frame', () {
      expect(beatFrame(position: const Duration(seconds: 3), bpm: null), isNull);
      expect(beatFrame(position: const Duration(seconds: 3), bpm: 0), isNull);
    });

    test('louder on the beat than just before the next one', () {
      // 120 bpm, first beat at 0.25 s: beats at 0.25, 0.75, 1.25 ...
      final on = beatFrame(position: const Duration(milliseconds: 1250), bpm: 120, beatOffset: 0.25)!;
      final before = beatFrame(position: const Duration(milliseconds: 1700), bpm: 120, beatOffset: 0.25)!;
      expect(on.level, greaterThan(before.level));
      expect(on.mode, SonarMode.beat);
      expect(on.bands.first, greaterThan(on.bands.last), reason: 'bass leads on the beat');
    });
  });
}
