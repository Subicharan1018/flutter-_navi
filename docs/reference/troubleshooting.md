# Troubleshooting

Common issues observed in the codebase, build scripts, and platform runners, together with symptoms and verified fixes.

---

## Sign-in, networking, and migrations

- **Sign-in blocked on `http://` server URL:**
  - *Symptom:* Error message refusing plain HTTP server address.
  - *Fix:* Use `https://` in production. For local LAN servers on native builds, enable **Allow HTTP** (`prefs_v2['allow_http']`, **Settings -> Account & server -> Allow HTTP**) or toggle it on `LoginScreen`.
- **Web sign-in expires or signs out unexpectedly:**
  - *Symptom:* Directed back to `LoginScreen` or `401` after closing browser tab or idle expiry.
  - *Fix:* Check **Stay signed in** on `LoginScreen` to store the Navidrome JWT in `localStorage` rather than tab-scoped `sessionStorage`. Navidrome refresh runs every `20 min` via `/api/keepalive/keepalive` (`lib/core/web_session.dart`).
- **Missing or broken downloads/playlists after a Navidrome library rebuild:**
  - *Symptom:* Song IDs changed on Navidrome and cached offline songs or play outbox items mismatch.
  - *Fix:* `IdMigration` (`idMigrationProvider`) checks `/id-map` automatically on launch (`AppScaffold`) and remaps SQLite tables, offline `.song.json` files, `play_outbox_v1`, and `bpm_` keys once per `nd_id_map_epoch`. Force a reload via **Home** pull-to-refresh (`F5`).
- **Check where a crash happened:**
  - *Fix:* Open **Settings -> About & advanced -> Last error** (`<appDocs>/last_error.txt`, `4000`-char cap) and check **Connection & status** (`StatusScreen`) for Navidrome, Shuffle, Session Sync, and Play Outbox queue depth.

---

## Playback, audio output, and caching

- **Track stalls cleanly or skips when switching songs on weak cellular connections:**
  - *Fix:* Enable **Convert While Streaming** and set **Cellular Quality** under **Settings -> Playback -> Audio Quality**, or turn on **Fast Start** (`Settings -> Playback`) to begin on `192 kbps` MP3 before swapping to lossless.
- **No sound or clipped audio after adjusting Equalizer:**
  - *Fix:* Lower extreme positive band boosts in **Settings -> Playback -> Equalizer** (NaviVibe already applies automatic `inputGain` headroom attenuation) or reset to the **Flat** preset. On Web, the Equalizer is unsupported (`"No equalizer here"`).
- **Downloaded songs missing or offline storage filling internal memory:**
  - *Fix:* Change **Settings -> Downloads & storage -> Download Location** to an external volume or custom folder, reduce **Auto Downloads -> Storage Limit** (default `2048 MB`), or tap **Clear Cached Songs** in **Cached Songs**.

---

## Online fetching and lyrics

- **Search Online / Weekly Exploration / Imports missing in the UI:**
  - *Cause:* Either the app was compiled with `--dart-define=PUBLIC_BUILD=true`, or the Shuffle Server's `GET /me/capabilities` returned `download: false` (requires admin or `fetch-access grant <user>` on the server).
- **Lyrics not found or showing `"Working on it…"` on translation:**
  - *Cause:* `LyricsRepository` respects a `20 s` cooldown on **Search again**. Check **Settings -> Playback -> Lyrics sources** toggles, ensure Shuffle Server has `GROQ_API_KEY` set for `/lyrics/translate` (`90 s` timeout), and check **Connection & status**.

---

## Platform-specific issues

- **Android debug build fails or tries to overwrite release app:**
  - *Behavior:* `debug` and `profile` builds intentionally append `.dev` (`com.navivibe.navivibe.dev`) so both sit side-by-side safely. Never manually strip `.dev` or uninstall the production app to test debug builds.
  - *APK update install fails (`versionCode` downgrade or signature mismatch):* APKs must be signed with the exact same release keystore (configured via `key.properties` inside `android/` or CI secrets) and have a strictly higher build number. Ensure `.so` libraries remain uncompressed (`tool/release/verify_apk.py`).
- **Linux keyring missing (`gnome-keyring` / `kwallet` absent or hanging):**
  - *Behavior:* NaviVibe times out probing Secret Service after `2 s` and automatically creates `<appSupport>/auth.key` (`0600`) for `auth_v2_nokeyring` (`lib/core/keyringless_key.dart`).
- **Linux closes with GTK crash or missing `libmpv2`:**
  - *Fix:* Ensure runtime libraries (`libmpv2`, `libgles2`, `libegl1`, `xdg-user-dirs`, `ca-certificates`) are installed (the `.deb` declares them automatically). Shutdown sequence is managed cleanly by `LinuxShutdown` (`lib/services/linux_shutdown.dart`).
- **Windows tests fail locally (`WebSocketException` HTTP 403 or missing `package:` errors):**
  - *Missing packages after pull:* Run `flutter pub get --offline --enforce-lockfile` (or online `flutter pub get`) to refresh `.dart_tool/package_config.json`.
  - *Localhost WebSocket 403 under `flutter test`:* If `http_proxy` / `https_proxy` is set in your shell without `NO_PROXY`, set `$env:NO_PROXY = "127.0.0.1,localhost"` before running `flutter test` so `flutter_tester` does not send loopback VM WebSocket traffic through the proxy.
- **Python pytest fails with `ModuleNotFoundError: No module named 'navivibe'` / `'tgfetch'` or `import file mismatch`:**
  - Tests in `tool/server/<pkg>/files/tests/` run against the live/staged server tree on the server host, where `navivibe` and `tgfetch` exist on `PYTHONPATH`. Locally you can run standalone suites (`tool/exportify`, `tool/shuffle_eval`, `tool/server/*/tests_repo`, `tool/server/film-credits-v1/files/tests`, `tool/server/library-enrich-v1/files/tests`, `tool/server/matcher-v2/files/tests` with `PYTHONPATH` set, and `tool/server/power-guard-v1/test.sh` under Bash), invoking `data-queue-v1/tests_repo/test_parity.py` separately from `matcher-v2/tests_repo/test_parity.py` so `test_parity` module names do not collide.
