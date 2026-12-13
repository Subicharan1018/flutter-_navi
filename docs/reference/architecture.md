# Architecture

NaviVibe follows a layered Flutter client architecture backed by hand-written Riverpod state providers (`flutter_riverpod: ^3.1.0`, zero `@riverpod` codegen), Drift SQLite, Hive CE key-value boxes, and platform-specific audio/OS integrations.

---

## 1. High-level layer diagram

```mermaid
flowchart TD
  UI["UI Layer: lib/screens/, lib/widgets/, lib/player/, lib/features/*/ui/"]
  State["State Layer: lib/providers/, lib/features/*/logic/, lib/lyrics/controllers/"]
  Services["Services & Repositories: lib/services/, lib/offline_service.dart, lib/lyrics/services/"]
  Storage["Local Storage: AppDatabase (Drift SQLite) + HiveBoxes (Hive CE) + PlayCache"]
  Native["Platform Channels & Bridges: Android Kotlin, Windows C++/SMTC, Linux MPRIS/QueueBridge, Web Worker"]
  Servers["Backends: Navidrome (/rest, /api) + Shuffle Server (:5500) + Session Sync (:5501) + LRCLIB"]

  UI --> State
  State --> Services
  Services --> Storage
  Services --> Native
  Services --> Servers
```

### Directory responsibilities
- `lib/core/`: Startup config (`build_flavor.dart`, `constants.dart`, `endpoints.dart`), `HiveBoxes`, `AppException` hierarchy, `CrashLog`, theme/palette (`theme.dart`, `album_palette.dart`), motion, keyboard/trackpad input, and Web storage shims.
- `lib/models/`: Immutable domain models (`Song`, `Album`, `Artist`, `Playlist`, `Composer`, `Catalog`, `LibrarySortPreference`).
- `lib/database/`: Drift `AppDatabase` (`song_metadata`, `album_metadata`, `artist_metadata`, `playlists`, `playlist_cache`, `local_songs`, `listening_events`, `play_sessions`) + migration tests.
- `lib/providers/`: Global Riverpod notifiers (`player_provider.dart`, `library_provider.dart`, `settings_provider.dart`, `download_provider.dart`, `session_sync_provider.dart`, `id_migration_provider.dart`, `play_route.dart`, `remote_queue_provider.dart`, `pins_provider.dart`, `search_provider.dart`).
- `lib/services/`: Single-purpose engine and API adapters (`subsonic_service.dart`, `navi_audio_handler.dart`, `play_cache.dart`, `fast_start.dart`, `seamless_swap.dart`, `head_start_source.dart`, `playback_tuning.dart`, `transcoding_service.dart`, `session_sync_service.dart`, `listening_event_collector.dart`, `scrobble_service.dart`, `download_queue.dart`, `auto/*`).
- `lib/features/<name>/`: Feature-first self-contained vertical slices (`data/`, `logic/`, `ui/`) for `ai_shuffle`, `album_overnight`, `auto_download`, `data_queue`, `discover`, `downloads`, `equalizer`, `everyday`, `exportify_import`, `film_credits`, `flow`, `history_import`, `library_extras`, `listen`, `listenbrainz`, `local_library`, `month`, `moods`, `online_fetch`, `pairing`, `peak_moments`, `play_cache`, `play_outbox`, `playlist_cover`, `preview_feed`, `queue_bridge`, `recognize`, `rotation`, `share`, `smart_playlists`, `social`, `spotify_import`, `status`, `taste`, `trending`, `updates`, `weekly_exploration`, `weekly_mix`, and `wrapped`.
- `lib/widgets/shell/`: Responsive shells for Phone dock, Desktop 3-column (`desktop/`), Windows/Linux mini player, Android TV (`TvShell`, `TvFrame`), and Web (`WebFormFactorScope`).
- **Native plugin registrants & channels:** Custom `MethodChannel` bridges (`com.navivibe/{android,saf,updates,equalizer,wrapped}` on Android and `navivibe/open_files` on Windows/Linux) sit beside generated plugin registrants (`windows/flutter/generated_plugin_registrant.cc`, `linux/flutter/generated_plugin_registrant.cc`, `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java`) for `audio_service`, `audio_service_mpris`, `just_audio`, `just_audio_media_kit`, `window_manager`, `tray_manager`, `hotkey_manager`, `smtc_windows`, `dbus`, `flutter_secure_storage`, `speech_to_text`, `record`, `mobile_scanner`, `connectivity_plus`, `battery_plus`, `disk_space_plus`, `file_picker`, and `share_plus`.

---

## 2. Audio pipeline (mobile/TV/Web vs. Desktop bridge)

```mermaid
flowchart LR
  Track["Queued Song (Server / Local / Offline)"] --> Resolve{"Source resolver"}
  Resolve -->|"Downloaded or Local match"| LocalFile["File / SAF FD URI"]
  Resolve -->|"Stream + PlayCache on"| HeadStart["HeadStartSource (.head 1536 KB) + PlayCache"]
  Resolve -->|"Fast Start enabled"| Fast["192 kbps MP3 + SeamlessSwap (240 ms fade)"]
  Resolve -->|"Direct stream"| Http["Subsonic stream.view URL (transcoded or raw)"]

  LocalFile --> Split{"Platform branch"}
  HeadStart --> Split
  Fast --> Split
  Http --> Split

  Split -->|"Android / TV / Web"| Concat["ConcatenatingAudioSource (up to 100 tracks, gapless)"]
  Split -->|"Windows / Linux"| DesktopBridge["_desktopLoadTrack (1 track at a time via libmpv)"]

  Concat --> DSP1["Android EqChannel / ExoPlayer -> System Audio"]
  DesktopBridge --> DSP2["libmpv peaking EQ + kCubicPlayerVolume -> System Audio"]
```

- **Why two branches exist:** `just_audio` uses ExoPlayer on Android (supporting `ConcatenatingAudioSource` gapless playlists and native audio session equalizers), whereas `just_audio_media_kit` wraps `libmpv` on Windows/Linux where single-source loading + manual track completion handlers avoid playlist-mutation race conditions (`lib/services/navi_audio_handler.dart`, `packages/just_audio_media_kit/`).
- **Volume normalization & headroom:** `PlayerVolume` multiplies ReplayGain factor, loudness preset (`0 / +4 / +7 dB`), equalizer headroom, and user volume curve (`kCubicPlayerVolume`).

---

## 3. Storage and sync architecture

```mermaid
flowchart TD
  App["App Launch / Sign-in"] --> Auth["HiveBoxes.auth (auth_v2 or Linux auth_v2_nokeyring)"]
  App -->Prefs["HiveBoxes.prefs (prefs_v2) + audio_v2 + session_v2"]
  App --> LibSync["LibrarySyncNotifier: paginate search3.view (500/page) -> Drift AppDatabase"]
  App --> IdMig["idMigrationProvider: GET /id-map -> remap SQLite, Hive, Downloads, Outbox"]
  Play["Track Play / Feedback"] --> Events["ListeningEventCollector -> Drift listening_events"]
  Play --> Outbox["ScrobbleService + PlayOutbox (play_outbox_v1, 5000 cap)"]
  Outbox -->|"Online flush (1200 ms pace)"| Navidrome["Navidrome scrobble.view"]
  Outbox -->|"Online flush"| ShuffleSrv["Shuffle Server POST /feedback"]
```

---

## 4. Session Sync (`proto 4`) handover flow

```mermaid
sequenceDiagram
  participant Idle as "Idle Device (A)"
  participant Sync as "Session Sync (:5501 WS)"
  participant Host as "Active Host (B)"

  Host->>Sync: "state + 7 s position ticks"
  Sync-->>Idle: "room state broadcast"
  Idle->>Sync: "transfer request / prepare (first 10 songs window)"
  Sync-->>Idle: "prepare"
  Idle->>Idle: "load queue & buffer track at offset"
  Idle->>Sync: "ready"
  Sync->>Host: "handover commit (pause B)"
  Sync->>Idle: "start playback at NTP-adjusted position"
```

---

## 5. Key engineering invariants

1. **Hand-written Riverpod 3:** All providers in `lib/providers/` and `lib/features/*/logic/` are hand-written without `@riverpod` codegen or `.g.dart` provider files (newer providers use `NotifierProvider`, `AsyncNotifierProvider`, `Provider`, and `FutureProvider`, while core state like `SettingsNotifier` / `PlayerNotifier` / `PaginatedSongsNotifier` uses `StateNotifierProvider` and `transcodingProvider` / `recommendationProvider` use `ChangeNotifierProvider` from `package:flutter_riverpod/legacy.dart`). Only Drift tables use codegen (`lib/database/app_database.g.dart`).
2. **Feature isolation:** `lib/core/` and `lib/services/` never import `lib/screens/` or UI widgets; UI calls providers/notifiers rather than calling HTTP APIs directly.
3. **Cross-platform builds:** Conditional imports (`if (dart.library.io)` / `if (dart.library.js_interop)` / `web_stubs`) keep `flutter analyze lib` green across Android, Windows, Linux, and Wasm Web without breaking VM unit tests.
