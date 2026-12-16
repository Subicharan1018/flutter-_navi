# NaviVibe desktop instrument adoption plan

Date: 2026-12-15<br>
Phase: Phase A implementation complete; awaiting review before Phase B<br>
Scope: Windows, Linux, and wide desktop Web<br>
Reference review: `docs/design-reviews/desktop-impeccable-review.md` (the attached prompt names the equivalent review as `docs/review/desktop-review-2026-12-15.md`; that exact path is not present)<br>
Server policy: fakes and mocks only; no real Navidrome server, endpoint, or server change

## 1. Constraints carried into implementation

- `AGENTS.md`, `PRODUCT.md`, `DESIGN.md`, `docs/reference/feature-inventory.md`, and the existing desktop review were read before this plan.
- `DESIGN.md` is authoritative: AMOLED black, monochrome white accent, opaque chrome, Inter type ladder, `ThemeTokens` / `Space` / `Radii` / `Motion`, no cards or shadows on desktop panels, and reduced motion respected.
- No new packages, no endpoint changes, and no wholesale merge of the prototype worktree.
- Smart Shuffle is out of scope. Its existing BrainField stays inline; no new instrument may be added to `lib/features/ai_shuffle/**`.
- Instruments never appear in repeated song rows, Search, sign-in, pairing, updates, error states, Lyrics, or About.
- Missing or empty signal data hides the instrument. The plan does not invent, interpolate, or fake product data.
- The working tree already contains the earlier physical-instrument adoption attempt. This plan records its current state and the corrections required before any new coding phase.

## 2. Instrument inventory and host audit

The prototype source is the `prototype/physical-instruments` worktree at:
`C:/Users/yoges/Documents/flutter-_navi/.claude/worktrees/physical-instruments-prototype`.

The two prototype widget tests are:

- `prototype/.../test/widgets/physical_instruments_test.dart`
- `prototype/.../test/widgets/physical_instruments_round2_test.dart`

The same tests are already present on `main` as `test/widgets/physical_instruments_test.dart` and `test/widgets/physical_instruments_round2_test.dart`. “Exists on main” below means the source widget is present in the current working tree; “hosted” also requires a valid, in-scope desktop host.

| Placement / instrument | Prototype file | Main status | Existing tests | Intended host or replacement |
|---|---|---|---|---|
| Equalizer / `ChladniPlate` | `lib/widgets/instruments/chladni_plate.dart` | Exists and is hosted | Physical instrument test; `test/features/equalizer_test.dart` | Beside `EqCurve` and the six band controls in `lib/features/equalizer/ui/equalizer_screen.dart`; controls remain the source of truth. |
| Song deep-dive / `HarmonographView` | `lib/widgets/instruments/harmonograph_view.dart` | Instrument source exists; the untracked `TrackDnaSheet` file has no caller and is not part of committed history | Physical instrument test; deep-dive model tests | Do not change or add a host under `lib/features/ai_shuffle/**`. Leave the untracked sheet for the user's decision; do not claim it renders on main. |
| Home → Flow / `IsobarWindField` | `lib/widgets/instruments/isobar_wind_field.dart` | Added in the current uncommitted implementation | Physical instrument test; `test/features/flow/flow_section_test.dart`; Flow goldens | Compact desktop-only preview inside `lib/features/flow/ui/flow_section.dart`, max 160 px, without pushing the first desktop shelf below the fold. |
| Jam / `VernierSyncRing` | `lib/widgets/instruments/temporal_instruments.dart` | Exists, not yet hosted in the Jam UI | Physical instrument test; Jam/social tests | Next to the existing sync status in `lib/features/social/ui/jam/jam_room.dart` / `jam_desktop.dart`; use `jamControllerProvider` drift data. |
| Queue / `TensionQueueSpine` | `lib/widgets/instruments/tension_queue_spine.dart` | Exists and is hosted | Round-2 physical test; queue pane tests | Top of `lib/player/queue_pane.dart`, under the summary line, 48–64 px. It must remain an inspector summary, not another transport control. |
| Status / `LatencyOscilloscope` | `lib/widgets/instruments/latency_oscilloscope.dart` | Exists and currently renders in Status, but is deferred from the adoption | Round-2 physical test; `test/features/status/status_screen_test.dart` | Do not place the oscilloscope in Status yet. Phase A shows current latency as text in the always-visible summary line; the instrument waits for a useful latency history signal. |
| Trending / `RidgeSeismograph` | `lib/widgets/instruments/ridge_seismograph.dart` | Existing cross-platform host | Round-2 physical test; `test/features/trending/trending_test.dart`; Trending golden | Keep the existing chart signal available on phone, TV, and Web behind a collapsed companion; ranked rows remain canonical and visible at 1000 px height. |
| Artist/composer / `CollaborationLoom` | `lib/widgets/instruments/collaboration_loom.dart` | Exists and is hosted in credits | Round-2 physical test; film-credit tests and goldens | Expandable Credits section below the table in `lib/features/film_credits/ui/credit_screen.dart`; never the first visual on the page. |
| Stats, History / `StrataTimeline` | `lib/widgets/instruments/strata_timeline.dart` | Exists and is hosted in History; Stats has a confirmed day-count source | Round-2 physical test; `test/features/everyday/history_test.dart`; Stats tests | Shared date scrubber for `HistoryScreen` and Stats. Stats uses `contributionGraphProvider` / `ContributionDay`; always show the selected date as text. |
| Playback speed / `StrobeFlywheel` | `lib/widgets/instruments/strobe_flywheel.dart` | Exists and is hosted | Round-2 physical test; `test/services/playback_tuning_test.dart` | Speed tile in `lib/player/playback_tuning_tiles.dart`; numeric speed and detents remain visible. |
| Crossfade / `PhaseBridgeRibbon.crossfade` | `lib/widgets/instruments/phase_bridge_ribbon.dart` | Exists, but crossfade mode is not yet hosted | Physical instrument test; settings/playback tests | Crossfade tile in Playback settings; use the existing `crossfadeSeconds` setting and label 0–12 seconds. |
| Song trim / Moments / `PhaseBridgeRibbon` trim mode | `lib/widgets/instruments/phase_bridge_ribbon.dart` | Exists and is hosted in the trim sheet | Physical instrument test; `test/features/everyday/song_trim_test.dart`; peak-moment tests | `lib/features/everyday/song_trim_sheet.dart`; preserve the 5-second minimum span and standard numeric controls. |
| Recognize / `SonarMembrane` | `lib/widgets/instruments/sonar_membrane.dart` | Exists and is hosted | Physical instrument test; `test/features/recognize/recognize_test.dart` | Listening/identifying state in `lib/features/recognize/ui/recognize_sheet.dart` only; idle and result states stay conventional. |
| Smart Playlists, Imports, Data Queue / `OpticalSieveField` | `lib/widgets/instruments/optical_sieve_field.dart` | Exists and is hosted in Smart Playlists; Imports/Data Queue hosts are missing | Round-2 physical test; smart-playlist, import, and data-queue tests | Batch/rule summary in `lib/features/smart_playlists/ui/rule_editor_screen.dart`, `lib/features/exportify_import/`, and `lib/features/data_queue/`; never per row. |
| Storage / `CacheSedimentStrip` | `lib/widgets/instruments/buffer_instruments.dart` | Exists and is hosted | Round-2 physical test; `test/services/play_cache_test.dart` and cache settings tests | Storage section beside the current cache value and Clear action in the settings/cache surface. |
| Overnight fetch, Quiet hours / `NocturnalHorizonArc` | `lib/widgets/instruments/buffer_instruments.dart` | Exists and is hosted for Album Overnight; FriendAlertSettings is the only Quiet Hours setting and is social-only | Round-2 physical test; album-overnight and social-rule tests | Keep the instrument in Album Overnight. Defer Quiet Hours placement; do not add it to the Jam/social alert settings until a later decision. |
| Sleep timer / `EclipseDial` | `lib/widgets/instruments/temporal_instruments.dart` | Exists and is hosted | Physical instrument test; Sleep Timer needs dedicated widget/keyboard coverage | `lib/player/sleep_timer.dart`; numeric duration and keyboard actions remain available. |

### Inventory notes

- The attached prompt calls this a 17-instrument inventory because `PhaseBridgeRibbon` has two distinct placements/modes. `MoireBlendField` and `HalfLifeOrbit` remain available in the prototype source for the user's placement decision. Their current uncommitted Blend and rotation placements were newly added in this change; remove those host edits and leave both widgets listed for decision.
- The physical widgets use the prototype's shared `InstrumentTicker` and canvas primitives. Before coding, each one still needs a semantics audit, standard-control fallback, reduced-motion static-frame check, and a review of `RepaintBoundary` / repaint behavior.
- Phase A uses a real central `desktopInstruments` boundary for instrument drawings. It is enabled on desktop layouts and disabled on Android phone, Android TV, and touch-sized Web. The established Trending Ridge host is the explicit cross-platform exception. New hosts use `desktopOnlyInstruments` and are desktop-only.

### Current non-desktop render audit

The current uncommitted hosts do not consistently guard new drawings with `PlatformUtils.isDesktop`. Before the corrected gate, the following can render on Android phone, Android TV, or mobile Web when their host route/data is available:

- `IsobarWindField`: `FlowSection` had no form-factor guard; this was confirmed for the first Flow check and is the clearest current mobile/TV/Web leak. The corrected host must use `desktopOnlyInstruments`.
- `ChladniPlate`: `EqualizerScreen` is shared; Android phone/TV can support the equalizer, while mobile Web shows the existing “No equalizer here” state.
- `HarmonographView`: the untracked `TrackDnaSheet` file has no caller; do not edit `lib/features/ai_shuffle/**` or claim a live host.
- `TensionQueueSpine`: `QueuePane` is shared by desktop and Now Playing surfaces; its current platform branches change interaction/layout, not whether the instrument is built.
- `CollaborationLoom`, `StrataTimeline`, `OpticalSieveField`, `CacheSedimentStrip`, `NocturnalHorizonArc`, `EclipseDial`, `StrobeFlywheel`, and `PhaseBridgeRibbon` trim mode: their current hosts have no non-desktop instrument gate; treat them as phone/TV/mobile-Web render paths wherever the existing feature route is available. The new Moire and HalfLife host edits are removed; they are not counted as existing placements.
- `LatencyOscilloscope`: its current Status host is shared and has only a desktop height branch; it can render on non-desktop today, but Phase A removes it from the Status visual and uses text latency instead.
- `SonarMembrane`: recognition is blocked on Web by `PlatformUtils.supportsSongRecognition`, so it is Android phone/TV-capable but not mobile Web-capable.
- `VernierSyncRing` and `PhaseBridgeRibbon.crossfade`: no host renders them today, so they have no current phone/TV/Web golden impact.

Non-desktop golden decision: instrument drawings return to their pre-instrument Android phone/TV/mobile-Web state, and those references must not be regenerated. Trending Ridge remains visible across form factors and its existing non-desktop reference stays unchanged. The two unhosted placements (`VernierSyncRing`, crossfade mode) stay unchanged. `SonarMembrane` stays unchanged on mobile Web because recognition is already unavailable there.

## 3. Data and empty/loading behavior

| Instrument | Current signal/provider | Missing, empty, or loading behavior required before adoption |
|---|---|---|
| ChladniPlate | `EqualizerService` / `EqualizerScreen` gains and `eqSlices` | Render only when the EQ surface has six usable gains; use the existing disabled/flat EQ state rather than inventing a curve. |
| HarmonographView | `SongDeepDiveResponse.audioFeatures` in the existing Track DNA sheet | Leave the Track DNA sheet and its host unchanged. The shared desktop gate must not fabricate a feature state; if the source widget is disabled on a non-desktop form factor, the sheet keeps its existing surrounding content. |
| IsobarWindField | `flowProvider` / `FlowState.blend` (`FlowBlend`) | Hide when Flow is idle, starting without blend data, or failed. Keep the existing retry/error copy. |
| VernierSyncRing | `jamControllerProvider` → `JamUiState.driftMs`, derived by `JamClock` | Hide while `driftMs` is null or the room is absent; retain the text “Syncing…” / “Catching up…” status. |
| TensionQueueSpine | Player/remote queue state consumed by `QueuePane` | Hide when there is no current song and no up-next queue; show a zero/empty summary only as ordinary text if the inspector is open. |
| LatencyOscilloscope | `statusControllerProvider` → `HealthRow.latency`, `busy`, and health level | Deferred. Phase A shows the latest known latency as text in the Status summary line, with checking/down text rows. No oscilloscope is rendered until a useful latency history signal exists. |
| RidgeSeismograph | `TrendingChart.entries` from the trending provider | Hide for empty charts or loading/error states; the ranked chart rows remain the complete fallback. |
| CollaborationLoom | `CreditIndex` / credit screen credit groups | Hide when there are no credit relationships; keep the ordinary credit lines and empty state. |
| StrataTimeline | Local `historyProvider` → `HistoryState.entries` grouped into `HistoryDay` counts | Hide while loading and when the day list is empty. Do not create synthetic zero days; show the selected date text when data exists. |
| StrobeFlywheel | `settingsProvider` playback speed / `setPlaybackSpeed` | Always retain the numeric value and standard speed control. Hide the instrument only if the setting cannot be read. |
| PhaseBridgeRibbon, crossfade | `settingsProvider.crossfadeSeconds` / `setCrossfadeSeconds` | Existing 0–12 second setting is sufficient; hide the ribbon if settings are unavailable, never substitute a default preview. |
| PhaseBridgeRibbon, trim | `SongTrim` state and selected song duration | Hide until a song duration and valid trim range are available; preserve the 5-second minimum guard and text fields/buttons. |
| SonarMembrane | `recognizeControllerProvider` phases `listening` and `identifying` | Render only in those phases. Permission blocked, failed, idle, and matched result states use their existing text/action UI. |
| OpticalSieveField | Smart playlist rules; import summaries from `exportifyImportsProvider`; Data Queue status/history providers | Render only when a rule/batch summary exists. Hide during loading, empty lists, or unavailable admin status; do not make row-level claims. |
| CacheSedimentStrip | Local `PlayCache` and `CacheSettingsService` values | Render only with a known byte/ratio value; leave the value and Clear action visible if the visual is hidden. |
| NocturnalHorizonArc | `albumOvernightProvider` preferences/queued albums; `FriendAlertSettings` is only the social friend-alert quiet-hours provider | Render only for Album Overnight when the feature is available and times are valid. Defer a Quiet Hours instrument because the current setting is social alert policy, not a general overnight playback window. |
| EclipseDial | `sleepTimerProvider` → `SleepTimerState.endsAt` / end-of-song state | Render only in the timer sheet with a known duration. “End of song” stays a labelled standard option, not a guessed duration. |

### Data gaps that defer work

- There is no existing latency-history series; Status currently has the latest probe result only. The Latency instrument is deferred, and Phase A uses text only.
- Jam exposes drift when a room is active, so the ring is feasible; it must not appear on the idle Jam landing state.
- Stats has a confirmed day-count source: `StatsScreen` reads `contributionGraphProvider` from `lib/features/ai_shuffle/logic/shuffle_providers.dart`, backed by `ShuffleRepository` / `GET /listening-log/contribution-graph` and `ContributionDay` in `contribution_graph_response.dart`. It already feeds `SummaryHero.dailyPlays`, `FortnightChart`, `TrendChart`, and `YearGrid`, so `StrataTimeline` may use this existing source without changing `lib/features/ai_shuffle/**`.
- `FriendAlertSettings` in `lib/features/social/logic/people_providers.dart` is the only current Quiet Hours setting. It is stored locally and consumed by social alert rules and `SocialSettingsSection`; it is not a general Jam playback or overnight-fetch setting, so Nocturnal Quiet Hours placement is deferred.
- Cache has local storage state; any server-side cache capacity not already exposed remains out of scope.
- `HarmonographView` receives real audio features through the existing Track DNA sheet, which remains unchanged by this work; no second host is proposed.

## 4. Existing desktop feature check

All named feature surfaces exist in the current main tree, so none needs to be built as part of instrument adoption:

- Equalizer: `lib/features/equalizer/ui/equalizer_screen.dart`
- Sleep Timer and playback tuning: `lib/player/sleep_timer.dart`, `lib/player/playback_tuning_tiles.dart`
- Crossfade: `lib/screens/settings_screen.dart` and `lib/providers/settings_provider.dart`
- Trim/Moments: `lib/features/everyday/song_trim_sheet.dart`, `lib/features/peak_moments/ui/moments_sheet.dart`
- Recognize: `lib/features/recognize/`
- Smart Playlists: `lib/features/smart_playlists/`
- Imports and Data Queue: `lib/features/exportify_import/`, `lib/features/data_queue/`
- Cache/storage: `lib/features/play_cache/`, `lib/services/play_cache.dart`, cache settings
- Overnight fetch: `lib/features/album_overnight/`
- Quiet Hours: `FriendAlertSettings` / social settings and rules in `lib/features/social/`; this is social-only, so no general overnight host exists.
- Jam sync: `lib/features/social/logic/jam_sync.dart` and Jam room UI
- Status: `lib/features/status/`
- Trending: `lib/features/trending/`
- Credits: `lib/features/film_credits/`

The implementation must not add missing product features just to give an instrument somewhere to live. The remaining integration gaps are Jam ring, crossfade ribbon, Optical Sieve in Imports/Data Queue, and the decision for MoireBlendField/HalfLifeOrbit. Stats timeline data is confirmed. Quiet Hours placement is explicitly deferred.

## 5. Shell changes proposed from the review

Phase A is the shell prerequisite plus the existing-host gate:

1. Give every desktop route a title, applicable count/subtitle, and one primary action row. Library becomes title/count → one filter row → existing table, preserving current row height, grid/list toggle, and column chooser.
2. Turn Queue into an inspector: header/tabs, one-line summary, then exactly one `TensionQueueSpine` under that summary, followed by one control band in the specified order. Keep it open/resizable at widths ≥1280; make it on-demand below 1280, opened from the player-bar Queue button, closed by Esc or the same button, with a remembered preference per width class.
3. Keep the player bar transport-only. Preserve artwork/title/artist/transport/seek/volume; retain right-side actions with visible hover labels and keyboard shortcuts. Do not duplicate queue controls in the bar when Queue is open.
4. Group the left rail into Destinations, Library filters, Your playlists, and Shared playlists. Settings stays pinned at the bottom; collapsed groups show icons with tooltips.
5. Make the top Search field visibly activate the Search route, rail highlight, and focus ring while preserving its position.
6. Give album, artist, composer, playlist, favourites, and category routes one identity-header → action-row → table/shelf grammar. Artwork is 160–200 px and not a second hero.
7. Keep Settings as two columns. Separate account/server state and destructive actions under their own heading and confirmation dialogs.
8. Keep the existing one-sentence explanations for Flow and Jam. Defer new copy for Why These Songs because that section is inside the explicitly excluded `lib/features/ai_shuffle/**` tree; Smart Shuffle receives only the permitted rail tooltip.

Confirmed Phase A files from the current shell implementation:

- `lib/widgets/app_scaffold.dart` — desktop shell composition and panel ownership
- `lib/widgets/shell/desktop/desktop_layout.dart` — rail/panel sizing and remembered layout state
- `lib/widgets/shell/desktop/library_rail.dart` — rail grouping, collapse, and tooltips
- `lib/widgets/shell/desktop/now_playing_panel.dart` — Queue/Now Playing inspector selection and close behavior
- `lib/widgets/shell/desktop/player_bar.dart` — transport actions and Queue entry point
- `lib/widgets/shell/desktop/top_bar.dart` — Search field and desktop top chrome
- `lib/widgets/shell/desktop/focus_regions.dart` — desktop traversal/focus regions
- `lib/widgets/mini_player.dart`, `lib/widgets/shell/mini_player_view.dart`, and `lib/widgets/shell/mini_player_parts.dart` — shared transport/action semantics
- `lib/player/queue_pane.dart` — inspector rebuild and the single existing `TensionQueueSpine` placement
- `lib/screens/library_screen.dart`, `lib/screens/library/desktop_library_page.dart`, and `lib/widgets/table/song_table.dart` — Library title/filter/table grammar
- `lib/screens/search_screen.dart` — Search route focus/highlight behavior
- `lib/screens/settings_screen.dart` and `lib/screens/settings_folders.dart` — Settings two-column grouping
- `lib/screens/album_details_screen.dart`, `lib/screens/artist_screen.dart`, `lib/screens/composer_screen.dart`, `lib/screens/playlist_details_screen.dart`, `lib/screens/favorites_screen.dart`, and `lib/screens/category_screen.dart` — shared detail-route grammar
- `lib/features/status/ui/status_screen.dart` — always-visible text summary, copy action, and no oscilloscope in Phase A
- `lib/features/trending/ui/trending_screen.dart` — always-visible summary, collapsed Ridge companion, and 1000 px row/action guard
- `lib/utils/platform_utils.dart` — 1280 px dock threshold used by the shell
- `lib/core/layout/window_size.dart` — 1280 px expanded/medium split
- `lib/core/desktop_instruments.dart` — central gate; desktop default-on, Android phone/TV/mobile Web default-off, no package
- `lib/widgets/instruments/chladni_plate.dart`
- `lib/widgets/instruments/collaboration_loom.dart`
- `lib/widgets/instruments/harmonograph_view.dart` (shared boundary only; `TrackDnaSheet` is unchanged)
- `lib/widgets/instruments/isobar_wind_field.dart`
- `lib/widgets/instruments/latency_oscilloscope.dart` (gated for any future host; not rendered by Status)
- `lib/widgets/instruments/moire_blend_field.dart`
- `lib/widgets/instruments/optical_sieve_field.dart`
- `lib/widgets/instruments/phase_bridge_ribbon.dart`
- `lib/widgets/instruments/ridge_seismograph.dart`
- `lib/widgets/instruments/sonar_membrane.dart`
- `lib/widgets/instruments/strata_timeline.dart`
- `lib/widgets/instruments/strobe_flywheel.dart`
- `lib/widgets/instruments/tension_queue_spine.dart`
- `lib/widgets/instruments/buffer_instruments.dart`
- `lib/widgets/instruments/temporal_instruments.dart`
- `test/core/desktop_instruments_test.dart`
- `test/core/window_size_test.dart`
- the existing instrument host files listed in Section 2 — gate every currently hosted instrument through the central flag without editing `lib/features/ai_shuffle/**`

## 6. Phase list, files, and golden scope

### Phase A — shell and existing-host gate, no new instrument placement

Files: all confirmed shell files above; `lib/core/desktop_instruments.dart`; every current instrument host in Section 2; `lib/features/status/ui/status_screen.dart`; and `lib/features/trending/ui/trending_screen.dart`.

Phase A behavior: the desktop Status summary always includes latest latency as text, with primary rows and actions visible in a 1000 px-tall window; the summary is not added to phone/TV. Trending keeps its summary visible and Ridge behind a collapsed expander on every form factor. Queue has exactly one `TensionQueueSpine` under its summary. `desktopInstruments` is enabled only for desktop layouts and gates every physical instrument except the established cross-platform Trending Ridge host. Phone/TV/mobile-Web instrument goldens must match the pre-instrument state; Trending's existing cross-platform reference stays unchanged. New hosts use `desktopOnlyInstruments`. `LatencyOscilloscope` is not rendered by Status.

Tests: queue open/close at 1279/1280, Esc, remembered width-class state, exactly one spine under the summary, rail groups, Search focus, Settings columns, detail-header grammar, Status/Trending summary and collapsed-expander behavior, primary rows/actions at 1000 px height, feature-gate behavior on desktop/phone/TV/mobile Web, and unchanged/pre-instrument phone/TV goldens.

Golden candidates, only if changed: `test/goldens/desktop_menu_test.dart`, `test/goldens/song_table_goldens_test.dart`, `test/goldens/library_sections_test.dart`, `test/goldens/flow_test.dart`, `test/goldens/film_credits_test.dart`, `test/goldens/trending_test.dart`, `test/goldens/player/`, and desktop shell/player/settings/library assets under `test/goldens/desktop/`. Desktop goldens may add the approved desktop summaries/expander. Phone/TV/mobile-Web references must remain byte-identical to their pre-instrument state; do not regenerate them. Trending's existing cross-platform drawing stays in its established reference.

### Phase B — adjustable controls

Files: `lib/widgets/instruments/temporal_instruments.dart`, `strobe_flywheel.dart`, `phase_bridge_ribbon.dart`, `chladni_plate.dart`; playback tuning, Settings crossfade, song trim, and Equalizer hosts; semantics and keyboard tests.

Tests: arrows, Shift+arrows, Home/End, focus ring, standard fallback controls, reduced motion, and 5-second trim guard.

Golden candidates: affected desktop playback/settings and equalizer surfaces only, including `settings_playback_1366x768.png` / `settings_playback_1920x1080.png` if the host changes. Do not regenerate unrelated goldens.

### Phase C — state summaries

Files: `tension_queue_spine.dart`, `temporal_instruments.dart`, `buffer_instruments.dart`, `sonar_membrane.dart`, `optical_sieve_field.dart`; Queue, Jam, storage, overnight/quiet-hours, Recognize, Smart Playlist, Imports, and Data Queue hosts.

Tests: provider loading/empty/failed states, semantics values, standard controls, Queue semantics/keyboard/missing-data behavior only (no second `TensionQueueSpine` placement), Jam sync, cache Clear action, and import/data-queue batch summaries.

Golden candidates: affected desktop Queue/player, Jam, settings, Recognize, Smart Playlist, Imports/Data Queue surfaces only. Confirmed target suites are `test/goldens/player/`, `test/goldens/jam/`, `test/goldens/data_queue/`, and the existing import golden files; phone/TV goldens are comparison-only and must remain identical.

### Phase D — explanatory visuals

Files: `isobar_wind_field.dart`, `strata_timeline.dart`, and `collaboration_loom.dart`; Flow, History/Stats, and credits. Status and Trending placement decisions are already Phase A. `LatencyOscilloscope` is deferred. `HarmonographView` remains in the unchanged Track DNA sheet and has no Phase D host work.

Tests: expandable/collapsed defaults where applicable, first rows/actions visible at 1000 px height, semantics text, reduced-motion static frames, and missing-data hiding.

Golden candidates: affected desktop Flow, Trending, Status, History/Stats, credits, and detail surfaces; confirmed target suites are `test/goldens/flow/`, `test/goldens/trending/`, `test/goldens/film_credits/`, and the relevant desktop shell/detail images. No Smart Shuffle golden changes.

Every phase also runs `flutter analyze --no-pub lib`, relevant feature tests, the desktop golden suite, and a live fake-backed review at 1920×1200, 1280×800, and a 1000 px-tall window. Screenshots belong beside this plan under `docs/review/screenshots/` once coding begins.

## 7. Accessibility and performance gates

Every instrument must have:

- one `Semantics` node naming its signal and current value in words;
- a visible numeric/text value beside the drawing;
- keyboard adjustment where applicable: arrows, Shift+arrows ×10, Home/End, and a tokenized focus ring;
- an existing slider/field/select fallback;
- at least 32 px desktop hit targets;
- a static frame under reduced motion, inactive window, or off-screen conditions.

Implementation must use `CustomPainter` with data-sensitive `shouldRepaint`, `RepaintBoundary`, the shared ticker capped at 30 fps, and no rebuild on every playback-position tick unless the signal is position-based. Profile the 1920×1200 Library table with Queue open and record frame times in the phase report.

## 8. Conflicts and corrections before coding

1. The current Status and Trending integrations are visible instrument blocks, not the settled Phase A design. Phase A must keep the text summary visible, put Ridge behind a collapsed expander, defer Latency entirely, and keep primary rows/actions above the fold.
2. `desktopInstruments` is desktop-only for every instrument drawing except the established cross-platform Trending Ridge host. `FlowSection` uses `desktopOnlyInstruments`; its phone/TV/Web reference returns to the pre-instrument state. Do not edit `lib/features/ai_shuffle/**`.
3. The current instrument tests cover rendering and a few taps/drags, but not the required semantics, keyboard, focus, fallback-control, or missing-data behavior. Those are implementation gates, not reasons to fake data.
4. `MoireBlendField` and `HalfLifeOrbit` are listed for the user's placement decision. Remove their new uncommitted Blend and rotation hosts; preserve the widget definitions.
5. The existing review recommended conservative instrument placement and opaque desktop chrome. The attached map is compatible with that direction when non-desktop gating, Queue single-instance placement, and the Status/Trending/Latency decisions above are applied.

## 9. Phase A implementation status

Implemented in the current Phase A slice: the 1280 px dock threshold, remembered docked/overlay inspector preference, one Queue spine directly under the “Playing Next” summary, desktop-only Status latency text, the collapsed Trending companion, explicit rail group labels, Flow first-timer tooltip copy, empty-data no-gap checks, and the central desktop instrument boundary. The boundary is disabled on phone/TV/mobile Web, with Trending Ridge as the explicit cross-platform exception. The Moire and HalfLife widget definitions remain for the user's placement decision; their new hosts are removed. `TrackDnaSheet` and every file under `lib/features/ai_shuffle/**` remain untouched by Phase A.

The non-desktop decision is explicit: instrument drawings are hidden on phone/TV/mobile Web except the established Trending Ridge chart. Unhosted Vernier and crossfade mode stay unchanged. MoireBlendField and HalfLifeOrbit remain available for the user's placement decision and receive no host. Stats day counts come from `contributionGraphProvider` in `lib/features/ai_shuffle/logic/shuffle_providers.dart`, backed by `ShuffleRepository` and `GET /listening-log/contribution-graph`; `FriendAlertSettings` in `lib/features/social/logic/people_providers.dart` is the only Quiet Hours setting and is social-alert-only, so Nocturnal Quiet Hours placement is deferred. No server, endpoint, package, or golden was changed.

Verification record: Flutter 3.47.0 / Dart 3.13.0. Earlier focused test counts (113, 61, and 21) predate the corrections below. The affected golden run occurred while the Navidrome server was unavailable; its 22 failures and pixel differences are environmental and are not evidence for changing references. No golden was regenerated. A Dart analysis run after the source fixes returned exit code 0 with one unnecessary-import info, which was removed; the analyzer was not rerun after that cleanup. The installed Windows app's live accessibility tree was inspected, but its screenshot initially showed a different foreground window; it does not verify these source edits. Exact 1280×800 and 1000 px visual captures remain pending.
