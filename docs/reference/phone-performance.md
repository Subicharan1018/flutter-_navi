# Phone performance: measurements

Baseline taken on 2026-12-31, before any fix. Measure again the same way after each change.

- **App:** release 3.7.0. **Phone:** 8 cores, Android 16, 120 Hz screen, USB power, on mobile data.
- **Processor figures** are percent of one core. "Work" is processor time used by one action.
- Most rows are one to three readings, so treat them as sizes, not exact values.

## Songs

| Action | Time until the sound changes | Verdict |
|---|---|---|
| Pause | 0.06 to 0.11 s (5 readings) | Good |
| Resume | 0.07 to 0.14 s (5 readings) | Good |
| Next, song already preloaded | 0.30, 0.30, 0.72 s | Good |
| **Tap a song that is not preloaded** | **1.9, 2.0, 6.1 s** | **Slow** |

After such a tap the old song stops within 0.4 s, so the rest is silence. The split is under Profile results.

Playback uses 9 to 11% of a core after the first 15 seconds. Most of it is Android's own player.

## Screens and covers

| Action | Result | Work |
|---|---|---|
| Library menu | Settled in 0.35 s | 0.25 s |
| Songs list | List at once, covers filled within 1.5 s | 0.6 s |
| Albums | Spinner first, covers filled within 1.6 s | 1.5 s |
| One album | Grey rows first, filled within 1.8 s | 1.3 s |
| Playlist of about 2,100 songs | Grey rows first, one 0.32 s gap without a new frame (not a freeze, see below), ready within 1.5 s | 1.9 s |
| Fast scroll, playlist | Covers grey while moving, still missing at 1.8 s, filled by 3.4 s | **5.9 s** |
| Fast scroll, songs | Mostly grey at 1.6 s, filled by 2.9 s. One 0.28 s freeze | **5.6 s** |
| Fast scroll, albums | **Most covers still missing after 3 s** | **5.8 s** |
| Fast scroll, songs already seen | Grey again while moving, filled by 2.1 s | **5.2 s** |

A fast scroll is four quick flings. The app uses about a full core for the whole of it.

**Seen covers cost as much as new ones.** The last repeat pass downloaded nothing, so this is not the network.
The likely cause is the in-memory picture limit: phones keep 60 pictures (`lib/main.dart`, set in two places).
A few screens of covers pass that, so they are read from disk and decoded again. Desktop already uses 400
(see [Windows scrolling](../WINDOWS_SCROLL_PERFORMANCE.md)).

Where the work went in one fast scroll (4.8 s in total): main thread 2.0 s, drawing thread 1.3 s, Dart workers
about 0.45 s, picture workers about 0.26 s, cover database 0.17 s. The rest is spread over many small threads.

## Work while nothing is touched

| Screen | Processor | Verdict |
|---|---|---|
| **Home** | 54 to 64% | **Bad**, redraws 60 times a second without stopping |
| **Stats**, top | 47 to 52% | **Bad**, same |
| Now Playing with ASCII art, playing | 46% (about 10% of that is playback) | Heavy |
| Now Playing with ASCII art, paused | 1% | Good |
| Shuffle, Jam, Library, a playlist | 1% or less | Good |
| App in the background, not playing | About 4% | Fine |

Likely causes, from reading the code and not yet proven: the endless cover pan (`Drift`) on the Weekly Mix card
has no off-screen check, and the Stats card runs an `AmbientLoop` background.

## Start, memory and frame rate

- **App start:** 1.9 s from closed. The processor stays busy for several seconds after that. One contributor may be
  the update check, which hashes the installed app file (about 34 MB) in Dart on the main isolate.
- **Memory:** 176 MB (PSS) after start.
- **Frame rate:** scrolling is steady but capped at 60 frames a second on a 120 Hz screen.

## Profile results

Taken on 2026-12-31 with a profile build of `905a53e` installed as the `.dev` app on the same phone.

- **Home, proven.** Before scrolling, Home drew 0 frames at rest. After scrolling down and back to the top it drew 262 in one
  recording of a few seconds, at rest. The only app code running was the `Drift` pan (`lib/core/motion.dart`), used by Weekly Mix.
- **Fast scroll through songs** (214 frames, 4 s): drawing thread 0.90 s, building and laying out rows 0.51 s, picture
  decoding 0.25 s on worker threads. About 5,300 small messages also reached the main isolate: secure network reads, file
  checks and the cover database. One frame costs about 4.2 ms to draw and 2.5 ms to build, so 120 frames a second is
  possible on this phone.
- **Playlist of about 2,100 songs, two openings:** the longest single frame took 42 ms to build and 50 ms to draw. Nothing
  blocked for 0.3 s, so the earlier gap was most likely waiting for the list.
- **Frame cap:** the `.dev` app is capped at 60 as well.
- **Song start:** nine taps on mobile data took 1.3 to 7.7 s, median 2.9 s (the app's own `FirstAudioProbe`). In the first five the app spent at
  most 0.2 s before asking for the song. The rest is waiting for data. Four were split further:

  | Total | New connection | Server's first reply | Rest: fetching and buffering the first audio |
  |---|---|---|---|
  | 1.3 s | 0.3 s | 0.3 s | 0.7 s |
  | 1.4 s | 0.4 s | 0.3 s | 0.7 s |
  | 3.9 s | 1.7 s | 0.7 s | 1.6 s |
  | 5.1 s | 1.2 s | 1.9 s | 2.0 s |

  Server reply includes the mobile network's round trip, so it is not all server time. The files were 6 to 42 MB.

## Correct fixes, from code and documentation

Baseline research on 2026-12-31. See the implementation checks below for subsequent changes. "Confirmed" means read in the code or docs and matching the
measurements. "Open" means it needs a profile build on the phone before any change.

1. **Covers in lists.**
   - Confirmed: Flutter already delays covers during fast scrolls. `ScrollAwareImageProvider` waits while the speed is
     above one screen length a second, unless the cover is already in memory. Adding our own skipping would repeat that.
   - Fix for seen covers: hold more in memory. A row cover is about 70 KB decoded, so 25 MB fits about 350 and the
     limit of 60 is what bites. A three-column album cover is about 0.5 MB, so 25 MB fits only about 50.
     Albums need a larger byte limit too, chosen by phone memory. Keep today's limits on low-memory phones.
   - New covers will still be grey during a fast scroll. A tiny preview is the only way round that.
   - Profiled: drawing is the largest cost, then building rows. The blurred dock is redrawn on every frame and is the first
     suspect for drawing, not proven. Next is the cover cache, which asks a database and checks files for every cover.
     A cache that finds a cover by its file name needs no database.
2. **Home and Stats at rest.**
   - Confirmed: `AmbientLoop` (Stats) limits its value to 30 a second but keeps a `Ticker` running, and a running ticker
     makes Flutter send a whole frame on every screen refresh. That matches the measured 60. A `Timer`, as in
     `ArtworkField`, would really halve it. A still picture costs nothing.
   - Confirmed: `Drift` (Weekly Mix) has no on-screen check, and Home sections stay built once reached, so it keeps running
     out of sight. Every frame also redraws the blurred dock.
   - Fix: hold both still, or move only briefly when the card appears. Proven for Home by the profile above.
3. **Starting a song that is not preloaded.** The wait is the network, not processing.
   - Confirmed: `LockCachingAudioSource` in just_audio makes a new `HttpClient` for every song, so every tap pays for a new
     secure connection (0.3 to 1.7 s). Other requests reuse open ones in 0 s. Fix: fetch songs through the shared connection,
     including the saved-head path. At baseline, `HeadStartSource` used `PlayCache`, which also created a fresh Dio client per request.
   - The player waits for 1.5 s of audio before starting (`bufferForPlaybackDuration`). Less would start sooner, with more
     risk of a stall on a weak connection. Test about 0.5 to 0.8 s.
   - Fast Start exists for this and is off by default, because listeners heard the quality change (`cf288e6`). A lower
     Cellular Quality also cuts the wait. Both are the owner's choice.
   - Not measured: Wi-Fi, and Fast Start on.
4. **Opening large playlists.** No fix needed for a freeze: the profile found none.
5. **ASCII art.** Confirmed: it steps and draws on every refresh through a `Ticker`. Fix: drive it from a timer at 24 to 30
   a second. Letters are already drawn in one call, so there is little else to gain.
6. **120 frames a second.** Flutter issue 160952 is open. Flutter's team says the phone maker decides. Some people report
   that asking for the high display mode works, others that it does not. Test on the phone, and do it after 1 and 2,
   because endless animations would otherwise run at 120 and cost up to twice as much.

## Implementation checks on 2026-12-31

The original measurements above are the phone baseline. ADB reported no connected device during the follow-up.
**Not verified on phone**. The after column uses local Flutter tests with a fake clock, a loopback HTTP server
and generated images. No new CPU, PSS, tap-to-sound or scroll-time readings are available.

| Work | Before | After in local tests |
|---|---|---|
| Home Weekly Mix | Repeating 16 s pan, continued after scrolling away | One 1.8 s pan, then still. Stops out of view and resumes only the unused part. |
| Stats background | Display-rate ticker, about 60 frames/s on the test phone | 33 ms timer, no continuous frame callback |
| Playing ASCII | Display-rate ticker | 30 timer wakeups/s at most in steady state, one pending frame at a time, using its display timestamp |
| Two consecutive uncached Android streams | Separate clients, new connection took 0.3–1.7 s on mobile data | Two requests on one socket in the local test. Constructing 100 sources sent zero requests. |
| Row covers, 200 distinct 138 px squares | 60 cached, 4.36 MiB | 200 cached, 14.53 MiB |
| Album covers, 90 distinct 360 px squares | 50 cached, 24.72 MiB | 90 cached, 44.49 MiB |

The two cover tests run separately against Flutter's ImageCache. They measure decoded RGBA bytes retained
for a reverse scroll. SongTile uses 46 logical pixels. CoverArt requests the displayed width times pixel
ratio for file and network images, preserving aspect ratio. At 3x, 46 and 120 logical pixels give the
two sizes above. The old item and byte caps each caused eviction. This reproduces cache misses locally,
but does not establish how much of the original 2.1 s repeat scroll was spent reloading those images.
Ordinary Android devices now retain at most 300 images or 48 MiB, up from 60 or 25 MiB. The extra budget
is at most 23 MiB for cached entries. Live images and other app memory are separate. Low-RAM Android and TV
keep their 30-image, 12 MiB startup budget across settings rebuilds. Flutter still handles fast scrolling.

PlayCache now uses the shared pool for ordinary playback, prefetch, saved heads and seeks. A socket idle
for 60 s can close. Cancelling an in-progress download closes its socket too, so tapping another song
while the previous one is downloading may require a new connection. There are no keep-alive requests.
Connection reuse was verified on loopback only. A phone speed gain has not been measured.

If the pooled request produces no audio bytes for 3 s, a second request starts on a fresh connection.
A transport failure before the first byte starts that request immediately. The first usable response wins
and the other is cancelled. A slow original can still win, including the 6 s loopback case. The first-byte
deadline is 12 s across both attempts. HTTP errors terminate the request and skipping cancels both paths.
Saved-head resumes and distant seeks use the same rule and preserve the requested offset.
The first response supplies type and length. A blocked response body still allowed two readers to play
its prefix before the writer finished. Tests also checked an interrupted transfer resuming at byte 1,024,
a far seek with and without origin range support, an unknown-length transcode, skip cancellation and
reading a finished file offline. A server ignoring ranges must send the prefix again. Unknown-length
responses use the proxy's non-range mode until cached. Fast Start defaults, audio quality and the 1.5 s
playback buffer are unchanged. Actual Android decoder, downloaded-file and device resume behavior still
need a device check.

## Where Rust fits

Worth it, for less work or memory on the phone:

| Job | Today | Why Rust helps |
|---|---|---|
| Applying an update patch | Dart, whole files in memory, 165 MB peak and 1.2 s on a PC | Can stream, so far less memory |
| Covers of songs stored on the phone (small copies for the player) | Dart decoder at full size | 4 to 10 times faster in the Windows version |
| Reading tags while scanning device songs | Dart, 22.6 ms for 32 files on a PC | 7.5 ms, but it changed artist and bitrate fields, so that must be fixed first |
| Checking the installed app file at start | Dart on the main isolate, 383 ms on a PC | 18.5 ms native. Android's own `MessageDigest` does this without Rust |

Not worth it: list covers (Flutter's decoder is already native and was about 5% of the scroll), playback (Android's player is
native), animations, song start, JSON and screens. The same crate could serve Windows and Android. Phone timings are not
measured, and the Rust Android targets are not installed on the build PC.

Sources: [Flutter issue 160952](https://github.com/flutter/flutter/issues/160952),
[ScrollAwareImageProvider](https://api.flutter.dev/flutter/widgets/ScrollAwareImageProvider-class.html),
[ImageCache](https://api.flutter.dev/flutter/painting/ImageCache-class.html),
[Android frame rate](https://developer.android.com/media/optimize/performance/frame-rate).

## Not measured

- Playback with the screen off, and on Wi-Fi.
- Song start on Wi-Fi or with Fast Start on.
- Now Playing without ASCII art while playing.
- Search, lyrics, downloads and songs stored on the device.
- Battery use per hour. The battery report's processor total is mostly charged to wakelocks, so do not read it as app work.
- Any other phone.

## Phone follow-up on 2027-01-01

Android 16, profile build of the working tree on combined/3.0 at 905a53e, installed over the previous
`.dev` build. The release app was left alone. The phone was on USB power at 12% charge. These are
short samples from one run. Earlier “not verified on phone” notes refer to the pre-device checks.

| Screen | Follow-up observation |
|---|---|
| Home after the Weekly Mix pan settled | 0 frames in 3.2 s, 1.2% of one core |
| Home after scrolling back up | 2 frames in 4.2 s, 1.9%. Later 0 frames in 5.3 s, 0.8%. |
| Stats, top card visible | 30.3 displayed frames/s and 34% CPU. Another sample was 37%. |
| Stats, card offscreen | 0 frames in 3.2 s, 1.2% CPU |
| ASCII while playing | 31.5–31.8 displayed frames/s. CPU was 60.6% early and 36.5% later. |
| ASCII after pausing | 0 frames in 3.3 s and 0.6% CPU |

CPU uses process user and system ticks at 100 ticks/s. Frame samples use the app's SurfaceView
BLAST layer in SurfaceFlinger. They include all content in that layer. The initial Home samples
during startup were much busier (99–148% CPU). The settled figures exclude that activity.
The continuous redraw after leaving Weekly Mix did not recur. These measurements do not establish
battery savings or a consistent reduction in ASCII CPU use.

**Playback.** Six Wi-Fi row taps gave 899, 722, 519, 714, 245 and 750 ms to the app's first-audio
marker (median 718 ms). The last three were nonadjacent rows in quick succession. This marker tracks
player position, not acoustic output. Cache state was uncontrolled. The earlier nine taps used mobile
data, so no startup speed gain can be inferred. Seeking to about 2:22 and back to 0:14, pausing,
resuming and tapping Next three times rapidly all showed the expected selection and position changes.
During Wi-Fi to cellular handover the first track progressed and the next selection on cellular
reported 419 ms, possibly preloaded. Wi-Fi was restored and verified as the default network.
The original Cover visual was restored and playback left paused.

**Covers and memory.** After four flings, new song and album covers were grey about 0.3 s after
the last fling and visible at the sample around 1.8 s. On the reverse pass song covers were
visible at 0.3 s and album covers by 2.3 s. Times are approximate screenshot samples, not exact
completion times. Total app PSS was about 253 MiB shortly after launch, 272 MiB after scrolling
songs, 265–274 MiB around album scrolling and 290 MiB at the end after playback and navigation.
The earlier 176 MB reading was from a release build. This run cannot isolate the cache's impact on PSS.

## Phone test still to do

- Compare cold, warm and active-download starts on the same network with verified cache state.
- Confirm far seeking, rapid skipping and network handover with transport traces and audible timing.
  Dead sockets and exact cancellation behavior were tested on loopback only.
- Measure Home and Stats battery drain over longer unplugged runs.
- Repeat cover scrolling and total memory measurements under matched build and cache conditions.

## How to measure again

Ask the owner first: skipping songs adds plays to the listening history.

- **Sound changes:** note the time before `adb shell input keyevent 127` (pause), `126` (play) or `87` (next), then
  compare it with the `event:started` and `event:paused` lines in `adb shell dumpsys audio`.
- **Frames:** `adb shell dumpsys SurfaceFlinger --latency-clear '<layer>'`, act, then `--latency '<layer>'`. It holds the
  last 127 frames, about 2 seconds.
- **Processor:** read fields 14 and 15 of `/proc/<pid>/stat` before and after. For threads, use `/proc/<pid>/task/*/stat`.
- **Check the screen** with `adb exec-out screencap` after each step. Two runs were thrown away because a tap had
  opened a different screen.
