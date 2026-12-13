# Agent task template

Copy and fill out this template at the start of any coding-agent task in NaviVibe so scope, constraints, and verification criteria stay explicit.

```markdown
## Task
- **Goal:** <1–2 sentences describing what should work or change.>
- **User-visible effect / acceptance criteria:** <How we know the feature/fix behaves properly.>

## Scope
- **Files expected to change:** <List directories/files from docs/reference/code-map.md.>
- **Files NOT allowed to change:** <e.g., pubspec.lock, CI workflows, release signing config, live server .env, unrelated modules.>

## Mandatory safety checks
- [ ] No git commit or push (every push to `main` publishes a release).
- [ ] Public-repo privacy: zero IP addresses, usernames, passwords, tokens, private domains, or playlist contents added.
- [ ] Android: keep `.dev` `applicationIdSuffix` on debug/profile; never overwrite or uninstall the release build.
- [ ] Windows: never kill `dart.exe` broadly (`Get-Process`/`Stop-Process` targeting unrelated tools).
- [ ] Linux IPC: keep MPRIS bus identity unchanged; never write URLs or credentials to `$XDG_RUNTIME_DIR/navivibe/queue.json`.

## Verification plan
- [ ] `flutter analyze lib` -> expect `No issues found!`
- [ ] Targeted tests: `flutter test <specific test files from docs/reference/code-map.md>`
- [ ] Full non-golden suite: `flutter test --exclude-tags golden` (set `NO_PROXY=127.0.0.1,localhost` if running behind a proxy on Windows)
- [ ] Golden tests (Windows only, if UI changed): `flutter test test/goldens`
- [ ] Python / server checks (if `tool/` changed): `pytest <standalone suite>` / `bash tool/server/power-guard-v1/test.sh`

## Definition of done
- Exact commands executed and real pass/fail/skip counts reported (never claim unrun checks passed, and never weaken tests to force a pass).
- Explicit list of anything that could not be verified locally (e.g., Linux D-Bus/MPRIS on Windows, base backend repo on external host, physical Android Auto hardware).
- Any user-facing setting, flag, behavior, or file map changes updated cleanly in `docs/reference/`.
```
