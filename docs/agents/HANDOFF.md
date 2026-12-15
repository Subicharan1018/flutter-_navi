# Shared handoff log (Claude, Codex, Antigravity)

Every agent working on this repo reads this file before starting, and appends an
entry when it finishes (see [AGENTS.md](../../AGENTS.md#shared-log-all-agents)).
Newest entries go at the top. Keep each entry short and factual.

**Public repository:** no IP addresses, hostnames, usernames, tokens or `.env` values.

## Entry template

```
### YYYY-MM-DD · <agent> · <branch or "main">
- Did: what changed (files or feature), and the commit if pushed.
- Verified: the exact commands and pass/fail counts, or "not verified".
- Open: what is unfinished or needs a decision.
- Release: `[skip release]` or a normal push.
```

---

### 2026-12-15 · Claude · main
- Did: server Reshuffle fix `reshuffle-v2` (commit `16fe19d`, `[skip release]`). Rejected
  songs no longer count as listened to, and a reshuffle ranks with the session-opening
  model. Installed and restarted on the server. Setting `V3_RESHUFFLE_OPENER=0` turns the
  ranking part off.
- Verified: 34 server tests pass on a scratch copy and on the live tree. Replay of one
  listener's reshuffle: favourites per 16 went from 0 to about 8. **Not verified on a
  phone yet.**
- Open: confirm on a phone that regular songs come back in Reshuffle.

### 2026-12-15 · Claude · main
- Did: new guide `docs/reference/pushing-and-deploying.md` (pushing, CI/CD, web deploy).
  Linked from `docs/reference/README.md`, `AGENTS.md`, `docs/RELEASING.md`, `docs/web-deploy.md`.
- Verified: links checked by reading only. **Not verified** by running the commands.
- Open: not committed yet.

### 2026-12-15 · Claude · main (cleanup)
- Did: deleted build and tool caches, and about 110 merged local branches with their
  clean worktrees. Remote branches on `origin` were not touched.
- Open, not merged into `main` (work kept):
  - `prototype/brain-3d`: 4 commits, local only, 3D brain tweaks.
  - `claude/composer-prominent-a41cf5`: 3 commits, pushed, composer feature.
  - `claude/elastic-moser-ae9b04`: 3 commits, pushed, Smart Shuffle from a playlist.
  - `claude/download-queue`: 3 commits, local only, download-queue server package.
  - `claude/strange-franklin-b92f6a`: 2 commits, local only, Windows app data folder.
  - `claude/shuffle-data-eval-f12997`: 2 commits, local only, offline evaluation harness (WIP).
  - `feature/search-online`: 1 commit, pushed, bot-aside server fix.
  - `claude/label-search-f25d4b`, `claude/compassionate-kare-028164`,
    `claude/musing-elgamal-915cda`, `claude/notification-pills-c6b171`,
    `claude/server-startcopy-scan-f56e90`, `claude/request-race-channels-28c394`: 1 commit each.
- Open: decide keep or delete for each one.

### 2026-12-14 · Claude · main
- Did: brain "rests" after about 6 seconds when idle to save battery. Shipped in release
  v2.0.0+272 (commit `07eb834`).
- Open: the website on the server still runs build 210. Deploy with `deploy-web.sh`
  (see `docs/reference/pushing-and-deploying.md`).
