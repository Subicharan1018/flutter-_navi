# Configuration

Reference of compile-time build flags (`--dart-define`), runtime client preference keys, and backend environment variables. Only names and defaults appear here; no secrets, tokens, or private URLs are included.

---

## 1. Client build flags (`--dart-define`)

Passed at compile time to `flutter build` / `flutter run`. All flags are read via Dart `fromEnvironment` constants.

| Flag | Type | Default | Defined in | Effect |
|---|---|---|---|---|
| `PUBLIC_BUILD` | `bool` | `false` | `lib/core/build_flavor.dart` (`kPublicBuild`) | When `true`, hides all online fetch/import UI (`online_fetch`, `preview_feed`, `weekly_exploration`, `album_overnight`, `exportify_import`, `history_import`, `spotify_import`, `data_queue`, download actions in `recognize` and `film_credits`) and suppresses `NAVIVIBE_SUGGESTED_URL`. |
| `NAVIVIBE_SUGGESTED_URL` | `String` | `''` | `lib/core/constants.dart` | Pre-fills an optional server chip on `LoginScreen` when `!PUBLIC_BUILD`. |
| `NAVIVIBE_SHUFFLE_URL` | `String` | *(built-in URL; redacted)* | `lib/core/endpoints.dart` (`Endpoints.shuffle`) | Base HTTPS URL of the NaviVibe Shuffle Server (`navivibe`). |
| `NAVIVIBE_SESSION_URL` | `String` | *(built-in URL; redacted)* | `lib/core/endpoints.dart` (`Endpoints.session`) | Base HTTPS/WSS URL of the Session Sync service (`navivibe-session`). |
| `NAVIVIBE_LRCLIB_URL` | `String` | *(built-in LRCLIB URL; redacted)* | `lib/core/endpoints.dart` (`Endpoints.lrclibGet`) | `GET /api/get` endpoint used as final fallback in the lyrics waterfall. |
| `NAVI_BUILD` | `int` | `0` | `lib/features/updates/logic/update_providers.dart` | Explicit numeric build number for update comparison; CI passes `GITHUB_RUN_NUMBER + BUILD_NUMBER_OFFSET`. If `0`, falls back to `PackageInfo.buildNumber` (`mod 1000` on Android, where `--split-per-abi` prefixes ABI digits). |

---

## 2. Release workflow & Android signing variables

- **GitHub Actions variable** (`.github/workflows/release.yml`): `BUILD_NUMBER_OFFSET` (default `'100'`). Added to `GITHUB_RUN_NUMBER` so CI build numbers stay strictly increasing across branches.
- **GitHub Actions secrets** (`.github/workflows/release.yml`): `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`. Decoded on the runner to `NAVI_KEYSTORE_FILE`, `NAVI_KEYSTORE_PASSWORD`, `NAVI_KEY_ALIAS`, `NAVI_KEY_PASSWORD` for `android/app/build.gradle.kts` release signing (local builds can instead provide an optional gitignored `key.properties` file inside `android/`).
- **Web deployment script** (`tool/web/server/deploy-web.sh`): `NAVIVIBE_WEB_ROOT` (default `/opt/navivibe-web`), `NAVIVIBE_REPO` (GitHub slug), `KEEP` (default `3` releases retained).

---

## 3. App runtime preferences (quick map)

Every user-facing toggle, picker, slider, and default is documented in one home: [Settings](features/settings.md).

Non-Settings internal keys live in Hive boxes (`lib/core/hive_boxes.dart`):
- `auth_v2` (or Linux keyringless `auth_v2_nokeyring`): server URL, username, password (or Web JWT sentinel), update token, active multi-account `profiles_v1`, importer account metadata (`history_listenbrainz_account`, `lastfm_account`, `lastfm_api_key`).
- `session_v2`: `currentTrackId`, `lastPositionMs`, `lastPlayedAtMs`, `queueSnapshot_v1`, `playback_mismatch_log`.
- `prefs_v2`: layout state (`desktop_rail_width` `264.0`, `desktop_rail_collapsed` `false`, `desktop_panel_width` `340.0`, `desktop_library_grid` `true`, `desktop_table_hidden_columns` `{}`, `mini_player_hint_seen` `false`, `mini_player_v1`), user library state (`library_pins`, `playlist_folders`, `playlistVersions_v1`, `songTrims_v1`, `peakMarks_v1`, `seekLog_v1`, `shuffleBags`, `albumsForYouHidden_v1`, `library_hidden_duplicate_songs`), transfer/sync queues (`auto_download_ledger_v1`, `pending_downloads_v1`, `announced_imports_v1`), migrations/UI state (`nd_id_map_epoch`, `update_notified_build`, `update_dismissed_build`, `wrapped_v3_*`, `hint_jam_queue_reorder`, `reaction_seen_v1`, `recap_dismissed_week_v1`, `lyrics_show_translation`, `lyrics_show_pronunciation`), and social cache (`shared_inbox_seen_*`, `shared_inbox_dismissed_*`).
- `audio_v2`: transcode configuration (`transcoding_*`).
- `shuffle_cache_v2`: ETag/body JSON cache for offline/fast startup (such as `/credits/films`).
- `play_outbox_v1`: durable play/feedback delivery queue (capped at `5000` entries / `90` days).
- `window_state`: desktop main window bounds/maximized state.
- `SharedPreferences`: `lyrics_v2_*` cached lyrics and `recommendations_enabled` (`true`).

---

## 4. Server environment variables

Values live in `/opt/shuffle-server/.env` and `/opt/tg-fetcher/.env` on the server (neither `.env` nor the base backend repos are in this repository). The list below combines variables documented in `docs/backend/{ARCHITECTURE,SETUP,SECURITY}.md` with defaults directly read by packages in `tool/server/`. Variables without defaults verified in repo files are marked **no default in repo**.

### A. Shuffle server (`navivibe`, `/opt/shuffle-server/.env`) & Session Sync (`navivibe-session`)

| Variable | Default | Where verified | Role |
|---|---|---|---|
| `NAVIDROME_URL` | `http://localhost:4533` | `docs/backend/SETUP.md` | Identity check & subsonic proxy URL |
| `NAVIDROME_DB` / `NAVIDROME_DB_URI` | `file:/DATA/AppData/navidrome/data/navidrome.db?mode=ro` | `weekly-exploration-v2/files/navivibe/weekly_build.py` | Read-only Navidrome DB path/URI |
| `NAVIVIBE_ADMIN_USERS` | `'admin'` | `docs/backend/SETUP.md`, `SECURITY.md` | Comma-separated Navidrome admin usernames |
| `NAVIVIBE_METRICS_TOKEN` | *(no default in repo)* | `docs/backend/{SETUP,SECURITY}.md` | Protects `GET /metrics` (`X-Metrics-Token`) |
| `TG_FETCHER_TOKEN` | `""` | `docs/backend/SETUP.md`, `weekly_build.py` | Shared bearer token sent to `tg-fetcher` (`INTERNAL_TOKEN`) |
| `TG_FETCHER_HMAC_SECRET` | `""` | `docs/backend/SETUP.md`, `weekly_build.py` | Shared HMAC-SHA256 signing key (`INTERNAL_HMAC_SECRET`) |
| `TG_FETCHER_URL` | `http://127.0.0.1:5510` | `weekly_build.py` | Internal `tg-fetcher` URL |
| `FETCH_DEFAULT_ACCESS` | `none` | `docs/backend/SECURITY.md` | Default download capability (`none` or `all`) |
| `FETCH_TRENDING_OPEN` | *(documented as open unless `0`)* | `docs/backend/SECURITY.md` | Set `0` to restrict trending charts to download-granted users |
| `GROQ_API_KEY`, `LLM_API_KEY`, `ACOUSTID_API_KEY`, `LASTFM_API_KEY` | *(optional / empty)* | `docs/backend/{SETUP,SECURITY}.md` | Enable lyrics translation, `/intent`, `/recognize`, Last.fm |
| `NAVIVIBE_CORS_ORIGINS` | *(web origin; redacted)* | `docs/backend/SECURITY.md` | Allowed browser origins |
| `NAVIVIBE_RL_<CLASS>` | *(per-class bucket defaults in `SECURITY.md`)* | `docs/backend/SECURITY.md` | Rate-limit override (`<burst>/<per-minute>`) |
| `NAVIVIBE_AUTH_FAIL_MAX` / `_WINDOW` / `_LOCKOUT` | `10` / `5` min / `15` min (documented) | `docs/backend/SECURITY.md` | Failed login IP lockout |
| `FLOW_V2` | `"off"` | `tool/server/flow-v2/files/navivibe/flow_v2.py` | Flow v2 mode (`off`, `shadow`, `on`) |
| `HYBRID_ORDER` | `"shadow"` | `tool/server/hybrid-shadow-v1/` | Hybrid ranker (`off`, `shadow`, `on`) |
| `HYBRID_TOP_N` | `"20"` | `tool/server/hybrid-shadow-v1/files/navivibe/hybrid_shadow.py` | Hybrid re-rank slice size |
| `HYBRID_MODEL_PATH` | `/opt/shuffle-server/models/hybrid/hybrid_v1.json` | `hybrid_shadow.py` | LightGBM hybrid model file |
| `HYBRID_BUDGET_MS` | `"2000"` (`>= 50`) | `hybrid_shadow.py` | Inference time budget (ms) |
| `HYBRID_MAX_GROUPS` | `"6000"` | `tool/server/hybrid-shadow-v1/files/navivibe/hybrid_train.py` | Max training sessions |
| `HYBRID_FIT_HOUR_IST` | `"3.9"` (`03:54 IST`) | `tool/server/hybrid-shadow-v1/patch.py` | Nightly trainer hour (IST) |
| `HYBRID_FIT_TIMEOUT_S` | `"1800"` | `tool/server/hybrid-shadow-v1/patch.py` | Trainer timeout (s) |
| `V3_SAMPLE_POOL` | `"40"` | `tool/server/reshuffle-v1/patch_reshuffle.py` | Candidate pool multiplier/size |
| `V3_RESHUFFLE_RANK_SPREAD` | `"0.33"` | `tool/server/reshuffle-v1/patch_reshuffle.py` | Fraction spread for reshuffles |
| `V3_RESHUFFLE_OPENER` | `"1"` | `tool/server/reshuffle-v2/patch_reshuffle_v2.py` | `0` ranks a reshuffle with the mid-session model again |
| `NAVIVIBE_SESSION_STATE_DIR` | `<package parent>/session_state` | `tool/server/session-resume-v1/patch_session.py` | Where the session service keeps each user's last session |
| `NAVIVIBE_REBUILD_TIMEOUT_S` | `"1800"` | `tool/server/play-events-v2/patch.py` | Post-event user model rebuild timeout |
| `NAVIVIBE_WEATHER_CACHE` | `/opt/shuffle-server/weather_cache.json` | `tool/server/play-events-v2/files/navivibe/play_events.py` | Weather context JSON cache |
| `NAVIVIBE_PREVIEW_FEED_DB` | `/opt/shuffle-server/preview_feed.db` | `tool/server/preview-feed-v1/files/navivibe/preview_feed.py` | Preview feed SQLite state |
| `PREVIEW_FEED_DAILY_CAP` | `"25"` | `preview_feed.py` | Daily free preview fetches per user |
| `FETCH_DB` | `/opt/tg-fetcher/data/fetch.db` | `preview_feed.py`, `weekly_build.py` | Path to `tg-fetcher` SQLite database |
| `NAVIVIBE_DATA_QUEUE_DB` | `<root>/data_queue.db` | `tool/server/data-queue-v1/files/navivibe/data_queue_store.py` | Data queue batch DB |
| `NAVIVIBE_SPOTIFY_DETAILS_DB` | `/opt/shuffle-server/spotify_details.db` | `exportify.py`, `libenrich/core.py` | Audio feature & enrichment DB |
| `NAVIVIBE_SPOTIFY_MOODS` | `"1"` | `tool/server/exportify-v1/files/navivibe/catalog/spotify_evidence.py` | Set `"0"` to disable Spotify mood evidence |
| `NAVIVIBE_FILM_CREDITS_DB` | `/opt/shuffle-server/film_credits.db` | `film_credits.py`, `filmcredits/cli.py` | Derived film & crew credits DB |
| `NAVIVIBE_LOG_DIR` | `/DATA/AppData/navivibe/listening_logs` (`""` in `data_queue.py`) | `history_import.py`, `data_queue.py` | Per-user listening log DB directory |
| `NAVIVIBE_CATALOG_DB` | `<root>/catalog.db` | `lyrics_proxy.py`, `autoimport.py` | Catalog SQLite DB |
| `NAVIVIBE_LYRICS_CACHE` | `<root>/lyrics_cache` | `tool/server/lyrics-v*/files/navivibe/lyrics_proxy.py` | Cached lyrics JSON directory |
| `NAVIVIBE_LYRICS_CONTACT` | `""` | `lyrics_proxy.py` | Contact User-Agent string for external lyrics providers |
| `NAVIVIBE_PUBLIC_APP_URL` | *(built-in URL; redacted)* | `lyrics_proxy.py` | Origin header used for proxied lyrics providers |
| `NAVIVIBE_PAXSENIX_URL` | `""` | `lyrics_proxy.py` | Optional Paxsenix lyrics provider URL |
| `NAVIVIBE_YTMUSIC_LYRICS` | `"1"` | `tool/server/lyrics-v2/files/navivibe/lyrics_proxy.py` | Enable `ytmusicapi` word/sync fallback (`"0"` disables) |
| `NAVIVIBE_YTMUSIC_PYTHON` | `/opt/tg-fetcher/venv/bin/python` | `lyrics_proxy.py` | Python interpreter with `ytmusicapi` |
| `NAVIVIBE_MUSIC_ROOT` | `/DATA/Media/Music` | `tool/server/lyrics-v2/files/navivibe/lyrics_sidecar.py` | Root folder for writing `.lrc` sidecar files |
| `NAVIVIBE_PUBLIC_NAVIDROME_URL` | *(built-in URL; redacted)* | `tool/server/moods-v2/files/navivibe/mood_editor.py` | Public Navidrome link shown in admin mood editor |
| `NAVIVIBE_WEEKLY_BUILD_LOCK` | `/tmp/navivibe-weekly-build.lock` | `tool/server/weekly-exploration-v2/files/navivibe/weekly_build.py` | File lock preventing concurrent weekly builds |
| `NAVIVIBE_ENV_FILE` | `/opt/shuffle-server/.env` | `weekly_build.py` | Env file read by CLI cron runner |
| `NAVIVIBE_SOCIAL_DB` | *(no default in repo)* | `weekly_build.py` (`ENV_NAMES`) | Path to `social.db` |

### B. `tg-fetcher` (`/opt/tg-fetcher/.env`)

Defaults below are verified from `tool/server/tgfetcher-tests-fix-v1/patch.py` (`_PINNED_ENV`), `docs/backend/SETUP.md`, and individual `tool/server/*` patches:

| Variable | Default | Purpose |
|---|---|---|
| `TG_API_ID`, `TG_API_HASH`, `TG_SOURCE` | `""`, `""`, *(bot handle)* | Telegram API app ID/hash and music search bot username |
| `TG_SEARCH_PREFIX` | `".trk"` | Search prefix sent to bot |
| `TG_DOWNLOAD_CONNECTIONS` / `TG_DOWNLOAD_PART_KB` | `"8"` / `"512"` | Telegram parallel chunk download tuning |
| `INTERNAL_TOKEN` / `INTERNAL_HMAC_SECRET` | `""` (required at startup) | Must match `navivibe` `TG_FETCHER_TOKEN` / `TG_FETCHER_HMAC_SECRET` |
| `LLM_API_KEY`, `GROQ_API_KEY` | `""` | Optional matching/tagging LLM keys |
| `ND_USER`, `ND_PASS` | `""` | Optional Navidrome credentials to trigger library rescans |
| `NTFY_TOPIC`, `NTFY_SERVER` | `""`, `"https://ntfy.sh"` | Optional outage/health notification topic (also read by `power-guard`) |
| `ALLOWED_USERS`, `ADMIN_USERS` | `"admin"`, `"admin"` | User & admin lists |
| `ALLOWED_MIMES` | `"audio/x-flac,audio/flac"` | Accepted audio MIME types |
| `MAX_ATTEMPTS`, `MAX_QUEUED_LINKS`, `JOB_CONCURRENCY` | `"3"`, `"2"`, `"2"` | Download retries, queued playlist links/user, worker count |
| `SEARCHES_PER_DAY`, `JOBS_PER_DAY`, `GLOBAL_JOBS_PER_DAY` | `"0"`, `"0"`, `"0"` | Daily quota caps (`0` = unlimited/disabled) |
| `SEARCH_MAX_ATTEMPTS`, `SEARCH_RETRY_BASE_S`, `SEARCH_VARIANTS` | `"5"`, `"20"`, `"6"` | Bot search retry/variant controls |
| `TRENDING_PARALLEL`, `REQUEST_RACE` | `"2"`, `"1"` | Chart scraper parallelism & source racing |
| `BOT_FAILS_BEFORE_REST`, `BOT_REST_S`, `BOT_ATTEMPTS`, `CALL_TIMEOUT_S` | `"3"`, `"3600"`, `"2"`, `"20"` | Bot circuit breaker (`bot-breaker-v1`); with `search-first-v1` its rest holds back background work only |
| `SEARCH_GIVE_UP_S` | `"90"` | About how long a person's search goes on when the bot gives no answer (`search-first-v1`) |
| `LINK_FIRST_FILE_S`, `LINK_IDLE_S` | `"300"`, `"240"` | Batch link timeouts (`bot-breaker-v1`) |
| `BOT_SEARCH_GAP_S`, `BOT_QUERIES_PER_SONG` | `"4"`, `"2"` | Bot pacing (`bot-pace-v1`) |
| `CHANNEL_FALLBACK`, `CHANNEL_FALLBACK_CHANNELS` | `"1"`, *(2 channels)* | Telegram channel search fallback (`channel-fallback-v1`) |
| `FETCH_PRIMARY`, `FETCH_BOT_FALLBACK` | `"channels"`, `"1"` | Primary acquisition source (`channels` / `race` / `bot`, `channels-primary-v1`) |
| `CHANNEL_SEARCH_GAP_S`, `CHANNEL_MAX_MB`, `CHANNEL_MIN_FREE_GB`, `CHANNEL_SKIP_EDITS` | `"6"`, `"100"`, `"25"`, `"1"` | Channel search guardrails (`channels-primary-v1`) |
| `CHANNEL_DOWNLOAD_TIMEOUT_S` | dynamic (`max(300, 60 + size_mb * 5)`) | Per-file channel download timeout (`download-timeout-v1`) |
| `EXPORTIFY_GB_PER_HOUR`, `EXPORTIFY_BATCH_SIZE`, `EXPORTIFY_MAX_IMPORTS` | `"0.51"`, `"25"`, `"20"` | Nightly Exportify pacing and active list cap |
| `HUMAN_CHECK_GIVE_UP_S`, `BOT_CHECK_PROBE_S`, `HUMAN_CHECK_FILE` | `"604800"` (7 d), `"300"`, unset | Bot CAPTCHA pause & probe timers (`fetch-waits-v1`) |
| `MAX_PLAYLIST_TRACKS` | `"3000"` | Maximum tracks accepted per playlist link (`playlist-cap-v1`) |
| `DATA_QUEUE_OFF` | unset | Set `"1"` to disable data-queue post-import hook |
| `AUTOIMPORT_SETTLE_S`, `AUTOIMPORT_RUN_BUDGET_S`, `AUTOIMPORT_BACKUP_DAYS`, `NAVIVIBE_ROOT` | `"30"`, `"900"`, `"30"`, `"/opt/shuffle-server"` | Music folder auto-importer (`server-fixes-v1`) |
| `WATCHDOG_GAP_S`, `WATCHDOG_PATIENCE_S` | `"30"`, `"300"` | Telegram worker stall watchdog (`telegram-resilience-v1`) |
| `LIBRARY_DIR`, `STAGING_DIR` | *(no default literal in `SETUP.md`)* | Final Navidrome music library & same-disk staging folder |

### C. Standalone jobs & `power-guard` (`/etc/default/power-guard`)

- **Film credits (`tool/server/film-credits-v1`):** `FILMCREDITS_CATALOG_DB` (`/opt/shuffle-server/catalog.db`), `FILMCREDITS_DB` (falls back to `NAVIVIBE_FILM_CREDITS_DB`, `/opt/shuffle-server/film_credits.db`), `FILMCREDITS_CONTACT` (falls back to `LIBENRICH_CONTACT`, required for `--run`).
- **Library enrich (`tool/server/library-enrich-v1`):** `LIBENRICH_CATALOG_DB` (`/opt/shuffle-server/catalog.db`), `NAVIVIBE_SPOTIFY_DETAILS_DB` (`/opt/shuffle-server/spotify_details.db`), `LIBENRICH_CACHE_DB` (`/DATA/AppData/navivibe/library_enrich.db`), `LIBENRICH_CONTACT` (`""`, required for `--run`/`--cron`), `LIBENRICH_ENV_FILE` (`/opt/shuffle-server/.env`), `LASTFM_API_KEY`.
- **Power guard (`tool/server/power-guard-v1/files/power-guard`):** `AC_FILE` (`/sys/class/power_supply/ACAD/online`), `BAT_FILE` (`/sys/class/power_supply/BAT1/capacity`), `ENV_FILE` (`/opt/tg-fetcher/.env` — reads only `NTFY_TOPIC` & `NTFY_SERVER`), `LOG_FILE` (`/var/log/power-guard.log`), `GRACE_S` (`1200`), `FLICKER_S` (`10`), `WAKE_EVERY_S` (`900`), `AWAKE_CHECK_S` (`30`), `MIN_BATTERY` (`10`), `REMIND_AT_S` (`"300 600 1080"`), `POLL_S` (`5`), `DRY_RUN` (`0`), `ONCE` (`0`), `DRY_SLEEP_S` (`1`).
