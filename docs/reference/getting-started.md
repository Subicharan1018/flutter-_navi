# Getting started

This guide shows how to install NaviVibe on every supported platform, sign in to your Navidrome server, and play your first song.

## Before you begin

You need:
- A running **Navidrome** (or Subsonic API `1.16.1`-compatible) server with a username and password.
- For **Web**: a browser pointing at a deployed NaviVibe web build (or Navidrome behind the same origin; see [Web](features/web.md)).
- Optional: the NaviVibe **Shuffle Server** (`navivibe`, port `5500`), **Session Sync** (`navivibe-session`, port `5501`), and **`tg-fetcher`** (`127.0.0.1:5510`) for Smart Shuffle, lyrics translation, Jam rooms, and online downloads. See [Server overview](server.md).

---

## Install by platform

### Android phones
- **GitHub Releases / pre-built APK:** Download the ABI-matched APK (`NaviVibe-arm64-v8a.apk`, `NaviVibe-armeabi-v7a.apk`, or `NaviVibe-x86_64.apk`; normal releases on `main` also include `NaviVibe-universal.apk`) and allow installing unknown apps.
- **Keep release updates working:** Always install APKs signed with the same keystore (`android/app/build.gradle.kts`). Debug and profile builds automatically add a `.dev` application ID suffix (`com.navivibe.navivibe.dev`) so they install side-by-side without replacing your release build or downloads.

### Android TV
- Install the matching APK (typically `armeabi-v7a` or `arm64-v8a` depending on TV hardware) on your Android TV box.
- NaviVibe exposes an Android TV Leanback banner and launcher activity (`android.intent.category.LEANBACK_LAUNCHER` in `android/app/src/main/AndroidManifest.xml`), so it appears in your TV's app row alongside mobile launchers.

### Windows
- **Release installer (Velopack) or portable zip:** Run `NaviVibe-win-Setup.exe` (Velopack installer with delta update support) or unpack `NaviVibe-windows-x64.zip` from GitHub Releases and launch `navivibe.exe`.
- **Install from source:** Run PowerShell in the repo root:
  ```powershell
  .\install.ps1
  ```
  This builds the release binary (`flutter build windows --release`), installs to `%LOCALAPPDATA%\Programs\NaviVibe`, stamps shortcuts with the `NaviVibe` AUMID, registers audio file associations, and creates an uninstaller (`uninstall.ps1`). Add `-Launch` to start immediately after install.

### Linux
- **Ubuntu / Debian (`.deb`):**
  ```bash
  sudo apt install ./NaviVibe-linux-x64.deb
  ```
  This pulls in runtime libraries including `libmpv2`, `libgles2`, `libegl1`, `xdg-user-dirs`, and `ca-certificates`.
- **Arch Linux (`.pkg.tar.zst`):**
  ```bash
  sudo pacman -Syu
  sudo pacman -U ./NaviVibe-linux-x64.pkg.tar.zst
  ```
- **Other Linux distributions (`.tar.gz`):** Extract `NaviVibe-linux-x64.tar.gz` and install the shared libraries listed in `linux/packaging/README-linux.txt` (requires `glibc` `2.39+` and `libmpv`).
- **Install from source:** Run `./install.sh` from the repo root to build and install under `~/.local/share/navivibe`, `~/.local/bin/navivibe`, and `~/.local/share/applications/navivibe.desktop`.

### Web
- Open your hosted NaviVibe Web URL in a desktop or mobile browser (Chromium, Firefox, Safari).
- For self-hosting behind Caddy + Cloudflare Tunnel, see [Web](features/web.md) and [Development](development.md).

---

## First sign-in

### Phones, desktops, and Web (`LoginScreen`)
1. Launch NaviVibe. When signed out on non-TV devices, **Login** (`lib/screens/login_screen.dart`) opens first.
2. Enter your **Server** URL (not asked on a hosted Web site, which signs in to itself; must be `https://...` unless you turn on **Allow HTTP** on native platforms — Web does not offer plain HTTP unless served cleanly behind TLS).
   - If the build defines `NAVIVIBE_SUGGESTED_URL` and is not a `PUBLIC_BUILD`, a quick suggestion chip fills the address.
   - Use the **Paste server** chip or voice mic button (Android, TV, Windows) if helpful.
3. Enter your **Username** and **Password**.
4. *(Web only)* Toggle **Stay signed in** to keep your session token in `localStorage` rather than tab-only `sessionStorage` (`lib/core/web_session.dart`).
5. Select **Sign In**. NaviVibe validates your credentials via Subsonic `ping.view` (or `/auth/login` on Web) and opens the Home screen.

> [!NOTE]
> Plain HTTP servers are blocked by default on native builds to protect your password (`prefs_v2['allow_http']`). Only enable **Allow HTTP** for trusted local/LAN servers.

### Android TV pairing (`TvPairScreen`)
On Android TV (`lib/features/pairing/ui/tv_pair_screen.dart`), typing long URLs and passwords with a remote is tedious, so TV boots directly into encrypted device pairing:
1. Wait for `TvPairScreen` to display a **QR code**, a **6-character code**, and an **8-digit verification fingerprint**.
2. On a phone or computer already signed into NaviVibe, open **Settings -> Account & server -> Sign in another device** (or the Desktop top-bar profile menu) and scan the QR code or type the 6-character code.
3. Confirm the verification fingerprint matches on both screens and approve (`Send`).
4. TV receives your encrypted credentials via `/pair` (`lib/features/pairing/pair_crypto.dart`), signs in, and saves your account.
5. Prefer typing directly on TV? Select **Type it instead** to switch to `LoginScreen`.

---

## First play and library sync

1. Once signed in, `AppScaffold` triggers a background library sync (`lib/providers/library_provider.dart`), fetching songs from Navidrome via `search3.view` (`500` songs per page) into your local Drift SQLite database.
2. Browse **Home** tabs (`Trending`, `Your Weekly Mix`, `Recently Played`, `Smart Shuffle`), open **Library** (`Artists`, `Albums`, `Playlists`, `Songs`), or press **Search** (`Ctrl+K` or `/` on desktop).
3. Tap or click any song to start playback. Tap the **MiniPlayer** (or press the cover art in the desktop bottom bar) to expand **Now Playing** with synced lyrics, queue, and audio controls.
4. *(Desktop & native)* Want offline songs or local music files? See [Downloads and offline](features/downloads-and-offline.md) and [Local device music folders](features/library-and-browsing.md#local-music-folders).

---

## Setting up a development machine from nothing

Follow these steps to go from an empty workstation to running NaviVibe locally and executing tests:

1. **Install Flutter SDK `3.47.0` (`stable`)** and ensure `flutter` and `dart` are on `PATH` (see `.github/workflows/ci.yml` for the pinned version).
2. **Install Python `3.10+` and `bsdiff4`** (`python -m pip install bsdiff4` — required by Android update-patch tests and release packaging).
3. **Install target-platform build tools:**
   - **Android / Android TV:** Temurin JDK `17` plus Android SDK Platform (`compileSdk` `36` in `android/app/build.gradle.kts`), Android SDK Build-Tools, and platform-tools (`adb`).
   - **Windows:** Visual Studio Desktop development with C++ workload (`flutter run -d windows`); add `.NET 8.0` and `vpk` (`dotnet tool install -g vpk`) only when building Velopack installers.
   - **Linux:** On Ubuntu `24.04+`, install `clang cmake ninja-build pkg-config dpkg-dev libgtk-3-dev liblzma-dev libstdc++-14-dev libmpv-dev libsecret-1-dev libayatana-appindicator3-dev libkeybinder-3.0-dev` (`.github/workflows/linux.yml`).
   - **Web:** Google Chrome (`flutter run -d chrome`).
4. **Clone and fetch packages:** Run `flutter pub get` (or `flutter pub get --offline --enforce-lockfile` when already cached). Never run `build_runner` expecting Riverpod `.g.dart` providers (all providers are hand-written).
5. **Run analyzer and tests before editing:**
   ```powershell
   flutter analyze --no-pub lib
   $env:NO_PROXY = "127.0.0.1,localhost"   # if behind an HTTP proxy on Windows
   flutter test --no-pub --exclude-tags golden
   ```
6. Next steps: [Development](development.md), [Testing](testing.md), and [Code map](code-map.md).

## Related docs

- [Playback and queue](features/playback-and-queue.md)
- [Library and browsing](features/library-and-browsing.md)
- [Settings](features/settings.md)
- [Troubleshooting](troubleshooting.md)
