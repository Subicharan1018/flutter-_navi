# NaviVibe reference documentation

NaviVibe (`2.0.0+3`) is a cross-platform music player built with Flutter for **Android phones**, **Android TV**, **Windows**, **Linux**, and the **Web**. It streams and downloads music from a self-hosted **Navidrome** (Subsonic API) server and pairs with optional NaviVibe backend services for Smart Shuffle, listening intelligence, synced/translated lyrics, song recognition, multi-device playback handover, opt-in social listening, and admin-granted online fetching.

> [!NOTE]
> The source code is the source of truth for everything in `docs/reference/`. Where server code lives outside this repository (the base backend services under `navivibe/` and `tgfetch/`), docs explicitly mark what is not verifiable from this checkout.

## At a glance: platforms and capabilities

| Platform | UI shell | Playback engine | Local files & downloads | Highlights |
|---|---|---|---|---|
| **Android phone** | Adaptive AMOLED black ground + frosted bottom dock | `just_audio` + ExoPlayer (gapless `ConcatenatingAudioSource`) | Yes (SAF folders + custom download dir) | Lock-screen controls, 3 home-screen widgets, Android Auto, Wrapped MP4 export, self-update patches |
| **Android TV** | 10-foot `TvShell` scaled to 1280 logical px (`TvFrame`) + Leanback banner | `just_audio` + ExoPlayer (gapless) | Yes | D-pad focus navigation, QR/6-character phone pairing (`TvPairScreen`), reduced motion by default |
| **Windows** | 3-column desktop shell (`DesktopTopBar`, `LibraryRail`, `NowPlayingPanel`, `DesktopPlayerBar`) + custom title bar | `just_audio_media_kit` (`libmpv` single-source bridge) | Yes (PowerShell/FS scanner + custom dir) | System tray, global hotkey (`Ctrl+Alt+Space`), SMTC overlay, Explorer file open, mini player (`360x96` / `360x360`), Velopack updates |
| **Linux** | 3-column desktop shell (`DesktopTopBar`, `LibraryRail`, `NowPlayingPanel`, `DesktopPlayerBar`) | `just_audio_media_kit` (`libmpv` single-source bridge) | Yes (`df`/FS scanner + custom dir) | MPRIS (`AudioServiceMpris`), `QueueBridge` (`com.navivibe.Control` D-Bus + `$XDG_RUNTIME_DIR/navivibe/queue.json`), keyringless fallback (`auth.key`), `.deb` / Arch / `.tar.gz` packages |
| **Web** | Responsive switcher (`WebFormFactorScope`: desktop `>= 800 px`, mobile `< 800 px`) | Browser HTML5/Flutter audio (`just_audio`) | No offline file downloads (streaming + Wasm Drift SQLite cache) | Wasm + JS fallback, Navidrome JWT `"Stay signed in"`, `sw.js` update capsule, browser shortcuts |

## What to read for which task

| Your goal | Start with |
|---|---|
| Install and sign in as a listener | [Getting started](getting-started.md) |
| Set up a new dev machine from scratch | [Getting started](getting-started.md#setting-up-a-development-machine-from-nothing) |
| Understand a user feature, menu, or setting default | [Features guides](#for-listeners) or [Settings](features/settings.md) |
| Fix a bug or add a small feature cleanly | [Code map](code-map.md), [Recipes](recipes.md), and [Task template](task-template.md) |
| Change playback, Riverpod state, Drift schema, or Session Sync | [Architecture](architecture.md) |
| Run unit/golden/Python checks or see known test failures | [Testing](testing.md) |
| Push, watch the build, put the web app live | [Pushing and deploying](pushing-and-deploying.md) |
| Build or understand the CI & release workflows | [Development](development.md) |
| Add a `--dart-define` flag or inspect server env vars | [Configuration](configuration.md) |
| Change server add-ons (`tool/server/`), backups, or power guard | [Server overview](server.md) and [Operations](operations.md) |
| Audit on-device files and network payloads | [Data and privacy](data-and-privacy.md) |
| Diagnose an error or look up terminology | [Troubleshooting](troubleshooting.md) and [Glossary](glossary.md) |

## How to read these docs

### For listeners
- **Start using NaviVibe:** [Getting started](getting-started.md) — install on any platform, sign in or pair Android TV, and play your first song.
- **Feature guides (`features/`):**
  - [Playback and queue](features/playback-and-queue.md) — player controls, Peak Scrubber, Fast Start, Head Start, shuffles, Smart Shuffle, Flow radio, queue management, and Microduck.
  - [Library and browsing](features/library-and-browsing.md) — Home, Artists, Albums, Composers, Songs, Favorites, Playlists, Folders, Smart Playlists, Films/Credits, Merge Duplicates, Shared Inbox, and local device folders.
  - [Search](features/search.md) — unified library search, recent searches, lyrics matches, languages/genres, voice dictation, and pasted playlist links.
  - [Lyrics](features/lyrics.md) — 5-step lyrics waterfall, word-by-word sweep, instrumental dots, translation/pronunciation, and sources.
  - [Downloads and offline](features/downloads-and-offline.md) — manual offline downloads, Auto Downloads, custom download locations, `PlayCache`, offline mode, and durable outbox syncing.
  - [Online fetching and imports](features/online-fetching-and-imports.md) — capability gating (`!PUBLIC_BUILD`), Search Online, Send Playlist Link, Weekly Exploration, Discover New Music preview feed, Album Overnight, Exportify/Last.fm/ListenBrainz/Spotify imports, and Admin Data Queue.
  - [Stats and yearly recap](features/stats-and-yearly-recap.md) — Stats dashboard, telemetry/CSV export, Replay, Your Month stories, Wrapped film + Android MP4 export, Peak Moments, Song Recognition, and Share cards.
  - [Equalizer and audio quality](features/equalizer-and-audio-quality.md) — 6-band EQ, ReplayGain normalisation, loudness levels, crossfade, playback speed, sleep timer, and Wi-Fi/cellular transcoding.
  - [Devices and listening together](features/devices-and-listening-together.md) — multi-device Session Sync, `PlayTargetNotifier` handover, Jam rooms, Collab playlists, Blends, People presence, emoji reactions, and invites.
  - [Settings](features/settings.md) — all 9 Settings folders and every preference default.
  - Platform guides: [Android](features/android.md), [Android TV](features/tv.md), [Desktop (Windows & Linux)](features/desktop.md), [Linux sidebar bridge](features/linux-sidebar-bridge.md), and [Web](features/web.md).
- **Problems & terms:** [Troubleshooting](troubleshooting.md) and [Glossary](glossary.md).

### For contributors & operators
- **System & architecture:** [Architecture](architecture.md) (layers, Riverpod state, audio pipelines, Drift/Hive storage, sync loops with Mermaid diagrams), [Server overview](server.md), and [Feature inventory](feature-inventory.md).
- **Config & privacy:** [Configuration](configuration.md) (`--dart-define` flags, server environment variables, settings) and [Data and privacy](data-and-privacy.md) (device storage and server payloads).
- **Phone speed:** [Phone performance](phone-performance.md) (measured song start, covers, scrolling and idle load, with the fix order).
- **Build, test & run:** [Development](development.md), [Testing](testing.md), and [Operations](operations.md) (restarts, updates, rollbacks, backups, power-outage guard).

### For coding agents (and rapid edits)
- Read the root [AGENTS.md](../../AGENTS.md) rules first.
- Locate files and tests quickly with [Code map](code-map.md).
- Follow verified patterns in [Recipes](recipes.md) and scope work with [Task template](task-template.md).
