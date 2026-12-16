import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/playlist_cover/mood/playlist_mood.dart';
import 'package:navivibe/models/catalog.dart';

CatalogSong _s(String id, {List<String> moods = const [], double? bpm}) =>
    CatalogSong(id: id, moods: moods, bpm: bpm);

void main() {
  group('summarisePlaylistMood', () {
    test('first label weighs 1 and the second 0.5', () {
      final catalog = {
        'a': _s('a', moods: ['calm', 'romantic']),
        'b': _s('b', moods: ['calm']),
      };
      final m = summarisePlaylistMood(songIds: ['a', 'b'], catalog: catalog);
      expect(m.hasMood, isTrue);
      expect(m.lead, 'calm');
      expect(m.shares['calm'], closeTo(2 / 2.5, 1e-9));
      expect(m.shares['romantic'], closeTo(0.5 / 2.5, 1e-9));
      expect(m.ordered, ['calm', 'romantic']);
    });

    test('a "Not this mood" mark removes that label for the listener', () {
      final catalog = {
        'a': _s('a', moods: ['sad', 'calm']),
        'b': _s('b', moods: ['calm']),
      };
      final m = summarisePlaylistMood(songIds: ['a', 'b'], catalog: catalog, notThese: {
        'a': {'sad'},
      });
      expect(m.shares.keys, ['calm']);
    });

    test('under 40% of songs labelled means no mood', () {
      final catalog = {
        'a': _s('a', moods: ['happy']),
        'b': _s('b'),
        'c': _s('c'),
      };
      final m = summarisePlaylistMood(songIds: ['a', 'b', 'c', 'd'], catalog: catalog);
      expect(m.coverage, closeTo(0.25, 1e-9));
      expect(m.hasMood, isFalse);
      expect(m.lead, isNull);
    });

    test('a single labelled song is not enough to call a mood', () {
      final m = summarisePlaylistMood(songIds: ['a'], catalog: {'a': _s('a', moods: ['angry'])});
      expect(m.hasMood, isFalse);
    });

    test('an empty playlist has no mood and no energy', () {
      final m = summarisePlaylistMood(songIds: const [], catalog: const {});
      expect(m.hasMood, isFalse);
      expect(m.energy, isEmpty);
      expect(m.medianBpm, isNull);
    });

    test('median BPM ignores songs without one', () {
      final catalog = {
        'a': _s('a', bpm: 90),
        'b': _s('b', bpm: 120),
        'c': _s('c'),
        'd': _s('d', bpm: 140),
      };
      final m = summarisePlaylistMood(songIds: ['a', 'b', 'c', 'd'], catalog: catalog);
      expect(m.medianBpm, 120);
    });

    test('energy follows play order, from BPM or else the mood, gaps filled', () {
      final catalog = {
        'slow': _s('slow', bpm: 60),
        'fast': _s('fast', bpm: 180),
        'calm': _s('calm', moods: ['calm']),
        'loud': _s('loud', moods: ['energetic']),
      };
      final m = summarisePlaylistMood(songIds: ['slow', 'unknown', 'fast', 'calm', 'loud'], catalog: catalog);
      expect(m.energy.length, 5);
      expect(m.energy[0], closeTo(0, 1e-9));
      expect(m.energy[2], closeTo(1, 1e-9));
      expect(m.energy[1], closeTo(0.5, 1e-9)); // between its neighbours
      expect(m.energy[3], lessThan(m.energy[4]));
      for (final e in m.energy) {
        expect(e, inInclusiveRange(0, 1));
      }
    });

    test('with no data at all, energy is a flat middle line', () {
      final m = summarisePlaylistMood(songIds: ['x', 'y'], catalog: const {});
      expect(m.energy, [0.5, 0.5]);
    });

    test('mixed playlists keep both moods in order of share', () {
      final catalog = {
        for (var i = 0; i < 5; i++) 's$i': _s('s$i', moods: ['sad']),
        for (var i = 0; i < 4; i++) 'h$i': _s('h$i', moods: ['happy']),
      };
      final m = summarisePlaylistMood(songIds: catalog.keys.toList(), catalog: catalog);
      expect(m.ordered, ['sad', 'happy']);
      expect(m.isMixed, isTrue);
    });

    test('a playlist that is nearly all one mood is not mixed', () {
      final catalog = {
        for (var i = 0; i < 9; i++) 'c$i': _s('c$i', moods: ['calm']),
        'h': _s('h', moods: ['happy']),
      };
      final m = summarisePlaylistMood(songIds: catalog.keys.toList(), catalog: catalog);
      expect(m.isMixed, isFalse);
    });
  });
}
