# Server overview and packages

NaviVibe pairs a **Navidrome** (Subsonic API) music server with three optional backend services and **52** incremental server packages under `tool/server/`.

> [!WARNING]
> **Repository boundary (important):** The base Python backend repositories (`navivibe-backend` and `tg-fetcher`) are **not** stored in this repository. Only architectural/setup documentation (`docs/backend/`) and the **52** incremental install/patch packages under `tool/server/` (plus `tool/server/INSTALL-ORDER.md`) live here. Therefore, server behavior outside `tool/server/` is documented from `docs/backend/` and cannot be executed or verified from this checkout alone.

---

## 1. Server components (`docs/backend/ARCHITECTURE.md`)

| Service | Runtime & Port | Responsibility | Repo visibility |
|---|---|---|---|---|
| **Navidrome** | Docker, `:4533` | Authoritative music files, library scanning, Subsonic API, user authentication, playlist ownership, ListenBrainz token storage. | External upstream |
| **Shuffle Server (`navivibe`)** | Python Flask + Waitress (`16` threads, single process), `127.0.0.1:5500` | Smart Shuffle (`/next`), `/intent` LLM mix, stats/Replay/Month, Flow, Weekly Mix, lyrics fetch/translate/search, `/recognize`, pairing relay (`/pair*`), opt-in Social (`Jam`, `Collab`, `Blend`, `People`), signed `/fetch/*` proxy, admin endpoints. | Base code external; add-ons & patches in `tool/server/` |
| **Session Sync (`navivibe-session`)** | Uvicorn (`navivibe.session:app`), `127.0.0.1:5501` | Per-user WebSocket (`WS /ws/session?proto=4`) and `GET /playback/state` for cross-device playback handover, `playOn`, and remote queue editing. | Base code external; patched by `cross-device-v1`, `session-queue-v1` |
| **`tg-fetcher`** | FastAPI + Telethon worker (`python -m tgfetch.main`), `127.0.0.1:5510` | Internal-only downloader (never exposed externally; called solely by Shuffle Server via HMAC-SHA256 signed requests). Searches Telegram bots/channels, acquires lossless FLAC, tags, moves into Navidrome library, builds daily trending charts. | Base code external; patches in `tool/server/` |
| **`power-guard`** | Host systemd shell daemon (`power-guard.service`) | Server-laptop power-cut watcher implementing Phase 1 of `docs/power-outage-plan.md` (`ntfy` alerts, `20`-min grace, `rtcwake` sleep loop, `<= 10%` clean shutdown). | **Full source in `tool/server/power-guard-v1/`** |
| **Web static proxy (`navivibe-web`)** | Caddy (`compose.yaml`), `127.0.0.1:8090` | Serves compiled Flutter Web app behind `cloudflared` and proxies `/rest/*`, `/auth/*`, `/api/*`, `/share/*` to Navidrome on same origin. | **Full config in `tool/web/server/`** |

---

## 2. How `tool/server/` packages work

Every package (except `power-guard-v1`, which installs a host root service) follows the same non-root deployment pattern:
1. Run as the service user: `bash install.sh --check` dry-runs against a temporary copy of `/opt/shuffle-server` and `/opt/tg-fetcher` (excluding `.env*`, `data/`, `session/`, `venv/`) and runs `pytest`.
2. `bash install.sh` creates timestamped file backups under `<service-root>/backups/<pkg>-<timestamp>/`, applies anchored Python patches (`patch*.py`), copies new modules/tests, compiles via `py_compile`, and runs `pytest` on the live tree — **automatically restoring backups if any new test fails**.
3. `install.sh` **never** restarts systemd units automatically; operators run one `sudo systemctl restart ...` after applying the planned batch.

---

## 3. Verified `INSTALL-ORDER.md` sequence

`tool/server/INSTALL-ORDER.md` defines the safe installation order for pending interrelated packages before restarting services once:

1. `server-tests-fix-v1` -> `navivibe` test fixes
2. `tgfetcher-tests-fix-v1` -> `tg-fetcher` test fixes & weekly build SQLite fix (required before running tests in live tree)
3. `spotify-history-import-v1` -> Spotify extended history importer (must precede `matcher-v2`)
4. `matcher-v2` -> unified catalog/title/ISRC/film-role/version matcher (`tg-fetcher`)
5. `data-queue-v1` -> admin 200-song audio-feature gap queue (`tg-fetcher` + `navivibe`)
6. `film-credits-v1` -> standalone `/opt/navivibe-filmcredits` builder (`GET /credits/films` + `/catalog/songs`, depends on `exportify-v1`)
7. Restart together: `sudo systemctl restart tg-fetcher navivibe`
8. Independent package: `preview-feed-v1` (can install anytime after `weekly-exploration-v1`)

---

## 4. The `tool/server/` packages by area

52 in all; `identify-local-v1` and `smart-local-v1` are described in their own READMEs.

| Package | Target | Purpose |
|---|---|---|
| `album-overnight-v1` | `tg-fetcher` + `navivibe` | Nightly film-album completion (`/exportify/album-overnight*`, `/album-overnight/*`) |
| `blocked-memory-v1` | `tg-fetcher` | Remembers author-prohibited Deezer tracks (`blocked_tracks`) |
| `bot-pace-v1` | `tg-fetcher` | Throttles bot inline searches (`BOT_SEARCH_GAP_S=4`, `BOT_QUERIES_PER_SONG=2`) |
| `bot-breaker-v1` | `tg-fetcher` | Circuit breaker resting unresponsive bots (`BOT_FAILS_BEFORE_REST=3`, `BOT_REST_S=3600`) |
| `search-first-v1` | `tg-fetcher` | A person's search is always really asked, ahead of background work, and ends in about 90 s on a silent bot (`SEARCH_GIVE_UP_S=90`); the charts run starts at `06:00 IST` and leaves a silent bot alone; **not installed yet** |
| `youtube-song-v1` | `tg-fetcher` | A link to one YouTube video finds that song in the usual sources and shows the match to confirm; reads the title, channel and length only. After `search-first-v1`; **not installed yet** |
| `channel-fallback-v1` | `tg-fetcher` | Fallback searches across public Telegram music channels |
| `channel-ids-v1` | `tg-fetcher` | Supports numeric private channel IDs |
| `channels-primary-v1` | `tg-fetcher` | Makes channel search primary (`FETCH_PRIMARY=channels`) with bot fallback & disk/size guards |
| `download-timeout-v1` | `tg-fetcher` | Scales channel download timeout dynamically by file size |
| `match-relaxed-v1` | `tg-fetcher` | Relaxes secondary title/duration match tolerances safely |
| `matcher-v2` | `tg-fetcher` | Unified `Index` matcher with film, singer/role, and version guards (verified parity tests) |
| `fetch-waits-v1` | `tg-fetcher` | Pauses bot queue on human/CAPTCHA check and probes periodically (`BOT_CHECK_PROBE_S=300`) |
| `home-dc-download-v1` | `tg-fetcher` | Speeds up downloads on home-DC Telegram sessions |
| `import-limit-v1` | `tg-fetcher` | Caps concurrent/active Exportify imports (`EXPORTIFY_MAX_IMPORTS=20`) |
| `not-found-honest-v1` | `tg-fetcher` | Distinguishes transient timeouts from permanent `"not found"` misses |
| `playlist-cap-v1` | `tg-fetcher` | Enforces `MAX_PLAYLIST_TRACKS=3000` on playlist imports |
| `telegram-resilience-v1` | `tg-fetcher` | Watchdog (`WATCHDOG_PATIENCE_S=300`) restarting wedged Telegram tasks |
| `tgfetcher-tests-fix-v1` | `tg-fetcher` | Updates test fixtures & thread-safe SQLite connections |
| `server-fixes-v1` | `tg-fetcher` + `navivibe` | `ytmusicapi` YouTube playlist names, forced search mode, library sweep, `tg-fetcher-autoimport.{path,service,timer}` |
| `exportify-v1` | `tg-fetcher` + `navivibe` | Exportify CSV import, nightly Wishlist plan, and `tg-fetcher-exportify.{service,timer}` |
| `history-import-v1` | `tg-fetcher` + `navivibe` | ListenBrainz / Last.fm paged scrobble import into taste + Wishlist |
| `spotify-history-import-v1` | `tg-fetcher` + `navivibe` | Spotify extended streaming history paged importer (`/spotify-import/jobs*`) |
| `data-queue-v1` | `tg-fetcher` + `navivibe` | Admin 200-song audio-feature gap exporter & post-import hook |
| `film-credits-v1` | Standalone + `navivibe` | Wikidata/MusicBrainz soundtrack/crew derivation -> `GET /credits/films` |
| `library-enrich-v1` | Standalone (`/opt/navivibe-libenrich`) | MusicBrainz + Last.fm genre/release-date enrichment into `spotify_details.db` |
| `cross-device-v1` | `navivibe-session` | Protocol 3 `playOn` idle device handover routing |
| `session-queue-v1` | `navivibe-session` | Protocol 4 acked remote queue edits (`proto=4`) and `queue_locked` |
| `session-resume-v1` | `navivibe-session` | Keeps the last session on disk, right second after a crash, protocol 5 (`proto=5`, queue only when it changes); **not installed yet** |
| `flow-v1` | `navivibe` | 5-day track cooldown & sound-aware mood filtering in Flow |
| `flow-v2` | `navivibe` | Artist spacing & audio smoothness sequencing (`FLOW_V2=off|shadow|on`) |
| `hybrid-shadow-v1` | `navivibe` | Nightly LightGBM ranker (`HYBRID_ORDER=off|shadow|on`, `03:54 IST`) + shadow metrics |
| `play-events-v2` | `navivibe` | Idempotent `/feedback`, `served_id`, local hour weights, weather cache, `DELETE /me/history` |
| `reshuffle-v1` | `navivibe` | Spread-rank pool sampling (`V3_SAMPLE_POOL=40`, `V3_RESHUFFLE_RANK_SPREAD=0.33`) |
| `reshuffle-v2` | `navivibe` | Reshuffle drops rejected songs from the listening context and ranks with the session-opening model (`V3_RESHUFFLE_OPENER=1`) |
| `events-cache-v1` | `navivibe` | The all-users play-events cache (`discover._all_events`, 600 s) is renewed in one background thread while the old copy is served, so `/predict/discovery`, `/rotation/back`, `/catalog/songs` and `/weekly/exploration` no longer wait ~6 s after each expiry |
| `rotation-v1` | `navivibe` | Song rest intervals, seasonal tags, and `/rotation/back` |
| `playlist-suggestions-v2` | `navivibe` | Multi-cluster playlist recommendations (`exclude`) |
| `weekly-exploration-v1` | `tg-fetcher` + `navivibe` | Weekly 30 s preview exploration picks + Keep/Skip endpoints |
| `weekly-exploration-v2` | `navivibe` | `--cron` Monday pre-builder (`06:00 IST`) reading ListenBrainz token from Navidrome |
| `preview-feed-v1` | `navivibe` | Swipeable discovery preview feed (`/preview-feed`, daily cap `25`) |
| `jam-invites-v1` | `navivibe` | In-app Jam invite create, list, and decline endpoints |
| `lyrics-v1` | `navivibe` | Initial `GET /lyrics/fetch` proxy + `/lyrics/translate` + `.lrc` sidecars |
| `lyrics-v2` | `navivibe` | Adds `ytmusicapi` word-timed fallback + `navivibe-lyrics-prefetch.{service,timer}` |
| `lyrics-v3` | `navivibe` | Strict `12 s` per-request lookup budget & provider retry behavior |
| `moods-v1` | `navivibe` | Per-user `"Not this mood"` overrides + lyric mood snippets |
| `moods-v2` | `navivibe` | Adds browser `/moods/editor` admin UI for canonical song moods |
| `moods-v3` | `navivibe` | Multi-evidence mood fusion + `mood_relabel` / `mood_review` |
| `server-tests-fix-v1` | `navivibe` | Patches Bearer/JWT test helpers for `navivibe` suite |
| `power-guard-v1` | Host OS (`root`) | AC power-cut monitor, `ntfy` + `wall` alerts, `rtcwake` suspend loop, low-battery shutdown |
