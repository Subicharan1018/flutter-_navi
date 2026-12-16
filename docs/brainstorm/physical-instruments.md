# NaviVibe Physical Instruments — High-Texture Monochrome & Round 2

Catalog, purpose, optimization architecture, current prototype wiring, and candidate adoption map for NaviVibe's **High-Texture Monochrome** (Round 1) and **Round 2** physical instruments.

> [!NOTE]
> All Flutter implementations currently live on isolated branch **`prototype/physical-instruments`** in worktree `.claude/worktrees/physical-instruments-prototype` (not merged into `main`). Interactive browser canvases live in [physical_instruments_prototype.html](file:///C:/Users/yoges/.gemini/antigravity/brain/06af007a-b3fc-467b-8a17-d2eb2a108b02/physical_instruments_prototype.html) and [physical_instruments_round2.html](file:///C:/Users/yoges/.gemini/antigravity/brain/06af007a-b3fc-467b-8a17-d2eb2a108b02/physical_instruments_round2.html).

---

## 1. Visual Language & Core Engineering (`lib/widgets/instruments/`)

Physical instruments replace generic sliders, spinners, empty chrome, and flat progress bars with tactile `#FFFFFF`-on-`#000000` scientific/optical hardware (`ThemeTokens.accent` ink on `ThemeTokens.bgBase` ground; `ThemeTokens.danger` reserved strictly for unreachable service fault lines in `LatencyOscilloscope`).

- **Two visual tiers across the two rounds:**
  - **Round 1 — High-Texture Monochrome:** Particle physics, etched micro-stipple plates, Moiré lattices, and barometric grain rendered via 4-bucket `Canvas.drawRawPoints` batching (`PointBuckets`).
  - **Round 2 — Mixed Grain & Upgraded Vector Optics:** Instruments #1, #2, and #5 retain machined micro-grain (`StrobeFlywheel`, `OpticalSieveField`, `TensionQueueSpine`), while **#3, #4, #6, #7, and #8** (`RidgeSeismograph`, `CollaborationLoom`, `LatencyOscilloscope`, `NocturnalHorizonArc`, `CacheSedimentStrip`, `StrataTimeline`) were upgraded to **zero-speckle precision vector geometry & `ui.Gradient` optics** (smooth occlusion planes, pinned transverse strings, phosphor persistence glow, Braun astrolabe dials, sliced geological bars).
- **Shared runtime engine ([instrument_canvas.dart](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/widgets/instruments/instrument_canvas.dart)):**
  - `InstrumentTicker`: unifies 30 fps frame throttling (`33 ms`), `MotionScope` reduced-motion compliance, `TickerMode` route gating, `AppLifecycleState` background pause, 400 ms off-screen viewport culling (`RenderBox.localToGlobal`), and bounded wake windows (`4–7 s`, waking on mount/change/interaction and cancelling timers when idle).
  - `PointBuckets` + `paintEtchedPlate` + `unitRingDirs`: 4 GPU `drawRawPoints` draw calls per particle instrument, cached normalized plate stipple coordinates, cached unit-circle trig tables, precomputed 49×49 bilinear Chladni gradient LUT (zero per-frame trig in particle physics), and preallocated `Path`/`Paint`/`ui.Shader` caches across painters.

---

## 2. Round 1 — High-Texture Monochrome Catalog

Interactive showcase: [physical_instruments_prototype.html](file:///C:/Users/yoges/.gemini/antigravity/brain/06af007a-b3fc-467b-8a17-d2eb2a108b02/physical_instruments_prototype.html)

| # | Widget & Source | Metaphor & Visual Style | What It Serves (Signal & Interaction) | Wired in Prototype |
|---|---|---|---|---|
| 1 | `ChladniPlate` (`lib/widgets/instruments/chladni_plate.dart`) | Etched plate + ~2,400 nodal sand grains | Visualizes the 6-band graphic EQ (`60 Hz–15 kHz` modal pairs) and compressor headroom compression (`peakBoostDb` shrinks outer frame). Grains migrate via precomputed 49×49 LUT toward nodal lines (`\|F\| ≈ 0`) and settle early. | [eq_curve.dart:178](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/equalizer/ui/eq_curve.dart#L178) (`EqualizerScreen` / `EqualizerPanel`) |
| 2 | `HarmonographView` (`lib/widgets/instruments/harmonograph_view.dart`) | Damped Lissajous pendulum ink + reticle + dust | Encodes a song's audio DNA (`energy`, `valence`, `acousticness`, `danceability`, `tempo`) into a deterministic harmonic signature. Supports drag-to-rotate phase/tilt. | [track_dna_sheet.dart:32](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/ai_shuffle/ui/widgets/track_dna_sheet.dart#L32) (`TrackDnaSheet`, `SongDeepDiveResponse`) |
| 3 | `MoireBlendField` (`lib/widgets/instruments/moire_blend_field.dart`) | Counter-rotating dual concentric Moiré lattices | Represents two listeners' musical overlap (`matchPct`, pulling centers closer as match rises) with constructive interference brightening in the intersection. Tap left / center / right to toggle `BlendFilterSide` (`yours`, `both`, `theirs`, `all`). | [blend_screens.dart:228](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/social/ui/blend_screens.dart#L228) (`BlendScreen`) |
| 4a | `PhaseBridgeRibbon` (`lib/widgets/instruments/phase_bridge_ribbon.dart`) | Tension waveform filaments + replay hotspots + cut shears | Replaces a plain `RangeSlider` for non-destructive song trim (`startSeconds..endSeconds` with `minSpan = 5 s`) and shows `hotspotRatios` replay markers along the top rail. | [song_trim_sheet.dart:75](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/everyday/song_trim_sheet.dart#L75) (`SongTrimSheet`) |
| 4b | `PhaseBridgeRibbon.crossfade` (`lib/widgets/instruments/phase_bridge_ribbon.dart:41`) | Overlapping equal-power fade envelopes (`cos`/`sin(u·π/2)`) | Visualizes `0–12 s` crossfade zone width (or gapless splice hairline at `0 s`) and adjusts duration on horizontal drag. | **Not yet wired** (tested in [physical_instruments_test.dart](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/test/widgets/physical_instruments_test.dart)) |
| 5 | `IsobarWindField` (`lib/widgets/instruments/isobar_wind_field.dart`) | Barometric isobar contours + 360 streamline wakes | Expresses endless radio character (`familiarShare` laminar flow vs `freshShare` / `exploreShare` curling turbulence) plus weather temperature speed and humidity contour density. Tap to wake streamline flow. | [flow_section.dart:137](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/flow/ui/flow_section.dart#L137) (`FlowSection`) |
| 6 | `SonarMembrane` (`lib/widgets/instruments/sonar_membrane.dart`) | 120-vertex deformed acoustic perimeter + echo rings + vernier bezel | Live listening & identifying visualizer for song recognition. Modulates membrane breathing via `amplitude`, switches to rotating vernier ticks during `identifying`, and eliminates outer widget rebuilds. | [recognize_sheet.dart:138](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/recognize/ui/recognize_sheet.dart#L138) (`RecognizeSheet`) |
| 7a | `EclipseDial` (`lib/widgets/instruments/temporal_instruments.dart:13`) | 24-tick lunar compass + eclipsing shadow disc | Interactive circular sleep-timer dial (`5..90` min) where dragging around the rim sets duration and the inner disc eclipses as `remainingFraction` nears zero. | [sleep_timer.dart:143](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/player/sleep_timer.dart#L143) (`SleepTimer`) |
| 7b | `VernierSyncRing` (`lib/widgets/instruments/temporal_instruments.dart:152`) | 36-tick precision phase gauge | Compares host vs client clock offset (`driftMs` clamped `±3000 ms`, bright lock inside `±1500 ms` threshold) around playback sync badges. | **Not yet wired** (tested in [physical_instruments_test.dart](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/test/widgets/physical_instruments_test.dart)) |
| 7c | `HalfLifeOrbit` (`lib/widgets/instruments/temporal_instruments.dart:216`) | 34 px compact orbital decay arc + orbiting dot | Shows remaining rest cooldown (`until`, up to 90 days) for temporarily rested songs in Rotation settings. | [rotation_taste_section.dart:45](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/rotation/ui/rotation_taste_section.dart#L45) (`RotationTasteSection`) |

---

## 3. Round 2 — High-Texture & Clean Optical Catalog

Interactive showcase: [physical_instruments_round2.html](file:///C:/Users/yoges/.gemini/antigravity/brain/06af007a-b3fc-467b-8a17-d2eb2a108b02/physical_instruments_round2.html)

| # | Widget & Source | Visual Tier | What It Serves (Signal & Interaction) | Wired in Prototype |
|---|---|---|---|---|
| 1 | `StrobeFlywheel` (`lib/widgets/instruments/strobe_flywheel.dart`) | Machined brushed platter + stroboscopic aliasing ticks | Rotary playback-speed dial (`0.5×–2.0×`) with haptic detents (`0.75, 1.0, 1.25, 1.5, 2.0`). Stroboscopic outer ring holds optically stationary at `1.0×` and drifts backward/forward when slower/faster. | [playback_tuning_tiles.dart:63](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/player/playback_tuning_tiles.dart#L63) (`PlaybackSpeedTile`) |
| 2 | `OpticalSieveField` (`lib/widgets/instruments/optical_sieve_field.dart`) | Etched optical collimator + falling dot beam through slits | Visualizes live Smart Playlist rule filtering: `AND` stacks sequential horizontal slits (`gateCount`, max 5) while `OR` opens a parallel single gate; slit aperture & surviving beam density track `matchRatio`. | [rule_editor_screen.dart:122](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/smart_playlists/ui/rule_editor_screen.dart#L122) (`SmartPlaylistEditor` / rule editor) |
| 3 | `RidgeSeismograph` (`lib/widgets/instruments/ridge_seismograph.dart`) | **Upgraded dust-free** occluded isometric ridges + gradient sheen + vernier | Plots `#1..#N` chart elevations with rear-ridge occlusion, vertical front-ridge ribs, and tap/drag vernier rank hairline (`onSelect`). | [trending_screen.dart:135](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/trending/ui/trending_screen.dart#L135) (`TrendingScreen`) |
| 4 | `CollaborationLoom` (`lib/widgets/instruments/collaboration_loom.dart`) | **Upgraded dust-free** caliper hub + directional gradient tension chords | Connects left orbital film nodes (`filmSongCounts`, up to 18) to an artist/composer hub with chord weight proportional to track count and traveling harmonic pulses. Tapping strums the selected film (`sin(pi·u)`) via `onSelectFilm`. | [credit_screen.dart:102](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/film_credits/ui/credit_screen.dart#L102) (`CreditScreen`) |
| 5 | `TensionQueueSpine` (`lib/widgets/instruments/tension_queue_spine.dart`) | Mechanical tape-tension tick strip | Summarizes queue position at the top of `QueuePane`: wound dim left ticks (`historyCount`), bright capstan playhead, bright upcoming ticks (`upNextCount`), and a top bracket spanning `handoverWindow` (`10` preloaded tracks). | [queue_pane.dart:189](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/player/queue_pane.dart#L189) (`QueuePane`) |
| 6 | `LatencyOscilloscope` (`lib/widgets/instruments/latency_oscilloscope.dart`) | **Upgraded dust-free** dual-trace phosphor CRT scope + calibrated graticule | Displays server health latencies (`List<ServiceTrace>`) against a `1500 ms` dashed slow threshold (`slowThresholdMs`), oscillating check traces, and dashed danger fault baselines when `down: true`. Cached paths + gradients during sweep. | [status_screen.dart:50](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/status/ui/status_screen.dart#L50) (`StatusScreen`) |
| 7a | `NocturnalHorizonArc` (`lib/widgets/instruments/buffer_instruments.dart:15`) | **Upgraded dust-free** Braun/astrolabe 24 h chronograph dial | Shows configured overnight fetch window (`nightFrom..nightTo`) as a luminous sectoral wedge with sweeping chronograph hand plus `queuedCount` bezel nodes on the inner track. | [album_overnight_screen.dart:106](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/album_overnight/ui/album_overnight_screen.dart#L106) (`AlbumOvernightScreen`) |
| 7b | `CacheSedimentStrip` (`lib/widgets/instruments/buffer_instruments.dart:193`) | **Upgraded dust-free** 24-sector interlocking storage strip + frontier needle | Displays LRU cache fill (`usedRatio`): hollow empty blocks, dimly outlined cold LRU blocks on the left, solid white hot blocks on the right, and an active eviction frontier needle. | [play_cache_section.dart:80](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/play_cache/ui/play_cache_section.dart#L80) (`PlayCacheSection`) |
| 8 | `StrataTimeline` (`lib/widgets/instruments/strata_timeline.dart`) | **Upgraded dust-free** smoothed spline envelope + sliced rounded columns | Interactive listening-history scrubber plotting daily play density (`dayCounts`) cut by clean horizontal geological strata bands; tap/drag selects a day index (`onSelectDay`). | [history_screen.dart:90](file:///c:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype/lib/features/everyday/history_screen.dart#L90) (`HistoryScreen`) |

---

## 4. Where We Can Use Them in NaviVibe

### A. Ready Components Waiting to Wire (Already Implemented & Tested)

1. **`Crossfade` setting row (`lib/player/playback_tuning_tiles.dart`)** → Wire `PhaseBridgeRibbon.crossfade(seconds: ..., onChanged: ...)` under the Crossfade tile so `0–12 s` displays the exact equal-power overlap chamber rather than a numeric slider alone.
2. **Jam room clock/drift indicator (`lib/features/social/ui/jam/`, driven by `jam_sync.dart`)** → Wire `VernierSyncRing(driftMs: ...)` next to sync status pills to make the ±1500 ms lock threshold tangible without text noise.

### B. High-Fit Candidate Screens Across the Codebase

| Instrument(s) | Candidate Screen / Feature (`feature-inventory.md`) | Signal It Should Encode & Why It Fits |
|---|---|---|
| `PhaseBridgeRibbon` | **Saved Moments / Highlights (`MomentsSheet`, `lib/features/peak_moments/ui/moments_sheet.dart`) & `PeakScrubber`** | Shares the exact `5–90 s` segment selection + `seekLog_v1` auto-hotspot model already supported by `hotspotRatios`. |
| `CacheSedimentStrip` | **Auto Downloads (`lib/features/auto_download/ui/auto_download_section.dart`) & Offline Storage (`Settings -> Downloads & storage`)** | Shows `budget_mb` (`2048 MB` default capped at `10%` free space) fill, LRU eviction frontier, and 30-day cooldown slots. |
| `OpticalSieveField` | **Batch Importers (`ExportifyImportScreen`, `HistoryImportScreen`, `SpotifyImportScreen`, `DataQueueScreen`)** | Visualizes library matches passing immediately into the playlist vs unmatched tracks diverted to the wishlist / retry queue (`batch / match ratio`). |
| `CollaborationLoom` | **Artist collaborations / Replay (`ArtistScreen` `ArtistFilmsSection`, `ComposerScreen`, `PlaylistSuggestionsScreen`)** | Connects composer/singer credits to films on `ArtistScreen`, or connects cluster seeds to recommended tracks in `PlaylistSuggestionsScreen` (`lib/screens/playlist_suggestions.dart`). |
| `StrataTimeline` | **Listening Stats (`StatsScreen` `FortnightChart` / `TrendChart`) & `MonthScreen` (`lib/features/month/ui/month_screen.dart`)** | Serves as an interactive density scrub bar across days in 7d/30d stats windows or inside `MonthSheet`. |
| `HarmonographView` | **Yearly/Monthly Identity (`WrappedScreen` in `lib/features/wrapped/`, `ReplayScreen` in `lib/screens/replay/`)** | Generates a unique acoustic glyph for a user's Top Mix, Listening Type, or Highlighted Song share card. |
| `NocturnalHorizonArc` | **Quiet Hours (`Settings -> Social & Jam -> Quiet Hours` in `social_settings_section.dart`)** | Uses the exact start-hour-to-end-hour 24h sector dial to pick notification suppression windows cleanly. |
| `LatencyOscilloscope` | **Streaming Audio Quality / Network Transcode Switcher (`AudioQuality` in `lib/services/transcoding_service.dart`)** | Plots measured link latency / buffering headroom against Wi-Fi vs Cellular bitrate thresholds. |
| `TensionQueueSpine` | **Recent Queues (`RecentQueuesSheet`) & Playlist History (`PlaylistHistorySheet`)** | Previews queue size/balance (`played` vs `upcoming`) before tapping restore. |
| `SonarMembrane` | **Voice Dictation (`VoiceSearchButton`, `lib/services/voice_input.dart`) & Preview Feed (`PreviewFeedScreen`)** | Replaces static mic glow during 20 s speech capture in Search/Login, or provides subtle acoustic pulse feedback behind 30 s audio previews. |

---

## 5. Layout, Motion & Test Guardrails (Observed on Current Code)

- **Keep heights compact on dense test/desktop pages:** During test runs on `prototype/physical-instruments`, `status_screen_test.dart` (`y = 1114.5 > 1000.0` clipping `copy-diagnostics` and missing `"1.2.3 (45)"`) and `trending_test.dart` (finding 4 `ChartRow`s instead of 5 above the fold) failed purely because injecting 128–148 px instruments shifted list items below fixed viewport expectations. Before graduating from prototype to `main`, keep cards in `StatusScreen` / `TrendingScreen` compact (~`72–96 px`), behind expandable sections, or update screen layout geometry deliberately.
- **Avoid inside long scrolling row templates:** Keep per-row song items (`SongTile`, `SongTableSliver`) free of particle tickers; only lightweight static gauges like 28 px `HalfLifeOrbit` belong on repeated list rows.
- **Motion & lifecycle rules:** Every animated instrument runs through `InstrumentTicker`, pausing automatically when `MotionLevel.reduced` is active (default on Android TV and low-RAM Android), when scrolled off screen, or when `TickerMode` is disabled.

---

## 6. Verification Snapshot (`prototype/physical-instruments`)

Observed immediately after the latest optimization edits in `.claude/worktrees/physical-instruments-prototype`:

- **`flutter analyze --no-pub`** on `lib/widgets/instruments` + 17 wired files and both instrument test files: `No issues found!`.
- **`flutter test --no-pub test/widgets/physical_instruments_test.dart test/widgets/physical_instruments_round2_test.dart`**: **10 passed, 0 failed, 0 skipped**.
- **Broader wired feature tests** (`equalizer_test`, `flow`, `recognize`, `rotation`, `album_overnight`, `film_credits`, `smart_playlists`, `status`, `trending`, `queue_pane_*`): **218 passed, 3 failed, 0 skipped** (all 3 failures are the vertical viewport scroll assertions in `status_screen_test.dart` and `trending_test.dart` noted above).
- **Not verified:** Runtime frame pacing / GPU timings on live Windows/Android hardware.
