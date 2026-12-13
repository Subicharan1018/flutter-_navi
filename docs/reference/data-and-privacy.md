# Data and privacy

This page describes what NaviVibe stores on your device, where it keeps it, and what data each network client sends.

---

## 1. What is stored on the device

### Encrypted credentials (`HiveBoxes.auth` / `auth_v2`)
- Stored via `lib/core/hive_boxes.dart` using AES-encrypted Hive storage backed by a 32-byte key in `FlutterSecureStorage` (`lib/core/hive_boxes.dart`).
- **Linux fallback without a keyring:** If D-Bus Secret Service (`org.freedesktop.secrets`) is unavailable or times out (`2 s`), `lib/core/keyringless_key.dart` generates a 32-byte CSPRNG key in `<appSupport>/auth.key` (`0600` permissions, `0700` dir) and opens `auth_v2_nokeyring`.
- **Contents:** Server URL, username, password (replaced by a placeholder on Web when using JWT), optional release-update token (`update_token`), multi-account list (`profiles_v1`), and external import credentials (`history_listenbrainz_account`, `lastfm_account`, `lastfm_api_key`).
- **On Web:** Browser builds do not persist your raw Navidrome password across reloads. `lib/core/web_session.dart` stores only the Navidrome JWT (`nd_jwt`), server URL, and username in `sessionStorage` (or `localStorage` when **Stay signed in** is checked).

### SQLite library & analytics database (`AppDatabase`)
- Managed by Drift (`lib/database/app_database.dart`):
  - **Native:** SQLite database (`appDocs` / `sqflite` path) containing cached Subsonic tracks (`song_metadata`), `album_metadata`, `artist_metadata`, synced playlists, `playlist_cache` (5-min TTL), `local_songs` (device audio folders), `listening_events` (timestamps, song ID, duration, completion/skip), `play_sessions`, and cached audio-feature/recommendation metadata.
  - **Web:** Stored in browser storage via `sqlite3.wasm` + `drift_worker.js` (`OPFS` when cross-origin isolated with COOP/COEP headers, otherwise IndexedDB/SharedWorker).

### Key-value boxes (`HiveBoxes`) & `SharedPreferences`
- `session_v2`: `currentTrackId`, `lastPositionMs`, `queueSnapshot_v1` (up to `100` songs around the current song per account), `playback_mismatch_log`.
- `prefs_v2`: User preferences (Settings), pins, playlist folders, playlist history snapshots (`<= 20` versions), recent queues (`<= 10`), song trims (`songTrims_v1`), peak marks (`peakMarks_v1`), back-seek log (`seekLog_v1`), ShuffleBag history (`shuffleBags`), download location, auto-download ledger, pending download queue, and UI/layout sizes.
- `audio_v2`: Streaming bitrate/format and smart-switch settings.
- `shuffle_cache_v2`: Cached ETag JSON payloads (such as `/credits/films`).
- `play_outbox_v1`: Unsent scrobble/feedback events (capped at `5000` items / `90` days) waiting for connectivity.
- `window_state`: Desktop window geometry/maximized state.
- `SharedPreferences`: Cached lyrics (`lyrics_v2_*`) and `recommendations_enabled`.

### Media caches, offline downloads & Linux IPC
- **Artwork cache (`coverCacheManager`):** Capped at `2000` images / `90` days (`lib/core/cover_cache.dart`). Clearing or turning off **Cache Artwork** flushes Flutter's `imageCache` (`PaintingBinding.instance.imageCache`).
- **Audio stream cache (`PlayCache`):** Stored under `<appSupport>/play_cache` on native builds (`!kIsWeb`), LRU-evicted at user limit (`200–5000 MB`, default `500 MB`) (`lib/services/play_cache.dart`).
- **Offline downloads (`OfflineService` / `DownloadLocationStore`):** Full downloaded audio tracks + `.song.json` metadata sidecars stored in app documents or the chosen custom download directory (`lib/offline_service.dart`, `lib/features/local_library/logic/download_location.dart`).
- **Crash log:** Up to `4000` characters of the latest uncaught error written to `<appDocs>/last_error.txt` (`lib/core/crash_log.dart`). Never sent automatically; viewable/clearable under **Settings -> About & advanced -> Last error**.
- **Linux `QueueBridge` file:** `$XDG_RUNTIME_DIR/navivibe/queue.json` (mode `0600` inside `0700` dir) + cached `128x128` PNG covers under `$XDG_RUNTIME_DIR/navivibe/covers/` (`lib/features/queue_bridge/`). Strictly contains track IDs, titles, artists, albums, durations, queue index, playback flags, and local cover file paths — **never stream URLs or credentials**.

---

## 2. What is sent to which server

NaviVibe communicates only with the hosts below (no third-party analytics SDKs are in `pubspec.yaml`):

| Destination | Auth sent | Data sent | Notes |
|---|---|---|---|
| **Navidrome / Subsonic server** | Subsonic salted MD5 token (`t` + `s` over `u`) or legacy auth; Navidrome JWT (`Authorization: Bearer` / `X-ND-Authorization`) for `/api/*` | Library queries (`search3.view`, `getAlbum`, `getArtist`, `getPlaylists`), playlist edits (`create/update/deletePlaylist`), cover uploads (`/api/playlist/<id>/image`), favorites/ratings (`star`, `unstar`, `setRating`), stream requests (`stream.view`), scrobble completions (`scrobble.view`), lyrics (`getLyricsBySongId`), share links (`createShare`), ListenBrainz link (`/api/listenbrainz/link`). | On Web, reverse proxy (`tool/web/server/Caddyfile`) redacts `t`, `s`, `p`, `jwt`, and `token` query params in HTTP logs. |
| **NaviVibe Shuffle Server** (`NAVIVIBE_SHUFFLE_URL`) | `Authorization: Basic` (native) or Navidrome JWT `Bearer` (Web); validated server-side against Navidrome | Playback feedback (`POST /feedback` + impressions, unless `"Don't count this listening"` or recommendations disabled), queue requests (`/next`, `/flow/next`, `/intent`), Replay/month stats queries, lyrics fetch/translate/search (`GET /lyrics/*`, `POST /lyrics/translate`, `GET /search/lyrics`), 11 s audio clips for song ID (`POST /recognize`), rotation/taste exclusions, TV pairing public key / encrypted payload (`/pair*`), opt-in Social (`/social/*`: status, presence, Jam, Collab, Blend), and gated online-fetch/import calls (`/fetch/*`, `/exportify/*`, `/history-import/*`, `/spotify-import/*`). | Spotify extended streaming export (`SpotifyImportScreen`) explicitly strips IP addresses, platform strings, podcasts, and incognito plays locally before uploading (`lib/features/spotify_import/`). |
| **Session Sync Service** (`NAVIVIBE_SESSION_URL`) | Signed token / Navidrome credentials via `?token=` or `Authorization: Bearer` | Device ID, user-chosen device name, device type (`desktop`/`mobile`/`tv`/`web`), active queue snapshots, play/pause/seek/volume state, handover preparation events, and remote queue edits (`proto 4`). | Rooms are strictly isolated per authenticated username (`docs/backend/SECURITY.md`). |
| **LRCLIB** (`NAVIVIBE_LRCLIB_URL`) | None | Track title, artist name, album name, and duration (`GET /api/get`) when earlier lyrics waterfall steps return nothing. | Sent only when earlier steps miss. |
| **Update source** (`GitHub Releases` / custom `latest.json` URL) | Optional user-configured bearer token (`auth_v2['update_token']`) | HTTP GET to release manifest JSON and binary `.apk` / `.patch` / desktop installer URLs (`Android` & `Windows`). | Disabled on Web & Linux; pre-releases only checked if opted in. |

---

## 3. Opt-out & privacy controls

- **Spotify & recommendation learning:** Turn off **Settings -> Smart Shuffle & Flow -> Recommendations** to stop using personalized recommendations, or use **Don't count this listening** in Song actions during a specific song, or **Clear Recommendation Data** / **Remove Skipped Plays**.
- **Social visibility:** **Friends & Sharing** is off by default (`socialSettingsProvider`). When enabled, **Hide My Activity** and **Hide What I’m Listening To** mask feed/now-playing sharing (`lib/features/social/`).
- **Web session lifetime:** Leave **Stay signed in** unchecked on Web to keep the JWT strictly in tab-scoped `sessionStorage`.
- **On-server backups & secrets:** Backups and `.env` / Telegram session rules are covered in [Operations](operations.md) and `docs/backend/SECURITY.md`.
