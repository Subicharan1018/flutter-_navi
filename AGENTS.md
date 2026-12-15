# AGENTS.md — Rules for Coding Agents

Read this before reading code or editing anything in NaviVibe.

## Shared log (all agents)

Claude, Codex and Antigravity all work in this repo. Before you start, read the newest entries in
[docs/agents/HANDOFF.md](docs/agents/HANDOFF.md). When you finish, add an entry there, so the next agent knows
what changed, what was verified and what is still open. Antigravity also reads [GEMINI.md](GEMINI.md), which points here.

## Do

- Check current code as the single source of truth; old notes under `docs/` and `.claude/skills/` may be stale.
- Keep providers hand-written in `flutter_riverpod` (`^3.1.0`, zero `@riverpod` codegen).
- Keep Android `debug` and `profile` builds on the `.dev` app ID (`com.navivibe.navivibe.dev` in `android/app/build.gradle.kts`).
- Keep `$XDG_RUNTIME_DIR/navivibe/queue.json` strictly limited to metadata and local cover paths (`0700`/`0600`).
- Report exact `flutter analyze` and `flutter test` commands and real pass/fail/skip counts before calling a change done.
- Explicitly say **"not verified"** for anything you only read and did not execute (e.g., Linux/Android hardware or external server hosts).

## Do not

- **Do not commit or push without being asked.** Every push to `main` builds and publishes a release, and pushes to other branches publish pre-releases unless `[skip release]` is in the head commit message (`.github/workflows/release.yml`).
- **Do not put secrets or personal data in any file.** This repository is public: zero IP addresses, personal usernames, tokens, passwords, `.env` values, private hostnames, or playlist contents.
- **Do not uninstall or overwrite the real Android release app** when testing `.dev` builds.
- **Do not kill `dart.exe` processes broadly on Windows.** Other tools and language servers run on `dart.exe`.
- **Do not change the Linux MPRIS bus name** (`packages/audio_service_mpris/`), and **never write URLs or credentials to `queue.json`**.
- **Do not edit tests or code solely to force tests to pass**, and **do not run tests or tools against a real server**.

## Commands to verify a change

```powershell
flutter analyze --no-pub lib
# On Windows behind a local proxy, set NO_PROXY so test VM WebSockets stay on loopback:
$env:NO_PROXY = "127.0.0.1,localhost"; $env:no_proxy = "127.0.0.1,localhost"
flutter test --no-pub --exclude-tags golden
# When UI layout changes on Windows, also run:
flutter test --no-pub test/goldens
```

For Python tooling or `tool/server/` changes, run standalone tests with `pytest` or `bash tool/server/power-guard-v1/test.sh` (see [docs/reference/testing.md](docs/reference/testing.md)).

## When to stop and ask the user

- Before committing, pushing, tagging, or modifying `.github/workflows/` release triggers.
- Before uninstalling apps on a connected phone/TV or changing Android release signing (`android/app/build.gradle.kts`).
- Before applying server package installs/restarts on a live host or writing changes that require modifying the external `navivibe-backend` or `tg-fetcher` repositories (not in this checkout).
- If an existing test fails unexpectedly and it is unclear whether baseline expectations or app behavior should change.

## Links into `docs/reference/`

- **Start & routing table:** [docs/reference/README.md](docs/reference/README.md)
- **Where to edit & which tests to run:** [docs/reference/code-map.md](docs/reference/code-map.md)
- **Step-by-step common changes:** [docs/reference/recipes.md](docs/reference/recipes.md)
- **Task scoping checklist:** [docs/reference/task-template.md](docs/reference/task-template.md)
- **Architecture & audio/storage flows:** [docs/reference/architecture.md](docs/reference/architecture.md)
- **Testing & known baseline failures:** [docs/reference/testing.md](docs/reference/testing.md)
- **Pushing, CI/CD & web deploy:** [docs/reference/pushing-and-deploying.md](docs/reference/pushing-and-deploying.md)
- **Server add-on packages & host ops:** [docs/reference/server.md](docs/reference/server.md) and [docs/reference/operations.md](docs/reference/operations.md)
- **Build flags & server env vars:** [docs/reference/configuration.md](docs/reference/configuration.md)
- **Complete feature index:** [docs/reference/feature-inventory.md](docs/reference/feature-inventory.md)
