import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/playlist_cover/mood/cover_style.dart';
import 'package:navivibe/features/playlist_cover/mood/mood_cover_painter.dart';
import 'package:navivibe/features/playlist_cover/mood/mood_palette.dart';
import 'package:navivibe/features/playlist_cover/mood/playlist_mood.dart';

const _calm = PlaylistMood(shares: {'calm': 1}, coverage: 1, medianBpm: 72, energy: [.2, .25, .3, .2]);
const _hype = PlaylistMood(shares: {'energetic': .7, 'angry': .3}, coverage: 1, medianBpm: 150, energy: [.6, .9, .8, 1]);
const _mixed = PlaylistMood(shares: {'sad': .5, 'happy': .3, 'romantic': .2}, coverage: .8, medianBpm: 100, energy: [.1, .7, .4, .5]);

Future<Uint8List> _render(PlaylistMood mood, PlaylistCoverStyle style, {double size = 120, String seed = 'p1'}) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  MoodCoverPainter(mood: mood, palette: MoodPalette.of(mood, seed: seed), style: style, seed: seed)
      .paint(canvas, Size.square(size));
  final img = await rec.endRecording().toImage(size.toInt(), size.toInt());
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List();
}

double _diff(Uint8List a, Uint8List b) {
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d += (a[i] - b[i]).abs();
  }
  return d / a.length;
}

void main() {
  test('every style draws every kind of playlist at every size', () async {
    for (final style in PlaylistCoverStyle.values) {
      for (final mood in [_calm, _hype, _mixed, PlaylistMood.none]) {
        for (final size in [24.0, 40.0, 160.0, 400.0]) {
          final px = await _render(mood, style, size: size);
          expect(px.length, size * size * 4);
        }
      }
    }
  });

  test('the four styles look different from one another', () async {
    final out = [for (final s in PlaylistCoverStyle.values) await _render(_mixed, s)];
    for (var i = 0; i < out.length; i++) {
      for (var j = i + 1; j < out.length; j++) {
        expect(_diff(out[i], out[j]), greaterThan(2), reason: '${PlaylistCoverStyle.values[i]} vs ${PlaylistCoverStyle.values[j]}');
      }
    }
  });

  test('the mood changes the picture in every style', () async {
    for (final s in PlaylistCoverStyle.values) {
      expect(_diff(await _render(_calm, s), await _render(_hype, s)), greaterThan(10), reason: '$s');
    }
  });

  test('the same playlist always draws the same', () async {
    for (final s in PlaylistCoverStyle.values) {
      expect(_diff(await _render(_mixed, s), await _render(_mixed, s)), 0, reason: '$s');
    }
  });

  test('the cover fills its whole square, no bare corners', () async {
    for (final s in PlaylistCoverStyle.values) {
      final px = await _render(_calm, s, size: 40);
      for (final i in [0, 39, 40 * 39, 40 * 40 - 1]) {
        expect(px[i * 4 + 3], 255, reason: '$s corner $i');
      }
    }
  });

  test('repaints only when something it draws changes', () {
    MoodCoverPainter p(PlaylistMood m, PlaylistCoverStyle s) =>
        MoodCoverPainter(mood: m, palette: MoodPalette.of(m, seed: 'x'), style: s, seed: 'x');
    expect(p(_calm, PlaylistCoverStyle.ripples).shouldRepaint(p(_calm, PlaylistCoverStyle.ripples)), isFalse);
    expect(p(_calm, PlaylistCoverStyle.ripples).shouldRepaint(p(_hype, PlaylistCoverStyle.ripples)), isTrue);
    expect(p(_calm, PlaylistCoverStyle.ripples).shouldRepaint(p(_calm, PlaylistCoverStyle.moodBlend)), isTrue);
  });
}
