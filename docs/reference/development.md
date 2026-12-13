# Development and release pipeline

This guide explains how to set up a local development environment, build each platform target, and understand the automated GitHub Actions release pipeline.

---

## 1. Local setup and prerequisites

- **Flutter SDK:** `3.47.0` (`stable` channel, Dart `^3.11.5`; pinned in CI so `flutter_test` stays compatible with lint packages).
- **Dependencies:** Run `flutter pub get` after cloning. Do **not** run `build_runner` to generate Riverpod providers (all providers are hand-written). If `app_database.dart` tables change, regenerate Drift (`dart run build_runner build --delete-conflicting-outputs`).
- **Java:** Temurin JDK 17 (required by Android Gradle builds).
- **Python 3.10+:** Used for release packaging (`bsdiff4`), font subsetting, Exportify/eval tooling, and `tool/server/` test scripts.
- **Linux native build packages** (Ubuntu 24.04): `clang cmake ninja-build pkg-config dpkg-dev libgtk-3-dev liblzma-dev libstdc++-14-dev libmpv-dev libsecret-1-dev libayatana-appindicator3-dev libkeybinder-3.0-dev`.
- **Windows native build tools:** Visual Studio C++ Desktop workload + `.NET 8.0` / `vpk` (only if building Velopack installers).

> [!CAUTION]
> Every push to `main` automatically builds and publishes a **normal (`latest`) GitHub Release**, and pushing any other branch publishes a **pre-release** unless `[skip release]` is in the head commit message (use `[skip release]` for docs-only pushes). Never commit or push without explicit permission.

---

## 2. Build and run by platform

### Android (Phone & Android TV)
- **Debug run side-by-side:**
  ```bash
  flutter run -d <android-device-id>
  ```
  `android/app/build.gradle.kts` appends `.dev` to `debug` and `profile` builds (`com.navivibe.navivibe.dev`) so test builds never uninstall or overwrite your signed release APK.
- **ARM64 optimization:** Passing `-Ptarget-platform=android-arm64` excludes other ABIs in Gradle (`android/app/build.gradle.kts`).
- **Release APKs:**
  ```bash
  flutter build apk --release --split-per-abi --build-name=2.0.0 --build-number=103 --dart-define=NAVI_BUILD=103
  ```
  Configure optional local signing inside `android/` (`key.properties`) or `NAVI_KEYSTORE_{FILE,PASSWORD,ALIAS}` / `NAVI_KEY_PASSWORD` so `.so` files stay uncompressed (`useLegacyPackaging = false`, verified by `tool/release/verify_apk.py`).

### Windows
- **Debug run:** `flutter run -d windows`
  *(Remember: never kill `dart.exe` broadly on Windows; active IDE or build tools also run `dart.exe`.)*
- **Local release & install (`install.ps1`):**
  ```powershell
  .\install.ps1
  ```
  Builds release mode (`build\windows\x64\runner\Release`), installs to `%LOCALAPPDATA%\Programs\NaviVibe`, creates Start Menu/Desktop shortcuts stamped with AUMID `NaviVibe`, adds PATH, registers file associations, and creates `uninstall.ps1`.
- **Local release dry run (Android + optional Windows zip/Velopack):**
  ```powershell
  .\tool\make_release_local.ps1 -Windows
  ```

### Linux
- **Debug run:** `flutter run -d linux`
- **Local release & install (`install.sh`):** `./install.sh` builds `bundle/`, installs to `~/.local/share/navivibe`, `~/.local/bin/navivibe`, and `~/.local/share/applications/navivibe.desktop`.
- **Distribution packaging:**
  - `.deb` + `.tar.gz`: `bash tool/linux/package_linux.sh build/linux/x64/release/bundle <version> <build> lindist` (strips `libdartjni.so` and computes deps with `dpkg-shlibdeps`, plus `libmpv2`, `libgles2`, `libegl1`, `xdg-user-dirs`, `ca-certificates`).
  - Arch `.pkg.tar.zst`: `bash tool/linux/package_arch.sh lindist <version> <build>` using `linux/packaging/arch/PKGBUILD`.

### Web
- **Debug run:** `flutter run -d chrome`
- **Release Wasm build (same flags as CI):**
  ```bash
  flutter build web --release --wasm --no-web-resources-cdn --build-name=<version> --build-number=<build> --dart-define=NAVI_BUILD=<build>
  ```
  Compiles both Wasm (`main.dart.wasm`) and JS fallback (`main.dart.js`), bundling local engine/font resources cleanly alongside `sqlite3.wasm` and `drift_worker.js` (`tool/web/drift_worker.dart`).

---

## 3. GitHub Actions CI & release pipeline

| Workflow | Trigger | Jobs & guarantees |
|---|---|---|
| `.github/workflows/ci.yml` | Every `push` and `pull_request` (no secrets) | `flutter pub get` -> `flutter analyze lib` -> `flutter test --exclude-tags golden` (with `bsdiff4` installed for patch tests and `tool/ci/report_test_failures.py` annotations on failure). |
| `.github/workflows/linux.yml` | Called by `release.yml`, or push to `linux-ci/**` | Builds Linux bundle, creates `.deb`, `.tar.gz`, and Arch `.pkg.tar.zst` (inside `archlinux:base-devel`), then runs `tool/linux/smoke_test.sh` inside clean `ubuntu:24.04` and `archlinux:latest` containers (verifies `ldd`, `.desktop`, `Xvfb`, `PulseAudio` null-sink audio playback, `MPRIS` `PlayPause`, single-instance forwarding, bare keyringless mode, and `de_DE.UTF-8` locale + `gnome-keyring`). |
| `.github/workflows/release.yml` | Push to any branch (skip with `[skip release]` in head commit) or `workflow_dispatch` (`personal_build`) | 1. **`version`**: `name` from `pubspec.yaml`, `build = GITHUB_RUN_NUMBER + BUILD_NUMBER_OFFSET` (default `100`), `public=false` (set `public=true` to strip online fetch UI), `win=<major>.<minor>.<build>`.<br>2. **`test`**: runs same `analyze` + non-golden `flutter test` gate in parallel.<br>3. **`android`**: builds split ABIs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) + `universal` APK (`main` only) and runs `tool/release/verify_apk.py`.<br>4. **`windows`**: builds release + `NaviVibe-windows-x64.zip` + Velopack `Setup.exe` & delta `.nupkg`.<br>5. **`web`** (`main` only): builds `--wasm --no-web-resources-cdn` zip (`navivibe-web-<version>+<build>.zip`, excluding `.symbols`).<br>6. **`linux`**: invokes `linux.yml` including container smoke tests.<br>7. **`publish`**: downloads previous 3 normal + 2 pre-release APKs, runs `tool/release/package_release.py` (`--max-patches 5`, cutting `bsdiff40` patches when `patch <= 60%` of APK size), writes `latest.json` + `SHA256SUMS.txt`, uses `release-notes/<version>.md` on the first build of a version (then commit logs), and creates the GitHub Release.<br>8. **`cleanup`**: runs `tool/release/cleanup_prereleases.sh` (`prune_prereleases.py`). |
| `.github/workflows/cleanup-prereleases.yml` | Daily cron (`17 3 * * *`) + manual | Runs `tool/release/cleanup_prereleases.sh` (keeps newest `10` pre-releases younger than `30` days; never touches normal releases). |
