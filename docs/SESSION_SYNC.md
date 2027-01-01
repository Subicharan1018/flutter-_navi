# Session sync (live cross-device playback)

What it is: one account, several devices (phone, laptop, TV). One of them is **playing**
(the host); the others show what it plays and control it. "Play here" or picking a device
moves playback across, carrying the playhead.

Code: server `navivibe/session.py` (FastAPI, port 5501, `wss://session.subimusic.me/ws/session`);
app `lib/services/session_sync_service.dart`, `lib/providers/session_sync_provider.dart`,
the sync parts of `lib/providers/player_provider.dart`, the pure rules in `lib/player/shared_session.dart` and
`lib/player/handover_window.dart`, UI in `lib/player/` (`devices_sheet.dart`,
`remote_view.dart`, `playing_on.dart`).

**Two halves.** The app speaks protocol 5; the server half is `tool/server/session-resume-v1`. Either works with the
other's older version. What needs the server half is marked **(server)** below.

## Model

The server is the single source of truth. Each signed-in user has one **room**:

| field | meaning |
| --- | --- |
| `epoch` | bumped only when the host changes (transfer commit, failover) |
| `version` | bumped by the server on every state change; clients never write it |
| `active_device` | the device producing audio, or none |
| track, queue, queue index, `position_ms`, `position_at_server_ms`, `is_playing` | what is playing; the position is true at the stamp |

Roles are derived, never self-declared: **host** (the one `active_device`), **controller** (online,
sends commands, silent), **passive** (online, shows state). A device becomes host only through an
explicit transfer or a "play here" gesture, never because a remote state arrived.

Rooms are keyed by the **authenticated username (lower-cased)**. A device id is per install and means
nothing outside its room: the same id under two accounts is two unrelated devices.

## Protocol

JSON text frames over one WebSocket. Connect: `wss://…/ws/session?token=…&device_id=…&device_name=…&device_type=…&proto=5`.
Native apps send the token in the `Authorization: Bearer` header instead of the URL; a browser cannot set one.
`token` is base64(`user:password`) (what the app sends) or a Navidrome JWT. A rejected token is refused
before the upgrade (HTTP 403) or closed with 4001. The server downgrades unknown `proto` values and
speaks to each socket at the level it asked for, so installed builds keep working.

| proto | who | what they get |
| --- | --- | --- |
| 1 | oldest builds | `state` (flat), `pong`. `transfer_playback`, `state_update`, `ping`, `get_state`. |
| 2 | previous builds | + `devices`, `command`/`command_result`, `release_playback`. |
| 3 | previous builds | + versioned state, `cmd`/`ack`, two-phase transfer, `exec prepare`/`ready`, NTP-style `pong`. |
| 4 | previous builds | + queue edits (`queue_insert`, `queue_remove`, `queue_move`, `queue_clear_upcoming`), `queue_locked`. |
| 5 | current **(server)** | `state` holds everything once, with `queue_rev`, and `queue` only when this socket has not been sent that revision. A client that sees a revision it does not hold sends `get_state`. An older server clamps 5 to 4. |

### Client → server
* `ping{t0}`: answered with `pong{t0, server_t}` (server ms).
* `state_update{track_id, position_ms, is_playing, queue, …, epoch}`: only from the host. A frame with another
  `epoch`, or from a non-host, is ignored and answered with the real state.
* `transfer_playback{device_id, device_name?, force?}` (proto 1/2): immediate hand-over.
* `cmd{cmdId, cmdType, baseVersion?, args}` (proto 3). `cmdType`: `play pause toggle seek next prev setQueue volume playTrack transfer`.
  `transfer` args: `toDeviceId`, `force?`, `baseEpoch?`.
* `ready{transfer_id}`: a prepared target says it has loaded the song.
* `release_playback`, `get_state`, `get_devices`.

### Server → client
* `state{epoch, version, server_time, position_at_server_ms, …fields, payload{same}}`: flat for old builds, under `payload` for new ones.
* `devices{payload:[{id, name, type, active, host, last_seen_s}]}` (proto ≥ 2), pushed on every change.
* `command{action, …}`: a controller's order, to the host (proto ≥ 2).
* `ack{cmdId, status: ok|rejected|stale|duplicate, reason?, pending?, version, epoch}`.
* `exec{action: prepare, transfer_id, epoch, position_ms, track_id, queue, queue_index, play}`: to a transfer target.
* `pong{t0, server_t}`, `command_result{ok, action, reason?}` (proto 2 replies).

## Invariants

1. Only the server bumps `version`. Only a committed transfer or a failover bumps `epoch` and changes `active_device`.
2. Absolute commands (play, pause, seek, volume) are last-writer-wins by arrival. A transfer is a compare-and-swap on
   `epoch`: if the client's `baseEpoch` is not current the answer is `stale` and the client adopts the server's state.
   This closes the transfer-versus-play race. Spotify's own documentation says execution order of near-simultaneous
   calls is not guaranteed.
3. **Echo suppression.** The player emits intents only from user actions. Applying a remote `state` goes through a path
   that sends nothing (no claim, no command, no report). A device in "passive" mode may not claim without a touch
   (`UserActivity`) or an explicit permit window (Jam). See the echo test below.
4. Only the host reports. A deposed device that still plays stops at the next state naming another host and never sends `play`.
5. Hysteresis: a second transfer within 1.5 s of one is rejected unless `force` (a person's latest gesture). An unforced
   self-claim within 8 s of another device's claim is rejected too. Claims from a person carry `force`.
6. Idempotency: the server remembers `cmdId` for 2 minutes; a repeat gets `ack duplicate` and is not applied again. The
   client resends unacknowledged commands (transfers, and anything under 15 s old) with the same id after a reconnect.
7. Accounts never mix: the room comes from the login, the token is dropped on sign-out (`resetAccount`), and a
   socket reports only for itself (a late close of an old socket cannot tear down its successor).

## Transfer

Proto-3 target: the server sends `exec prepare` (position projected to now, track, queue, play flag). The **old host keeps
playing**. The target loads the song paused at that position and answers `ready`. The server then bumps `epoch`, switches
`active_device`, broadcasts, and acks `ok`. If no `ready` arrives in 5 s, or the target drops, the transfer is rolled back
(`ack rejected timeout / target_offline`) and nothing changed, so there is no audible gap and no half-moved state.
Transfer to an offline device is refused at once (`device_offline`). Proto 1/2 targets get an immediate switch.

## Nobody is playing: the last session

What played last (song, second, queue) belongs to the account, not to a device. While `active_device` is empty:

* **Server (server).** The room outlives every device: the last state is kept on disk (one small file per user, song ids and
  titles only) and comes back paused, with no host and a higher `epoch`, after hours or a restart. Changes of song, queue or
  host are written within 5 s, everything at once on a normal stop.
* **App.** An idle device shows that session, paused, and never starts it. The song and the next few are loaded first, from the
  library on the device where it can; the rest of the queue follows in batches of 40, first what comes next, then what came
  before. Play claims the seat and sends the full song and queue, also the part still loading.
* **The newer wins** (`chooseSession`). The queue saved on a device carries the server-clock time it last played
  (`lastPlayedAtMs`, written every 5 s while playing and on pause). Older than the server's: the server's is shown. Newer
  (played offline): it stays, and the server is told once, with `as_of_ms` **(server)**. A saved queue without a time loses.
  Another account's queue is never told or compared. A queue following a Jam is left alone.
* **Before the saved queue is back** (at launch) a server session that should be shown is shown at once, and the restore then
  finds a queue and stops; one that loses to the local queue is looked at again when the restore is done.
* **An idle device reports nothing**: seeking its own old song changes nobody's session. The server refuses such frames too **(server)**.

## Leaving

A device that really closes (tray Quit, closing with "Keep playing in the tray" off, the Windows updater, Linux close) hides its
window, pauses, saves, sends the last song, second and queue, then `release_playback`, and waits at most about a second for the
answer. Closing the window into the tray while **paused** releases too, so Play on the phone plays on the phone; while playing
the PC stays the host. A crash or power loss cannot say goodbye: see *Failure cases*.

The first state on a new link only describes the past, so it never starts music. If it names this device: still playing, or it
was the host when the link dropped → it stays host and reports what is true here (paused stays paused). Otherwise the app was
closed as the host and is back: it shows the song paused at the last reported second. A *later* state naming this device means
someone moved playback here, and that plays.

## Position

Each ping gives an offset sample `serverT − (t0 + t1)/2`. The client keeps the lowest-RTT of the last eight and eases to it
(`ClockEstimator`). Playing: `position = position_ms + (nowDevice + offset − position_at_server_ms)`, clamped to the duration;
paused: `position_ms`. Controllers redraw from the formula; the host's reports stamp the server fix. With ±5 s of device clock
skew and lopsided latency the error stays under 300 ms (tested).

## Heartbeats and reconnect

* Client pings every 25 s (three quick ones at 2/4/6 s after connecting, to settle the clock). Cloudflare's tunnel drops quiet
  WebSockets after about 100 s, so a quiet socket would otherwise die. No pong within 10 s of a ping means the socket is
  half-open: close and reconnect.
* Server closes a socket silent for 60 s and marks the device offline.
* When the app comes to the front or the network changes, it pings at once and gives the answer 3 s (`checkNow`). No answer:
  reconnect immediately, instead of after up to 35 s. A link stuck opening for more than 3 s is given up too.
* The state comes with the socket. The REST copy is asked for only if none arrives within 2 s.
* While there is no link, updates are merged into one (a tick never replaces a queue), and on connect a claim always goes out
  before its update. Anything older than 15 s is dropped; the player reports afresh.
* Backoff: `0.5 s · 2^n`, capped at 30 s, full jitter, floor 200 ms; the counter resets after 30 s of stable connection.
  Auth failures retry quickly three times, then back off like everything else, so a wrong password cannot hammer the server.
* On connect the server sends the full state (small; no replay). The client reconciles: if it thinks it is host and the
  snapshot says otherwise, it stops; if the snapshot names it while it is silent, see *Leaving*: nothing starts by itself.

## Failure cases

| case | behaviour |
| --- | --- |
| host disappears (crash, kill) | 20 s grace for it to come back; then the session is **paused where the host was last heard from**, never past the song's end **(server; an older one runs on)**, `epoch + 1`, and nobody is drafted to take over. Controllers say "play here". |
| two devices play at once | the first claim wins; the second gets `claim_cooldown` / `stale` and adopts the server state. |
| socket drops mid-command | the command is resent with its id after reconnect; applied once. Not delivered in 15 s: refused with a notice. |
| half-open peer | a playing host silent for 27 s (it reports every 7 s) is let go **(server; before: 85 s)**; other devices after 60 s; a client notices in 10 s, or 3 s on resume and after sending a command. |
| the relay restarts under a playing host | the music goes on; the host takes the empty seat again and the others follow. |
| two devices play, one was offline | the server's host keeps playing and the one that comes back stops. |
| unknown / old build | speaks proto 1/2; never sent new frame types. |

## UI

* **Playing on** chip on Now Playing ("Playing on Android TV (MiTV-MOOQ1)" or "This device is the host") and a remote mini player
  on every non-host device (their song, play/pause/next sent to the host).
* **Devices sheet**: every connected device with its real name (`device_info_plus`: model, `Android TV (model)`,
  `Windows PC (computer name)`), type icon, `This device`, `Host · playing now`, last seen when quiet, tap to transfer; offline and
  connecting states with *Try again*.
* **Remote control view** replaces Now Playing while another device plays: its cover, title, live playhead, seek, previous/play/next, volume, *Play here*.

## Tests

* Server (`navivibe/tests/test_session_sync.py`, `test_session_proto3.py`): per-user isolation incl. same device id under two accounts and
  username casing; transfer races (two at once, during pause, play during transfer), compare-and-swap, timeout and drop rollback,
  deposed-device reports, failover, grace reconnect, half-open sockets, 50-reconnect storm without a double-applied command, old builds
  next to proto 3, hysteresis and the claim guard. Virtual time, fake sockets.
* App (`test/services/session_protocol_test.dart`, `session_v3_test.dart`, `test/providers/player_provider_sync_test.dart`, `test/goldens/remote_test.dart`):
  account switch (token, orphan socket, in-flight connect), pings with `t0`, clock estimator under skew, ack/stale/duplicate, resend after
  reconnect, version ordering, prepare/ready, **echo** (applying remote state sends nothing), reconcile after restart, backoff and
  heartbeat timing (fake async), claim gate (no touch, touch, permit window).

## Live scenarios (real client, real relay)

`tool/live/session_live_test.dart` drives the real `SessionSyncService` against the real `session.py` over real
WebSockets. The relay is a throwaway copy with fake auth (`tools/session_sim/run_sim.py`, token = base64(`user:sim`)), reached through
an SSH tunnel; only the reconnect grace is shortened (4 s) for the outage scenarios, every other timing is production. Nothing touches
production data or credentials. Run: start the sim on the server, tunnel its port, then
`SESSION_SIM=http://127.0.0.1:5599 flutter test tool/live/session_live_test.dart` (fails fast without the variable; it lives outside test/ so CI never runs it).

| # | scenario | result | evidence |
| --- | --- | --- | --- |
| S1 | two devices of one account see each other with real names and roles; another account sees none of it | PASS | names/types listed, host flag reaches the laptop, vijay's list holds only its own device |
| S2 | play on A, B shows it and controls it | PASS | pause/play/seek/volume/next reached the host in 8-47 ms; B saw the pause at once |
| S3 | "Play here" hands over with no gap | PASS | host stayed A and `pending` during B's 600 ms load; one epoch bump; A told it was deposed; 716-744 ms end to end |
| S4 | three devices claim at the same instant | PASS | one host for 12 s, one host change, both losers told no |
| S5 | host leaves for a moment / for long | PASS | inside the grace it stays host (same epoch); past it the session pauses at the played position, epoch+1, nobody drafted; reconnecting host reconciles |
| S6 | network drop | PASS | noticed in 25 ms, reconnected 445 ms later (645 ms total), seat kept, reports flow again |
| S7 | account switch on one device | PASS | old account's devices/state vanish at once, new room has only its own, admin lost the laptop, no cross-account commands |
| S8 | 10-minute idle soak, production timings | PASS | 40 samples, never dropped, host never released, clock offset/rtt measured (rtt 10 ms) |
| S9 | 50-reconnect storm resending one command | PASS | applied exactly once |
| S10 | proto 1 and 2 clients next to proto 3 | PASS | proto 1 received only `state`/`pong`; their reports reach the new client |
| S11 | wrong credentials | PASS | 7 refusals in 20 s (three quick retries, then backoff); recovers on its own when the password is right |

### The last session, end to end (2026-12-24)

`tool/live/session_resume_live_test.dart` starts its own relays on this machine (production timings, sign-in stubbed) and drives
the real `PlayerNotifier` and `SessionSyncService` through a proxy that can cut or freeze the link. Audio is faked. Set
`SESSION_SERVER_NEW` and `SESSION_SERVER_OLD` to folders with the patched and the unpatched `navivibe` package.

| # | scenario | measured on localhost |
| --- | --- | --- |
| 01 | clean quit, phone open | on the phone after 438 ms (first run in the process), same millisecond; the PC free to close by then |
| 02 | process killed | told after 22.3 s, at 69,018 ms (killed at 69,019) |
| 03 | link goes silent | told after 25.1 s, at 67,034 ms (died at 69,041; the last report is up to 7 s old) |
| 04 | all closed, phone opened later | song after 540 ms, 200 songs after 775 ms (both include connecting) |
| 05 | relay killed and started again | whole session 329 ms after the phone opened (includes connecting) |
| 05b | relay restarts under a playing PC | live again 27 ms after it was up; the music never stopped |
| 06 | both open at once | both ready after 338 ms; no host, nothing plays |
| 07 | played offline, then back | on the PC 116 ms after the phone was back online |
| 08 | queue following a Jam | 146 ms, the lock does not come along |
| 09 | account switch | nothing crosses |
| 10 | build with protocol 4, new relay | works as before; it cannot say goodbye, so 24.6 s, at the right millisecond |
| 11 | new app, old relay | clean quit 287 ms; Play keeps all 200 songs |
| 12 | one report to a listener, 500 songs | 25,720 bytes → under 450 of JSON; on the wire, compressed, 2,808 → 39 |

What the earlier live run found and fixed: after a reconnect the client replaced the socket's snapshot with the REST copy, which had no epoch
(client now keeps the newer snapshot; the REST snapshot also carries epoch/version now, `export/session-fix3`); a token that stopped working
was retried forever (the client now asks for the credentials again after two failed connects).

Not covered by this harness: Cloudflare's own idle handling of the tunnel (the soak ran over SSH), Android Doze and screen-off, wifi/cellular
switches, the real phone and TV. Those need the devices.

## Not done yet

* A separate `hello` frame (`lastVersion`, `lastEpoch`) and a distinct `report` frame: the token rides the URL and the host reports with
  `state_update` plus `epoch`. Behaviour is the same; a later cleanup.
* `volume`, `shuffle`, `repeat` are not part of the shared session state yet (volume is a command).
* Android: the host's socket surviving screen-off and Doze relies on the audio service's foreground service; a 10-minute screen-lock soak
  on real hardware is still to be run.

## Sources

* Spotify Web API, *Transfer Playback*: https://developer.spotify.com/documentation/web-api/reference/transfer-a-users-playback
  (transfer is asynchronous; ordering of near-simultaneous calls is not guaranteed).
* Spotify Web API, *Rate limits*: https://developer.spotify.com/documentation/web-api/concepts/rate-limits
* Cloudflare, *WebSockets*: https://developers.cloudflare.com/network/websockets/ and community threads on the roughly 100-second
  idle timeout of proxied WebSockets (from the design research; not re-verified here).
