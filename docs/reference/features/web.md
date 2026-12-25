# Web

NaviVibe's web target runs compiled WebAssembly (`--wasm` with JS fallback) inside modern desktop and mobile browsers, backed by browser SQLite storage (`sqlite3.wasm` + `drift_worker.js`) and Navidrome JWT authentication.

---

## Responsive layout & update prompt

- **Form-factor switcher (`WebFormFactorScope`):** Switches automatically between mobile phone dock layout (`< 760 px`) and 3-column desktop shell (`>= 800 px`, with `800/760 px` hysteresis plus touch/user-agent heuristics), preserving active Riverpod provider state across rebuilds via `KeyedSubtree`.
- **Service-worker update capsule (`WebUpdatePrompt`):** `web/flutter_bootstrap.js` and `web/sw.js` check for new builds every `30 min` and on window focus/load, showing a floating `"New version available" · Reload · Later` pill. When the tab is hidden and audio is paused, it reloads automatically cleanly.

---

## Web authentication and browser storage

- **JWT session (`lib/core/web_session.dart`):** Signs in via Navidrome `POST /auth/login` (not raw Subsonic URL password queries across reloads), refreshing the token every `20 min` via `/api/keepalive/keepalive` and signing out cleanly on HTTP `401`.
- **No server field on the hosted site:** `LoginScreen` signs in to the page's own origin (`siteServerUrl` in `lib/core/web_site_server.dart`). On `localhost`, `127.0.0.1` and `[::1]` the field and its chips stay.
- **"Stay signed in" toggle:** Stores the session token in `localStorage` when checked, or tab-scoped `sessionStorage` when unchecked (`lib/core/web_storage_web.dart`).
- **Browser SQLite (`Drift`):** Uses `sqlite3.wasm` + `web/drift_worker.js`. When served with `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: credentialless` (`tool/web/server/Caddyfile`), Chromium/Firefox store SQLite in fast `OPFS`; otherwise Drift falls back to `IndexedDB`.

---

## Deployment architecture (`tool/web/server/`)

- `tool/web/server/compose.yaml` runs a read-only `caddy:2` container (`127.0.0.1:8090`, behind `cloudflared` TLS).
- `tool/web/server/Caddyfile` proxies `/rest/*`, `/auth/*`, `/api/*`, and `/share/*` to Navidrome (`127.0.0.1:4533` on same origin to avoid CORS), serves static files from `/srv/navivibe-web/current` using precompressed Brotli/gzip copies, enforces COOP/COEP and CSP headers, and redacts `t`, `s`, `p`, `jwt`, and `token` query parameters in access logs.
- `tool/web/server/deploy-web.sh` downloads `navivibe-web-*.zip` from GitHub Releases (or accepts a local zip/build dir), precompresses assets with `gzip` and `brotli`, atomically switches the `current` symlink (`mv -T`), retains `3` releases, and supports `--rollback`.

---

## Platform limitations on Web

Compared to native platforms (`!kIsWeb`), the Web build intentionally omits features blocked by browser sandboxes or `dart:io` dependencies:
- **No offline downloads or `PlayCache`:** Manual downloads, Auto Downloads, Download Location, and streaming `.audio` LRU caching are disabled.
- **No local device folder scanner** (Local Music / `On This Device`) and no **Spotify Extended Streaming History** large-file reader (`SpotifyImportScreen` uses `File.openRead`).
- **No `Equalizer`**, **Identify a Song (`RecognizeSheet`)**, **Voice dictation**, **Multi-account profile switcher**, **QR pairing**, **Updates screen**, or custom cover file uploads in `PlaylistEditor`.
- **CSV telemetry export (`Export as CSV`)** is disabled (`!kIsWeb`).

---

## Files

- `lib/widgets/shell/{web_form_factor_scope.dart,web_update_prompt.dart}`, `lib/utils/web_form_factor.dart`, `lib/core/{web_session.dart,web_site_server.dart,web_storage.dart,web_storage_web.dart}`, `web/{index.html,flutter_bootstrap.js,sw.js,manifest.json,drift_worker.js}`, `tool/web/{drift_worker.dart,make_icons.py}`, `tool/web/server/{Caddyfile,compose.yaml,deploy-web.sh}`
