import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../models/album.dart';
import '../models/library_sort.dart';
import '../models/playlist.dart';
import '../models/playlist_access.dart';
import '../models/song.dart';
import '../services/subsonic_service.dart';
import '../utils/library_sorting.dart';
import 'settings_provider.dart';
import '../features/library_extras/logic/library_extras_providers.dart' show hiddenSongsProvider;
import 'download_provider.dart';
import 'downloaded_songs.dart';
import '../models/download_state.dart';
import '../database/app_database.dart';
import '../core/hive_boxes.dart';
import '../features/offline/logic/offline_providers.dart'
    show keepPlaylistSongs, offlineAccountProvider, savedPlaylistsStoreProvider;
import 'package:drift/drift.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';

// ---------------------------------------------------------------------------
// Metadata Caching helpers (using AppDatabase/Drift)
// ---------------------------------------------------------------------------

/// Cover-art id for a song the stats server names by "title|artist", via the
/// local mirror. Null when the song isn't in the library.
final songCoverIdProvider = FutureProvider.autoDispose.family<String?, String>((ref, key) async {
  final parts = key.split('|');
  if (parts.length < 2) return null;
  final song = await resolveLibrarySong(ref.watch(appDatabaseProvider), parts[0], parts[1]);
  if (song == null) return null;
  return song.coverArt.isNotEmpty ? song.coverArt : song.id;
});

/// Cover-art URL for "title|artist" (see [songCoverIdProvider]).
final songCoverUrlProvider = FutureProvider.autoDispose.family<String?, String>((ref, key) async {
  final id = await ref.watch(songCoverIdProvider(key).future);
  return id == null ? null : ref.read(subsonicServiceProvider).getCoverArtUrl(id);
});

String _artistKey(String name) => name.trim().toLowerCase();

/// Artist id by lower-cased name, from the server's artist index. Fetched once
/// per sign-in; Replay, Stats and recaps only know artists by name.
final artistIdsByNameProvider = FutureProvider<Map<String, String>>((ref) async {
  final raw = await ref.watch(subsonicServiceProvider).getArtists();
  return {
    for (final m in raw)
      if (m['id'] != null && m['name'] != null) _artistKey(m['name'].toString()): m['id'].toString(),
  };
  // A failure just means song covers stand in until the next sign-in or refresh.
}, retry: (_, _) => null);

/// The picture for an *artist* known by name: their own portrait (the same
/// 'ar-' image the Search and Library pages show) when the server lists them,
/// otherwise the cover of any cached song of theirs.
final artistCoverUrlProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, artist) async {
  if (artist.isEmpty) return null;

  try {
    final id = (await ref.watch(artistIdsByNameProvider.future))[_artistKey(artist)];
    if (id != null) return ref.read(subsonicServiceProvider).getCoverArtUrl('ar-$id');
  } catch (_) {
    // Offline or the index failed: fall through to a song cover.
  }

  final db = ref.watch(appDatabaseProvider);

  final match = await (db.select(db.songMetadata)
        ..where((t) => t.artistName.equals(artist))
        ..limit(1))
      .getSingleOrNull();

  if (match == null) return null;
  return ref.read(subsonicServiceProvider).getCoverArtUrl(match.songId);
});


Future<void> _cacheSongs(AppDatabase db, List<Song> songs) async {
  await db.batch((batch) {
    for (final song in songs) {
      batch.insert(
        db.songMetadata,
        SongMetadataCompanion.insert(
          songId: song.id,
          trackName: song.title,
          artistName: song.artist,
          albumName: song.album,
          durationSec: song.duration,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
          genre: Value(song.genre),
          composer: Value(song.composer),
          year: Value(song.year),
          playCount: Value(song.playCount),
          rating: Value(song.rating),
          starred: Value(song.starred),
          createdAt: Value(song.created?.millisecondsSinceEpoch),
          suffix: Value(song.suffix),
          bitRate: Value(song.bitRate),
          bitDepth: Value(song.bitDepth),
          samplingRate: Value(song.samplingRate),
          channelCount: Value(song.channelCount),
          trackGain: Value(song.trackGain),
          albumGain: Value(song.albumGain),
          trackPeak: Value(song.trackPeak),
          albumPeak: Value(song.albumPeak),
        ),
        mode: InsertMode.insertOrReplace,
      );
    }
  });
}

/// Resolves a stats-server entry (title + artist is all it reports) to a
/// playable library [Song]. Exact title+artist first, then title alone.
Future<Song?> resolveLibrarySong(AppDatabase db, String title, String artist) async {
  var match = await (db.select(db.songMetadata)
        ..where((t) => t.trackName.equals(title) & t.artistName.equals(artist))
        ..limit(1))
      .getSingleOrNull();
  match ??= await (db.select(db.songMetadata)
        ..where((t) => t.trackName.equals(title))
        ..limit(1))
      .getSingleOrNull();
  return match == null ? null : songFromMetadata(match);
}

/// Songs for [ids], by id: the [known] ones first, then this device's library
/// copy (no network), and only the rest from the server, which takes one
/// request per song (a few at a time, at most [serverLimit] of them).
Future<Map<String, Song>> findSongs(
  Iterable<String> ids, {
  required AppDatabase Function() db,
  required SubsonicService Function() service,
  Iterable<Song> known = const [],
  int? serverLimit,
}) async {
  final found = {for (final s in known) s.id: s};
  final missing = {for (final id in ids) if (!found.containsKey(id)) id}.toList();
  if (missing.isEmpty) return found;
  try {
    final library = db();
    for (var i = 0; i < missing.length; i += 500) {
      final chunk = missing.sublist(i, math.min(i + 500, missing.length));
      final rows = await (library.select(library.songMetadata)..where((t) => t.songId.isIn(chunk))).get();
      for (final r in rows) {
        found[r.songId] = songFromMetadata(r);
      }
    }
  } catch (e) {
    debugPrint('[Library] local song lookup skipped: $e');
  }
  final rest = [for (final id in missing) if (!found.containsKey(id)) id];
  if (rest.isNotEmpty) {
    for (final s in await service().getSongs(serverLimit == null ? rest : rest.take(serverLimit).toList())) {
      found[s.id] = s;
    }
  }
  return found;
}

/// The one mapping from a cached `song_metadata` row to a [Song].
Song songFromMetadata(SongMetadataEntity r) => Song(
      id: r.songId,
      title: r.trackName,
      artist: r.artistName,
      album: r.albumName,
      duration: r.durationSec,
      genre: r.genre ?? '',
      composer: r.composer ?? '',
      coverArt: r.songId,
      track: 0,
      year: r.year ?? 0,
      playCount: r.playCount,
      rating: r.rating,
      starred: r.starred,
      created: r.createdAt != null ? DateTime.fromMillisecondsSinceEpoch(r.createdAt!) : null,
      suffix: r.suffix ?? '',
      bitRate: r.bitRate,
      bitDepth: r.bitDepth,
      samplingRate: r.samplingRate,
      channelCount: r.channelCount,
      trackGain: r.trackGain,
      albumGain: r.albumGain,
      trackPeak: r.trackPeak,
      albumPeak: r.albumPeak,
    );

/// After a complete sync: drop mirrored songs the server no longer has (a
/// deleted file, or an id a server upgrade replaced), so they stop showing as
/// unplayable duplicates. Guarded: an answer with under half the mirror is
/// more likely a server hiccup than a mass deletion, and prunes nothing.
Future<int> _pruneMissing(AppDatabase db, Set<String> seen) async {
  final cached = await (db.selectOnly(db.songMetadata)..addColumns([db.songMetadata.songId]))
      .map((r) => r.read(db.songMetadata.songId)!)
      .get();
  if (seen.isEmpty || seen.length < cached.length / 2) return 0;
  final gone = cached.where((id) => !seen.contains(id)).toList();
  for (var i = 0; i < gone.length; i += 500) {
    final chunk = gone.sublist(i, math.min(i + 500, gone.length));
    await (db.delete(db.songMetadata)..where((t) => t.songId.isIn(chunk))).go();
  }
  return gone.length;
}

@visibleForTesting
Future<int> pruneMissingForTest(AppDatabase db, Set<String> seen) => _pruneMissing(db, seen);

Future<List<Song>> _getCachedSongs(AppDatabase db) async {
  final rows = await db.select(db.songMetadata).get();
  return rows.map(songFromMetadata).toList();
}

/// Library sections; keys the per-section sort preference and the song pager.
/// A library list with its own remembered sort. Append only: the sort is
/// saved under each value's name.
enum LibraryFilter { allSongs, playlists, albums, downloaded, artists }

// ---------------------------------------------------------------------------
// Connectivity-aware providers (Feature 3: Offline Mode)
// ---------------------------------------------------------------------------

/// Streams connectivity changes from the device radio.
final connectivityStreamProvider = StreamProvider<List<ConnectivityResult>>((
  ref,
) {
  return Connectivity().onConnectivityChanged;
});

/// Derived boolean — true when the device has no connectivity.
final isOfflineProvider = Provider<bool>((ref) {
  final connectivity = ref.watch(connectivityStreamProvider);
  return connectivity.when(
    data: (results) => results.contains(ConnectivityResult.none),
    error: (_, _) => false,
    loading: () => false,
  );
});

/// True once a server URL and password are set. The network providers below
/// watch this instead of the whole settings state, so changing crossfade, speed
/// or any other setting does not refetch them. (A URL or password change still
/// rebuilds them through [subsonicServiceProvider].)
final _hasCredentialsProvider = Provider<bool>((ref) => ref.watch(settingsProvider
    .select((s) => s.serverUrl.isNotEmpty && s.password.isNotEmpty)));

// MEM-OPT: Changed from keepAlive to autoDispose. The home screen data is
// released when the user navigates away, preventing permanent retention.
final recentlyPlayedAlbumsProvider = FutureProvider.autoDispose<List<Album>>((ref) async {
  final hasCredentials = ref.watch(_hasCredentialsProvider);
  if (!hasCredentials) return [];
  final service = ref.watch(subsonicServiceProvider);
  return service.getRecentlyPlayedAlbums();
});

/// Recently played unique tracks, sourced from the local Drift DB.
/// Joins play_events with song_metadata, ordered by tsStart DESC,
/// deduplicates by songId, and returns at most 30 results.
final recentlyPlayedSongsProvider = FutureProvider<List<Song>>((ref) async {
  // Play events can only be joined to titles once the mirror has them, so
  // recompute as sync pages land (PlayerNotifier also invalidates on play).
  ref.watch(librarySyncProvider.select((s) => s.revision));
  final db = ref.watch(appDatabaseProvider);
  // Fetch the 150 most-recent play events so we can de-duplicate by songId
  // down to 30 distinct tracks without a complex SQL window query.
  final events = await (db.select(db.playEvents)
        ..orderBy([(t) => OrderingTerm.desc(t.tsStart)])
        ..limit(150))
      .get();

  final seenIds = <String>{};
  final uniqueIds = <String>[];
  for (final e in events) {
    if (seenIds.add(e.songId)) {
      uniqueIds.add(e.songId);
      if (uniqueIds.length >= 30) break;
    }
  }
  if (uniqueIds.isEmpty) return [];

  final metaRows = await (db.select(db.songMetadata)
        ..where((t) => t.songId.isIn(uniqueIds)))
      .get();

  // Build a lookup by songId for O(1) access
  final metaById = {for (final r in metaRows) r.songId: r};

  // Return songs in the same order as uniqueIds (most-recently-played first)
  final songs = <Song>[];
  for (final id in uniqueIds) {
    final meta = metaById[id];
    if (meta == null) continue;
    songs.add(songFromMetadata(meta));
  }
  return songs;
});

// MEM-OPT: autoDispose — released when the playlists tab is closed.
//
// The list is kept on the device each time the server gives it, and shown
// when the server can't be reached, so playlists holding downloaded songs
// still open offline. While online, songs of playlists the device has none
// for are fetched and kept too (only once something is downloaded).
final playlistsProvider = FutureProvider.autoDispose<List<Playlist>>((ref) async {
  final hasCredentials = ref.watch(_hasCredentialsProvider);
  if (!hasCredentials) return [];
  final service = ref.watch(subsonicServiceProvider);
  final store = ref.read(savedPlaylistsStoreProvider);
  final account = ref.read(offlineAccountProvider);
  try {
    final list = await service.getPlaylists();
    store.write(account, list);
    final downloaded = ref.read(offlineServiceProvider).getDownloadedCount();
    if (downloaded > 0) {
      unawaited(keepPlaylistSongs(
        service: service,
        cache: ref.read(playlistCacheServiceProvider),
        downloadedCount: downloaded,
        playlists: list,
      ));
    }
    return list;
  } catch (_) {
    final kept = store.read(account);
    if (kept != null) return kept;
    rethrow;
  }
});

// ---------------------------------------------------------------------------
// FIX (Bug 1 + Bug 3):
//
// Previously: FutureProvider.family (kept alive forever, no forceRefresh)
//   → After ref.invalidate(), getPlaylistSongs() hit the SQLite stale-while-
//     revalidate path and returned the old cached list immediately, so the
//     checkmark never changed.
//
// Now: autoDispose.family + forceRefresh: true
//   → autoDispose drops the provider when the dialog closes, so reopening
//     always gets a fresh fetch. forceRefresh: true skips the SQLite cache
//     entirely so the network result is always authoritative.
//   → The dialog's Consumer widgets see a real loading → data transition after
//     each toggle, giving correct checkmarks.
// ---------------------------------------------------------------------------
final songsInPlaylistProvider = FutureProvider.autoDispose
    .family<List<Song>, String>((ref, playlistId) async {
      final service = ref.watch(subsonicServiceProvider);
      // Always fetch from network — stale cache must never win here because this
      // provider is the source of truth for the "is this song already added?"
      // membership check in AddToPlaylistDialog.
      return service.getPlaylistSongs(playlistId, forceRefresh: true);
    });

// MEM-OPT: autoDispose — favorites screen data is only needed when that
// screen is visible. Released when the screen is popped.
final favoritesProvider =
    FutureProvider.autoDispose<({List<Song> songs, List<Album> albums})>((ref) async {
      final hasCredentials = ref.watch(_hasCredentialsProvider);
      if (!hasCredentials) {
        return (songs: <Song>[], albums: <Album>[]);
      }
      final service = ref.watch(subsonicServiceProvider);
      return service.getStarred();
    });

// ---------------------------------------------------------------------------
// Library mirror sync
// ---------------------------------------------------------------------------

/// Progress of the full-library mirror into the local `song_metadata` table.
/// [revision] bumps after every page lands so lists reading the mirror
/// (All Songs, Song picker, Recently played) refresh while the first sync on
/// a fresh install is still running.
@immutable
class LibrarySyncState {
  final bool syncing;
  final int synced;
  final int revision;
  final Object? error;

  const LibrarySyncState({
    this.syncing = false,
    this.synced = 0,
    this.revision = 0,
    this.error,
  });

  LibrarySyncState copyWith({bool? syncing, int? synced, int? revision, Object? error, bool clearError = false}) =>
      LibrarySyncState(
        syncing: syncing ?? this.syncing,
        synced: synced ?? this.synced,
        revision: revision ?? this.revision,
        error: clearError ? null : (error ?? this.error),
      );
}

class LibrarySyncNotifier extends Notifier<LibrarySyncState> {
  @override
  LibrarySyncState build() => const LibrarySyncState();

  void _start() => state = state.copyWith(syncing: true, synced: 0, clearError: true);
  void _page(int count) =>
      state = state.copyWith(synced: state.synced + count, revision: state.revision + 1);
  void _done() => state = state.copyWith(syncing: false, revision: state.revision + 1);
  void _failed(Object e) => state = state.copyWith(syncing: false, error: e);
}

final librarySyncProvider =
    NotifierProvider<LibrarySyncNotifier, LibrarySyncState>(LibrarySyncNotifier.new);

/// When the last *complete* sync finished — persisted so a cold start doesn't
/// re-download every song's metadata.
const _kLibrarySyncedAtMs = 'library_synced_at_ms';
const _librarySyncInterval = Duration(hours: 6);

DateTime? _lastSyncedAt() {
  try {
    final ms = HiveBoxes.prefs.get(_kLibrarySyncedAtMs);
    return ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
  } catch (_) {
    return null;
  }
}

/// When the last complete library sync finished (for the status screen).
DateTime? librarySyncedAt() => _lastSyncedAt();

void _markSynced() {
  try {
    HiveBoxes.prefs.put(_kLibrarySyncedAtMs, DateTime.now().millisecondsSinceEpoch);
  } catch (_) {}
}

/// Forget the last sync, so the next library load does a full one (used when
/// the account changes).
Future<void> resetLibrarySyncClock() async {
  try {
    await HiveBoxes.prefs.delete(_kLibrarySyncedAtMs);
  } catch (_) {}
}

/// Songs (a track, album or playlist) that just arrived on the server (Search
/// online): load them, add them to the local mirror and refresh the library
/// lists now, instead of waiting up to [_librarySyncInterval] for the next full
/// sync. One mirror write and one list refresh for all of them. Returns the
/// songs so the caller can play them or add them to a playlist.
Future<List<Song>> mirrorNewSongs(Ref ref, List<String> songIds) async {
  final svc = ref.read(subsonicServiceProvider);
  final songs = [for (final id in songIds) await svc.getSong(id)];
  await _cacheSongs(ref.read(appDatabaseProvider), songs);
  ref.invalidate(allSongsProvider);
  return songs;
}

bool _syncInFlight = false;

/// The whole library, mirrored into `song_metadata`.
///
/// Keep-alive on purpose: AI Shuffle and Now Playing `ref.read(.future)` it
/// without listening, and on a fresh install the first sync is a long
/// multi-page fetch — an autoDispose provider was torn down mid-await, so the
/// sync never finished and every list built on the mirror stayed empty.
final allSongsProvider = FutureProvider<List<Song>>((ref) async {
  final hasCredentials = ref.watch(_hasCredentialsProvider);
  if (!hasCredentials) return [];

  final db = ref.watch(appDatabaseProvider);
  final service = ref.watch(subsonicServiceProvider);
  final progress = ref.read(librarySyncProvider.notifier);

  Future<void> fetchAndSync() async {
    const pageSize = 500;
    const maxPages = 2000; // 1M songs: a misbehaving server can't spin forever
    String? previousFirstId;
    final seen = <String>{};
    var complete = false;
    progress._start();
    try {
      for (var page = 0, offset = 0; page < maxPages; page++) {
        final chunk = await service.getAllSongs(size: pageSize, offset: offset);
        if (chunk.isEmpty) {
          complete = true;
          break;
        }
        // A server that ignores songOffset returns the same page every time.
        if (chunk.first.id == previousFirstId) break;
        previousFirstId = chunk.first.id;
        await _cacheSongs(db, chunk);
        seen.addAll(chunk.map((s) => s.id));
        progress._page(chunk.length);
        // Only an empty page ends the sync: a server that caps the page size
        // below ours returns short pages that are not the end of the library.
        offset += chunk.length;
      }
      if (complete) {
        await _pruneMissing(db, seen);
        _markSynced();
      }
      progress._done();
    } catch (e) {
      progress._failed(e);
      rethrow;
    }
  }

  final cached = await _getCachedSongs(db);
  final last = _lastSyncedAt();
  final stale = last == null || DateTime.now().difference(last) > _librarySyncInterval;

  if (cached.isNotEmpty) {
    if (stale && !_syncInFlight) {
      _syncInFlight = true;
      fetchAndSync()
          .then((_) {
            if (ref.mounted) ref.invalidateSelf();
          })
          .catchError((_) {
            // Background refresh failed — the cached mirror is still valid.
          })
          .whenComplete(() => _syncInFlight = false);
    }
    _sortSongsByCreated(cached);
    return cached;
  }

  _syncInFlight = true;
  try {
    await fetchAndSync();
  } finally {
    _syncInFlight = false;
  }
  final fresh = await _getCachedSongs(db);
  _sortSongsByCreated(fresh);
  return fresh;
});

/// Newest albums on the server — Library's "Recently Added" grid.
final recentlyAddedAlbumsProvider = FutureProvider.autoDispose<List<Album>>((ref) async {
  final hasCredentials = ref.watch(_hasCredentialsProvider);
  if (!hasCredentials) return [];
  return ref.watch(subsonicServiceProvider).getAlbumList(type: 'newest', size: 24);
});

// MEM-OPT: autoDispose — library albums only held while the albums tab is open.
final libraryAlbumsProvider = FutureProvider.autoDispose<List<Album>>((ref) async {
  final hasCredentials = ref.watch(_hasCredentialsProvider);
  if (!hasCredentials) return [];
  final service = ref.watch(subsonicServiceProvider);
  return service.getAlbums(size: 1000);
});

List<Song> _sortSongsByCreated(List<Song> songs) {
  songs.sort((a, b) {
    if (a.created == null && b.created == null) return 0;
    if (a.created == null) return 1;
    if (b.created == null) return -1;
    return b.created!.compareTo(a.created!);
  });
  return songs;
}

// ---------------------------------------------------------------------------
// LibrarySortNotifier — per-section sort state, persisted to Hive prefs box
// ---------------------------------------------------------------------------

class LibrarySortNotifier
    extends Notifier<Map<LibraryFilter, LibrarySortPreference>> {
  @override
  Map<LibraryFilter, LibrarySortPreference> build() {
    return _restore();
  }

  void setSort(LibraryFilter section, LibrarySortField field) {
    final current = state[section] ?? const LibrarySortPreference();
    final next = current.toggleField(field);
    state = {...state, section: next};
    _persist(section, next);
  }

  Map<LibraryFilter, LibrarySortPreference> _restore() {
    // Guard: prefs box must be open. Safe in production (HiveBoxes.init()
    // completes at main.dart:17 before runApp at main.dart:44), but protects
    // against test environments and hot-restart races.
    if (!Hive.isBoxOpen('prefs')) return const {};
    final restored = <LibraryFilter, LibrarySortPreference>{};
    final box = HiveBoxes.prefs;
    for (final section in LibraryFilter.values) {
      final dummy = const LibrarySortPreference();
      final fi = box.get(dummy.fieldHiveKey(section.name));
      final di = box.get(dummy.dirHiveKey(section.name));
      restored[section] = LibrarySortPreference(
        field: fi != null
            ? LibrarySortField.values[(fi as int).clamp(
                0,
                LibrarySortField.values.length - 1,
              )]
            : LibrarySortField.name,
        direction: di != null
            ? LibrarySortDirection.values[(di as int).clamp(
                0,
                LibrarySortDirection.values.length - 1,
              )]
            : LibrarySortDirection.asc,
      );
    }
    return restored;
  }

  void _persist(LibraryFilter section, LibrarySortPreference pref) {
    final box = HiveBoxes.prefs;
    box.put(pref.fieldHiveKey(section.name), pref.field.index);
    box.put(pref.dirHiveKey(section.name), pref.direction.index);
  }
}

/// How one playlist's songs are sorted, kept on the device for each playlist
/// (opening another playlist doesn't change it). Starts in the playlist's
/// own order.
class PlaylistSortNotifier extends Notifier<LibrarySortPreference> {
  PlaylistSortNotifier(this.playlistId);
  final String playlistId;

  static String fieldKey(String id) => 'playlist_sort_field_$id';
  static String dirKey(String id) => 'playlist_sort_dir_$id';

  static const initial = LibrarySortPreference(field: LibrarySortField.playlistOrder);

  @override
  LibrarySortPreference build() {
    if (!Hive.isBoxOpen('prefs')) return initial;
    final fi = HiveBoxes.prefs.get(fieldKey(playlistId));
    final di = HiveBoxes.prefs.get(dirKey(playlistId));
    if (fi is! int) return initial;
    return LibrarySortPreference(
      field: LibrarySortField.values[fi.clamp(0, LibrarySortField.values.length - 1)],
      direction: di is int ? LibrarySortDirection.values[di.clamp(0, 1)] : LibrarySortDirection.asc,
    );
  }

  void setSort(LibrarySortField field) {
    state = state.toggleField(field);
    if (!Hive.isBoxOpen('prefs')) return;
    HiveBoxes.prefs.put(fieldKey(playlistId), state.field.index);
    HiveBoxes.prefs.put(dirKey(playlistId), state.direction.index);
  }
}

final playlistSortProvider =
    NotifierProvider.autoDispose.family<PlaylistSortNotifier, LibrarySortPreference, String>(PlaylistSortNotifier.new);

final librarySortProvider =
    NotifierProvider<
      LibrarySortNotifier,
      Map<LibraryFilter, LibrarySortPreference>
    >(LibrarySortNotifier.new);

// ---------------------------------------------------------------------------
// Typed sorted providers
// Each wraps its corresponding data provider and applies the active sort pref.
// Songs are sorted in SQL by the paginator instead.
// ---------------------------------------------------------------------------

/// Sorted albums.
final sortedAlbumsProvider = Provider<AsyncValue<List<Album>>>((ref) {
  final sortPrefs = ref.watch(librarySortProvider);
  final pref = sortPrefs[LibraryFilter.albums] ?? const LibrarySortPreference();
  return ref.watch(libraryAlbumsProvider).whenData((albums) {
    return sortAlbums(albums, pref);
  });
});

/// Only the playlists this person owns: the targets for "Add to Playlist" and
/// anything else that writes. Other people's playlists are read-only.
final editablePlaylistsProvider = Provider.autoDispose<AsyncValue<List<Playlist>>>((ref) {
  final me = ref.watch(settingsProvider.select((s) => s.username));
  return ref.watch(playlistsProvider).whenData((all) => [for (final p in all) if (p.isOwnedBy(me)) p]);
});

/// Sorted playlists.
final sortedPlaylistsProvider = Provider<AsyncValue<List<Playlist>>>((ref) {
  final sortPrefs = ref.watch(librarySortProvider);
  final pref =
      sortPrefs[LibraryFilter.playlists] ?? const LibrarySortPreference();
  return ref.watch(playlistsProvider).whenData((playlists) {
    return sortPlaylists(playlists, pref);
  });
});

// ---------------------------------------------------------------------------
// Playlist Actions Controller
// ---------------------------------------------------------------------------
class PlaylistController {
  final Ref ref;
  PlaylistController(this.ref);

  /// Creates a playlist and returns it. Uses the server's echo when it has
  /// one; older servers are asked for the list directly (not through the
  /// autoDispose [playlistsProvider], which could be torn down mid-await).
  Future<Playlist> create(String name) async {
    final service = ref.read(subsonicServiceProvider);
    final created = await service.createPlaylist(name) ??
        (await service.getPlaylists()).lastWhere(
          (p) => p.name == name,
          orElse: () => throw Exception('Playlist not found after creation'),
        );
    ref.invalidate(playlistsProvider);
    return created;
  }

  Future<void> createAndAdd(String name, String songId) async {
    final playlist = await create(name);
    await ref.read(subsonicServiceProvider).updatePlaylist(playlist.id, songIdToAdd: songId);
    ref.invalidate(songsInPlaylistProvider(playlist.id));
    ref.invalidate(playlistsProvider);
  }

  /// "Make a copy": a new playlist of your own holding [source]'s songs. This
  /// is the way to change someone else's playlist.
  Future<Playlist> makeCopy(Playlist source, {String? name}) async {
    final service = ref.read(subsonicServiceProvider);
    final songs = await service.getPlaylistSongs(source.id, forceRefresh: true);
    final copy = await create(name ?? '${source.name} (copy)');
    if (songs.isNotEmpty) {
      await service.setPlaylistSongs(copy.id, [for (final s in songs) s.id]);
    }
    ref.invalidate(songsInPlaylistProvider(copy.id));
    ref.invalidate(playlistsProvider);
    return copy;
  }

  Future<int> batchUpdate({
    required String songId,
    required Set<String> adds,
    required Set<String> removes,
  }) async {
    final service = ref.read(subsonicServiceProvider);
    int successCount = 0;

    // Someone else's playlist is read-only: never touched, whatever asked.
    final access = service.playlistAccess;
    adds = {for (final id in adds) if (access.canEdit(id)) id};
    removes = {for (final id in removes) if (access.canEdit(id)) id};

    for (final playlistId in adds) {
      await service.updatePlaylist(playlistId, songIdToAdd: songId);
      ref.invalidate(songsInPlaylistProvider(playlistId));
      successCount++;
    }
    for (final playlistId in removes) {
      final freshSongs = await service.getPlaylistSongs(
        playlistId,
        forceRefresh: true,
      );
      final serverIndex = freshSongs.indexWhere((s) => s.id == songId);
      if (serverIndex >= 0) {
        await service.updatePlaylist(
          playlistId,
          songIndexToRemove: serverIndex,
        );
      }
      ref.invalidate(songsInPlaylistProvider(playlistId));
      successCount++;
    }
    return successCount;
  }
}

final playlistControllerProvider = Provider((ref) => PlaylistController(ref));

// ---------------------------------------------------------------------------
// Paginated local database query pagination
// ---------------------------------------------------------------------------

final downloadedSongIdsProvider = Provider.autoDispose<Set<String>>((ref) {
  final downloadState = ref.watch(downloadStateProvider);
  return downloadState.entries
      .where((e) => e.value.status == SongDownloadStatus.downloaded)
      .map((e) => e.key)
      .toSet();
});

class PaginatedSongsParam {
  final LibraryFilter filter;
  final String searchQuery;

  const PaginatedSongsParam({
    required this.filter,
    required this.searchQuery,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PaginatedSongsParam &&
          runtimeType == other.runtimeType &&
          filter == other.filter &&
          searchQuery == other.searchQuery;

  @override
  int get hashCode => Object.hash(filter, searchQuery);
}

class PaginatedSongsState {
  final List<Song> songs;
  final bool hasMore;
  final bool isLoadingMore;
  final int offset;

  const PaginatedSongsState({
    required this.songs,
    required this.hasMore,
    required this.isLoadingMore,
    required this.offset,
  });

  PaginatedSongsState copyWith({
    List<Song>? songs,
    bool? hasMore,
    bool? isLoadingMore,
    int? offset,
  }) {
    return PaginatedSongsState(
      songs: songs ?? this.songs,
      hasMore: hasMore ?? this.hasMore,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      offset: offset ?? this.offset,
    );
  }
}

class PaginatedSongsNotifier extends StateNotifier<PaginatedSongsState> {
  final Ref ref;
  final PaginatedSongsParam arg;
  static const int pageSize = 50;

  PaginatedSongsNotifier(this.ref, this.arg)
      : super(const PaginatedSongsState(
          songs: [],
          hasMore: true,
          isLoadingMore: false,
          offset: 0,
        )) {
    ref.listen(librarySortProvider, (prev, next) {
      loadNextPage(isRefresh: true);
    });
    ref.listen(isOfflineProvider, (prev, next) {
      loadNextPage(isRefresh: true);
    });
    ref.listen(hiddenSongsProvider, (prev, next) {
      loadNextPage(isRefresh: true);
    });
    if (arg.filter == LibraryFilter.downloaded || ref.read(isOfflineProvider)) {
      ref.listen(downloadedSongIdsProvider, (prev, next) {
        // A fresh Set is built on every download-state change (each progress
        // tick); only reload when the downloaded IDs themselves changed.
        if (prev != null && setEquals(prev, next)) return;
        loadNextPage(isRefresh: true);
      });
    }

    // While the library mirror is filling (first sync on a fresh install),
    // a list that was empty or short reloads its first page as songs land; a
    // list the user has scrolled keeps its place and just re-enables paging.
    ref.listen(librarySyncProvider.select((s) => s.revision), (prev, next) {
      if (state.songs.length < pageSize) {
        loadNextPage(isRefresh: true);
      } else if (!state.hasMore) {
        state = state.copyWith(hasMore: true);
      }
    });

    // Schedule initial load
    Future.microtask(() => loadNextPage(isRefresh: true));
  }

  Future<void> loadNextPage({bool isRefresh = false}) async {
    if (state.isLoadingMore || (!state.hasMore && !isRefresh)) return;

    state = state.copyWith(isLoadingMore: true);

    try {
      final db = ref.read(appDatabaseProvider);
      final sortPrefs = ref.read(librarySortProvider);
      final isOffline = ref.read(isOfflineProvider);
      
      final effectiveFilter = arg.filter == LibraryFilter.downloaded
          ? LibraryFilter.allSongs
          : arg.filter;
      final pref = sortPrefs[effectiveFilter] ?? const LibrarySortPreference();

      final currentOffset = isRefresh ? 0 : state.offset;

      // Downloaded view: built from what is on the device (the metadata saved
      // beside each audio file) merged with the library mirror, so a song
      // missing from the mirror, or a mirror not yet synced, hides nothing.
      if (arg.filter == LibraryFilter.downloaded) {
        await _loadDownloaded(pref, currentOffset, isRefresh);
        return;
      }

      final query = db.select(db.songMetadata);

      if (arg.searchQuery.isNotEmpty) {
        query.where((t) =>
            t.trackName.like('%${arg.searchQuery}%') |
            t.artistName.like('%${arg.searchQuery}%'));
      }

      if (arg.filter == LibraryFilter.downloaded || isOffline) {
        final downloadedIds = ref.read(downloadedSongIdsProvider);
        if (downloadedIds.isEmpty) {
          state = state.copyWith(
            songs: isRefresh ? [] : state.songs,
            hasMore: false,
            isLoadingMore: false,
            offset: currentOffset,
          );
          return;
        }
        query.where((t) => t.songId.isIn(downloadedIds.toList()));
      }

      // Duplicates the user chose to hide (device-local; see Merge Duplicates).
      final hiddenIds = ref.read(hiddenSongsProvider);
      if (hiddenIds.isNotEmpty) query.where((t) => t.songId.isNotIn(hiddenIds.toList()));

      query.orderBy([
        (t) {
          final expr = _getSortExpression(t, pref.field);
          return OrderingTerm(
            expression: expr,
            mode: pref.direction == LibrarySortDirection.asc
                ? OrderingMode.asc
                : OrderingMode.desc,
          );
        },
        // Ties (same artist, album or year) read A to Z by title.
        (t) => OrderingTerm(expression: t.trackName),
      ]);

      query.limit(pageSize, offset: currentOffset);

      final rows = await query.get();

      final newSongs = rows.map(songFromMetadata).toList();

      final hasMore = newSongs.length == pageSize;
      final nextOffset = currentOffset + newSongs.length;

      state = state.copyWith(
        songs: isRefresh ? newSongs : [...state.songs, ...newSongs],
        hasMore: hasMore,
        isLoadingMore: false,
        offset: nextOffset,
      );
    } catch (e, stack) {
      debugPrint('[PaginatedSongsNotifier] Error loading page: $e\n$stack');
      state = state.copyWith(isLoadingMore: false);
    }
  }

  List<Song>? _diskSongs;

  Future<void> _loadDownloaded(LibrarySortPreference pref, int offset, bool isRefresh) async {
    final ids = ref.read(downloadedSongIdsProvider);
    final hidden = ref.read(hiddenSongsProvider);
    if (isRefresh || _diskSongs == null) {
      _diskSongs = await ref.read(offlineServiceProvider).getDownloadedSongsMetadata();
    }
    final db = ref.read(appDatabaseProvider);
    final rows = ids.isEmpty
        ? const <SongMetadataEntity>[]
        : await (db.select(db.songMetadata)..where((t) => t.songId.isIn(ids.toList()))).get();
    final mirror = [
      for (final r in rows) songFromMetadata(r),
    ];
    final all = sortSongs(
      mergeDownloadedSongs(
        ids: {for (final id in ids) if (!hidden.contains(id)) id},
        mirror: mirror,
        disk: _diskSongs!,
        query: arg.searchQuery,
      ),
      pref,
    );
    final end = math.min(offset + pageSize, all.length);
    final page = offset >= all.length ? const <Song>[] : all.sublist(offset, end);
    state = state.copyWith(
      songs: isRefresh ? page : [...state.songs, ...page],
      hasMore: end < all.length,
      isLoadingMore: false,
      offset: end,
    );
  }

  Expression<Object> _getSortExpression(dynamic table, LibrarySortField field) {
    switch (field) {
      case LibrarySortField.name:
        return table.trackName;
      case LibrarySortField.recentlyAdded:
        return table.createdAt;
      case LibrarySortField.playCount:
        return table.playCount;
      case LibrarySortField.duration:
        return table.durationSec;
      case LibrarySortField.artistName:
        return table.artistName;
      case LibrarySortField.album:
        return table.albumName;
      case LibrarySortField.year:
        return table.year;
      // Not offered for the whole library (the mirror has no such column).
      case LibrarySortField.recentlyPlayed:
      case LibrarySortField.songCount:
      case LibrarySortField.updated:
      case LibrarySortField.playlistOrder:
        return table.trackName;
    }
  }
}

final paginatedSongsProvider = StateNotifierProvider.autoDispose
    .family<PaginatedSongsNotifier, PaginatedSongsState, PaginatedSongsParam>(
  (ref, arg) => PaginatedSongsNotifier(ref, arg),
);
