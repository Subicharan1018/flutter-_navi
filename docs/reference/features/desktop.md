# Desktop (Windows and Linux)

Windows and Linux share NaviVibe's 3-column desktop shell, multi-select `SongTableSliver`, keyboard-first shortcuts, compact mini-player window mode, system tray, and single-instance audio file opening, plus OS-specific integrations on Windows.

*(For Linux MPRIS and the `QueueBridge` sidebar IPC, see [Linux sidebar bridge](linux-sidebar-bridge.md).)*

---

## Desktop 3-column shell and Mini Player

### What it does
- **3-column adaptive shell (`>= 800 px`, `DesktopLayout`):**
  - Top bar (`DesktopTopBar`, with integrated `NaviTitleBar` & custom `NaviCaptionButtons` on Windows): search box, back/breadcrumb (`BreadcrumbBar` shown when stack depth `>= 2`), Fetch activity indicator, and profile/menu button.
  - Resizable `LibraryRail` (collapsible; width persisted in `prefs_v2['desktop_rail_width']`, default `264.0`, `desktop_rail_collapsed` `false`).
  - Active tab navigator (`DesktopLibraryPage` or selected destination), featuring multi-select sortable `SongTableSliver` (persisted hidden columns in `prefs_v2['desktop_table_hidden_columns']`).
  - Optional `NowPlayingPanel` (default `340.0 px` in `desktop_panel_width`; docked side-by-side at `>= 1200 px`, overlay panel on narrower windows closing on backdrop tap or `Esc`).
  - Bottom `DesktopPlayerBar` spanning transport controls, live quality badge, lyrics toggle, queue panel toggle, mini-player toggle, volume slider, and `?` shortcuts help.
- **Desktop Mini Player (`MiniPlayerView`):** Toggle from `DesktopPlayerBar` or system tray menu. Switches between **Bar** (`360x96`) and **Cover** (`360x360`) compact always-on-top (`pinned`) windows and remembers bounds in `prefs_v2['mini_player_v1']` (kept resizable on Linux due to GTK sizing behavior).
- **Adaptive dialogs & sheets (`showPlatformSheet`):** Desktop dialogs and sheets render as pointer-anchored popup menus (`menu && isDesktop`) or centered `Dialog` windows (`<= 440x680` inside `lib/widgets/desktop_dialogs.dart`) instead of full-width mobile bottom sheets.
- **Smooth wheel & trackpad swipe:** `SmoothWheel` delivers smooth desktop mouse-wheel scrolling; `TouchpadSwipeListener` maps two-finger horizontal trackpad swipes (`minDistance=200`, `horizontalBias=2.5`) to back/forward navigation.

---

## Windows-specific integrations

Under **Settings -> Notifications & system -> Windows**:
- **Keep playing in the tray (`prefs_v2['windows_keep_in_tray']`, default `true`):** Closing the window hides NaviVibe to `DesktopTray` (`Play/Pause`, `Next`, `Previous`, `Mini player`, `Show NaviVibe`, `Quit`). Turning this off exits on window close.
- **Start with Windows (`windows_start_with_windows`, default `false`):** Registers HKCU Run key launching `navivibe.exe --minimized`.
- **Global shortcut (`windows_hotkey_enabled`, default `true`, key `'Ctrl+Alt+Space'`):** Brings NaviVibe forward from anywhere on the OS and focuses Search (`hotkey_manager`).
- **Windows SMTC (`smtc_windows`, `windows_smtc_sink_io.dart`):** Integrates track metadata and timeline into Windows' media flyout/lock screen. Uses a `350 ms` `MediaKeyGate` to deduplicate hardware media keys fired by both SMTC and keyboard listeners.
- **Explorer "Open with" & single instance:** `install.ps1` / `registerWindowsFileTypes` register HKCU audio file associations; launching a file routes `WM_COPYDATA` through `navivibe/open_files` (`windows/runner/main.cpp`, `flutter_window.cpp`) into the running instance.
- **Windows Toast notifications (`AppNotifier`):** Fires PowerShell `ToastNotificationManager` toasts stamped with AUMID `NaviVibe` when backgrounded.
- **Velopack self-updates:** `UpdatesScreen` supports Windows release checks alongside Android.

---

## Keyboard shortcuts

Press `Ctrl+/` or click `?` in `DesktopPlayerBar` (`showShortcutsHelp`) to open the built-in shortcut reference:

| Context | Shortcut | Action |
|---|---|---|
| Global playback | `Space` | Play / Pause (outside text fields) |
| Global playback | `Left` / `Right` | Seek `-5 s` / `+5 s` |
| Global playback | `Ctrl+Left` / `Ctrl+Right` | Previous / Next track |
| Global playback | `Up` / `Down`, `M` | Volume `±5%`, Mute toggle |
| Global modes | `S` / `R` / `L` | Toggle Shuffle / Repeat / Favorite |
| Hardware media keys | `mediaPlayPause`, `mediaTrackNext`, `mediaTrackPrevious`, `mediaFastForward`, `mediaRewind` | Transport & `±10 s` seek |
| Navigation | `Ctrl+K` or `/` | Focus global Search |
| Navigation | `Ctrl+F` | Filter / Find in view |
| Navigation | `Ctrl+1..6` | Switch primary tabs |
| Navigation | `Ctrl+,` / `Ctrl+/` | Open Settings / Shortcuts help |
| Navigation | `F5` / `F6` (`Shift+F6`) | Refresh / Cycle desktop focus regions |
| Navigation | `Esc`, `Alt+Left`, Mouse Back / `Alt+Right`, Mouse Forward | Close overlay or navigate back / forward |
| `SongTableSliver` | Click, `Ctrl+Click`, `Shift+Click`, `Ctrl+A`, `Del` | Select rows, select all, remove selection |

*(Also active outside text fields on wide Web layout where supported by browsers; hardware global hotkey is Windows-only.)*

---

## Files

- `lib/widgets/shell/desktop/*.dart`, `lib/widgets/shell/{mini_player_view.dart,mini_player_parts.dart,shortcuts_help.dart,breadcrumb_bar.dart,title_bar.dart}`, `lib/services/{mini_player.dart,desktop_tray.dart,windows_smtc.dart,windows_smtc_sink_io.dart,media_key_gate.dart,global_hotkey.dart,windows_startup.dart,desktop_registration.dart}`, `lib/core/{keyboard_shortcuts.dart,touchpad_swipe.dart,smooth_wheel.dart}`, `lib/widgets/{table/song_table.dart,windows_settings_section.dart}`, `windows/runner/{main.cpp,flutter_window.cpp}`
