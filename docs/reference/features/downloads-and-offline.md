# Downloads and offline

NaviVibe supports explicit song/album/playlist downloads, automatic background downloads of your most-replayed tracks, streaming LRU audio caching, and durable offline play/feedback queueing.

*(Web builds do not support file downloads or `PlayCache`; see [Web](web.md).)*

---

## Manual offline downloads

### What it does
- Downloads individual songs, albums, or playlists (`Download` in Song/Collection menus or `CollectionDownloadButton`) for offline playback.
- Runs concurrent transfers (`DownloadQueue`, `2` workers, `3` retries at `[5 s, 20 s]` backoff, pauses and waits up to `15 min` when offline) with atomic `.song.json` metadata sidecars (`OfflineService`) merged cleanly into downloaded playlists and library views.
- On Android, runs inside a foreground `DownloadService` (notification ID `9`, channel `navivibe_downloads`, `dataSync` type) holding `PARTIAL_WAKE_LOCK` + `WIFI_MODE_FULL_HIGH_PERF` with a live progress bar and **Stop** button (`DownloadKeepAlive`).

### How to use it
- Open any song, album, or playlist menu (`⋯` / right-click / long-press) and select **Download**.
- View all offline tracks under **Library -> Downloaded**.
- Delete individual tracks from menus or wipe all downloads via **Settings -> Downloads & storage -> Delete All Downloads**.

### Files
- `lib/offline_service.dart`, `lib/providers/download_provider.dart`, `lib/providers/downloaded_songs.dart`, `lib/services/download_queue.dart`, `lib/services/download_keep_alive.dart`, `lib/features/downloads/logic/background_downloads.dart`, `android/app/src/main/kotlin/com/navivibe/navivibe/DownloadService.kt`

---

## Auto Downloads ("Download Songs I Replay")

### What it does
- Periodically scores your most-replayed non-downloaded library songs and automatically downloads up to `4` tracks per pass when device conditions allow.
- Inspect every automatically downloaded track and clear or exempt items under **Settings -> Downloads & storage -> Auto Downloads -> What It Downloaded** (`AutoDownloadedPage`, `prefs_v2['auto_download_ledger_v1']`).

### Settings, defaults, and limits
Under **Settings -> Downloads & storage -> Auto Downloads** (`!kIsWeb`):
- **Download Songs I Replay (`prefs_v2['auto_download_enabled']`):** default `false`.
- **Wi-Fi Only (`prefs_v2['auto_download_wifi_only']`):** default `true`.
- **Only While Charging (`prefs_v2['auto_download_charging_only']`):** default `true` (also requires battery `> 20%`).
- **Storage Limit (`prefs_v2['auto_download_budget_mb']`):** default `2048 MB`, hard-capped at `10%` of free disk space.
- Evaluates `2 min` after launch and every `10 min` thereafter. Uses LRU eviction when over budget plus a `30`-day cooldown after manual removal.

### Files
- `lib/features/auto_download/**`

---

## Custom download storage location

### What it does
- Lets you choose where offline downloads are written under **Settings -> Downloads & storage -> Download Location**: App internal storage (`null` default), external Android storage volumes, or a custom folder (`NaviVibe Downloads` on native platforms).
- Checks free disk space cleanly across platforms (`DiskSpacePlus` on Android, PowerShell `Get-PSDrive` on Windows, `df` on Linux) and migrates existing downloads with progress feedback when changed.

### Files
- `lib/features/local_library/logic/download_location.dart`, `lib/features/local_library/ui/download_location_section.dart`

---

## Streaming `PlayCache` and cache toggles

### What it does
- **`PlayCache` (`!kIsWeb`):** Stores streamed `.audio` and pre-fetched `.head` segments under `<appSupport>/play_cache` up to a configurable limit (`200–5000 MB`, default `500 MB`) with LRU eviction and cleanup of partial files older than `1` day.
- **Toggles (`Settings -> Downloads & storage -> Storage`):**
  - `Cache Artwork` (`prefs_v2['cache_images_enabled']`, default `true` — disabling flushes `imageCache`).
  - `Cache Music` (`prefs_v2['cache_music_enabled']`, default `true`, `!kIsWeb`).
  - `Cache Tempo` (`prefs_v2['cache_bpm_enabled']`, default `true`).
  - `Clear Cached Songs` clears `PlayCache` immediately (`PlayCacheSection`).

### Files
- `lib/services/play_cache.dart`, `lib/features/play_cache/ui/play_cache_section.dart`, `lib/services/cache_settings_service.dart`

---

## Background download resume and durable Play Outbox

### What it does
- **Download resume & import notifications:** `backgroundDownloadsBootstrapProvider` resumes unfinished offline queue entries from `PendingDownloadStore` (`prefs_v2['pending_downloads_v1']`) on startup and foreground resume, and checks `GET /exportify/imports` every `10 min` for finished batch alerts.
- **Durable Play & Feedback Outbox:** Failed Subsonic scrobbles (`scrobble.view`) and Shuffle Server feedback (`POST /feedback`) are persisted in Hive (`play_outbox_v1`, max `5000` rows / `90` days) and flushed on startup (`8 s` delay), resume, reconnect, and sign-in (`1200 ms` pace, up to `30` retries over `15 min`). Pending count appears on `StatusScreen`.

### Files
- `lib/features/downloads/logic/background_downloads.dart`, `lib/features/play_outbox/**`, `lib/services/scrobble_service.dart`
