# Linux desktop and sidebar bridge

Linux combines the 3-column desktop shell with D-Bus MPRIS media controls, `$XDG_RUNTIME_DIR/navivibe/queue.json` IPC for external desktop sidebars/widgets, a keyringless fallback store, and ordered shutdown cleanup.

---

## MPRIS (`AudioServiceMpris`)

### What it does
Exposes the standard `org.mpris.MediaPlayer2` D-Bus service (`packages/audio_service_mpris/`) so GNOME/KDE panels, Wayland bars (`waybar`), lock screens, and `playerctl` can view metadata and control playback (`Play`, `Pause`, `PlayPause`, `Next`, `Previous`, `Seek`, `Position`, `LoopStatus`, `Shuffle`, `Rate`, `Volume`).

> [!CAUTION]
> Keep the MPRIS bus name unchanged. Desktop shells, `playerctl`, and `tools/test_queue_bridge.fish` depend on the existing service identity (`AudioServiceMpris`).

---

## QueueBridge D-Bus control & `queue.json` IPC

### What it does
Enables external Linux panels, Quickshell/Waybar widgets, or custom scripts to read the live queue with artwork thumbnails and jump, reorder, or remove queued items (`lib/features/queue_bridge/`).

### How it works & security guarantees
- **Runtime files:** `QueuePublisher` debounces queue writes (`100 ms`) to `$XDG_RUNTIME_DIR/navivibe/queue.json` (fallback `/tmp/navivibe-<uid>` if `$XDG_RUNTIME_DIR` is unset), enforcing directory mode `0700` and file mode `0600`, alongside `128 px` PNG thumbnails cached under `$XDG_RUNTIME_DIR/navivibe/covers/`.
- **Strict privacy invariant:** `queue.json` contains track IDs, titles, artists, albums, durations, current index, flags, PID, and local cover file paths only. It **never** writes Subsonic/server stream URLs, tokens, usernames, or passwords.
- **D-Bus control interface (`com.navivibe.Control`):** Claimed at object path `/com/navivibe/Control` (`serveQueueControl` / `QueueControlObject`), exposing:
  - `GoToIndex(int32)`
  - `RemoveAt(int32)`
  - `Move(int32 from, int32 to)`
  Out-of-range indices are ignored safely without crashing.

---

## Keyringless auth fallback, file opening, and safe shutdown

- **Keyringless credential storage (`lib/core/keyringless_key.dart`):** On minimal window managers or headless sessions without `gnome-keyring` / `kwallet` D-Bus Secret Service (`2 s` probe timeout), NaviVibe automatically generates a random 32-byte key in `<appSupport>/auth.key` (mode `0600`) and uses Hive box `auth_v2_nokeyring`.
- **Single-instance & file opening (`linux/runner/my_application.cc`):** `G_APPLICATION_HANDLES_OPEN` forwards double-clicked or CLI audio file arguments from secondary launches to the running instance over `navivibe/open_files` (`open`).
- **Ordered shutdown (`lib/services/linux_shutdown.dart`):** Unregisters tray, hotkeys, and native handles cleanly in sequence on window close, avoiding GTK/Flutter tear-down `SIGSEGV` crashes.

---

## Files & verification script

- `lib/features/queue_bridge/{queue_bridge.dart,queue_publisher.dart,queue_control_dbus.dart}`, `packages/audio_service_mpris/`, `lib/core/keyringless_key.dart`, `lib/services/linux_shutdown.dart`, `linux/runner/my_application.cc`
- Live integration test script: `tools/test_queue_bridge.fish` (tests `queue.json`, `com.navivibe.Control`, and `playerctl` on a running Linux instance) and `tool/linux/smoke_test.sh` (tested in CI).
