# Shared handoff log (Claude, Codex, Antigravity)

Every agent working on this repo reads this file before starting, and appends an
entry when it finishes (see [AGENTS.md](../../AGENTS.md#shared-log-all-agents)).
Newest entries go at the top. Keep each entry short and factual.

**Public repository:** no IP addresses, hostnames, usernames, tokens or `.env` values.

## Entry template

```
### YYYY-MM-DD · <agent> · <branch or "main">
- Did: what changed (files or feature), and the commit if pushed.
- Verified: the exact commands and pass/fail counts, or "not verified".
- Open: what is unfinished or needs a decision.
- Release: `[skip release]` or a normal push.
```

---

### 2027-01-01 · Claude · combined/3.0 · reviewed, merged and pushed to main
- Reviewed and merged the two entries below: Codex's Stats and ASCII round, and the handover fix.
- Verified on the merged code: `flutter analyze --no-pub lib test` clean. `flutter test --no-pub --exclude-tags golden` 3,162 passed, 0 failed, 0 skipped. Goldens 46 failed, the same test names as before the merge.
- Open: moving playback between real devices is **not verified**. Steps are in devices-and-listening-together.md.
- Release: normal push.

### 2027-01-01 · Codex · combined/3.0 · Stats, ASCII and startup trials
- Stats now reuses the cover at 15 fps for one 24 s cycle. Android ASCII uses 24 fps at unchanged density. Removed queue title logging in NaviAudioHandler. Added animation and loopback playback tests. See docs/reference/phone-performance.md for profile tables and trade-offs.
- Rejected extra boundary, atlas cull, persistent file reader and earlier prefetch after comparisons. Kept 1,500/3,000 ms buffers. Moving Stats and cached ASCII exceeded CPU goals. Shorter mobile buffers and 750 ms comparison not verified. Owner stopped measurements.
- Verified: `flutter analyze --no-pub lib` clean. `flutter test --no-pub --exclude-tags golden` 3,122 passed, 0 failed, 0 skipped. `flutter test --no-pub test/goldens` 286 passed, 46 failed, 42 skipped. Same 46 image names as previous local baseline. No golden updates.
- Device: restored normal arm64 profile .dev in place after USB reconnection. Launch succeeded, installed APK hash matched the local build, temporary benchmark flags absent, Wi-Fi active. No further playback or measurements. No release app changes, commit or push.

### 2027-01-01 · Claude · claude/handover-live-da911b · moving playback between devices
- Did (app only): a command sent on a dead link now pings with it, replaces the link within 3 s and is resent with the same `cmdId`. Held commands are refused after 15 s with one notice. A remote keeps the other device's song and a Reconnecting banner for 20 s after a drop (`lib/player/outage_hold.dart`; the time does not run out in the background), and "Play here" works without a link. Play, pause, next, previous and seek show at once (`lib/providers/remote_playback_provider.dart`). After a wake or a tap, reconnect attempts come within 1 s for 15 s. `.dev` builds end in `· dev` in the device list. Notices now also show over the full-screen remote, and only once.
- Verified: `flutter analyze --no-pub lib test` clean. `flutter test --no-pub -j 10 --exclude-tags golden` 3,157 passed, 0 failed, 0 skipped (40 new tests, no existing expectation changed). `flutter test --no-pub -j 10 test/goldens` 286 passed, 46 failed, 42 skipped; all 46 failure image names match the existing baseline.
- **Not verified** on real devices, the real relay or a real frozen phone. Steps to try are in devices-and-listening-together.md.
- Open: a phone that starts "Play here" during an outage longer than 15 s stops if the other device still plays when the link returns (server rule, unchanged). No background service was added to keep phones connected; that is the owner's decision. An older relay (protocol 2) still drops a tap with no link, but now says so.
- Release: `[skip release]`, not pushed.

### 2027-01-01 · Codex · combined/3.0 · Android profile measurements
- Built with `flutter build apk --profile --no-pub` and updated only the authorized .dev app in place. Tested Home, Stats, ASCII, song and album scrolling, six Wi-Fi taps, seeks, rapid skips and cellular handover. Restored Wi-Fi and Cover, paused playback. No direct server access, commit or push.
- Home settled to 0–2 frames per sample. Stats showed 30.3 fps and stopped offscreen. Six Wi-Fi taps had a 718 ms median, with unknown cache state. See phone-performance.md for CPU, PSS, timing and limits. No claim of startup speed or battery improvement.
- Documentation only in this follow-up. No new analyze or suite runs. Prior results below. Matched cold starts, audio output timing, transport traces, unplugged battery use and matched memory comparison remain unverified.

### 2026-12-31 · Codex · combined/3.0 · final phone performance checks
- PlayCache now starts one fresh connection after 3 s without audio or immediately on a pre-byte transport failure. Added a two-socket loopback check that the retry bypasses an idle pooled socket and leaves it usable. Adjusted timing checks. Fixes 1, 2 and 4 unchanged.
- `flutter analyze --no-pub lib` clean. `flutter test --no-pub --exclude-tags golden` 3,117 passed, 0 failed, 0 skipped. `flutter test --no-pub test/goldens` 286 passed, 46 failed, 42 skipped. All 46 failure image names matched the existing baseline, including the seven in testing.md.
- Updated phone-performance.md with cancellation limits and the remaining device checklist. Results are **not verified on phone**. No phone speed gain claimed. No live server access, commit or push.

### 2026-12-31 · Codex · combined/3.0 · stalled audio connections
- Changed only PlayCache production code. Race one private connection after 2 s without bytes or immediately on transport failure. The first body wins, with a 12 s overall first-byte deadline. Saved-head resumes and far seeks retain their range. HTTP errors and skips stop retries. Updated phone-performance.md with socket cancellation limits.
- Reproduced four failures before the fix. `flutter test --no-pub --exclude-tags golden` passed 3,116, failed 0, skipped 0. After a null-aware header style correction, `flutter analyze --no-pub lib` was clean and `flutter test --no-pub test/services/pooled_audio_test.dart test/services/play_cache_test.dart test/services/play_cache_head_test.dart` passed 38, failed 0, skipped 0. `flutter test --no-pub test/goldens` passed 286, failed 46, skipped 42. Same 46 failure images by name, including all seven in testing.md.
- Loopback only. Startup latency and socket behavior not verified on phone. No live server, commit or push.

### 2026-12-31 · Codex · combined/3.0 · phone performance
- Weekly Mix pans once for 1.8 s and stops outside its view. Stats and ASCII use timer-paced updates. Other instruments retain vsync. Android streaming joins the pooled PlayCache writer. Ordinary Android decoded cache now holds up to 300 images or 48 MiB, constrained devices 30 or 12 MiB.
- Verified `flutter analyze --no-pub lib` clean. `flutter test --no-pub --exclude-tags golden` 3,105 passed, 0 failed, 0 skipped. `flutter test --no-pub test/goldens` 286 passed, 46 failed, 42 skipped. Matched all 46 pre-existing failure image names, including the seven listed in testing.md. No golden references changed.
- Local HTTP and generated-image results in docs/reference/phone-performance.md. ADB saw no device, so not verified on phone. Check idle CPU, real starts and seeks, scrolling and PSS on a profile build with permission. No live server access, commit or push.

### 2026-12-31 · Claude · phone performance baseline
- Did: measured release 3.7.0 on a connected phone and wrote `docs/reference/phone-performance.md`. No app code changed. Pushed Codex's matching, shuffle and cover decoder work as `905a53e`.
- Verified before that push: `flutter analyze` on lib and test clean. App tests 3091 passed, 0 failed, 0 skipped. Goldens 286 passed, 46 failed (all known), 42 skipped. Windows release build has the cover DLL. Rust test 1 passed.
- Also profiled `905a53e` as the `.dev` app on the phone. Proven: Weekly Mix's `Drift` keeps Home redrawing, and song start is network wait with a new connection per song.
- Open: no fix is built. Follow the fix list in that document. Screen-off playback, Wi-Fi and Fast Start on are not measured.
- Release: `905a53e` was a normal push. The document is not committed yet.

### 2026-12-31 · Codex · library matching, merge shuffle and Windows cover decoding
- Matching folds accents in one pass and reuses normalized strings during a scan. Large merge shuffles assign the same positions using a Fenwick tree. On 5,000 generated tracks, paired Windows AOT medians were 71.88 to 9.95 ms for matching and 23.98 to 1.87 ms for 500-group merges. Compared 30,000 strings, 200 matches of generated libraries and 1,000 seeded shuffles with the previous implementation. All agreed.
- Windows x64 with Cargo bundles the Rust JPEG worker. Other platforms, unsupported images and absent DLLs fall back to Dart. The packaged DLL was 4.25 to 10.14 times faster across six timed samples. Peak RGB drift across 22 generated JPEGs was 3/255. See native/cover/README.md. Rust metadata parsing was faster but changed artist and bitrate fields, so the released reader remains unchanged.
- Verified `flutter analyze --no-pub lib` clean. `flutter test --no-pub --exclude-tags golden` passed 3091, failed 0, skipped 0. `flutter test --no-pub test/goldens` passed 286, failed 46, skipped 42, identical baseline failure names. Windows and web release builds passed. Rust release test passed 1, failed 0, skipped 0. Clippy and benchmark analysis clean. Android and real library performance not verified.

### 2026-12-31 · Codex · Smart Shuffle mood contours and lyric translation
- The map draws measured song density separately from the draggable selection. Edge labels choose dense groups, and refreshing with sparse results preserves an active mood. Returning to a pending song promotes its job again and ignores old status polls.
- Private backend installed and hash checked against 4519b80. Primary capacity errors now defer that route for at least a minute, respecting longer waits. The owner will restart. The offline worker verified night boundaries, play-count order, interruption and resume. An isolated queue with simulated primary overload and the free fallback returned and cached all four invented language samples. One earlier Telugu check missed an exact phrase. Live overnight behavior, real-song accuracy and device playback not verified.
- `flutter analyze --no-pub lib` clean. `flutter test --no-pub --exclude-tags golden` passed 3088, failed 0, skipped 0. `flutter test --no-pub test/goldens` passed 286, failed 46, skipped 42 on repeat, identical failure names to baseline. First run 285/47/42. The additional wide ASCII picker passed alone and on repeat. No golden files changed. Private `python -B -m pytest -q -p no:cacheprovider navivibe/tests/test_lyrics_v4` passed 93, failed 0, skipped 0.

### 2026-12-29 · Codex · background lyrics and mood heatmap
- Background translation requests return a job ID. The app polls while the lyrics are active and displays completed line counts, cooldowns and final results. The private backend keeps exact repeats aligned, prioritizes the current selection between batches and processes unattended requests from 22:00 to 06:00 India time by descending play count. Only songs requested through Lyrics enter this queue. Older clients keep synchronous behavior.
- Smart Shuffle displays density for the current measured recommendations and filters playback to the selected neighbourhood. Narrow views preview during dragging and apply the filter on release. Reset restores the original picks.
- Verified `flutter analyze --no-pub lib` clean. `flutter test --no-pub --exclude-tags golden` 3082 passed, 0 failed, 0 skipped after restoring narrow layout. Focused Flutter suite 72 passed. Temporary screen checks passed on two viewport sizes. `flutter test --no-pub test/goldens` 286 passed, 46 baseline failures, 42 skipped on repeat. The first run had 285 passes, 47 failures and 42 skips. The extra wide ASCII failure passed alone.
- Private backend installed at `6074d2b`. Offline `python -B -m pytest -q -p no:cacheprovider navivibe/tests/test_lyrics_v4` passed 80, failed 0, skipped 0. Isolated Flask and free provider checks with invented lyrics confirmed the 202 response, fallback, completed translation and cache. Owner handles restart. Live overnight processing and hardware not verified.
- Normal app release at d4202db. No backend source included.

### 2026-12-29 · Codex · distinguish local throttles and provider failures
- UI distinguishes local bursts, provider limits and rejected requests. Fractional waits round up. Private backend installed separately. Mandatory reasoning caused HTTP 400. A synthetic check on the free alternate returned HTTP 200 at zero cost during upstream congestion. Owner handles restart. Real songs and devices not verified.
- Verified `flutter analyze --no-pub lib` clean. `flutter test --no-pub test/lyrics/lyrics_tools_test.dart test/player/lyrics_motion_test.dart` 31 passed, 0 failed, 0 skipped. `flutter test --no-pub --exclude-tags golden` 3079 passed, 0 failed, 0 skipped. `flutter test --no-pub test/goldens` 286 passed, 46 unchanged failures, 42 skipped. Private offline pytest 71 passed, 0 failed, 0 skipped.
- Normal main release. No backend source in the app commit.

### 2026-12-29 · Codex · translation controls and cooldown
- Pinned English meaning and pronunciation controls, kept originals visible on errors and added a manual retry after the server countdown. Memoization and in-flight requests use the actual lyric text. Misaligned replies are rejected.
- Verified `flutter analyze --no-pub lib` clean. `flutter test --no-pub test/lyrics/lyrics_tools_test.dart test/player/lyrics_motion_test.dart` 29 passed, 0 failed, 0 skipped. `flutter test --no-pub --exclude-tags golden` 3077 passed, 0 failed, 0 skipped. `flutter test --no-pub test/goldens` 286 passed, 46 known failures, 42 skipped.
- Separate private backend installed with sequential batches, resumable checkpoints and free-only OpenRouter routing. Offline pytest 65 passed, 0 failed, 0 skipped. Owner handles provider setup and restart. Live translation and physical devices not verified.
- Release via normal main push. No backend files included.

### 2026-12-28 · Claude · main (search first and YouTube song links: installed and released)
- Did: merged `claude/search-first-youtube-song-d712be` and installed `search-first-v1`, then `youtube-song-v1`, on the server
  with the owner's OK. The new code loads at the next `tg-fetcher` restart, which the owner runs. Backups are in
  `/opt/tg-fetcher/backups/`; roll back `youtube-song-v1` first.
- Verified: installers on the live tree, Linux: 893 passed, then 926 passed, 0 failed. `flutter analyze --no-pub lib test`: no
  issues. `flutter test --no-pub --exclude-tags golden`, two shards: 3071 passed, 1 failed (`lyrics_tools_test.dart`, "a failure
  is shown and retry asks again"; the file passes alone, 12 of 12). `flutter test --no-pub test/goldens`: 285 passed,
  42 skipped, 47 failed: the 46 known ones and `ascii_visuals_test.dart` "a favourite on desktop, there", which passed in 2 of 3
  runs alone and whose code did not change here.
- Open: not verified with the real bot, a real YouTube link or on a phone. That golden is unreliable and needs a fix. The backend
  repository is named `navivibe` on GitHub; the docs here call it `navivibe-backend`.
- Release: normal push.

### 2026-12-28 · Claude · claude/search-first-youtube-song-d712be (2 of 2: one YouTube video)
- Did: a link to one YouTube video finds that song. New server package `tool/server/youtube-song-v1` (tg-fetcher, after
  `search-first-v1`) reads the video's title, channel and length, and searches the usual sources; nothing comes from YouTube.
  The app's sheet is now "Send a Link": it shows the video's title and up to three matches with their length, and downloads
  only the one tapped. An older server gets a plain sentence. The shuffle server needs no change (its proxy was read, not run).
- Verified: tg-fetcher with both packages on Windows, Python 3.10: 889 passed, 27 skipped (same three tests left out as below).
  `install.sh --check`, install, rollback (byte-identical), automatic restore, refusal of an unexpected tree and of a server
  without `search-first-v1`, on fake roots. One install run under heavy load was undone by
  `test_a_queued_batch_waits_for_running_jobs`; that test is as flaky without the packages (12 of 32 runs under load, 15 of 32 with).
  `flutter analyze --no-pub lib test`: no issues. `flutter test --no-pub --exclude-tags golden`, two shards: 1607 passed;
  1464 passed, 1 failed (`lyrics_tools_test.dart`, "a failure is shown and retry asks again"). It fails in that shard on the
  code before this branch too (2 of 2) and passes alone. Goldens: the 46 known failures, by name; two Search online pictures
  updated for the new button text, one added for the video sheet.
- Open: not installed. Not verified on the live server, with the real bot, on Linux or on a phone. The desktop Search online
  golden was failing before and still is; its button text changed too. A video copied out of a YouTube mix (`list=RD…`) is still
  refused as a mix. The queue's "add a link" offers only playlist links from the clipboard.
- Release: `[skip release]`, not pushed.

### 2026-12-28 · Claude · claude/search-first-youtube-song-d712be (1 of 2: search first)
- Did: new server package `tool/server/search-first-v1` (tg-fetcher). The music bot's rest holds back background work only: a
  person's search is always sent and goes ahead of it. On a silent bot a search ends in about 90 s with a plain sentence. The
  charts run starts at 06:00 IST, stops at the first unanswered request, goes on the same day, and costs a song no attempt.
  The app's empty Trending page says 6 AM.
- Verified: on a copy of the live tg-fetcher, the new tests failed 19 of 28 without the patch, among them the real failure
  (charts trip the breaker, then a user's search is refused), and passed 28 of 28 with it. Full suite with the package on
  Windows, Python 3.10: 856 passed, 27 skipped, with three tests left out because they fail there without the package too:
  `test_sfv1_autoimport.py` (needs `fcntl`), `test_two_downloads_overlap_picks_never_do` (rename onto a file) and
  `test_searches_are_paced_one_gap_apart` (timer resolution: 8 of 20 runs fail before, 7 of 20 after). `install.sh --check`,
  install, rollback (byte-identical), automatic restore and refusal of an unexpected tree on a fake root.
  `flutter analyze --no-pub lib test`: no issues. `flutter test --no-pub --exclude-tags golden test/features/trending`: 24 passed.
  On Linux: the reviewing session ran `install.sh --check` on the server in a scratch copy: 893 passed, 0 failed, 0 skipped.
- Open: still not installed. Not verified running live, with the real bot or on a phone. Switching Songs / Albums /
  Playlists drops a running search on purpose, in the app and on the server; switching back searches again. Background
  channel searches still count toward the bot's rest. `INSTALL-ORDER.md` holds an older server address that should go.
- Release: `[skip release]`, not pushed.

### 2026-12-26 · Codex · codex/new-features
- Did: replaced the energy slider with a draggable energy and mood map, keyboard controls and reset. Updated Stats Learning with progress toward the next mix update and responsive metrics.
- Verified: 42 focused mood and layout tests and 4 Learning tests passed. Reviewed the Stats phone golden change. Both server packages backed up and installed, 31 and 13 isolated checks passed.
- Fixed: duplicate fingerprints could abort indexing. The corrected builder passed all 14 isolated tests including the regression and was installed with the original backup preserved.
- Open: private library indexing in progress at commit time. No live test requests. Physical devices not verified.
- Release: normal push after merged checks.

### 2026-12-26 · Claude · main (ASCII release)
- Did: merged `claude/ascii-colour-surprise-bf510b` (entry below) onto 71f16d7 and
  pushed to `main`.
- Verified: on the merged code, `flutter analyze --no-pub lib test` clean.
  `flutter test --no-pub --exclude-tags golden` in two shards: 3054 passed, 1 failed,
  0 skipped. The failure is the known load-sensitive `lyrics_tools_test.dart` case;
  that file alone: 12 passed. `flutter test --no-pub test/goldens`: 285 passed,
  42 skipped, 46 failed, all 46 already failing before.
- Open: not verified on a phone or TV. The unfinished ASCII draft in the main
  checkout (`codex/ascii-surprise`) is replaced by this; do not resume it.
- Release: normal push.

### 2026-12-26 · Claude · claude/ascii-colour-surprise-bf510b
- Did: ASCII visuals finished. No photo strip behind the title and a calm status bar;
  colour from the cover; the favourite-song surprise (`surprise_state.dart`,
  `surprise_widgets.dart`; keep it out of release notes). Lyrics scene: no box or
  filled letters, words readable within 0.2 s and through kicks, quick lines shown
  together (`ascii_words.dart`), next line faint, words never broken in two.
- Verified: `flutter analyze --no-pub lib test tool/ascii_profile.dart` clean.
  `flutter test --no-pub --exclude-tags golden` in two shards: 3054 passed, 1 failed.
  The failure ("a failure is shown and retry asks again" in `lyrics_tools_test.dart`)
  passes alone and fails the same way in the same shard on 71f16d7.
  `flutter test --no-pub test/goldens`: 285 passed, 42 skipped, 46 failed, all 46
  already failing before. `flutter build web --wasm` built.
  `tool/ascii_profile.dart`, Windows profile build, best time per frame, before to
  after: cover 493 to 450 us, landscape 903 to 660, tunnel 929 to 777, lyrics 282 to
  358 (it draws more now).
- Open: nothing verified on a phone or TV. Lyrics and Bluetooth, read from code only:
  the app adds no offset; on Android the player position already contains the output
  delay the system reports, so a headset that under-reports would still run ahead.
  Switching output mid-song may keep the old delay until the next seek, pause or
  stall. `lyrics_tools_test.dart` waits a fixed 30 ms, too short under load. Do not
  start two `flutter test` shards at the same instant: they collide on the shared
  compile cache and one can hang.
- Release: `[skip release]`, not pushed.

### 2026-12-25 · Codex · codex/smart-shuffle
- Did: Smart Local starts with a seed and up to 16 playable songs. Both startup and
  refill rank up to 150 candidates asynchronously and retain unused songs. Added
  optional smart-local-v1 and identify-local-v1 server packages. Personal builds
  can fetch a verified missing recording. Public builds retain the download gate.
- Verified: `flutter test --no-pub test/features/ai_shuffle/smart_shuffle_lifecycle_scenarios_test.dart test/services/audio_handler_reorder_test.dart test/providers/player_provider_shuffle_bug_test.dart`
  46 passed, 0 failed, 0 skipped. `flutter test --no-pub test/features/recognize test/features/online_fetch`
  132 passed, 0 failed, 0 skipped. Isolated Python checks on source copies with
  synthetic data passed 31 shuffle and 13 Identify tests. Both rollbacks tested.
- Open: no live installation. Real playback latency, microphone matches and
  downloads not verified. Missing tracks require a separate reference index.
- Release: normal push after merged checks.

### 2026-12-25 · Codex · codex/new-features (Identify research)
- Did: traced voice typing vs Identify. Identify sends an 11-second clip to a
  full-file matcher ([AcoustID FAQ](https://acoustid.org/faq)). Download opens
  online search. No app or server changes.
- Open: compare ACRCloud and Android ShazamKit on noisy clips and dubbed tracks.
  Carry recording IDs through recognition and fetch before auto-selecting a
  download. Confirm ambiguous versions and skip duplicates.
- Verified: source and provider documentation review only. Recognition and
  downloads not verified. No Flutter runs or release for this research.

### 2026-12-25 · Codex · codex/new-features
- Did: Stats Top Artists portraits and labels open the artist page via the cached
  artist index or an exact search match. Added regression tests for both paths.
- Verified: `flutter test --no-pub test/widgets/stats_artist_test.dart` 2 passed, 0 failed, 0 skipped.
- On bf429a1 before the main sync: `flutter analyze --no-pub lib` clean,
  `flutter test --no-pub --exclude-tags golden` 2932 passed, 0 failed, 0 skipped,
  `flutter test --no-pub test/goldens` 256 passed, 46 failed outside Stats, 42 skipped.
- Open: live server and device navigation not verified. Smart Shuffle work deferred.
- Release: normal push to main after merged checks.

### 2026-12-25 · Claude · main (ASCII visuals and web sign-in release)
- Did: merged `claude/web-sign-in-same-server-8432d9` and `claude/ascii-now-playing-367796`. Their
  own entries are below; where those say "not committed" or "not pushed", that is now done.
- Verified on the merged code (Windows): `flutter analyze --no-pub lib test` no issues.
  `flutter test --no-pub --exclude-tags golden`: 2985 passed, 0 failed, 0 skipped.
  `flutter test --no-pub test/goldens`: 271 passed, 42 skipped, 46 failed, the same 46 names as
  before these merges.
- Open: nothing here was tried on a real phone, TV or the real website. The web build is not
  deployed by the release; the owner runs that step. `tool/server/session-resume-v1` (open in the
  3.0 entry) has since been installed by the owner. Planned but **not started**: Smart Shuffle speed.
- Release: normal push.

### 2026-12-25 · Claude · claude/web-sign-in-same-server-8432d9 (not committed)
- Did: the hosted web app signs in to its own origin (`siteServerUrl`, `lib/core/web_site_server.dart`)
  and asks only for a username and password. On `localhost`, `127.0.0.1` and `[::1]` the server field
  stays; native and TV sign-in are unchanged. Errors on the hosted site no longer say to check an
  address. "Your session expired" now stays until someone types (focus landing in a field cleared it
  at once). Docs updated: `web-deploy.md`, `features/web.md`, `getting-started.md`, `feature-inventory.md`.
- Verified on Windows: `flutter analyze --no-pub lib test` no issues. `flutter test --no-pub
  --exclude-tags golden` in two shards: 2945 passed, 1 failed while the PC was short of memory
  (`lyrics_tools_test.dart`, translation retry; the file passes alone, 12 of 12). `flutter test
  --no-pub test/goldens`, in scratch copies: 255 passed, 42 skipped, 47 failed; the same 47 names
  fail on an untouched 907fd4e there (no golden shows the sign-in). Release wasm build in Edge behind a
  local https proxy with the Caddyfile's CSP and a stub login: phone and desktop size, sub-path,
  port 8443, wrong password, server down, expired session, sign-out, and a session made by the old
  build with the separate Navidrome address staying signed in after the switch.
- Open: (1) older bug, not fixed: when Navidrome ends a session while the app is open, the token is
  dropped but the app stays on screen until a reload (nothing at the root in `main.dart` watches it).
  (2) A site served over plain `http://` can sign in but `SubsonicService` then refuses http, and the
  web has no Allow HTTP switch. Not verified: the real site, Safari, Firefox, a real phone, a
  password manager filling the form.
  When testing the web build, block outside hosts: after sign-in it calls the built-in shuffle and
  session addresses, not the stub (one local run here reached them with a made-up token).
- Release: not committed

### 2026-12-25 · Claude · claude/ascii-now-playing-367796 (on 907fd4e)
- Did, **not committed**: animated ASCII visuals (`lib/features/ascii_visuals/`,
  `lib/player/art_visuals.dart`). The round button on the art now picks Cover, Live Sonar or
  ASCII (one at a time, remembered; an old sonar "on" is carried over) and opens a full-screen
  view with three scenes: Cover, Tunnel, Lyrics. `sonar_toggle.dart` is gone. The button and
  the sonar are now also on the wide layout (Windows, Linux, TV, landscape tablet). The shared
  sound feed now stops when nothing shows it. No new package or font.
- Drawing: a glyph atlas with `drawRawAtlas`, not a shader. The shader was cheaper but bent the
  letters themselves. Profile mode on Windows (Skia, one PC, a separate bench app), average
  build + raster: art 1.6 + 1.9 ms, Cover 1.9 + 2.1, Tunnel 2.8 + 2.2, Lyrics 0.9 + 1.6;
  worst p99 4.4 ms. The budget is 33 ms (30 fps).
- Verified: `flutter analyze --no-pub lib test` no issues. `flutter test --no-pub
  --exclude-tags golden`: 2969 passed, 0 failed, 0 skipped. `flutter test --no-pub
  test/goldens`: 271 passed, 42 skipped, 46 failed, the same 46 names as the unchanged branch
  (15 passes are the new `ascii_visuals_test.dart`). `flutter build web --wasm` succeeds.
- Open: **not verified** on a phone, tablet, TV, Linux or in a browser, nor in the installed
  Windows app: live sound, smoothness, remote focus and the back gesture need a real device. The Android status bar
  stays visible in the full-screen view and the screen is not kept awake. The wide Now Playing
  goldens in `player_surfaces_test.dart` already failed, so they don't check the new button.
- Release: not pushed.

### 2026-12-25 · Claude · main (combined 3.0 release)
- Did: merged `claude/less-data-faster-25a34b`, `claude/desktop-download-icon-7068d5`,
  `claude/universal-now-playing-b5de13` and the 3.0 version scheme. Their own entries are
  below; where those say "not committed" or "not pushed", that is now done.
- Verified on the merged code: `flutter analyze --no-pub lib test` no issues.
  `flutter test --no-pub --exclude-tags golden` in three parts: 2929 passed, 1 failed on a busy
  PC (`playlist_editor_cover_test.dart`: the real cover cache asks for a missing plugin; passes
  alone). `flutter test --no-pub test/goldens`: 256 passed, 42 skipped, 46 failed, the same 46
  names as dc59d7e. Two-device test on local relays 13 of 13 and patched server copy 112 of 112
  (both run before the last merge, which changed tests only).
- Open: `tool/server/session-resume-v1` is **not installed**. Nothing was tried on a real phone
  or PC. This is the first release from the new version step in `release.yml`.
- Release: normal push, expected as 3.0.

### 2026-12-24 · Claude · main (catch-up at dc59d7e)
- Since 8fd6ef6: desktop multi-select download and sort options (entries below). Also merged
  without their own entries: a live sonar pop-up on Now Playing (real sound on Android via a
  new `VisualizerChannel.kt`, beat-synced elsewhere, permission explainer); Identify draws
  the mic's real loudness; new Blend page overlap rings; the Smart Shuffle brain is removed
  (its song shape now sits in "Why These Songs"); the earlier crossfade drawing is back, with
  fixes to import match, Flow, equalizer, Stats and instrument textures.
- Release: `v2.0.0+335` was published on 2026-12-23 by a manual workflow run on dc59d7e.
- Verified: `flutter analyze --no-pub lib` no issues (Windows); CI on dc59d7e passed.
  `flutter test` not run in this pass.
- Correction to 2026-12-22: the `lib/offline_service.dart` imports do **not** break analyze
  on this main.
- Later the same day: the events cache fix **is installed** on the server (checked read-only:
  marker in `discover.py`, service restarted 2026-12-22).
- Later: versions now go 3.0, 3.1, 3.2 (`release.yml` takes the next minor; pubspec
  `3.0.0`; the app hides the trailing `.0`). Not committed; the workflow step was only tried
  on sample tags, so the first real release should be watched.
- Open: Uncommitted branches now behind main: `claude/elegant-babbage-45c9c6`
  overlaps `models/playlist.dart`, `library_provider.dart`, `playlist_details_screen.dart`;
  `claude/laughing-elion-17b7a5` overlaps `MainActivity.kt` and this file.
  `claude/kind-hodgkin-14c018` now also defers Home sections at launch (not timed yet).
### 2026-12-24 · Claude · claude/less-data-faster-25a34b (on main dc59d7e)
- Did, `[skip release]`, **not committed**: send and download less. Shared connection pool
  (`lib/core/net/`); Home sections load near the screen; playlists open from the device and
  are refetched only when changed (Add to Playlist too); Smart Reshuffle sends a saved
  playlist's id instead of every title (falls back to titles); library sync asks only
  whether anything is new (full run when the count fell or doesn't add up, at least every
  7 days, and on pull-to-refresh); songs are looked up in the device's library before the
  server; kept answers for 15 min (`lib/core/keep_fresh.dart`); one artist-index fetch;
  no People/queue/import polling while nobody can see it; debug `[net]` line shows bytes
  and encoding; the debug shuffle log prints no headers.
- Verified: `flutter analyze --no-pub lib test` no issues; `flutter test --no-pub
  --exclude-tags golden` 2871 passed, 0 failed (Windows). `flutter test --no-pub
  test/goldens`: 256 passed, 42 skipped, 46 failed; the same 46 names fail on an untouched
  `dc59d7e`. Not verified: any phone timing, real server (including reshuffle by playlist
  id and what `getScanStatus` count reports), web build.
- Open: play counts, stars and ratings in the on-device library can now be up to 7 days
  old (was 6 h): Most Played sort, smart playlist rules, shuffle weighting, play counts on
  songs, duplicate ranking, liked auto-download.
  Audio double downloads, read from code, not measured, not changed: (1) Android: the
  1.5 MB head saved for each of the next two songs is downloaded again by the full
  preload; (2) Android: a short song or a slow link can have the player and the preload
  fetch the next song at once (the preload checks the finished file, not the player's
  `.part`); (3) desktop: a song that was not preloaded (first of a queue, a skip) is
  streamed and also preloaded, so twice. Fast Start (off by default) adds its 192 kbps
  copy, up to about 3 MB a song, by design.
- Release: `[skip release]`.
### 2026-12-24 · Claude · claude/desktop-download-icon-7068d5 (not committed)
- Did: the desktop song table shows each song's download state (downloaded, waiting,
  downloading, failed) at the left of the Time column, with a tooltip and a screen-reader
  label; nothing moves when it comes or goes. The phone row's mark is now
  `lib/widgets/download_badge.dart` (`DownloadBadge`), used by both. On desktop a waiting
  song has a still ring; on phones it spins as before.
  `downloadPlaylist` (the playlist, album and Favorites download button) now tries failed
  songs again. The selection bar follows the songs picked now, not an earlier pick of the
  same size (`_HeaderDelegate.shouldRebuild`).
- Verified on Windows: `flutter analyze --no-pub lib test` no issues; `flutter test --no-pub
  --exclude-tags golden` 2831 passed, 0 failed (run as two halves by file); `flutter test
  --no-pub test/goldens` 256 passed, 42 skipped, 46 failed, the same 46 as before the
  change (stale references). No golden changed because of the mark (their songs are not
  downloaded), so none was re-recorded. Playlist and Songs pages with mixed states were
  rendered at 1366 and 560 px and looked at.
- Open: not checked in the real Windows app or with a screen reader. The Up Next queue,
  Highlights and lyric-match rows show no mark (they do not on phones either). In
  `downloadPicked` the separate retry of failed songs is now redundant but harmless.
- Release: not committed, not pushed.
### 2026-12-24 · Claude · claude/universal-now-playing-b5de13
- Did, `[skip release]`: Now Playing belongs to the account. Close one device and any other shows the same song, paused
  at the same second with the same queue; Play continues there. New server package `tool/server/session-resume-v1`
  (state on disk, right second after a crash, 27 s silence limit, protocol 5: queue only when it changes). App:
  `session_sync_service.dart` (merge while offline, claims first, `checkNow`, `leave`, token in the header),
  `player_provider.dart` (adopt / keep / report the last session, fill the queue around the song, idle devices report
  nothing), `lib/player/shared_session.dart`, goodbye on tray Quit, Linux close and the Windows updater. Also ports
  the uncommitted less-data diff for these files (`lib/core/net/`, `findSongs`, `lib/utils/shuffle_payload.dart`):
  merging that branch later will meet the same lines. Details: `docs/SESSION_SYNC.md`.
- Verified: `flutter analyze --no-pub lib test` no issues. `flutter test --no-pub --exclude-tags golden` (NO_PROXY set, run in
  four parts) 2875 passed, 0 skipped, 1 teardown error: `feedback_test.dart` could not delete its temp folder (locked by
  Windows); alone it passes, 3 of 3. In an earlier run one part's test runner hung and was stopped; it passed when repeated.
  Server on local copies: 86 existing + 26 new passed. `tool/live/session_resume_live_test.dart`: 13 passed on local
  relays. `tool/live/session_live_test.dart`: 11 passed, soak skipped, for new app + new relay, new + old, and old + new.
  Goldens were first reported as not run; they then showed 56 new failures in `player_surfaces_test.dart`, because the
  session service now listens to `connectivityStreamProvider` and that test had no fake for it (test fixed, no golden
  re-recorded). `flutter test --no-pub test/goldens`: 256 passed, 46 failed, 42 skipped, the same 46 names as main
  (dc59d7e). `shared_session_test.dart` now waits for results, not for a time, and has 3 more tests that hold the
  restore or the server halfway: 27 passed.
- Changed on purpose in existing tests: `proto` 4 → 5; "after a restart the server still names this device host and
  playing" now expects paused at that second (it used to start by itself); two server expectations (see the package README).
- Open: **the server package is not installed** (owner: `--check`, install, restart `navivibe-session`). Not verified on
  the real phone, Windows or Linux app. A paused Android host is not released when the app goes to the background.
  A crash of the relay itself can lose the last 5 s of changes.
- Release: not pushed.

### 2026-12-23 · Claude · claude/multi-select-download (rebased on main 74e23ae)
- Did, `[skip release]`: pick several songs and download them on Windows and Linux (the
  desktop song table, `lib/widgets/table/song_table.dart`, so Songs, playlists, albums,
  artists, Favorites, search results and category pages). A tick box per row (on hover, on
  a picked row, on every row once two are picked; clicking it ticks without clearing the
  rest), a Select all box in the header, `Download N` in the selection bar (then
  `Downloading X of Y`, then `Downloaded`; failed downloads are tried again), `Download N
  Songs` in the right-click menu of a multi-selection, Ctrl+arrow moves the cursor without
  changing the selection and Ctrl+Space ticks. Under 640 px the bar keeps icons only.
  Phones, TV and web unchanged (no multi-select there before either; web has no downloads).
- Verified: `flutter analyze --no-pub lib test` no issues; `flutter test --no-pub
  --exclude-tags golden` 2781 passed, 1 skipped (Linux, Flutter 3.47.0). Pictures by eye
  only; not run on real Windows.
- Open: the # column now starts with the tick box, so numbers sit 24 px further right.
  Desktop goldens with a song table need re-recording on Windows (playlist_*, songs_*,
  shell_*, state_songs_* and any other page with the table). Rebased on the sort change: its
  sort row and header sorting kept beside the tick boxes.

### 2026-12-23 · Claude · claude/project-thread-ppck9a
- Did, `[skip release]`: sort options everywhere. Phone/tablet/TV/narrow web: Sort on Playlists
  (Name, Recently Added, Recently Updated, Number of Songs, Length), Artists (Name, Number of
  Albums), Albums (+Year, Recently Added, Recently Played, Most Played), Songs (+Album, Year),
  and a playlist page (Playlist Order, Title, Artist, Album, Recently Added, Recently Played,
  Most Played, Length; remembered per playlist; Edit only in playlist order). Desktop: Library
  page sort remembered per tab, plus Recently added/updated/played and Most played; playlist
  page gets a sort button above the table and the headers follow it; Songs table headers follow
  the remembered sort (whole library, via SQL). Album reads `created`/`played`/`playCount`,
  Playlist reads `created`/`changed` (Subsonic/OpenSubsonic fields). One sorter:
  `lib/utils/library_sorting.dart`. `LibrarySortField` and `LibraryFilter` appended only.
  Dates and counts now open newest/most first (was oldest first for Recently Added).
- Verified: `flutter analyze --no-pub lib test` no issues; `flutter test --no-pub
  --exclude-tags golden` 2796 passed, 1 skipped. New: test/models/library_sort_test.dart,
  test/utils/library_sorting_test.dart, test/screens/library_sort_ui_test.dart,
  test/screens/desktop_sort_test.dart, a song_table_test case. Screenshot tool
  test/goldens/sort_shots_test.dart (SORT_SHOTS_DIR). Not run on a real device.
- Open: desktop playlist goldens in song_table_goldens_test (playlist table, shell, find) will
  differ by the new sort row: re-record on Windows. song_table.dart gained optional `sort`/`onSort`.
- Release: `[skip release]`, not pushed.

### 2026-12-22 · Claude · main
- Did, `[skip release]`: new server package `tool/server/events-cache-v1`. The play-events
  cache (`discover._all_events`) is now renewed in one background thread while the old copy
  is served, so discovery, rotation, catalog and weekly exploration no longer wait ~6 s
  after each expiry. Listed in INSTALL-ORDER.md and reference/server.md; `docs/web-deploy.md`
  now uses placeholders for the server user and name.
- Verified: package tests 6 passed on a stub tree; `bash -n install.sh` clean; patch
  anchors match the live file once. No Dart change, so no `flutter` runs.
- Open: **not installed** (owner runs `install.sh --check`, `install.sh`, then the sudo
  restart). Not run against the real server code.
- Open, uncommitted in other local branches (not on main): connection pool
  (`claude/kind-hodgkin-14c018`, no launch speed-up measured yet), playlist delta loading
  (`claude/elegant-babbage-45c9c6`), server-asleep banner and `power-status-v1`
  (`claude/laughing-elion-17b7a5`), Rust research doc (`claude/cranky-goldstine-3aa91a`).
  The first three each fix the same `lib/offline_service.dart` import lines, which break
  `flutter analyze` on main.

### 2026-12-16 · Claude · claude/own-playlists (on main 83053a0, not pushed)
- Did, your playlists only, `[skip release]`: Navidrome sends an admin every user's
  playlists. Home's "Your Playlists" shelf now lists only the signed-in user's own
  (`splitByOwner`, names compare without case; no owner reported counts as yours), on
  every platform. Downloaded › Playlists lists yours first and others under "Shared with
  you". Library, the desktop rail and the offline Playlists page already split this way.
  Pins are untouched: the user said a pinned playlist stays, whoever made it.
- Verified on Linux: `flutter analyze --no-pub` 7 infos (same as main);
  `flutter test --no-pub --exclude-tags golden` 2662 passed, 1 skipped, 0 failed;
  `flutter test --no-pub --tags golden` 29 failed, the same 29 as main.
- Note: widget tests with a password in settings reach the real shuffle server
  (lib/core/endpoints.dart default). New tests here use no password; older tests not checked.
- Not verified: CI, a real admin account.

### 2026-12-16 · Claude · claude/screen-hierarchy (on claude/offline-downloads 708428b, not pushed)
- Did, what you came for first (audit in project files: navivibe/screen-hierarchy-audit.md),
  `[skip release]`:
  - Home on phone, tablet and TV: Top Picks and Recently Played lead. "Start a Jam"
    moves below Trending; a live Jam or waiting invitations stay first
    (`JamHero(slot: lead/invite)`; the lead slot is always mounted so a Jam restores).
    Desktop Home is unchanged (Continue strip leads).
  - Search: an artist, album or playlist named exactly leads as "Top Result"; Songs
    keep their place but show 8 first (10 on desktop) with "Show all N songs", so the
    shelves below are in reach. Playing a song still queues every result.
  - Checked and left as they are: Library, playlist, album, artist, Now Playing,
    Smart Shuffle, Stats, Settings.
- Verified on Linux: `flutter analyze --no-pub` 7 infos (same as main);
  `flutter test --no-pub --exclude-tags golden` 2658 passed, 1 skipped, 0 failed;
  `flutter test --no-pub --tags golden` 29 failed, the same 29 as main 81a0d0f.
- Not verified: CI, real tablet and TV, the online search golden (already failing on main).

### 2026-12-16 · Claude · claude/offline-downloads (on main 81a0d0f, not pushed)
- Did, offline downloads in playlists and Apple Music style offline pages, `[skip release]`:
  - The playlist list is kept per account (`offline_playlists_v1` in prefs) and used when
    the server can't be reached; before, the Playlists page showed an error offline.
  - While online with downloads, playlist songs are fetched into the playlist cache
    (`keepPlaylistSongs`), so a playlist never opened before still knows its songs offline.
  - Offline, a playlist page and an album page list only songs on this device, with one
    line ("Showing 1 of 3 songs, the ones on this device"); Edit is hidden. An album
    page offline is built from downloaded songs when the server fails.
  - Offline, the Playlists page lists only playlists with downloaded songs, and the phone
    Library says "You’re offline. Downloaded has the music on this device."
  - Downloaded (phone Library and desktop sidebar) is now a hub like Apple Music's:
    Downloading, Playlists, Artists, Albums, Songs (lib/features/offline/).
  - Golden harness: playlist and shell shots run online with a failing suggestions
    source, since offline now changes the playlist page.
- Verified on Linux: `flutter analyze --no-pub` 7 infos (same as main);
  `flutter test --no-pub --exclude-tags golden` 2649 passed, 1 skipped, 0 failed;
  `flutter test --no-pub --tags golden` 29 failed, the same 29 as main 81a0d0f.
- Not verified: CI, a real device going offline, the web build (it has no downloads).

### 2026-12-16 · Claude · claude/round2-e … -h (stacked on main cc82cd9, not pushed)
- Did, round 2 (instruments everywhere, desktop gaps), all `[skip release]`:
  - E `004a6b1`: Smart Shuffle uses two columns on a desktop window 1100 px or wider
    (songs left; Describe and the brain right). The brain stays inline on every layout.
  - F `d53499f`: new `DesktopColumns` (lib/widgets/ui/desktop_columns.dart). Best moments,
    Data queue and Weekly exploration fill wide windows with a side column; one column
    below 1000 px, on phone and on TV.
  - G `21f1854`: reply-time scope on Status from checks made in this app run
    (`latencyHistoryProvider`, last 24, shows after 2 checks); song shape (harmonograph)
    in Taste Studio, only when a song has all audio features and a tempo.
  - H `2618fdc`: `desktopInstruments` → `physicalInstruments` (every platform; off on a
    low-memory device). 48 px targets on touch and TV, TV up/down move focus. Phone
    layouts: sleep dial sized to the sheet, EQ plate under the curve below 560 px, full
    speed slider kept, queue spine under Playing Next. Spine label is "Queue position";
    EQ plate says "No boost or cut". Trim sheet overflow at 358 px fixed.
  - Tests that said "hidden on a phone" were rewritten to check the phone layout.
- Verified on Linux at `2618fdc`: `flutter analyze --no-pub` 7 infos, the same 7 as `main`
  (tool/ prints); `flutter test --no-pub --exclude-tags golden` 2629 passed, 1 skipped,
  0 failed; `flutter test --no-pub --tags golden` 29 failed: the 19 that fail on `main` on
  Linux plus 10 expected changes (data_queue windows, peak_moments windows,
  weekly_exploration windows, film_credits phone, flow phone running, player_surfaces
  queue ×3, trending ×2). Re-record those and smart_shuffle_screen on Windows.
- Not verified: CI on these branches, Windows goldens, real Android phone/TV, frame times.
- Open: "Playing Next" is cut to "Playin…" in the phone queue header (was so on `main`).
- Release: `[skip release]`.

### 2026-12-16 · Claude · claude/desktop-phase-b, -c, -d (stacked, not pushed)
- Did: desktop instrument Phases B, C and D, desktop only (`desktopInstruments`), phone and
  TV unchanged, `lib/features/ai_shuffle/**` untouched, no new packages.
  - B `de3a8f8`: shared `InstrumentAdjust` (slider semantics, arrows, Shift ×10, Home/End,
    focus ring, 32 px). Sleep dial, playback speed, crossfade ribbon, trim handles and the EQ
    plate read their values in words; each instrument replaces its slider and the old slider
    stays as a small fallback. Sleep sheet no longer overflows at 1000 px tall.
  - C `563a9d0`: queue spine, jam sync ring (hidden without a drift reading), cache strip
    with Clear, overnight arc, sonar on Recognize, rule-match sieve, all with values in words
    and hidden without data. No handover collar (no real prefetch window).
  - D `860ced5`: Flow mix (no made-up weather inputs, max 160 px), Plays by day on History,
    Trending ridge from real week-on-week movement (hidden without movement; the Phase A
    Trending test fixture now has movement), Credits map with totals.
  - Left as is: Stats (its trend chart already draws daily counts), Harmonograph in
    TrackDnaSheet, LatencyOscilloscope (no history), quiet-hours arc.
- Verified on Linux, Phase D head: `flutter analyze --no-pub lib` clean; `flutter test
  --no-pub --exclude-tags golden` 2605 passed, 1 skipped, 0 failed; `flutter test --no-pub
  --tags golden` 263 passed, 19 failed, the same 19 that fail on untouched `main` on Linux
  (goldens are recorded and checked on Windows; CI excludes them). No goldens re-recorded.
- Not verified: CI on these branches (needs a push), Windows goldens, profile-mode frame
  times, real hardware.
- Release: `[skip release]` on every commit.

### 2026-12-16 · Claude · main (from codex/desktop-phase-a)
- Did: finished desktop Phase A on top of Codex's branch and fast-forwarded `main`. Every
  physical-instrument host is now behind `desktopInstruments` at the call site, so phone, TV
  and mobile Web render as `main` did before (Recognize keeps its ripple; Trending's Chart
  shape line, the Queue spine, History strata, Sleep timer dial, EQ plate, cache strip,
  credits map, rule-editor sieve and overnight arc are desktop only). Queue inspector on
  desktop: summary, one spine, then one control band (Save, Recent, Clear, shuffle, repeat,
  autoplay). Status on desktop: latency line, and Check everything again plus Copy
  diagnostics beside the title. Category gets the album/playlist identity header and song
  table on desktop. Shell items from the earlier Claude commit: transport-only player bar,
  rail groups and tips, Search focus ring, Library count line, destructive Settings under
  Account & server.
- Verified: `flutter analyze --no-pub lib` no issues; `flutter test --no-pub --exclude-tags golden`
  2561 passed, 1 skipped. `flutter test --no-pub --tags golden` on Linux: the same 19 fail as on
  untouched `main` (smart_shuffle ×7, song_table settings ×7, online search ×2, wrapped ×2,
  preview feed); no phone/TV golden changed. Re-recorded on Linux: flow/windows_running.png
  and, in the earlier commit, 9 desktop goldens (library list/tiles 1366 and 1920, shell
  1100/1366/1920, shell_songs_1366, library/page_sections). No app screenshots (no display).
- Open: Phase B to D instruments that Codex had already hosted (EclipseDial, StrobeFlywheel,
  PhaseBridgeRibbon trim, ChladniPlate, Isobar, Strata, Loom, Sieve, cache strip, overnight
  arc) show on desktop now, beside the existing controls; their phase reviews are still to
  come. Why These Songs tooltip lives in `ai_shuffle`, so not done. Home, Jam and Stats keep
  title and actions without a count line. Desktop goldens should be re-checked on Windows.
- Release: `[skip release]`.

### 2026-12-16 - Codex - codex/desktop-phase-a
- Did: pushed commit `b3cd5e4` (`Codex desktop instruments and Phase A in progress`) to `origin/codex/desktop-phase-a`. The branch contains the physical-instrument widgets, Phase A hosts/gate, desktop-dev isolation, tests, and review docs. Local screenshots with personal listening data and the previously out-of-scope Track DNA file remain untracked. No golden files changed.
- Verified: branch tracks `origin/codex/desktop-phase-a`; staged whitespace check passed; golden status was clean. No tests were run during branch packaging.
- Open: continue review and verification from this branch; inspect local screenshots on the user's machine if needed.
- Release: normal push

### 2026-12-16 - Codex - main
- Did: added opt-in `NAVIVIBE_DEV_PROFILE` isolation for Windows debug: separate Hive boxes and encryption key, SharedPreferences/app-support namespace via debug version metadata, crash log and download folder, window/taskbar identity, and no dev tray, toast, hotkey, or file registration. Built and launched `NaviVibe Dev` from `build/navivibe-dev/windows/x64/runner/Debug/navivibe.exe`.
- Verified: `flutter build windows --debug --no-pub --dart-define=NAVIVIBE_DEV_PROFILE=true` succeeded in 88.4s; Flutter build-dir restored to `build`; `dart analyze lib` -> no issues found; dev startup log shows SharedPreferences migration complete and no auth-box recovery. The window is open as `NaviVibe Dev`. No goldens changed. No tests rerun in this profile-isolation step; the preceding Phase A entry records the focused Flow suite result (15 passed).
- Open: the isolated profile is intentionally empty and opens at Sign In; no installed-profile credentials or server settings were copied. The live sign-in screen has a Username label wrapping onto two lines at 1280x800. Other routes were not reopened in this isolated run; the route-by-route review and captures below remain from 2026-12-15. The earlier unisolated launch and its possible effect on saved sign-in are recorded in the preceding entry.
- Release: `[skip release]`

---

### 2026-12-15 · Codex · main
- Did: rebuilt only `lib/features/flow/ui/flow_section.dart` from `HEAD`, preserving the first-use tooltip and desktop-gated Isobar host with no formatting churn in untouched code. Diff stat: 32 insertions, 3 deletions. Added no golden changes.
- Verified: `dart.exe analyze lib` → `No issues found!`; `flutter test --no-pub test/features/flow/flow_section_test.dart` with loopback `NO_PROXY` → 15 passed; `git diff --check -- lib/features/flow/ui/flow_section.dart` clean.
- Open: the Windows debug build compiled under `build/navivibe-dev/windows/x64/runner/Debug`, but startup reported a lock conflict on the shared credentials store and entered its recovery path. The debug run was stopped; do not use it for a visual sign-off until dev data is isolated and the installed app's sign-in state is checked. The default debug output was locked (`LNK1168`). The prior route-by-route Impeccable review remains in `docs/design-reviews/desktop-impeccable-review.md`; no current-build window surfaced for a fresh visual review. Flutter's build-dir setting is back to `build`.
- Release: `[skip release]`

### 2026-12-15 · Codex · main
- Did: corrected the Phase A instrument boundary and hosts: physical instruments are desktop-only by default, Flow's Isobar is gated, and the existing Trending Ridge chart remains the cross-platform exception behind a collapsed expander. Status keeps latest latency as desktop summary text; the speed Slider and trim RangeSlider remain available. Removed the unapproved Moire/HalfLife host placements; added instrument semantics. No golden references were changed.
- Verified: `dart.exe analyze lib` → `No issues found!`. `test/goldens/` has no changed files. No tests or Windows build were run in this repair pass.
- Open: full focused verification and 1280×800/1000 px screenshots remain pending. `flow_section.dart` has a whole-file formatting diff that needs a narrow cleanup; the untracked Track DNA sheet remains untouched under the earlier scope instruction.
- Release: `[skip release]`

### 2026-12-15 · Codex · main
- Did: attempted the affected golden tests and an `--update-goldens` run; generated references were restored. This entry is superseded by the server-availability correction below: the run was made while Navidrome/social fixtures were unavailable or returning HTTP 400, so its image diffs do not establish product drift.
- Verified: a targeted Flow/Trending run reported 2 passed and 4 image diffs; a broader run reported 13 failures before it was stopped. Those results are inconclusive while required services are unavailable. No golden reference changes remain in the working tree.
- Open: rerun the affected suite with the required services healthy; review any remaining diffs before considering reference updates.
- Release: `[skip release]`

### 2026-12-15 · Codex · main
- Did: finished an earlier Phase A shell pass and review artifacts. The statement that existing instruments remained enabled on phone/TV/mobile Web was incorrect and is superseded by the correction above. TrackDnaSheet and `lib/features/ai_shuffle/**` were left untouched. Saved live Home/Library/Queue/Search/Settings captures under `docs/review/screenshots/phase-a/`; those captures are local-only and excluded from the public branch because they contain personal listening/library data.
- Verified: the earlier analyzer and focused-suite counts (113, 61, and 21) predate the current corrections. The reported 22 golden failures are inconclusive because required services were unavailable; do not use them to justify updating references.
- Open: exact 1280×800 and 1000 px saved screenshots remain pending. Do not begin Phase B until the current gate behavior and the affected goldens are reviewed with services healthy.
- Release: `[skip release]`

### 2026-12-15 · Codex · main
- Did: completed the live desktop screenshot pass and expanded `docs/design-reviews/desktop-impeccable-review.md` with route-by-route findings for Home, Search, Shuffle, Jam, Stats, Library, Trending, Settings, Equalizer, Queue, Status, Lyrics, About, and the full-screen player. Recorded the Smart Shuffle awkward-space issue as deferred because `lib/features/ai_shuffle/**` is out of scope, and documented the installed-binary caveat for Phase A visual verification.
- Verified: `git diff --check` clean apart from existing generated-plugin line-ending warnings. Focused Flutter analyzer/tests passed earlier in this task: `flutter analyze --no-pub lib` and the two focused test batches (`+19`, `+81`).
- Open: the Windows build was not verified; no successful fresh debug build result is established. The source-level change in `windows/runner/main.cpp` is not build evidence. The installed app identity also means its screenshot does not verify these source edits. No commit or push.
- Release: `[skip release]`

### 2026-12-15 · Codex · main
- Did: started Phase A from the corrected adoption plan. Added the desktop-only instrument gate across every currently hosted instrument, kept `TrackDnaSheet` and `lib/features/ai_shuffle/**` untouched, moved Queue’s single `TensionQueueSpine` below the Playing Next summary, changed Status to text-only current latency, collapsed Trending’s Ridge companion by default, and changed the inspector dock breakpoint to 1280 px with remembered docked/overlay preference.
- Verified: the plan now records the exact Phase A files, the pre-instrument non-desktop golden decision, confirmed Stats and social Quiet Hours providers, and the Moire/HalfLife later-decision status. Added breakpoint and gate unit coverage. Flutter/Dart commands were silent in this environment and were stopped; no pass is claimed.
- Open: run the focused Flutter tests/analyzer when the local Flutter tool responds; then inspect the running desktop app at 1920×1200, 1280×800, and a 1000 px-tall window before closing Phase A.
- Release: `[skip release]`

### 2026-12-15 · Codex · main
- Did: corrected `docs/review/desktop-adoption-plan.md` per direction: kept TrackDnaSheet unchanged, moved Status/Trending/Queue decisions to Phase A, deferred LatencyOscilloscope, added the full non-desktop render audit and confirmed Stats/Quiet Hours sources and Phase A files. No Dart changes.
- Verified: source inspection confirmed `IsobarWindField` is unguarded in Flow, Stats day counts come from `contributionGraphProvider` / `ContributionDay`, and `FriendAlertSettings` is social-only Quiet Hours state.
- Open: wait for approval before starting Phase A coding; MoireBlendField and HalfLifeOrbit remain listed for a later placement decision.
- Release: `[skip release]`

### 2026-12-15 · Codex · main
- Did: completed the documentation-only audit and adoption plan at `docs/review/desktop-adoption-plan.md`, using the existing desktop review as the named review-file substitute. No Dart, test, golden, server, endpoint, or package changes.
- Verified: required repository docs and the `prototype/physical-instruments` worktree were inspected; plan records host/data gaps, shell phases, golden scope, and conflicts.
- Open: wait for approval before starting Phase A shell coding; resolve the out-of-scope Smart Shuffle Harmonograph placement and add the `desktopInstruments` flag before later phases.
- Release: `[skip release]`

### 2026-12-15 · Codex · main
- Did: graduated the tested physical-instrument layer from `prototype/physical-instruments` into `main`; added the desktop Impeccable review at `docs/design-reviews/desktop-impeccable-review.md`; compacted Status and Trending instruments for narrow desktop layouts and added a title-bar copy-diagnostics action. No commit or push.
- Verified: `flutter analyze --no-pub lib` clean; focused instrument, Status, and Trending tests pass (39 tests). Impeccable changed-file detector returned no findings. Fresh Windows debug run is not verified because the existing native runner warning `C2220` stops the build.
- Open: run the full non-golden suite and desktop golden suite when the Windows runner warning is resolved; hardware/server behavior remains unverified.
- Release: `[skip release]`

### 2026-12-15 · Claude · main
- Did: server Reshuffle fix `reshuffle-v2` (commit `16fe19d`, `[skip release]`). Rejected
  songs no longer count as listened to, and a reshuffle ranks with the session-opening
  model. Installed and restarted on the server. Setting `V3_RESHUFFLE_OPENER=0` turns the
  ranking part off.
- Verified: 34 server tests pass on a scratch copy and on the live tree. Replay of one
  listener's reshuffle: favourites per 16 went from 0 to about 8. **Not verified on a
  phone yet.**
- Open: confirm on a phone that regular songs come back in Reshuffle.

### 2026-12-15 · Claude · main
- Did: new guide `docs/reference/pushing-and-deploying.md` (pushing, CI/CD, web deploy).
  Linked from `docs/reference/README.md`, `AGENTS.md`, `docs/RELEASING.md`, `docs/web-deploy.md`.
- Verified: links checked by reading only. **Not verified** by running the commands.
- Open: not committed yet.

### 2026-12-15 · Claude · main (cleanup)
- Did: deleted build and tool caches, and about 110 merged local branches with their
  clean worktrees. Remote branches on `origin` were not touched.
- Open, not merged into `main` (work kept):
  - `prototype/brain-3d`: 4 commits, local only, 3D brain tweaks.
  - `claude/composer-prominent-a41cf5`: 3 commits, pushed, composer feature.
  - `claude/elastic-moser-ae9b04`: 3 commits, pushed, Smart Shuffle from a playlist.
  - `claude/download-queue`: 3 commits, local only, download-queue server package.
  - `claude/strange-franklin-b92f6a`: 2 commits, local only, Windows app data folder.
  - `claude/shuffle-data-eval-f12997`: 2 commits, local only, offline evaluation harness (WIP).
  - `feature/search-online`: 1 commit, pushed, bot-aside server fix.
  - `claude/label-search-f25d4b`, `claude/compassionate-kare-028164`,
    `claude/musing-elgamal-915cda`, `claude/notification-pills-c6b171`,
    `claude/server-startcopy-scan-f56e90`, `claude/request-race-channels-28c394`: 1 commit each.
- Open: decide keep or delete for each one.

### 2026-12-14 · Claude · main
- Did: brain "rests" after about 6 seconds when idle to save battery. Shipped in release
  v2.0.0+272 (commit `07eb834`).
- Open: the website on the server still runs build 210. Deploy with `deploy-web.sh`
  (see `docs/reference/pushing-and-deploying.md`).

### 2026-12-20 · Claude · claude/project-thread-28zct9
- Did: wired the five physical instruments that were missing on an Android phone.
  Jam phone room uses `SyncLine` (Vernier ring for a guest in a playing room); Stats
  gets a `StrataDayPicker` over the period window and History's strata becomes the same
  picker (picked day and plays written as text, arrows/D-pad step it); `MatchSieve`
  (one-gate `OpticalSieveField`) on the Spotify, history and Exportify import results and
  the Data Queue batch result; `QuietHoursArc` (`NocturnalHorizonArc` with its own label)
  under Settings > Social > Quiet Hours; Trending's ridge gets a cursor that follows the
  picked rank (`ChartMovementRidge`). All hide without real data and on low-RAM devices.
- Verified: `flutter analyze --no-pub lib test` clean; `flutter test --no-pub --exclude-tags golden`
  2749 passed, 1 skipped, 0 failed (Linux). New tests: `test/features/round3/`.
- Open: re-record on Windows the goldens whose screens changed: `jam/room_guest.png`,
  `data_queue/data_queue_phone.png`, `data_queue/data_queue_ready_phone.png`,
  `spotify_import` finished. Not verified on a real phone.
