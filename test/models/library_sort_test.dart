import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/models/album.dart';
import 'package:navivibe/models/library_sort.dart';
import 'package:navivibe/models/playlist.dart';

void main() {
  group('LibrarySortField', () {
    test('keeps the stored order of the first five (Hive keeps the index)', () {
      expect(LibrarySortField.values.take(5).toList(), [
        LibrarySortField.name,
        LibrarySortField.recentlyAdded,
        LibrarySortField.playCount,
        LibrarySortField.duration,
        LibrarySortField.artistName,
      ]);
    });

    test('dates and counts open newest or most first; names open A to Z', () {
      for (final f in [
        LibrarySortField.recentlyAdded,
        LibrarySortField.recentlyPlayed,
        LibrarySortField.playCount,
        LibrarySortField.updated,
        LibrarySortField.year,
        LibrarySortField.songCount,
      ]) {
        expect(const LibrarySortPreference().toggleField(f).direction, LibrarySortDirection.desc, reason: f.name);
      }
      for (final f in [
        LibrarySortField.artistName,
        LibrarySortField.album,
        LibrarySortField.duration,
        LibrarySortField.playlistOrder,
      ]) {
        expect(const LibrarySortPreference().toggleField(f).direction, LibrarySortDirection.asc, reason: f.name);
      }
    });

    test('picking the same field again flips the direction', () {
      final p = const LibrarySortPreference().toggleField(LibrarySortField.recentlyAdded);
      expect(p.toggleField(LibrarySortField.recentlyAdded).direction, LibrarySortDirection.asc);
    });

    test('each direction is named in plain words', () {
      expect(sortDirectionWords(LibrarySortField.name, LibrarySortDirection.asc), 'A to Z');
      expect(sortDirectionWords(LibrarySortField.name, LibrarySortDirection.desc), 'Z to A');
      expect(sortDirectionWords(LibrarySortField.recentlyAdded, LibrarySortDirection.desc), 'Newest first');
      expect(sortDirectionWords(LibrarySortField.recentlyAdded, LibrarySortDirection.asc), 'Oldest first');
      expect(sortDirectionWords(LibrarySortField.playCount, LibrarySortDirection.desc), 'Most first');
      expect(sortDirectionWords(LibrarySortField.duration, LibrarySortDirection.asc), 'Shortest first');
      expect(sortDirectionWords(LibrarySortField.year, LibrarySortDirection.desc), 'Newest first');
      expect(sortDirectionWords(LibrarySortField.playlistOrder, LibrarySortDirection.asc), 'First to last');
      expect(sortDirectionWords(LibrarySortField.playlistOrder, LibrarySortDirection.desc), 'Last to first');
    });
  });

  group('server fields used for sorting', () {
    test('an album keeps when it was added and played, and how often', () {
      final a = Album.fromJson({
        'id': 'al1',
        'name': 'Blue',
        'artist': 'Joni',
        'created': '2024-03-01T10:00:00Z',
        'played': '2026-12-20T08:30:00Z',
        'playCount': 12,
        'year': 1971,
      });
      expect(a.created, DateTime.utc(2024, 3, 1, 10));
      expect(a.lastPlayed, DateTime.utc(2026, 12, 20, 8, 30));
      expect(a.playCount, 12);
    });

    test('an album without those fields still loads', () {
      final a = Album.fromJson({'id': 'al1', 'name': 'Blue'});
      expect(a.created, isNull);
      expect(a.lastPlayed, isNull);
      expect(a.playCount, 0);
    });

    test('a playlist keeps when it was made and last changed, also through the device copy', () {
      final p = Playlist.fromJson({
        'id': 'p1',
        'name': 'Road trip',
        'created': '2025-01-02T00:00:00Z',
        'changed': '2026-12-01T12:00:00Z',
      });
      expect(p.created, DateTime.utc(2025, 1, 2));
      expect(p.changed, DateTime.utc(2026, 12, 1, 12));
      final back = Playlist.fromJson(p.toJson());
      expect(back.created, p.created);
      expect(back.changed, p.changed);
    });
  });
}
