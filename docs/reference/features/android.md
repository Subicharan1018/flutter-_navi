# Android specifics

Android phones run NaviVibe's tactile mobile shell alongside native platform services for media playback, background downloads, home-screen widgets, Android Auto, SAF folder access, incremental updates, and Wrapped video encoding.

---

## Mobile navigation, gestures, and memory trimming

- **Bottom glass dock (`AppTab`, `DockGlass`):** Frosted dock grouping **Home**, **Shuffle**, **Jam**, **Stats**, and **Library**, plus a detached circular **Search** button (`< 800 px` layout). `GlassGovernor` automatically turns off backdrop blur when raster frame times exceed the frame budget. Each tab keeps its own independent `Navigator`.
- **Gestures & predictive back (`SystemBackScope`):**
  - Tap or swipe up on `MiniPlayer` to open `NowPlayingScreen`; swipe horizontally on `MiniPlayer` to skip next/previous.
  - Drag `NowPlayingScreen` down (`> 0.42 * height` or velocity `> 1100`) to dismiss; swipe song rows right/left (`SwipeActions`) for **Play Next** / **Play Last**.
  - Android system Back closes open overlays/panes before popping routes, returns to Home before exiting, and honors Android predictive back (`SystemBackScope`).
- **Image cache & `IdleTrim`:** Caps decoded Flutter image cache at `25 MB` / `60` entries on phones (`12 MB` / `30` entries when `isLowRam`), and `IdleTrim` flushes decoded bitmaps `60 s` after backgrounding. Disk `coverCacheManager` caps at `2000` images / `90` days.

---

## Media notification, DownloadService, and alerts

- **Media playback notification (`com.navivibe.audio`):** Managed by `NaviAudioHandler` + `audio_service` with `ongoing: false` and `stopForegroundOnPause: true`. Exposes actions for **Like**, **Previous**, **Play/Pause**, **Next**, **Shuffle**, and **Repeat**.
- **Foreground download service (`DownloadService.kt`):** Runs at notification ID `9` on channel `navivibe_downloads` (`dataSync` type) holding `PARTIAL_WAKE_LOCK` and `WIFI_MODE_FULL_HIGH_PERF`, showing transfer progress and a **Stop** button (`downloadStopRequested` callback).
- **OS notifications (`AppNotifier`, `AppNotifications.kt`):** Posted only while NaviVibe is backgrounded (`!WidgetsBinding.instance.lifecycleState == resumed`):
  - `navivibe_downloads` (`LOW`): finished offline downloads and finished Exportify import alerts.
  - `navivibe_updates` (`DEFAULT`): new release available (notified once per build).
  - `navivibe_social` (`DEFAULT`): Jam/Collab/Blend invitation increases, friend-listening alerts, and song reactions.

---

## Home-screen widgets (`NowPlayingWidget.kt`)

Provides three launcher widgets selectable from Android's widget picker:
- **4x2** (`widget_4x2.xml`), **2x2** (`widget_2x2.xml`), and **4x1** (`widget_4x1.xml`).
- Backed by `SharedPreferences("navivibe_widget")` thumbnails and `ArtCache`, updated via `com.navivibe/android` (`updateWidget`).
- Widget buttons dispatch `MediaButtonReceiver` commands (play/pause/next/prev/open) and fall back to launching the app cleanly if playback stopped.

---

## Android Auto (`CarBrowser`) and voice intents

- **Media browser tree (`CarBrowser`, `browse_tree.dart`):** Declared via `automotive_app_desc.xml`. Presents 4 root tabs (**Home**, **Playlists**, **Albums**, **Artists**) plus a cold-start **Recent** root. **Home** offers **Smart Shuffle**, **Discover**, **Flow**, **Recent**, **Liked Songs**, and **Songs A–Z** (`200` songs per letter). Surfaces signed-out or server-error notices cleanly as browsable notices rather than exceptions.
- **Car artwork proxy (`ArtworkProvider.kt`):** Serves strictly validated `content://com.navivibe.navivibe.art/net?u=...` (`getCoverArt` URLs only) and `/file?p=...` (restricted to `app_flutter` / `cacheDir`).
- **Voice & file intents (`IntentRouter.kt`, `open_intent.dart`):** Handles `MEDIA_PLAY_FROM_SEARCH` (ranking artist, album, exact title, and focus hints), `ACTION_VIEW`, and `ACTION_SEND` audio file URIs.

---

## Platform bridges, `.dev` builds, and self-updater

- **Side-by-side `.dev` installs (`android/app/build.gradle.kts`):** `debug` and `profile` build types append `.dev` to `applicationId` (`com.navivibe.navivibe.dev`) and parameterize `FileProvider` authorities (`${applicationId}.updates` / `.art`), letting development APKs install alongside your release build without replacing it or overwriting downloads.
- **Audio Output Switcher (`AudioRoute.kt`):** Lists `AudioDeviceInfo` outputs inside `DevicesSheet` and launches the system media output switcher or Bluetooth settings.
- **SAF folder picker (`SafChannel.kt`):** `com.navivibe/saf` exposes persistent document trees for scanning local music folders.
- **APK self-updater (`UpdateChannel.kt` + `UpdateService`):** Downloads either ABI-matched `bsdiff40` patches (`NaviVibe-<abi>-from-<build>.patch`) verified against the installed APK's SHA-256 (`NAVI_BUILD`) or full APKs, then triggers Android's package installer via FileProvider.
- **Wrapped MP4 video export (`WrappedChannel.kt`):** Encodes animated frames to `720x1280` `24 fps` MP4 using `MediaCodec` (`com.navivibe/wrapped`) and writes directly to MediaStore or shares to Instagram/WhatsApp/Snapchat (Android phones only).

---

## Files

- Dart: `lib/services/{android_integration.dart,open_intent.dart,output_route.dart,app_notifier.dart,notification_triggers.dart,download_keep_alive.dart}`, `lib/services/auto/{car_browser.dart,browse_tree.dart}`, `lib/widgets/app_scaffold.dart`, `lib/widgets/shell/{dock_glass.dart,system_back.dart}`, `lib/features/updates/**`, `lib/features/local_library/logic/file_source.dart`, `lib/features/wrapped/film/film_export.dart`
- Kotlin & Manifest: `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/kotlin/com/navivibe/navivibe/{MainActivity,AudioRoute,DownloadService,AppNotifications,NowPlayingWidget,IntentRouter,ArtworkProvider,SafChannel,UpdateChannel,EqChannel,WrappedChannel}.kt`, `android/app/src/main/res/layout/widget_*.xml`, `android/app/src/main/res/xml/automotive_app_desc.xml`
