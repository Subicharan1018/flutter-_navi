# Pushing, CI/CD and putting the web app live

The day-to-day steps. Signing keys, patches and update sizes are in
[RELEASING.md](../RELEASING.md); the one-time web hosting setup is in
[web-deploy.md](../web-deploy.md); the job-by-job pipeline is in
[development.md](development.md).

`<server>` below is your server's SSH address. This repository is public, so keep
the real address out of it.

## The one thing to remember

**Pushing builds a release. It does not update the website.** The web app is
built and attached to each release from `main`, and stays on the old version
until you [deploy it](#put-the-web-app-live).

## Before you push

```powershell
flutter analyze --no-pub lib
```

```powershell
$env:NO_PROXY = "127.0.0.1,localhost"; flutter test --no-pub --exclude-tags golden
```

If layouts changed, also run `flutter test --no-pub test/goldens` on Windows.
CI does not run goldens.

## What a push does

| You push | CI (analyze + tests) | What gets published |
|---|---|---|
| `main` | yes | A normal release, marked **latest**: Android, Windows, Linux and the web zip. Apps offer it as an update |
| Any other branch | yes | A **pre-release**, with no web build and no universal APK. Offered only with "Include pre-releases" on |
| Any branch, head commit has `[skip release]` | yes | Nothing |
| `linux-ci/<name>` with `[skip release]` | yes | Nothing; builds and smoke-tests Linux only |
| A pull request | yes | Nothing (no signing secrets) |

Only the **last commit of the push** is checked for `[skip release]`. A push of
five commits whose last one has it publishes none of them.

Use `[skip release]` for documentation, server patches and anything else that
does not change the app.

A manual run (Actions → Release → Run workflow → tick `personal_build`) builds
everything and publishes nothing.

## Push

From `main`:

```powershell
git push origin main
```

From a work branch straight to `main`, after checking `main` has not moved:

```powershell
git fetch origin; git log --oneline HEAD..origin/main
```

```powershell
git push origin HEAD:main
```

If the first command printed commits, merge or rebase onto them before pushing.

To skip the release:

```powershell
git commit -m "docs: what changed [skip release]"
```

## Watch the build

Open [Actions](https://github.com/Subicharan1018/flutter-_navi/actions). A
release run does `version`, then `test`, `android`, `windows`, `web` (`main`
only) and `linux` side by side, then `publish` and `cleanup`.

A release appears under
[Releases](https://github.com/Subicharan1018/flutter-_navi/releases) only if
every one of those passed.

Without signing in, from PowerShell:

```powershell
(Invoke-RestMethod "https://api.github.com/repos/Subicharan1018/flutter-_navi/actions/runs?per_page=6").workflow_runs | Select-Object name, head_branch, status, conclusion
```

Pushes to `main` queue: a newer push waits and never cancels a running release.
On other branches the newer push cancels the older run.

## When a build fails

1. Open the run and note which job is red. Test failures are listed by name as
   annotations; full job logs need you to sign in.
2. A one-off failure (runner, download, timing): **Re-run failed jobs** on the
   run page.
3. A real failure: fix it and push again. No release was made, so there is
   nothing to delete.

The `android` job also fails if the four signing secrets are missing (see
[RELEASING.md](../RELEASING.md)).

## Put the web app live

Run this after the release for your push has been published. It downloads the
newest release's `navivibe-web-*.zip`, checks it, and switches the site over in
one step. No restart and no sudo.

```powershell
ssh <user>@<server> "bash ~/navivibe-web-deploy/deploy-web.sh"
```

Check which build is live:

```powershell
ssh <user>@<server> "curl -s http://127.0.0.1:8090/version.json"
```

The `build_number` should match the number after `+` in the release tag. Open
tabs show "New version available · Reload"; hidden, paused tabs reload by
themselves.

A particular release:

```powershell
ssh <user>@<server> "bash ~/navivibe-web-deploy/deploy-web.sh --tag v2.0.0+272"
```

Go back to the previous web build (the newest 3 are kept):

```powershell
ssh <user>@<server> "bash ~/navivibe-web-deploy/deploy-web.sh --rollback"
```

### If you changed the hosting files

The script runs from the server's own copy of `tool/web/server/`. After editing
`deploy-web.sh`, `Caddyfile` or `compose.yaml`, copy the folder over and deploy:

```powershell
scp tool/web/server/deploy-web.sh tool/web/server/Caddyfile tool/web/server/compose.yaml <user>@<server>:navivibe-web-deploy/
```

```powershell
ssh <user>@<server> "bash ~/navivibe-web-deploy/deploy-web.sh"
```

If it prints `Caddy config changed`, also run:

```powershell
ssh <user>@<server> "cd /opt/navivibe-web && docker compose up -d --force-recreate"
```

## Undo a bad release

Delete the release **and its tag** on GitHub. Apps then see the previous one as
latest. Phones that already installed the bad build cannot go back (Android
refuses a lower version), so follow with a fix. Roll the website back
separately, as above.

## Server changes

Server patches under `tool/server/` are not deployed by a push. Commit them with
`[skip release]` and install them as described in
[server.md](server.md) and `tool/server/INSTALL-ORDER.md`.
