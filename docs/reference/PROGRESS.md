# Documentation progress checklist

Live tracker of completed documentation steps in `docs/reference/` and `AGENTS.md`.

## Step 1: Fix inventory
- [x] Verify `git pull` / current `HEAD` (`8755d63`, includes `009e4c7` `tool/server/power-guard-v1` and removal of the deleted release shell script).
- [x] Fix `docs/reference/feature-inventory.md` (`power-guard-v1` included, dead paths removed/replaced, full `android/...` paths written).
- [x] Mark all `266` inventory rows as documented with links (`0` undocumented).

## Step 2: Reference docs (`docs/reference/`)
- [x] `docs/reference/README.md` (overview + task routing table)
- [x] `docs/reference/getting-started.md` (install/sign-in per platform + dev machine setup from scratch)
- [x] `docs/reference/features/playback-and-queue.md`
- [x] `docs/reference/features/library-and-browsing.md`
- [x] `docs/reference/features/search.md`
- [x] `docs/reference/features/lyrics.md`
- [x] `docs/reference/features/downloads-and-offline.md`
- [x] `docs/reference/features/online-fetching-and-imports.md`
- [x] `docs/reference/features/stats-and-yearly-recap.md`
- [x] `docs/reference/features/equalizer-and-audio-quality.md`
- [x] `docs/reference/features/devices-and-listening-together.md`
- [x] `docs/reference/features/settings.md`
- [x] `docs/reference/features/android.md`
- [x] `docs/reference/features/tv.md`
- [x] `docs/reference/features/desktop.md`
- [x] `docs/reference/features/linux-sidebar-bridge.md`
- [x] `docs/reference/features/web.md`
- [x] `docs/reference/architecture.md` (Mermaid layer, audio, storage/sync, Session Sync diagrams)
- [x] `docs/reference/server.md` (`docs/backend/` + `45` `tool/server/` packages + `INSTALL-ORDER.md`)
- [x] `docs/reference/development.md` (build/run per platform + CI & release workflows)
- [x] `docs/reference/testing.md` (commands, observed pass/fail counts, folder coverage, gaps, manual checklist)
- [x] `docs/reference/configuration.md` (`--dart-define` flags, server env vars & defaults, names/defaults only)
- [x] `docs/reference/data-and-privacy.md` (on-device stores & server payloads)
- [x] `docs/reference/operations.md` (restart, update, rollback, backup/restore, `power-guard-v1`)
- [x] `docs/reference/troubleshooting.md`
- [x] `docs/reference/glossary.md`
- [x] `docs/reference/code-map.md`
- [x] `docs/reference/recipes.md`
- [x] `docs/reference/task-template.md`

## Step 3: Root agent rules
- [x] `AGENTS.md` (short do/do-not rules, verification commands, when to stop/ask, links into `docs/reference/`)

## Step 4: Doc blind-test with fresh subagent & final verification
- [x] Run fresh subagents constrained strictly to `AGENTS.md` and `docs/reference/` on 3 tasks (add a setting, fix a bug in the queue, add a server endpoint): `79610b5e` (round 1) and `0153da8f` (round 2).
- [x] Compare subagent answers against real code and fix every gap found in `AGENTS.md` / `docs/reference/` (`HiveBoxes` single-class `k...` constants, `SettingsState` / `SettingsNotifier` in `lib/providers/settings_provider.dart`, `settings_screen.dart` vs `settings_folders.dart`, `createShuffleDio` / `ShuffleApiService` / `filmInfosProvider`, legacy `StateNotifierProvider` note in `architecture.md`, explicit queue/settings test paths, and verified host ops in `operations.md`).
- [x] Re-run final path/link/leak/symbol verification and update this checklist.
