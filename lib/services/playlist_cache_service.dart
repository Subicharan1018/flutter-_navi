import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../models/song.dart';
import 'package:drift/drift.dart';

class CachedPlaylistResult {
  final List<Song> songs;
  final DateTime cachedAt;
  final bool isStale;

  const CachedPlaylistResult({
    required this.songs,
    required this.cachedAt,
    required this.isStale,
  });
}

class PlaylistCacheService {
  final AppDatabase _db;
  final Duration ttl;

  static const Duration defaultTtl = Duration(minutes: 5);

  PlaylistCacheService(this._db, {this.ttl = defaultTtl});

  /// Each playlist's rows start with one at this position holding the
  /// playlist's signature (see `Playlist.signature`) instead of a song, so the
  /// stamp is written and deleted with the songs, atomically, and needs no
  /// schema change. Song positions start at 0.
  static const int _stampPosition = -1;

  Future<CachedPlaylistResult?> getSongs(String playlistId) async {
    try {
      final query = _db.select(_db.playlistCache)
        ..where((t) => t.playlistId.equals(playlistId) & t.position.isBiggerOrEqualValue(0))
        ..orderBy([(t) => OrderingTerm(expression: t.position)]);

      final rows = await query.get();
      if (rows.isEmpty) {
        // A stamped playlist with no songs is a kept empty playlist.
        final stamp = await (_db.select(_db.playlistCache)
              ..where((t) => t.playlistId.equals(playlistId) & t.position.equals(_stampPosition)))
            .getSingleOrNull();
        if (stamp == null) return null;
        final at = DateTime.fromMillisecondsSinceEpoch(stamp.cachedAt);
        return CachedPlaylistResult(songs: const [], cachedAt: at, isStale: DateTime.now().difference(at) > ttl);
      }

      final cachedAt = DateTime.fromMillisecondsSinceEpoch(rows.first.cachedAt);
      final isStale = DateTime.now().difference(cachedAt) > ttl;

      final songs = await compute(_decodeSongsDrift, rows);

      return CachedPlaylistResult(
        songs: songs,
        cachedAt: cachedAt,
        isStale: isStale,
      );
    } catch (e) {
      debugPrint('[PlaylistCache] getSongs error: $e');
      return null;
    }
  }

  /// The signature stored with [playlistId]'s songs; null when none was kept
  /// (songs kept before stamps existed, or nothing kept).
  Future<String?> signatureOf(String playlistId) async {
    try {
      final row = await (_db.select(_db.playlistCache)
            ..where((t) => t.playlistId.equals(playlistId) & t.position.equals(_stampPosition)))
          .getSingleOrNull();
      final v = row?.songJson;
      return v == null || v.isEmpty ? null : v;
    } catch (e) {
      debugPrint('[PlaylistCache] signatureOf error: $e');
      return null;
    }
  }

  /// Keeps [songs] as [playlistId]'s songs, stamped with [signature] (what the
  /// server's playlist list said about it when they were fetched).
  Future<void> putSongs(String playlistId, List<Song> songs, {String? signature}) async {
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final encoded = await compute(_encodeSongsDrift, songs);

      await _db.transaction(() async {
        await (_db.delete(
          _db.playlistCache,
        )..where((t) => t.playlistId.equals(playlistId))).go();

        await _db.batch((batch) {
          if (signature != null && signature.isNotEmpty) {
            batch.insert(
              _db.playlistCache,
              PlaylistCacheCompanion.insert(
                playlistId: playlistId,
                position: _stampPosition,
                songJson: signature,
                cachedAt: nowMs,
              ),
            );
          }
          for (var i = 0; i < encoded.length; i++) {
            batch.insert(
              _db.playlistCache,
              PlaylistCacheCompanion.insert(
                playlistId: playlistId,
                position: i,
                songJson: encoded[i],
                cachedAt: nowMs,
              ),
            );
          }
        });
      });
    } catch (e) {
      debugPrint('[PlaylistCache] putSongs error: $e');
    }
  }

  /// How many songs are kept for each playlist that has any.
  Future<Map<String, int>> cachedCounts() async {
    try {
      final n = _db.playlistCache.position.count();
      final q = _db.selectOnly(_db.playlistCache)
        ..addColumns([_db.playlistCache.playlistId, n])
        ..where(_db.playlistCache.position.isBiggerOrEqualValue(0))
        ..groupBy([_db.playlistCache.playlistId]);
      return {for (final r in await q.get()) r.read(_db.playlistCache.playlistId)!: r.read(n) ?? 0};
    } catch (e) {
      debugPrint('[PlaylistCache] cachedCounts error: $e');
      return const {};
    }
  }

  /// The kept songs of each of [playlistIds] that has any, in playlist order.
  Future<Map<String, List<Song>>> songsOf(List<String> playlistIds) async {
    final out = <String, List<Song>>{};
    for (final id in playlistIds) {
      final r = await getSongs(id);
      if (r != null) out[id] = r.songs;
    }
    return out;
  }

  Future<void> invalidate(String playlistId) async {
    try {
      await (_db.delete(
        _db.playlistCache,
      )..where((t) => t.playlistId.equals(playlistId))).go();
    } catch (e) {
      debugPrint('[PlaylistCache] invalidate error: $e');
    }
  }

  Future<void> clearAll() async {
    try {
      await _db.delete(_db.playlistCache).go();
    } catch (e) {
      debugPrint('[PlaylistCache] clearAll error: $e');
    }
  }

  Future<void> dispose() async {}
}

List<Song> _decodeSongsDrift(List<PlaylistCacheEntity> rows) {
  final result = <Song>[];
  for (final row in rows) {
    try {
      final map = jsonDecode(row.songJson) as Map<String, dynamic>;
      if (map['starred'] == 1) {
        map['starred'] = 'starred';
      } else {
        map.remove('starred');
      }
      result.add(Song.fromJson(map));
    } catch (_) {}
  }
  return result;
}

List<String> _encodeSongsDrift(List<Song> songs) =>
    songs.map((s) => jsonEncode(s.toMap())).toList();
