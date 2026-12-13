# Operations

How to restart, update, roll back, back up, restore, and survive power cuts on the NaviVibe server stack.

> [!NOTE]
> **What is verified vs. outside this repository:** Only backend docs (`docs/backend/`) and the **45** add-on/patch packages (`tool/server/`) live in this checkout (the base `navivibe-backend` and `tg-fetcher` repos are external). However, read-only inspection on the host verified that `navivibe`, `navivibe-session`, `tg-fetcher`, `power-guard`, `navivibe-backup.timer`, `navivibe-healthcheck.timer`, `tg-fetcher-exportify.timer`, `navivibe-lyrics-prefetch.timer`, `tg-fetcher-autoimport.{path,timer}`, and Docker containers `navivibe-web` (`caddy:2`) and `navidrome` (`deluan/navidrome:0.64.2`) are all active, and verified `backup.sh`, `rollback.sh`, and `healthcheck.sh` directly. Individual manual restore drills remain **not verified**.

---

## 1. Service health checks & restarting services

### Local health checks
- **Shuffle Server (`:5500`):** `curl -s http://127.0.0.1:5500/ready` (returns `{"ready":true,"checks":{...}}` locally or with `X-Metrics-Token`; `{"ready": bool}` publicly).
- **Session Sync (`:5501`):** `curl -s http://127.0.0.1:5501/health` (returns `{"status":"ok"}`).
- **tg-fetcher (`:5510`):** `curl -s http://127.0.0.1:5510/health` (returns `{"status":"ok","telegram":true,"worker":true,...}`).
- **Web Caddy container (`:8090`):** `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8090/`.

### Restarting services
```bash
sudo systemctl restart navivibe navivibe-session tg-fetcher
journalctl -u navivibe -f
```
*(In-memory Jam rooms are cleared on a `navivibe` restart by design — `docs/backend/ARCHITECTURE.md`.)*

---

## 2. Updating components safely

### Server patches from `tool/server/`
1. Always follow `tool/server/INSTALL-ORDER.md` when applying multiple pending packages.
2. Run as the non-root service user (never root, except `power-guard-v1`):
   ```bash
   cd tool/server/<package-name>
   bash install.sh --check    # scratch dry-run + pytest
   bash install.sh            # backs up targets, patches, compiles, tests live tree
   ```
3. Only restart after all planned packages pass:
   ```bash
   sudo systemctl restart tg-fetcher navivibe
   ```

### Web app atomic deploy (`tool/web/server/deploy-web.sh`)
```bash
cd tool/web/server
bash deploy-web.sh                  # pulls latest GitHub Release navivibe-web-*.zip (main only)
bash deploy-web.sh --tag v2.0.0+130 # or deploy a specific release tag
```
Downloads, validates required files (`index.html`, `flutter_bootstrap.js`, `sw.js`, `manifest.json`, `sqlite3.wasm`, `drift_worker.js`), precompresses `.gz`/`.br`, atomically swaps `/opt/navivibe-web/current` (`mv -T`), and prunes older builds beyond `KEEP=3` (no Caddy restart needed unless `Caddyfile` or `compose.yaml` changed).

### Weekly cron jobs installed by `tool/server/` packages
- `tg-fetcher-exportify.timer` (`exportify-v1`): runs every `10 min` (`Nice=10`).
- `navivibe-lyrics-prefetch.timer` (`lyrics-v2`): runs nightly at `03:40` (`--max-minutes 45 --rate 30`).
- `tg-fetcher-autoimport.path` + `.timer` (`server-fixes-v1`): watches `/DATA/Media/Music` inotify + `10 min` timer fallback (`tg-fetcher-autoimport.service`), backing up originals to `/DATA/Media/.autoimport-backup/<day>/` for `30` days.
- Optional cron entries (`weekly-exploration-v2/install.sh --cron` at Monday `06:00 IST` and `library-enrich-v1/install.sh --cron` daily `02:17`).

---

## 3. Rolling back changes

- **Server patch package:** Every `tool/server/<pkg>/install.sh` saves modified files to `<service-root>/backups/<pkg>-<timestamp>/` and prints the exact restore commands on exit (and auto-restores automatically if post-patch `pytest` fails).
- **Base systemd units & config (`rollback.sh`):** Verified on host: `sudo bash /opt/shuffle-server/navivibe/deploy/rollback.sh` restores `/etc/systemd/system/*.bak-<stamp>` and `/DATA/AppData/navidrome/data/navidrome.toml.bak-<stamp>` (restarting `navidrome` if changed), disables/removes newly added units in `.new_units`, checks out `main` in `/opt/shuffle-server/navivibe`, runs `systemctl daemon-reload`, and restarts `navivibe-session.service` and `navivibe.service` (actual rollback execution **not tested**).
- **Web app:** Run `bash tool/web/server/deploy-web.sh --rollback` to atomically repoint `/opt/navivibe-web/current` to the previous release among the `3` retained builds.
- **Client GitHub Releases (`docs/RELEASING.md`):** Delete the bad GitHub Release and its tag. Existing phones cannot downgrade (`versionCode` cannot go down on Android), so publish a forward fix commit.

---

## 4. Backup, health checks, and restore

Verified on host (`navivibe-backup.timer` at `04:15:00` + up to `300 s` random delay, `Persistent=true`, `navivibe-healthcheck.timer` every `5 min`):
- **`backup.sh`:** Runs online SQLite backups (`sqlite3 "...?mode=ro" ".backup ..."`) followed by `PRAGMA integrity_check` into `$NAVIVIBE_BACKUP_DIR/<YYYY-MM-DD>` (default `/DATA/backups/navivibe`, retaining `NAVIVIBE_BACKUP_KEEP_DAYS=14` snapshots at mode `700`), covering everything below. *(Actual restore drill not verified.)*
- **`healthcheck.sh`:** Verifies local `:5500/ready`, `:5501/health`, `:5510/health`, public endpoints, and `/` disk usage `< 92%` every `5 min`, posting rate-limited (`1/hr`) `ntfy.sh` alerts when `NTFY_TOPIC` is set.

| Data | Source location | Backed up by `backup.sh` |
|---|---|---|
| Per-user listening logs | `/DATA/AppData/navivibe/listening_logs/*_listening_log.db` (+ legacy `listening_log.db`) | Yes (online SQLite backup + integrity check) |
| Social, Blends, Collab, `fetch_access` | `/DATA/AppData/navivibe/social.db` (`NAVIVIBE_SOCIAL_DB`) | Yes (`backup.sh` includes `social.db` automatically) |
| Navidrome database | `/DATA/AppData/navidrome/data/navidrome.db` | Yes (when readable by backup user) |
| Catalog & Recommender models | `/opt/shuffle-server/catalog.db`, `models/v3`, `model_state_*.json`, `.env` | Yes (`catalog.db` + `models.tar.gz`, mode-restricted) |
| `tg-fetcher` state & Telegram session | `/opt/tg-fetcher/data/fetch.db`, `/opt/tg-fetcher/session`, `/opt/tg-fetcher/.env` | Yes (`tg-fetcher.db` + `tg-fetcher.tar.gz`, mode `600`) |
| Autoimport backups | `/DATA/Media/.autoimport-backup/<day>/` | Retained `30` days (`AUTOIMPORT_BACKUP_DAYS=30`) |
| Rebuildable caches | `lyrics.db`, `/opt/tg-fetcher/data/billboard/`, `/DATA/Media/.tg-staging/` | Rebuildable / temporary; skipped by backup |

**Key rotation:** See [docs/backend/SECURITY.md](../backend/SECURITY.md#key-rotation) for step-by-step `.env` secret rotation without locking out users.

---

## 5. Power cuts (`power-guard-v1` & `docs/power-outage-plan.md`)

When running the server on a laptop:
- **Implemented today (Phase 1 — `tool/server/power-guard-v1/`):**
  - Install as root: `sudo bash tool/server/power-guard-v1/install.sh` (automatically runs `test.sh` dry-run checks before installing `/usr/local/bin/power-guard`, `/etc/default/power-guard`, and `power-guard.service`). Remove cleanly anytime with `sudo bash tool/server/power-guard-v1/uninstall.sh`.
  - Watches `/sys/class/power_supply/ACAD/online` and `BAT1/capacity` every `5 s` (`POLL_S=5`), ignoring glitches `< 10 s` (`FLICKER_S=10`).
  - Sends `ntfy` + local `wall` warnings at `0`, `5`, `10`, and `18 min` (reads only `NTFY_TOPIC` and `NTFY_SERVER` from `/opt/tg-fetcher/.env`).
  - Keeps serving through a `20`-minute grace window (`GRACE_S=1200`), then suspends (`systemctl suspend`) waking via `rtcwake` every `15 min` (`WAKE_EVERY_S=900`) to check AC power for `30 s` (`AWAKE_CHECK_S=30`).
  - Executes clean `systemctl poweroff` if battery reaches `<= 10%` (`MIN_BATTERY=10`).
- **Not yet implemented (Phase 2 in `docs/power-outage-plan.md`):** Automated server outage/sleep status endpoint banner inside the mobile app and an in-app `"Download now"` batch helper before sleep.
