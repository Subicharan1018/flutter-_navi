import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/moods/data/mood_labels.dart';
import 'package:navivibe/features/playlist_cover/mood/mood_palette.dart';
import 'package:navivibe/features/playlist_cover/mood/playlist_mood.dart';

PlaylistMood _one(String mood) => PlaylistMood(shares: {mood: 1}, coverage: 1, energy: const [0.5]);

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('every mood has its own colours', () {
    final leads = {for (final m in moodLabels) m: MoodPalette.of(_one(m), seed: 'x').colors.first};
    expect(leads.values.toSet().length, moodLabels.length);
  });

  test('the same playlist always gets the same palette', () {
    final a = MoodPalette.of(_one('calm'), seed: 'p1');
    final b = MoodPalette.of(_one('calm'), seed: 'p1');
    expect(a.colors, b.colors);
  });

  test('no mood gives a quiet palette from the seed, different per playlist', () {
    final a = MoodPalette.of(PlaylistMood.none, seed: 'one');
    final b = MoodPalette.of(PlaylistMood.none, seed: 'two');
    expect(a.colors, MoodPalette.of(PlaylistMood.none, seed: 'one').colors);
    expect(a.colors, isNot(b.colors));
    for (final c in a.colors) {
      expect(HSLColor.fromColor(c).saturation, lessThan(0.45));
    }
    expect(a.parts, isEmpty);
  });

  test('a mixed playlist carries both moods, largest first', () {
    final m = PlaylistMood(shares: const {'sad': 0.55, 'happy': 0.45}, coverage: 1, energy: const [0.5]);
    final p = MoodPalette.of(m, seed: 'x');
    expect(p.parts.map((e) => e.mood), ['sad', 'happy']);
    expect(p.colors, containsAll([moodTones['sad']!.deep, moodTones['happy']!.light]));
  });

  test('small moods (under 12%) are left out of the parts', () {
    final m = PlaylistMood(shares: const {'calm': 0.9, 'angry': 0.1}, coverage: 1, energy: const [0.5]);
    expect(MoodPalette.of(m, seed: 'x').parts.map((e) => e.mood), ['calm']);
  });

  test('the ink reads on every palette', () {
    for (final mood in [...moodLabels, null]) {
      final p = MoodPalette.of(mood == null ? PlaylistMood.none : _one(mood), seed: 'x');
      expect(_contrast(p.ink, p.textGround), greaterThanOrEqualTo(4.5), reason: '$mood');
    }
  });

  test('the playlist page takes its tint from the mood, with a readable accent', () {
    for (final mood in [...moodLabels, null]) {
      final p = MoodPalette.of(mood == null ? PlaylistMood.none : _one(mood), seed: 'x');
      final page = p.albumPalette;
      expect(_contrast(page.vibrant, page.deep), greaterThanOrEqualTo(4.5), reason: '$mood');
      expect(HSLColor.fromColor(page.deep).lightness, lessThanOrEqualTo(.12), reason: '$mood');
    }
    final calm = MoodPalette.of(_one('calm'), seed: 'x').albumPalette;
    final angry = MoodPalette.of(_one('angry'), seed: 'x').albumPalette;
    expect(calm.base, isNot(angry.base));
  });
}
