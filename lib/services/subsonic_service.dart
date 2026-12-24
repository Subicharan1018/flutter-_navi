import 'dart:convert';
import 'dart:io';
import 'dart:io' as dart_io;
import 'dart:async' as dart_async;
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import '../core/net/shared_http.dart';
import '../core/constants.dart';
import '../core/app_exception.dart';
import '../core/hive_boxes.dart';
import '../core/web_session.dart';
import '../models/song.dart';
import '../models/album.dart';
import '../models/artist.dart';
import '../models/playlist.dart';
import '../models/playlist_access.dart';
import '../models/search_results.dart';
import '../features/local_library/logic/local_index.dart';
import '../features/local_library/logic/local_models.dart' show isLocalSongId;
import '../features/share/share_api.dart';
import '../offline_service.dart';
import '../utils/bounded_map.dart';
import 'playlist_cache_service.dart';

class SubsonicService {
  final String serverUrl;
  final String username;
  final String password;
  final http.Client _client;

  /// SQLite-backed persistent playlist cache (injected by the provider).
  final PlaylistCacheService _cache;

  // In-memory library caches have been removed (BUG-31).
  // Riverpod providers with .keepAlive() are the single source of truth.
  // Holding the same data here caused ~1.5 MB of double-allocation and
  // made cache invalidation impossible without recreating the service.

  // ---------------------------------------------------------------------------
  // COVER ART URL FIX
  //
  // _buildUrl() generates a fresh random salt on every call (BUG-8 security
  // fix). That is correct for API requests, but getCoverArtUrl() is called
  // inside widget build() methods, meaning a new URL — with a new salt/token —
  // is produced on every rebuild.  CachedNetworkImage uses the URL string as
  // its primary cache key, so the image is treated as uncached and re-downloaded
  // on every scroll/rebuild, causing the "images refreshing on scroll" bug.
  //
  // Fix: generate ONE stable salt+token pair at construction time, used
  // exclusively for cover-art URLs.  Cover art never changes for a given ID so
  // there is no security downside to reusing the same token here.  All other
  // API calls (stream, search, star, scrobble …) continue to use a fresh random
  // salt via _buildUrl().
  // ---------------------------------------------------------------------------
  late final String _coverArtSalt;
  late final String _coverArtToken;

  /// Who owns which playlist; every playlist write goes through it.
  late final PlaylistAccess playlistAccess = PlaylistAccess(username);

  SubsonicService({
    required String serverUrl,
    required this.username,
    required this.password,
    required PlaylistCacheService cache,
    http.Client? client,
  }) : serverUrl = _normalizeServerUrl(serverUrl),
       _cache = cache,
       _client = client ?? sharedHttpClient() {
    // BUG-8: Restore or generate a stable salt for cover-art URLs.
    // We compute the token dynamically so it updates if the password changes.
    // Changed key to coverArtSalt_v2 to permanently bust the corrupted CachedNetworkImage cache.
    final box = HiveBoxes.auth;
    final savedSalt = box.get('coverArtSalt_v2')?.toString();

    if (savedSalt != null && savedSalt.isNotEmpty) {
      _coverArtSalt = savedSalt;
    } else {
      _coverArtSalt = _generateSalt();
      box.put('coverArtSalt_v2', _coverArtSalt);
    }

    // Always generate token from current password so it never goes stale
    _coverArtToken = _generateToken(_coverArtSalt);
  }

  static String _normalizeServerUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return Constants.defaultServerUrl;

    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'https://$url';
    }

    final uri = Uri.parse(url);

    // Browsers treat localhost as a secure origin; the web build allows a
    // plain-http server there (local development) without the toggle.
    final webLocalhost = kIsWeb && (uri.host == 'localhost' || uri.host == '127.0.0.1');
    if (uri.scheme == 'http' && !webLocalhost) {
      final allowHttp = HiveBoxes.prefs.get(HiveBoxes.kAllowHttp) == true;
      if (!allowHttp) {
        throw const NetworkException(
          'Insecure connection rejected. NaviVibe requires HTTPS. Enable "Allow HTTP" in Advanced Settings to override.',
        );
      }
    }

    if (uri.path.isEmpty || uri.path == '/') {
      return uri.replace(path: '/rest').toString();
    }
    return uri.toString().replaceAll(RegExp(r'/+$'), '');
  }

  // ---------------------------------------------------------------------------
  // Auth helpers
  // ---------------------------------------------------------------------------

  static final Random _random = Random.secure();
  static const _saltChars =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

  String _generateSalt() {
    return List.generate(
      16,
      (_) => _saltChars[_random.nextInt(_saltChars.length)],
    ).join();
  }

  String _generateToken(String salt) {
    final bytes = utf8.encode(password + salt);
    final digest = md5.convert(bytes);
    return digest.toString();
  }

  /// Subsonic credentials for one request. Native: a fresh salt per call, or
  /// the stable cover-art pair. Web: the browser session's token pair or JWT
  /// (the browser never holds the password; see WebSession).
  Map<String, String> _authParams({required bool stable}) {
    if (WebSession.isPlaceholder(password)) return WebSession.subsonicAuthParams();
    if (stable) return {'t': _coverArtToken, 's': _coverArtSalt};
    final salt = _generateSalt();
    return {'t': _generateToken(salt), 's': salt};
  }

  /// Builds a URL with a **fresh** random salt — used for every API call
  /// except cover-art image URLs (see [getCoverArtUrl]).
  String _buildUrl(String endpoint, [Map<String, String>? params]) {
    final queryParams = <String, String>{
      'u': username,
      ..._authParams(stable: false),
      'v': Constants.apiVersion,
      'c': Constants.defaultClient,
      'f': 'json',
    };
    if (params != null) {
      queryParams.addAll(params);
      if (params['f'] == '') {
        queryParams.remove('f');
      }
    }

    final uri = Uri.parse('$serverUrl/$endpoint');
    return uri.replace(queryParameters: queryParams).toString();
  }

  /// Builds a URL with the **stable** salt/token pair — used only for image
  /// URLs so that CachedNetworkImage always sees the same string for the same
  /// cover-art ID.
  String _buildStableUrl(String endpoint, [Map<String, String>? params]) {
    final queryParams = <String, String>{
      'u': username,
      ..._authParams(stable: true),
      'v': Constants.apiVersion,
      'c': Constants.defaultClient,
      'f': 'json',
    };
    if (params != null) {
      queryParams.addAll(params);
      if (params['f'] == '') {
        queryParams.remove('f');
      }
    }

    final uri = Uri.parse('$serverUrl/$endpoint');
    return uri.replace(queryParameters: queryParams).toString();
  }

  // ---------------------------------------------------------------------------
  // URL builders
  // ---------------------------------------------------------------------------

  /// Stream URL — uses stable salt/token so that byte-range requests, local
  /// cache keys, and retry connections for the same track share an identical URL,
  /// preventing Cloudflare Tunnel multiplexing congestion.
  ///
  /// When [maxBitRate] (> 0) and/or [format] (not null/'raw') are supplied, the
  /// Subsonic server transcodes the stream down to that ceiling/codec. This is
  /// the only place those params are applied — callers (the audio handler) read
  /// them from [TranscodingService]. Omitting both streams the original file.
  String getStreamUrl(String songId, {int? maxBitRate, String? format}) {
    final params = <String, String>{'id': songId, 'f': ''};
    if (maxBitRate != null && maxBitRate > 0) {
      params['maxBitRate'] = maxBitRate.toString();
    }
    if (format != null && format.isNotEmpty && format != 'raw') {
      params['format'] = format;
    }
    if (params.containsKey('maxBitRate') || params.containsKey('format')) {
      // A live transcode has no file length. Without an estimate the player
      // can't seek or show a correct duration until the whole song has
      // downloaded; Navidrome computes one from bitrate × duration.
      params['estimateContentLength'] = 'true';
    }
    return _buildStableUrl('stream.view', params);
  }

  /// Cover-art URL — **stable** salt so the URL never changes for a given ID.
  /// This is what allows CachedNetworkImage to serve from disk/memory cache
  /// instead of re-downloading on every widget rebuild or list scroll.
  String getCoverArtUrl(String? coverArtId, {int? size}) {
    if (coverArtId == null || coverArtId.isEmpty) return '';
    // A song from Settings > Local music: its cover is a file on the device.
    if (isLocalSongId(coverArtId)) {
      final file = LocalLibraryIndex.instance.coverFor(coverArtId);
      return file == null ? pendingLocalCoverUrl(coverArtId) : Uri.file(file).toString();
    }
    // Offline-first: a cover saved with a download (600 px) or found in the
    // device library beats the network, so lists look the same with no
    // connection. Bigger sizes (share cards) still ask the server.
    if (size == null || size <= 640) {
      final saved = OfflineService().getLocalCoverForCoverId(coverArtId) ??
          LocalLibraryIndex.instance.coverFor(coverArtId);
      if (saved != null) return Uri.file(saved).toString();
    }
    return getRemoteCoverArtUrl(coverArtId, size: size);
  }

  /// The server's link for a cover, ignoring anything saved on the device
  /// (what a download fetches its own copy from).
  String getRemoteCoverArtUrl(String? coverArtId, {int? size}) {
    if (coverArtId == null || coverArtId.isEmpty) return '';
    final params = {'id': coverArtId, 'f': ''};
    if (size != null) params['size'] = size.toString();
    return _buildStableUrl('getCoverArt.view', params);
  }

  // ---------------------------------------------------------------------------
  // HTTP helper
  // ---------------------------------------------------------------------------

  /// A GET that tries once more when the connection itself failed. After the
  /// machine sleeps or the network changes the pooled keep-alive socket is
  /// dead: the first request fails (or hangs to the timeout) though the
  /// server is fine, and a second one on a fresh socket works. Every Subsonic
  /// read is idempotent, so repeating it is safe; HTTP statuses are never
  /// retried. The retry gets a shorter wait so a real outage still fails in
  /// well under a minute.
  Future<http.Response> _getWithRetry(Uri uri) async {
    try {
      return await _client.get(uri).timeout(const Duration(seconds: 20));
    } on dart_io.SocketException {
      // fall through to the retry
    } on http.ClientException {
      // fall through to the retry
    } on dart_async.TimeoutException {
      // fall through to the retry
    }
    return _client.get(uri).timeout(const Duration(seconds: 12));
  }

  Future<dynamic> _get(String endpoint, [Map<String, String>? params]) async {
    final url = _buildUrl(endpoint, params);
    try {
      final response = await _getWithRetry(Uri.parse(url));

      if (response.statusCode == 401) throw const AuthException();
      if (response.statusCode != 200) {
        throw ServerException(response.statusCode);
      }

      // BUG-29: parse JSON on a background isolate — response.body can be
      // 2–5 MB for large song libraries; doing this on the main thread
      // causes visible freezes of 300–800 ms.
      final jsonResponse = await compute(_decodeJsonBody, response.body);
      final subsonicResponse =
          jsonResponse['subsonic-response'] as Map<String, dynamic>;

      if (subsonicResponse['status'] == 'ok') {
        return subsonicResponse;
      } else {
        final error = subsonicResponse['error'] as Map<String, dynamic>?;
        final code = error?['code'] as int? ?? 0;
        final msg = error?['message']?.toString() ?? 'Subsonic API error';
        // Subsonic error codes 40 (wrong creds) / 41 (token not supported)
        if (code == 40 || code == 41) throw const AuthException();
        throw SubsonicApiException(code, msg);
      }
    } on AuthException {
      rethrow;
    } on ServerException {
      rethrow;
    } on SubsonicApiException {
      rethrow;
    } on dart_io.SocketException catch (e) {
      debugPrint(
        '[SubsonicService] SocketException: ${e.message}, host: ${e.address?.host}, port: ${e.port}',
      );
      throw NetworkException('No internet connection: ${e.message}');
    } on dart_async.TimeoutException {
      debugPrint('[SubsonicService] TimeoutException');
      throw const TimeoutException();
    } catch (e) {
      debugPrint('[SubsonicService] Unexpected error: $e');
      // Wrap any other unexpected error so callers don't need to handle
      // raw platform exceptions.
      throw NetworkException(e.toString());
    }
  }

  // ---------------------------------------------------------------------------
  // Auth / Connectivity
  // ---------------------------------------------------------------------------

  /// Checks the server and credentials, letting the typed [AppException]
  /// through (AuthException, NetworkException, …) so sign-in can say which.
  Future<void> verifyCredentials() => _get('ping.view');

  Future<bool> ping() async {
    try {
      await _get('ping.view');
      return true;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> _getMap(dynamic parent, String key) {
    if (parent is Map) {
      final val = parent[key];
      if (val is Map) {
        return Map<String, dynamic>.from(val);
      }
    }
    return const <String, dynamic>{};
  }

  List<dynamic> _getList(dynamic parent, String key) {
    if (parent is Map) {
      final val = parent[key];
      if (val is List) {
        return val;
      }
    }
    return const [];
  }

  // ---------------------------------------------------------------------------
  // Song library
  // ---------------------------------------------------------------------------

  /// One page of the whole library, for full-library sync.
  ///
  /// Uses an **empty** search3 query — the "browse all" contract Navidrome,
  /// Gonic, Ampache and LMS implement for offline-sync clients — with `*`
  /// only as a fallback for servers that return nothing for it.
  ///
  /// The page is returned as-is: a short or empty page is what ends the
  /// caller's pagination. (A former fallback to getRandomSongs() for pages of
  /// ≤10 songs turned the last page into 500 random songs, so a fresh install
  /// never finished syncing.)
  Future<List<Song>> getAllSongs({int size = 500, int offset = 0}) async {
    Future<List<Song>> page(String query) async {
      final res = await _get('search3.view', {
        'query': query,
        'songCount': size.toString(),
        'songOffset': offset.toString(),
        'artistCount': '0',
        'albumCount': '0',
      });
      final rawList = _getList(_getMap(res, 'searchResult3'), 'song');
      return compute(_parseSongList, rawList); // parse off the UI isolate
    }

    final songs = await page('');
    if (songs.isNotEmpty || offset > 0) return songs;
    return page('*');
  }

  /// How many songs the server's last scan holds, and whether it is scanning
  /// now. A cheap way to tell whether the library changed.
  Future<({int count, bool scanning})> getScanStatus() async {
    final res = await _get('getScanStatus.view');
    final status = _getMap(res, 'scanStatus');
    return (
      count: int.tryParse(status['count']?.toString() ?? '') ?? 0,
      scanning: status['scanning']?.toString() == 'true',
    );
  }

  Future<List<Song>> getRandomSongs({int size = 50}) async {
    final res = await _get('getRandomSongs.view', {'size': size.toString()});
    final randomSongs = _getList(_getMap(res, 'randomSongs'), 'song');
    return randomSongs
        .whereType<Map>()
        .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<Song>> getNewestSongs({int size = 50}) async {
    final res = await _get('getAlbumList2.view', {
      'type': 'newest',
      'size': size.toString(),
    });
    final albums = _getList(_getMap(res, 'albumList2'), 'album');
    if (albums.isEmpty) return [];

    // PERF-4: fetch all albums concurrently instead of sequentially.
    // Clamp to 10 albums max to avoid flooding the server with requests.
    final toFetch = albums
        .take(10)
        .map((a) {
          if (a is Map) return a['id']?.toString() ?? '';
          return '';
        })
        .where((id) => id.isNotEmpty)
        .toList();
    final results = await Future.wait(toFetch.map(getAlbum));
    final allSongs = results.expand((s) => s).toList();
    return allSongs.take(size).toList();
  }

  Future<List<Song>> getSimilarSongs(String songId, {int count = 20}) async {
    final res = await _get('getSimilarSongs2.view', {
      'id': songId,
      'count': count.toString(),
    });
    final similarSongs = _getList(_getMap(res, 'similarSongs2'), 'song');
    return similarSongs
        .whereType<Map>()
        .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  // ---------------------------------------------------------------------------
  // Albums
  // ---------------------------------------------------------------------------

  Future<List<Album>> getRecentlyPlayedAlbums() async {
    // BUG-31: cache removed — recentlyPlayedAlbumsProvider.keepAlive() owns it.
    final res = await _get('getAlbumList2.view', {'type': 'recent'});
    final albums = _getList(_getMap(res, 'albumList2'), 'album');
    return albums
        .whereType<Map>()
        .map((e) => Album.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<Album>> getFrequentAlbums() async {
    // BUG-31: no cache here; callers own their own lifetime.
    final res = await _get('getAlbumList2.view', {'type': 'frequent'});
    final albums = _getList(_getMap(res, 'albumList2'), 'album');
    return albums
        .whereType<Map>()
        .map((e) => Album.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// General-purpose album list — supports all Subsonic 'type' values:
  /// newest, recent, frequent, highest, starred, random, alphabeticalByName,
  /// alphabeticalByArtist, byYear, byGenre.
  Future<List<Album>> getAlbumList({
    String type = 'recent',
    int size = 20,
    int offset = 0,
  }) async {
    final res = await _get('getAlbumList2.view', {
      'type': type,
      'size': size.toString(),
      'offset': offset.toString(),
    });
    final albums = _getList(_getMap(res, 'albumList2'), 'album');
    return albums
        .whereType<Map>()
        .map((e) => Album.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<Album>> getAlbums({int offset = 0, int size = 50}) async {
    // BUG-31: _albumsCache removed — libraryAlbumsProvider.keepAlive() owns it.
    final res = await _get('getAlbumList2.view', {
      'type': 'alphabeticalByArtist',
      'offset': offset.toString(),
      'size': size.toString(),
    });
    final albums = _getList(_getMap(res, 'albumList2'), 'album');
    return albums
        .whereType<Map>()
        .map((e) => Album.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<Song>> getAlbum(String id) async => (await getAlbumDetails(id)).songs;

  /// The album's full record (artist id, year, genre) together with its
  /// tracks — pages opened from a song only know the album's id and name.
  Future<({Album album, List<Song> songs})> getAlbumDetails(String id) async {
    final res = await _get('getAlbum.view', {'id': id});
    final map = _getMap(res, 'album');
    final songs = _getList(map, 'song')
        .whereType<Map>()
        .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return (album: Album.fromJson(map), songs: songs);
  }

  /// Every album by one artist, newest first.
  Future<List<Album>> getArtistAlbums(String artistId) async {
    final res = await _get('getArtist.view', {'id': artistId});
    final albums = _getList(_getMap(res, 'artist'), 'album')
        .whereType<Map>()
        .map((e) => Album.fromJson(Map<String, dynamic>.from(e)))
        .toList()
      ..sort((a, b) => b.year.compareTo(a.year));
    return albums;
  }

  /// The artist's most played songs, as ranked by the server (Navidrome uses
  /// Last.fm data when configured; empty otherwise).
  Future<List<Song>> getTopSongs(String artistName, {int count = 10}) async {
    final res = await _get('getTopSongs.view', {'artist': artistName, 'count': '$count'});
    return _getList(_getMap(res, 'topSongs'), 'song')
        .whereType<Map>()
        .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<Song> getSong(String id) async {
    final res = await _get('getSong.view', {'id': id});
    final song = _getMap(res, 'song');
    return Song.fromJson(song);
  }

  Future<List<Song>> getSongs(List<String> ids) async {
    if (ids.isEmpty) return [];
    // Subsonic has no batch getSong. A few at a time: a whole queue at once is
    // hundreds of simultaneous requests (slow, and a lot of a phone's data).
    final results = await mapBounded<String, Song?>(
      ids,
      6,
      (id) => getSong(id).then((s) => s as Song?).catchError((e) {
        debugPrint('Failed to fetch song $id: $e');
        return null;
      }),
    );
    return results.whereType<Song>().toList();
  }

  Future<({List<Song> songs, List<Album> albums})> getStarred() async {
    final res = await _get('getStarred.view');
    final starred = _getMap(res, 'starred');

    final songs = _getList(starred, 'song')
        .whereType<Map>()
        .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    final albums = _getList(starred, 'album')
        .whereType<Map>()
        .map((e) => Album.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    return (songs: songs, albums: albums);
  }

  // ---------------------------------------------------------------------------
  // Artists
  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> getArtists() async {
    final res = await _get('getArtists.view');
    final indexes = _getList(_getMap(res, 'artists'), 'index');
    final artists = <Map<String, dynamic>>[];
    for (final index in indexes) {
      final artistList = _getList(index, 'artist');
      for (final artist in artistList) {
        if (artist is Map) {
          artists.add(Map<String, dynamic>.from(artist));
        }
      }
    }
    return artists;
  }

  // ---------------------------------------------------------------------------
  // Playlists
  // ---------------------------------------------------------------------------

  /// What the last playlist list said about each playlist (its signature), and
  /// when it was asked. Revalidating a kept playlist reads this instead of
  /// asking again while it is fresh.
  final Map<String, String> _knownSignatures = {};
  DateTime? _listCheckedAt;
  Future<List<Playlist>>? _listInFlight;
  static const Duration _listFreshFor = Duration(seconds: 60);

  final dart_async.StreamController<String> _playlistUpdates = dart_async.StreamController<String>.broadcast();

  /// The id of a playlist whose kept songs were just replaced because the
  /// server's copy had changed; an open playlist page reloads from the kept copy.
  dart_async.Stream<String> get playlistUpdates => _playlistUpdates.stream;

  /// One request at a time: callers that arrive while the list is being
  /// fetched share its answer.
  Future<List<Playlist>> getPlaylists() {
    return _listInFlight ??= _fetchPlaylists().whenComplete(() => _listInFlight = null);
  }

  Future<List<Playlist>> _fetchPlaylists() async {
    // BUG-31: _playlistsCache removed — playlistsProvider.keepAlive() owns it.
    final res = await _get('getPlaylists.view');
    final playlists = _getList(_getMap(res, 'playlists'), 'playlist');
    final parsed = playlists
        .whereType<Map>()
        .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    playlistAccess.learn(parsed);
    _knownSignatures
      ..clear()
      ..addEntries([for (final p in parsed) MapEntry(p.id, p.signature)]);
    _listCheckedAt = DateTime.now();
    return parsed;
  }

  // ---------------------------------------------------------------------------
  // Playlist songs — kept copy first, asks the server only whether it changed
  // ---------------------------------------------------------------------------

  /// Returns songs for [playlistId].
  ///
  /// • A kept copy (SQLite) is returned at once, however old. The server is then
  ///   asked only whether the playlist changed (its entry in the playlist list:
  ///   change time, song count, length — one small request, shared and at most
  ///   once a minute); the full song list is fetched again only when that
  ///   differs from what the kept copy was stamped with, and open pages hear
  ///   about it on [playlistUpdates].
  /// • Without a kept copy, or with [forceRefresh], the songs come from the
  ///   server (use [forceRefresh] only where fresh data must win, e.g. the
  ///   "already added?" check).
  Future<List<Song>> getPlaylistSongs(
    String id, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = await _cache.getSongs(id);
      if (cached != null) {
        dart_async.unawaited(_revalidatePlaylist(id, cached.songs));
        return cached.songs;
      }
    }
    return _fetchAndCachePlaylist(id);
  }

  /// The songs as the server has them now, without downloading them when the
  /// kept copy is still current: the playlist list is asked (shared, at most
  /// once a minute) and the songs are fetched only when its stamp differs from
  /// the kept copy's, or nothing is kept. Unlike [getPlaylistSongs] this waits
  /// for that answer, so it suits the "already added?" check.
  Future<List<Song>> getPlaylistSongsIfChanged(String id) async {
    final cached = await _cache.getSongs(id);
    if (cached == null) return _fetchAndCachePlaylist(id);
    try {
      final fresh = _listCheckedAt != null && DateTime.now().difference(_listCheckedAt!) < _listFreshFor;
      if (!fresh) await getPlaylists();
    } catch (_) {
      return cached.songs; // can't ask (offline): the kept copy
    }
    final current = _knownSignatures[id];
    if (current == null || current == await _cache.signatureOf(id)) return cached.songs;
    return _fetchAndCachePlaylist(id);
  }

  /// Fetches playlist songs from the Subsonic API, parses them off the main
  /// thread, writes the result to SQLite, and returns the list.
  Future<List<Song>> _fetchAndCachePlaylist(String id) async {
    final res = await _get('getPlaylist.view', {'id': id});
    final playlist = _getMap(res, 'playlist');
    final rawEntries = _getList(playlist, 'entry');

    // Parse Song objects on a background isolate to keep the UI thread free.
    final songs = await compute(
      _parseSongList,
      rawEntries,
    );

    // Stamped with what the playlist list says (conservative: if the playlist
    // moved on since, the next check sees a newer stamp and fetches again);
    // the response's own figures when the list wasn't asked yet.
    final signature = _knownSignatures[id] ?? (playlist.isEmpty ? null : Playlist.fromJson(playlist).signature);

    // Persist to SQLite (fire-and-forget — don't block the caller).
    _cache.putSongs(id, songs, signature: signature);

    return songs;
  }

  final Set<String> _revalidating = {};

  /// Compares the kept copy's stamp with the server's playlist list and fetches
  /// the songs again only when they differ. Errors are swallowed — the kept
  /// copy stays usable (offline included).
  Future<void> _revalidatePlaylist(String id, List<Song> shown) async {
    if (!_revalidating.add(id)) return;
    try {
      final fresh = _listCheckedAt != null && DateTime.now().difference(_listCheckedAt!) < _listFreshFor;
      if (!fresh) await getPlaylists();
      final current = _knownSignatures[id];
      if (current == null) return; // not in the list: not listed for this user, or deleted
      if (current == await _cache.signatureOf(id)) return;
      final songs = await _fetchAndCachePlaylist(id);
      final before = [for (final s in shown) s.id];
      final after = [for (final s in songs) s.id];
      if (!listEquals(before, after) && !_playlistUpdates.isClosed) _playlistUpdates.add(id);
    } catch (e) {
      debugPrint('[SubsonicService] revalidating playlist $id failed: $e');
    } finally {
      _revalidating.remove(id);
    }
  }

  /// Removes the SQLite cache for [playlistId].
  /// Call this after adding or removing songs so the next open re-fetches.
  Future<void> invalidatePlaylist(String id) {
    _knownSignatures.remove(id); // out of date now: stamp the refetch from its own answer
    return _cache.invalidate(id);
  }

  /// Creates a playlist and returns it when the server echoes it back
  /// (Subsonic API 1.14+, Navidrome); null on older servers.
  /// Playlist list is owned by playlistsProvider — callers invalidate it.
  Future<Playlist?> createPlaylist(String name) async {
    final res = await _get('createPlaylist.view', {'name': name});
    final map = _getMap(res, 'playlist');
    if (map.isEmpty) return null;
    final created = Playlist.fromJson(map);
    playlistAccess.learnOne(created); // a playlist you just made is yours
    return created;
  }

  Future<void> deletePlaylist(String id) async {
    playlistAccess.requireEditable(id);
    await _get('deletePlaylist.view', {'id': id});
  }

  Future<void> updatePlaylist(
    String playlistId, {
    String? songIdToAdd,
    int? songIndexToRemove,
    String? name,
    String? comment,
  }) async {
    playlistAccess.requireEditable(playlistId);
    final params = <String, String>{'playlistId': playlistId};
    if (songIdToAdd != null) params['songIdToAdd'] = songIdToAdd;
    if (songIndexToRemove != null) {
      params['songIndexToRemove'] = songIndexToRemove.toString();
    }
    if (name != null) params['name'] = name;
    if (comment != null) params['comment'] = comment;
    await _get('updatePlaylist.view', params);

    // Invalidate cache so the next getPlaylistSongs call re-fetches fresh data
    await invalidatePlaylist(playlistId);
  }

  /// CRIT-4: Replaces the server-side song list for [playlistId] with [songIds]
  /// in the given order.
  ///
  /// Subsonic's `createPlaylist.view?playlistId=X&songId=a&songId=b...` replaces
  /// the existing playlist content — it does NOT create a new playlist when
  /// `playlistId` is provided.
  ///
  /// `Map<String, String>` cannot express repeated keys so we build the URI
  /// manually using [Uri.queryParametersAll] which accepts `Map<String, List<String>>`.
  Future<void> setPlaylistSongs(String playlistId, List<String> songIds) async {
    playlistAccess.requireEditable(playlistId);
    // Sent as a form body, not in the URL: a few hundred ids overflow the
    // URL limit of common proxies (nginx's default is 8 KB).
    final form = Uri(
      queryParameters: {
        'u': [username],
        for (final e in _authParams(stable: false).entries) e.key: [e.value],
        'v': [Constants.apiVersion],
        'c': [Constants.defaultClient],
        'f': ['json'],
        'playlistId': [playlistId],
        'songId': songIds, // repeated key — sets the full ordered song list
      },
    );

    final response = await _client.post(
      Uri.parse('$serverUrl/createPlaylist.view'),
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: form.query,
    );
    if (response.statusCode != 200) {
      throw Exception('setPlaylistSongs HTTP ${response.statusCode}');
    }
    // Invalidate cache so the next open reflects the new order.
    await invalidatePlaylist(playlistId);
  }

  Future<void> setPlaylistImage(String playlistId, File imageFile) async {
    playlistAccess.requireEditable(playlistId);
    final uri = Uri.parse('$serverUrl/setPlaylistImage.view');
    final request = http.MultipartRequest('POST', uri);

    request.fields.addAll({
      'u': username,
      ..._authParams(stable: false),
      'v': Constants.apiVersion,
      'c': Constants.defaultClient,
      'f': 'json',
      'id': playlistId,
    });

    request.files.add(
      await http.MultipartFile.fromPath('file', imageFile.path),
    );

    final response = await request.send();
    if (response.statusCode != 200) {
      throw Exception('Upload failed with status ${response.statusCode}');
    }
  }

  // ---------------------------------------------------------------------------
  // Search
  // ---------------------------------------------------------------------------

  Future<SearchResults> search(String query) async {
    final res = await _get('search3.view', {
      'query': query,
      'artistCount': '10',
      'albumCount': '20',
      'songCount': '50',
    });
    final r = _getMap(res, 'searchResult3');
    List<T> parse<T>(String key, T Function(Map<String, dynamic>) f) =>
        _getList(r, key).whereType<Map>().map((e) => f(Map<String, dynamic>.from(e))).toList();
    return SearchResults(
      artists: parse('artist', Artist.fromJson),
      albums: parse('album', Album.fromJson),
      songs: parse('song', Song.fromJson),
    );
  }

  /// All genres, largest first.
  Future<List<Genre>> getGenres() async {
    final res = await _get('getGenres.view');
    return _getList(_getMap(res, 'genres'), 'genre')
        .whereType<Map>()
        .map((e) => Genre.fromJson(Map<String, dynamic>.from(e)))
        .where((g) => g.name.isNotEmpty)
        .toList()
      ..sort((a, b) => b.albumCount.compareTo(a.albumCount));
  }

  // ---------------------------------------------------------------------------
  // Starring / Rating / Scrobbling
  // ---------------------------------------------------------------------------

  Future<void> star(String songId) async => _get('star.view', {'id': songId});

  Future<void> unstar(String songId) async =>
      _get('unstar.view', {'id': songId});

  Future<void> setRating(String songId, int rating) async {
    assert(rating >= 0 && rating <= 5, 'Subsonic rating must be 0–5');
    await _get('setRating.view', {'id': songId, 'rating': rating.toString()});
  }

  /// Makes a public share link for a song, album or playlist [id]. Needs
  /// ND_ENABLESHARING=true on the server; throws a [ShareException] with a
  /// message fit to show when it can't.
  Future<String> createShare(String id, {String? description, ShareExpiry expiry = ShareExpiry.defaultChoice}) =>
      ShareApi(client: _client, serverUrl: serverUrl, buildUrl: _buildUrl)
          .createShare(id, description: description, expiry: expiry);

  /// Tells Navidrome a song played. [timeMs] is when the play started (epoch
  /// ms; now by default), so a play delivered late is dated correctly.
  /// Errors are swallowed unless [strict]: the play outbox needs to know the
  /// server really answered 2xx before it forgets a play.
  Future<void> scrobble(
    String songId, {
    required bool submission,
    int? timeMs,
    bool strict = false,
  }) async {
    try {
      final url = _buildUrl('scrobble.view', {
        'id': songId,
        'submission': submission.toString(),
        'time': (timeMs ?? DateTime.now().millisecondsSinceEpoch).toString(),
      });
      final response = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
      if (strict && (response.statusCode < 200 || response.statusCode >= 300)) {
        throw NetworkException('Scrobble refused (${response.statusCode})');
      }
    } catch (e) {
      if (strict) rethrow;
      // fire-and-forget: swallow all errors silently
    }
  }

  // ---------------------------------------------------------------------------
  // Lyrics
  // ---------------------------------------------------------------------------

  /// Fetches structured lyrics via the OpenSubsonic `getLyricsBySongId` endpoint.
  ///
  /// Returns the best [Map] from `structuredLyrics[]` (preferring synced entries),
  /// or `null` if the server does not support the extension, returns an empty
  /// list, or an error occurs.
  ///
  /// Callers should inspect the `synced` key on the returned map to decide
  /// whether to treat the `line[]` array as timestamped or plain text.
  Future<Map<String, dynamic>?> getLyricsBySongId(String songId) async {
    try {
      final res = await _get('getLyricsBySongId.view', {'id': songId});
      final lyricsList = res['lyricsList'];
      if (lyricsList == null) return null;

      final structured = lyricsList['structuredLyrics'];
      if (structured == null || structured is! List || structured.isEmpty) {
        return null;
      }

      // Prefer a synced entry; fall back to unsynced if that is all we have.
      Map<String, dynamic>? syncedEntry;
      Map<String, dynamic>? unsyncedEntry;

      for (final entry in structured) {
        if (entry is! Map) continue;
        final mapEntry = Map<String, dynamic>.from(entry);
        final isSynced = mapEntry['synced'] == true;
        final lines = mapEntry['line'];
        if (lines == null || lines is! List || lines.isEmpty) continue;
        if (isSynced) {
          syncedEntry ??= mapEntry;
        } else {
          unsyncedEntry ??= mapEntry;
        }
      }

      return syncedEntry ?? unsyncedEntry;
    } catch (e) {
      debugPrint('[SubsonicService] getLyricsBySongId error: $e');
      return null;
    }
  }

  Future<String?> getLyrics({String? artist, String? title}) async {
    try {
      final params = <String, String>{};
      if (artist != null) params['artist'] = artist;
      if (title != null) params['title'] = title;
      final res = await _get('getLyrics.view', params);
      final lyricsMap = res['lyrics'];
      return lyricsMap is Map ? lyricsMap['value']?.toString() : null;
    } catch (e) {
      debugPrint('Error fetching lyrics: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Cache invalidation helpers (call after mutations if needed)
  // ---------------------------------------------------------------------------

  /// Wipes the SQLite playlist song cache.
  /// Call this on logout or server change, then use ref.invalidate() on
  /// Riverpod providers to trigger fresh network fetches.
  void clearCache() {
    _cache.clearAll(); // wipe persisted SQLite playlist songs
  }

  // BUG-3: close the http.Client to release socket connections.
  void dispose() {
    _client.close();
    _cache.dispose();
  }
}

// ---------------------------------------------------------------------------
// Top-level parse helpers — must be top-level for compute() compatibility
// ---------------------------------------------------------------------------

List<Song> _parseSongList(List<dynamic> entries) {
  return entries
      .whereType<Map>()
      .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
      .toList();
}


/// Decodes a raw HTTP response body string into a JSON map on a background
/// isolate (BUG-29).  For large responses (e.g. 5,000 songs ≈ 2–5 MB) this
/// prevents the 300–800 ms UI freeze caused by synchronous [jsonDecode].
Map<String, dynamic> _decodeJsonBody(String body) {
  final decoded = jsonDecode(body);
  if (decoded is Map) {
    return Map<String, dynamic>.from(decoded);
  }
  throw FormatException('Decoded JSON is not a Map: $decoded');
}
