# Devices and listening together

NaviVibe connects multiple devices belonging to your account (Session Sync, multi-account profiles, and device pairing) and offers optional social rooms (**Jam**, **Collab**, **Blend**, **People**) when you opt in.

---

## Cross-device Session Sync (`proto 4`)

### What it does
Links every signed-in device under your username over WebSocket (`WS /ws/session?...&proto=4` on `Endpoints.session`), allowing you to:
- See where playback is active via `PlayingOnChip` on Home/player bars.
- Transfer active playback seamlessly between devices using `DevicesSheet` (`showDevicesSheet`).
- Control another playing device remotely (`RemoteControlView` inside `NowPlayingScreen`, `RemoteMiniPlayer`, and `showRemoteQueue` in `lib/player/remote_queue_sheet.dart`) including play/pause/seek/volume and optimistic remote queue editing (`proto 4`).
- Enable **Send new music to** (`PlayTargetNotifier` / `playTargetProvider` in `lib/providers/play_route.dart`): tap a song on an idle device (`desktop`, `mobile`, etc.) and immediately dispatch playback to the active host device without interrupting audio locally.

### How it works & limits
- Devices hold one of four roles: `standalone`, `activeHere`, `passive` (remote-controlling another host), or `idle`.
- Handovers use a two-phase `prepare` / `ready` protocol (pre-buffering the `handoverWindow` of the first `10` songs on the target before switching audio), aligned via NTP clock-offset estimation.
- Heartbeat runs `2 / 4 / 6 s` on connect, then `25 s` (`10 s` timeout); active hosts broadcast position ticks every `7 s`. Automatically reconnects with exponential backoff and immediately on app resume.
- Inside a live Jam, Session Sync locks queue writes (`queue_locked`).
- A `.dev` build ends its name in ` · dev` in the device list, so it is not mistaken for the release app on the same phone. A name set in `sync_device_name` stays as it is.

### When the link drops
- **Commands are not lost.** Every `cmd` (buttons, transfers, `playOn`, queue edits) goes out with a ping. No pong within `3 s` replaces the link at once and sends the command again with the same `cmdId`, which the relay applies once. With no link the command is held and sent on reconnect. After `15 s` it is refused with one notice and never sent later.
- **Reconnecting is eager while someone waits.** For `15 s` after the app comes to the front, the network changes or a command is sent, attempts come at most `1 s` apart, and a first attempt that hangs is given up after `5 s`. After that the normal back-off applies.
- **A remote stays a remote for `20 s`** (`OutageHold.limit`), showing the other device's song and "Reconnecting to X…". Its buttons still mean the other device. The time does not run out while the app is in the background or frozen. After it the device becomes `standalone`, and returns to `passive` when the link is back.
- **"Play here" works without a link:** the other device's song starts here from its last known position, if it can be loaded, and the claim is delivered if the link returns within `15 s`. After a longer outage a device that still plays elsewhere keeps the seat and this one stops.
- A host that drops keeps playing and takes its seat back, as before.

### Remote buttons
Play, pause, next, previous and seek show on the remote at once (`remotePlaybackProvider`). They settle on the host's report, go back if refused, and fall back to the host's last report `5 s` after the relay accepted them. Next and previous predict a song only when it is in the known queue.

### Checks on real devices (not done yet)
1. Play on the PC and open the phone: it shows the PC's song. Lock the phone for some minutes and open it again. The PC's song should stay on screen, with "Reconnecting…" for a moment at most.
2. On the phone, tap Pause, Next and drag the playhead. The phone should react at once and the PC should follow.
3. Turn on flight mode, tap Pause, and turn it off within 10 s. The PC should pause once.
4. Leave flight mode on after a tap. One "Can't reach your other devices" message should show after about 15 s, and the phone should be usable by itself after about 20 s.
5. Switch between Wi-Fi and mobile data and move playback from the PC to the phone and back.
6. With both the release and the `.dev` app open, the device list should show which is which.

### Files
- `lib/services/session_sync_service.dart`, `lib/providers/{session_sync_provider.dart,play_route.dart,remote_queue_provider.dart,remote_playback_provider.dart}`, `lib/player/{devices_sheet.dart,remote_view.dart,remote_queue_sheet.dart,play_notices.dart,outage_hold.dart}`
- Tests: `test/services/{session_link_test.dart,session_dead_link_test.dart}`, `test/providers/{player_provider_sync_test.dart,remote_playback_provider_test.dart,shared_session_test.dart,sync_device_name_test.dart}`, `test/player/outage_hold_test.dart`, `test/widgets/remote_screen_drop_test.dart`

---

## Multi-account profiles and device pairing

- **Who's listening? (`ProfilePickerScreen`):** Stores multiple Navidrome accounts inside encrypted `auth_v2['profiles_v1']` (`!kIsWeb`; disabled on Web) so family members or secondary accounts can switch quickly from **Settings -> Account & server -> Who’s listening?**. Adding an account opens `TvPairScreen` on TV or the login dialog elsewhere.
- **Sign in another device (`SignInAnotherDeviceScreen`):** Transfers encrypted login credentials directly from a signed-in device (`Settings -> Account & server -> Sign in another device` or Desktop top-bar profile menu) to a TV or another device using `TvPairScreen`. Walks 4 steps (`enter` -> `confirm` fingerprint -> `sending` -> `sent`), supporting QR scanning on Android (`mobile_scanner`) or 6-character code entry on all native platforms (`!kIsWeb`).

### Files
- `lib/features/everyday/{profiles.dart,profiles_providers.dart,profile_picker_screen.dart}`, `lib/features/pairing/**`

---

## Social opt-in and privacy controls

Social features are **disabled by default** (`enabled: false`). Opening the **Jam** tab (`AppTab.jam`) presents an opt-in screen, or configure privacy toggles anytime under **Settings -> Social & Jam**:
- **Friends & Sharing:** Master opt-in (`/social/settings`).
- **Hide My Activity:** Hides your listening activity from friends' feeds (default `false`).
- **Hide What I’m Listening To:** Hides your live current track (default `false`).
- **Friend Alerts:** OS notifications when a friend starts listening (default `false`, Android & Windows; `30`-minute per-friend cooldown), plus **Quiet Hours** and **Muted Friends** (`prefs_v2['friend_alerts_v1']`).

### Files
- `lib/features/social/logic/social_providers.dart`, `lib/features/social/ui/social_settings_section.dart`

---

## Jam rooms, People, Friend Activity, Collab, and Blends

### What it does
- **Jam & Collab live rooms (`JamTabScreen`):** Create or join a room with a `6`-character room code (`Jam` mode where host queue rules apply, or open `Collab` mode). Polls every `1 s` with `JamClock` RTT alignment and `1.5 s` drift correction. Supports **Add to Jam**, **Skip Request** voting, queue undo (`hint_jam_queue_reorder`), and **Save queue as collab playlist**.
- **People, Reactions & Friend Activity (`PeopleSection`, `ListeningNowStrip`, `FriendActivitySection`):** Polls `20 s` when visible (`60 s` background) to show friends (`active`, `idle`, `offline`, `hidden`), lets you send emoji reactions to a friend's playing song (`showReactionSheet` -> `POST /social/react`), plays tracks from friends' history, and displays a dismissible weekly `RecapSection` / `HomeRecapSection`.
- **Collaborative Playlists, Blends & Invitations (`CollabScreen`, `BlendScreen`, `Invitations`):** Manage multi-user collaborative playlists (under Library **Collab playlists** and **Jam**), 2-person Blends with taste compatibility %, and incoming invitations (`wireNotificationTriggers` in `lib/services/notification_triggers.dart` polls Jam invites every `45 s` and Collab/Blend invites every `10 min` in foreground).
- **Share Now Playing (`naviv://song/<id>`):** Song menu **Share now playing** (when active) shares/copies a deep link pointing directly to the track.

### Files
- `lib/features/social/**`, `lib/services/notification_triggers.dart`
