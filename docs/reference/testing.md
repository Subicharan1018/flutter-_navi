# Testing

How to run unit, widget, golden, Python tooling, and Linux smoke tests, what each test folder covers, observed test counts in this checkout, coverage gaps, and per-platform manual verification checklists.

---

## 1. Exact test commands and observed results

> [!NOTE]
> All counts below come from executing the commands on Windows in this checkout (`HEAD` `8755d63`). Tests or source code were **never** modified to force a pass.

### Dart analyzer and Flutter suite
If running behind a local HTTP/HTTPS proxy (`http_proxy` / `https_proxy`) without `NO_PROXY`, set `NO_PROXY=127.0.0.1,localhost` so `flutter_tester` VM WebSockets do not route loopback through the proxy.

```powershell
# 1. Refresh gitignored .dart_tool/package_config.json without editing pubspec.lock
flutter pub get --offline --enforce-lockfile

# 2. Static analysis
flutter analyze --no-pub lib

# 3. Full non-golden test suite (CI target)
$env:NO_PROXY = "127.0.0.1,localhost"
$env:no_proxy = "127.0.0.1,localhost"
flutter test --no-pub --exclude-tags golden

# 4. Windows golden suite (run locally on Windows; excluded on Linux CI)
flutter test --no-pub test/goldens
```

- **`flutter analyze --no-pub lib`:** Passed (`No issues found!` in `49.2 s`).
- **`flutter test --no-pub --exclude-tags golden`:** **2,522 passed, 0 failed, 0 skipped** (`185.8 s`).
- **`flutter test --no-pub test/goldens`:** **283 passed, 7 failed, 0 skipped** (`4 m 22 s`, using `AntiAliasTolerantComparator` in `test/goldens/anti_alias_comparator.dart`).
  - Failing golden test cases:
    - `test/goldens/preview_feed_test.dart`: `phone, hearted`
    - `test/goldens/song_table_goldens_test.dart`: `shell with settings`, `settings 1366x768`, `settings playback 1366x768`, `settings 1920x1080`, `settings playback 1920x1080`, `settings phone playback folder`

### Python tooling & standalone `tool/server/` tests

```powershell
# Exportify & library exporter
python -m pytest tool/exportify -v

# Recommender eval & calibration
python -m pytest tool/shuffle_eval -v

# Parity & patch tests that run without external backend packages (run test_parity separately)
python -m pytest tool/server/preview-feed-v1/tests_repo -v
python -m pytest tool/server/matcher-v2/tests_repo -v
python -m pytest tool/server/data-queue-v1/tests_repo -v

# Standalone package unit tests with PYTHONPATH set per package
$env:PYTHONPATH = "tool\server\film-credits-v1\files"
python -m pytest tool/server/film-credits-v1/files/tests/test_filmcredits.py -v

$env:PYTHONPATH = "tool\server\library-enrich-v1\files"
python -m pytest tool/server/library-enrich-v1/files/tests/test_libenrich.py -v

$env:PYTHONPATH = "tool\server\matcher-v2\files"
python -m pytest tool/server/matcher-v2/files/tests/test_matcher_v2.py -v
```

```bash
# Power-guard outage watcher dry-run (Bash / Git Bash)
bash tool/server/power-guard-v1/test.sh
```

| Suite | Passed | Failed | Skipped / Errored | Notes |
|---|---:|---:|---:|---|
| `tool/exportify` | 26 | 0 | 0 | All offline export & matching tests pass. |
| `tool/shuffle_eval` | 16 | 2 | 0 | Both failures are in `test_calibrate_audio_features.py` (`test_exportify_csv_is_matched_without_a_server_import` and `test_finalize_keeps_real_and_predicted_apart_and_explains_the_rest`), matching `149` of `150` synthetic rows instead of `150`. |
| `tool/server/preview-feed-v1/tests_repo` | 2 | 0 | 0 | Idempotent patch & foreign-file guard. |
| `tool/server/matcher-v2/tests_repo` | 3 | 0 | 0 | Run separately from `data-queue-v1` (both files share module name `test_parity.py`). |
| `tool/server/data-queue-v1/tests_repo` | 3 | 0 | 0 | Data-queue parity checks. |
| `tool/server/film-credits-v1/files/tests/test_filmcredits.py` | 18 | 0 | 0 | Tested with `PYTHONPATH=tool/server/film-credits-v1/files`. |
| `tool/server/library-enrich-v1/files/tests/test_libenrich.py` | 33 | 0 | 0 | Tested with `PYTHONPATH=tool/server/library-enrich-v1/files`. |
| `tool/server/matcher-v2/files/tests/test_matcher_v2.py` | 53 | 0 | 5 | `5` tests skipped because they require live server `tgfetch` package (`test_title_helpers_equal_the_servers_when_it_is_there`, `test_library_sweep_uses_the_shared_index`, etc.). |
| `tool/server/power-guard-v1/test.sh` | 6 | 0 | 0 | Executed via Git Bash (`all checks passed`). |
| Remaining `tool/server/` pytest files (`56` suites) | — | — | 56 collection errors | Import `navivibe` / `tgfetch` from the external server trees (`/opt/shuffle-server`, `/opt/tg-fetcher`) that are not in this repository. Only run during `install.sh` on a staged copy of those server trees. |

### Not executed in this session
- **`tool/live/session_live_test.dart` + `tools/session_sim/run_sim.py`:** Live Session Sync S1–S11 & Q1 relay suite (requires local WebSocket sim runner + live server check setup; **not run**).
- **`tool/linux/smoke_test.sh` & `tools/test_queue_bridge.fish`:** Containerized Ubuntu/Arch desktop smoke test and live Linux D-Bus/MPRIS check (**not run**, Windows host).

---

## 2. What CI checks before a release

Before `publish` runs in `.github/workflows/release.yml`, CI gates every release on:
1. **`test` job (`.github/workflows/ci.yml` & `release.yml`):** `flutter analyze lib` + `flutter test --exclude-tags golden` (with `bsdiff4` installed for patch tests). Every test starts in phone mode (`test/flutter_test_config.dart`). Goldens are skipped on Linux CI because Linux font rasterization differs from the Windows golden baselines (`dart_test.yaml`).
2. **`android` job:** `tool/release/verify_apk.py` fails the build if `.so` native libraries inside any split APK are compressed (`bsdiff` patching requires `useLegacyPackaging = false`).
3. **`web` job (`main` branch only):** Verifies `index.html`, `flutter_bootstrap.js`, `sw.js`, `manifest.json`, `sqlite3.wasm`, and `drift_worker.js` exist in `build/web/`.
4. **`linux` job (`.github/workflows/linux.yml`):** Builds `.deb`, `.tar.gz`, and Arch `.pkg.tar.zst`, then runs `tool/linux/smoke_test.sh` inside clean `ubuntu:24.04` and `archlinux:latest` containers (checks `ldd`, `.desktop`, `Xvfb`, `PulseAudio` null-sink audio, `MPRIS`, single-instance forwarding, bare keyringless startup, and `de_DE.UTF-8` + `gnome-keyring`).

---

## 3. What each `test/` folder covers

`test/` contains **257** `*_test.dart` files plus shared helpers and golden assets:

| Folder | `*_test.dart` | Coverage summary |
|---|---:|---|
| `test/` (root) | 11 | Android widget payload (`android_integration_test`), notifications (`app_notifier_test`), Android Auto (`browse_tree_test`, `car_browser_test`), download audits, duplicates/shared inbox, intents, scrobble guard, shuffle, minimal widget harness |
| `test/core/` | 7 | Palette hue guard, `AppException`, spring physics (`apple_spring_test.dart`), `IdleTrim`, motion defaults, trackpad swipe, window size |
| `test/database/` | 3 | Drift SQLite migrations (`v6->7` audio format, `v7->8` ReplayGain) and sort indexes |
| `test/features/` (root + 32 feature subfolders) | 85 | Models, providers, and UI logic for `ai_shuffle`, `album_overnight`, `artist_run`, `auto_download`, `data_queue`, `discover`, `downloads`, `equalizer`, `everyday`, `exportify_import`, `film_credits`, `flow`, `history_import`, `listen`, `listenbrainz`, `local_library`, `moods`, `online_fetch`, `pairing`, `peak_moments`, `play_outbox`, `playlist_cover`, `preview_feed`, `queue_bridge`, `recognize`, `rotation`, `share`, `smart_playlists`, `social`, `spotify_import`, `status`, `trending`, `updates`, `weekly_exploration`, and `wrapped` |
| `test/goldens/` | 28 | `anti_alias_comparator_test` plus `27` pixel-golden visual suites across phone, tablet, TV, landscape, desktop, Microduck, Flow, Jam, Wrapped, Replay, Preview Feed, and SongTable |
| `test/linux/` | 1 | Keyringless `auth.key`, connectivity checks, ordered shutdown (`linux_support_test`) |
| `test/lyrics/` | 3 | 5-step lyrics waterfall, source toggles, LRC/translation tools |
| `test/models/` | 3 | `Catalog`, `Composer`, `Song` serialization |
| `test/platform/` | 1 | Manifest intent filters & Android TV Leanback registration |
| `test/player/` | 12 | `ArtworkField` timer, artwork repo, quality badges, fitting title, full-bleed art, handover window, lyrics motion, Now Playing layout/motion, offline notice, queue snapshot, resume position |
| `test/providers/` | 15 | All `15` core provider files: `artist_portrait`, `download_provider`, `download_throttle`, `feedback`, `id_migration`, `library_settings_select`, `motion_default`, `play_route`, `player_*` (autoplay, clear queue, shuffle bug, sync, queue restore, notifier timer), `remote_queue_provider` |
| `test/screens/` | 2 | Now Playing shuffle sync and playlist suggestions refresh |
| `test/services/` | 25 | `NaviAudioHandler` (queue fix, reorder, shuffle, normalisation, repeat mode, seek, queue end), desktop registration, Fast Start, Seamless Swap, `PlayCache` + `.head`, playback identity & tuning, `ListeningEventCollector`, `MediaKeyGate`, Session Sync v3/v4 protocol, shuffle algorithms, SMTC + `flutter_rust_bridge` pin, Subsonic retry, Windows extras/SMTC/URI queue |
| `test/utils/` | 3 | `AsyncLock`, `mapBounded` (`bounded_map_test.dart`), `TrailingSave` |
| `test/web/` | 4 | `WebFormFactorScope`, `WebSession`, `WebUpdatePrompt`, web stubs |
| `test/widgets/` | 52 | Desktop shell/layout/focus/menu/player, mini player, TV navigation, window ground, `SongTable`, search field/results/reset, settings order/toggles/Windows section, library phone pins/sections, stats screen, story motion, overflow & page sizes, Microduck, progress bar, queue pane drag/remote, error gutter, toast, system back, icons guard, artwork repaint, composer widgets, devices sheet, scroll performance |
| `test/helpers/` | 0 (`4` helpers) | `fake_http.dart`, `fake_queue_sync.dart`, `reversing_shuffle_repository.dart`, `test_utils.dart` |

---

## 4. Features and modules with no direct automated tests

Although `435` of `437` files under `lib/{features,screens,services,providers,core}` are transitively imported (only conditional web/Windows SMTC I/O files are skipped by VM tests), **100** files have no direct unit/widget test targeting them:

- **Feature modules missing dedicated tests:**
  - `lib/features/downloads/logic/background_downloads.dart` (`test/features/downloads/` tests lower-level queue/import helpers instead)
  - `lib/features/play_cache/ui/play_cache_section.dart`
  - `lib/features/queue_bridge/{queue_bridge.dart,queue_control_dbus.dart}` (covered only by Linux shell scripts `tools/test_queue_bridge.fish` and `tool/linux/smoke_test.sh`, not Dart tests)
  - `lib/features/equalizer/data/platform_eq_engine.dart`, `lib/features/auto_download/{logic/auto_download_providers.dart,ui/auto_download_section.dart}`, `lib/features/pairing/pair_providers.dart`, `lib/features/library_extras/{logic/library_extras_providers.dart,ui/duplicates_screen.dart,ui/shared_inbox_screen.dart}`
  - Various feature UI sheets/screens: `SmartShuffleLoginScreen`, `TasteStudio`, `DescribeMixField`, `HistoryScreen`, `PlaylistHistorySheet`, `ProfilePickerScreen`, `showRecentQueues` (`recent_queues_sheet.dart`), `SongTrimSheet`, `LocalSongsPage`, `DownloadLocationSection`, `LocalMusicSection`, `ExportifyImportSection`, `ListenBrainzSection`, `BlendScreen`, `showReactionSheet` (`reaction_sheet.dart`), `showShareSheet` (`share_sheet.dart`), `renderCardPng` (`card_capture.dart`), `showNeverRecommend` (`never_recommend.dart`), `UpdatesScreen`, `UpdateBanner`, `WeeklyMixScreen`, `WrappedPanel` (`wrapped_share_sheet.dart`), and `MonthStory`.
- **Untested screens (`lib/screens/`):** `CategoryScreen`, `ComposerScreen`, `FavoritesScreen`, `PlaylistEditor`, `SongPickerScreen`, `sort_menu.dart`, `replay_rows.dart`, and `13` standalone Stat widgets (`FortnightChart`, `TrendChart`, `TopArtistsCard` / `TopSongsCard`, `YearGrid`, etc.).
- **Untested services & core modules:** `CacheSettingsService`, `HeadStartSource`, `PlaybackIdentityLog`, `RecommendationService`, `TranscodingService`, `windows_smtc_sink_io.dart` (conditional Windows implementation), `coverCacheManager` (`lib/core/cover_cache.dart`), `CrashLog`, `Endpoints`, and `web_storage_web.dart` (conditional browser implementation).

---

## 5. Manual verification checklist by platform

Automated tests cannot verify real OS audio drivers, hardware media keys, platform dialogs, live server protocols, or real car/TV hardware:

### Android phone
- [ ] Play FLAC & transcoded MP3 cleanly through phone speaker, wired USB-C DAC, and Bluetooth (`AudioRoute` output switcher; EQ preset audibly shapes audio).
- [ ] Verify lock-screen media controls (`Like`, `Prev`, `Play/Pause`, `Next`, `Shuffle`, `Repeat`) and all three launcher widget sizes (`4x2`, `2x2`, `4x1`).
- [ ] Start a large offline playlist download, lock phone screen, confirm foreground `DownloadService` persists notification progress and **Stop** button cancels cleanly.
- [ ] Scan a local folder via SAF picker (`Add Folder`), reboot device, and confirm folder retains read access.
- [ ] Share a track/album/playlist card (`showShareSheet`), export a Wrapped MP4 (`WrappedChannel`) to MediaStore, and test a `bsdiff` self-update APK install side-by-side with `.dev`.

### Android Auto
- [ ] Plug phone into an Android Auto head unit (or Desktop Head Unit emulator), browse **Home -> Smart Shuffle / Discover / Flow / Recent / Liked Songs / Songs A–Z**, verify artwork renders via `ArtworkProvider`, and test Google Assistant `"Play <song>"` (`MEDIA_PLAY_FROM_SEARCH`).

### Android TV
- [ ] Launch via Leanback launcher banner (`tv_banner.png`), pair fresh TV using `TvPairScreen` QR/6-digit code from a signed-in phone, navigate all tabs with D-pad only, test long-press `Select` / `Menu` song actions, toggle EQ band editing on `EqCurve`, and trigger voice search via remote mic key.

### Windows
- [ ] Verify custom caption buttons, resize/collapse `LibraryRail` and `NowPlayingPanel`, toggle Bar (`360x96`) & Cover (`360x360`) Mini Player, close to `DesktopTray`, press `Ctrl+Alt+Space` global hotkey while unfocused, double-click a `.flac`/`.mp3` file in Explorer to open in running instance, and check Windows volume flyout SMTC controls (single step per hardware key press via `MediaKeyGate`).

### Linux
- [ ] Run on Wayland/X11 with GNOME/KDE and headless minimal WM (keyringless `auth.key` mode `0600`).
- [ ] Run `tools/test_queue_bridge.fish` against a live desktop session verifying `queue.json` (no leaked URLs/credentials), `com.navivibe.Control` (`GoToIndex`, `RemoveAt`, `Move`), and `playerctl` (`MPRIS`).
- [ ] Close the app while audio is actively playing across repeated runs to confirm clean shutdown with zero `SIGSEGV`.

### Web
- [ ] Load production Caddy build in Chromium, Firefox, and Safari; confirm `crossOriginIsolated` (`OPFS` SQLite vs IndexedDB fallback), **Stay signed in** (`localStorage`) vs unchecked (`sessionStorage`), audio playback continuity, browser window resizing across `800/760 px` phone/desktop breakpoint, and Service Worker `"New version available"` update capsule.
