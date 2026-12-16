# NaviVibe desktop review and physical-instrument placement

Date: 2026-12-15<br>
Surface: Windows desktop shell at 1920 × 1200, with source review of every desktop route and overlay<br>
Mode: Operate<br>
Review method: Impeccable critique rubric + live NaviVibe inspection + repository docs and current code

## Executive verdict

NaviVibe already has a strong desktop premise: a dark, music-first shell with a persistent library rail, a resizable Now Playing panel, a dense song table, and a fixed player bar. The current live window reads as a capable library tool, but its information hierarchy is flatter than the product deserves. The player, queue, and library compete for the same visual weight, while several high-value tools are hidden behind secondary routes or presented as generic settings rows.

The physical-instrument prototype is a good fit when it explains a real signal: EQ shape, queue tension, service latency, cache fill, listening density, crossfade, sleep timing, and recommendation flow. It is a poor fit as decoration inside repeated song rows or as a replacement for familiar navigation controls. The adoption plan below keeps instruments in explanatory or adjustable surfaces and keeps the desktop shell conventional.

## Live screenshot pass — 2026-12-15

Captured the running Windows desktop app at 1920 × 1200 and reviewed the primary route, inspector, player, and settings surfaces. A fresh Windows debug build now succeeds and syncs, and a reduced-height capture confirms that Trending keeps its summary, actions, and ranked rows visible. The native app inventory still exposes the installed NaviVibe identity rather than a distinct debug path, so screenshots remain evidence for layout and hierarchy; the desktop gate, Status summary, Trending disclosure, and Queue spine are verified by source review and focused tests.

Saved local-only review captures: `docs/review/screenshots/phase-a/home-1920x1200.png`, `library-1920x1200.png`, `queue-open-1920x1200.png`, `search-1920x1200.png`, and `settings-1920x1200.png`. They are excluded from the public branch because they contain personal listening/library data.

The reduced-height pass reached approximately 1000 px. Trending showed the chart metadata, Play/Shuffle actions, and the ranked list above the fixed player bar; the companion Ridge view did not compete with the rows. Queue’s exact single-spine placement was verified in `lib/player/queue_pane.dart` because the inspector surface did not expose the custom painter through accessibility text.

The native narrow resize also collapsed the rail to icon-only navigation while preserving the page title, chart metadata, ranked rows, and transport. The exact 1280 × 800 pixel target was not exposed reliably by the window manager; the 1279/1280 breakpoint remains covered by `test/core/window_size_test.dart`.

| Captured surface | What works | Impeccable finding | Decision |
|---|---|---|---|
| Home, top and scrolled | Clear entry actions, shelves, Trending preview, persistent transport | The page becomes a long feed; the right inspector and bottom player repeat current-song context | Keep the resume/action strip first; treat shelves as secondary and keep inspector ownership explicit |
| Smart Shuffle | Strong product identity and useful “Why These Songs” evidence | Large unused dark space remains to the right of the brain and above the table | Defer. `lib/features/ai_shuffle/**` remains untouched by explicit scope |
| Search | Recently searched terms, films/credits, languages, and genres are easy to scan | The colorful category tiles dominate the first viewport; query focus is visually quiet | Keep grouped discovery, but give active query/results a stronger first-read state |
| Jam | Start-a-Jam action and participant area are understandable | The hero leaves a large quiet area before the participant content; connection state needs stronger priority | Keep the empty state calm; place sync feedback beside the state/action when Jam is revisited |
| Stats | Listening total and time-based charts are immediately recognisable | The hero is visually heavy and card-like compared with the rest of the shell | Later refinement: reduce hero chrome and let the primary chart own the first viewport |
| Library | Table rows scan well; filters, sort, and view controls are discoverable | Library filters appear both in the rail and in the page, creating duplicated navigation | Keep one primary filter row in the page and make the rail’s library section more clearly navigational |
| Trending | Genre scope, source, update time, coverage, and ranked rows are clear | Rows are the canonical signal; decorative chart treatment must not compete with them | Phase A keeps rows and actions visible and collapses Ridge by default |
| Settings / Playback | Two-column navigation makes a long settings surface manageable | The right pane is dense but coherent; section labels are easy to skim | Preserve this grammar and use instruments only beside continuous controls |
| Settings / Smart Shuffle & Flow | Recommendation, language, weekly exploration, and Album Overnight are grouped coherently | The page is long and mixes recommendation policy with download timing | Keep Album Overnight distinct in wording and behavior; use compact instrument summaries only beside the relevant control |
| Equalizer | Six-band curve, preset, reset, and explanation are clear | The control is visually spacious but the band values are not textual in the idle view | Phase A keeps the standard curve; later add labelled keyboard values alongside ChladniPlate |
| Settings / Social & Jam | Plain-language social controls and explanatory copy are strong | This is a social-only surface, not a general quiet-hours host | Keep Nocturnal Quiet Hours deferred; retain Album Overnight separately |
| Settings / Notifications & system | Windows-specific behavior is clearly grouped | Large unused lower area is acceptable for a utility page, but the group could use stronger section rhythm | Keep text-first; no instrument needed |
| Connection & status | Service rows communicate per-service state | The older runtime layout does not show the Phase A summary line and leaves the lower area underused after the rows | Phase A shows current latency as text, removes the oscilloscope, and keeps rows/actions above the fold |
| Queue inspector | Current song and queue actions are visible; artwork gives identity | At this width labels truncate (`Playing Next`, `4 songs`), and current-song context competes with the player bar | Phase A places one Tension spine directly under the summary and keeps queue rows standard |
| Lyrics and About | Reading-first lyrics and a compact credits view work well | These overlays should not inherit operational or decorative instrument density | Keep both instrument-free |
| Full-screen player | Artwork, lyrics, progress, and transport form a convincing focused mode | The full-screen surface already has enough visual material | Keep instruments out |

The screenshot pass confirms that the awkward-space complaint is real in Smart Shuffle, but that route is explicitly out of scope for Phase A. It should remain a documented follow-up rather than being “fixed” by adding another host or editing `lib/features/ai_shuffle/**`.

## Isolated dev pass - 2026-12-16

The Windows debug app now runs as `NaviVibe Dev` from a separate build directory and uses a separate app-data identity. Its fresh profile opens at Sign In; no server or account data was copied from the installed app.

At 1280x800, the Username label wraps after its final letter onto a second line. The label/value row is too narrow for the full label; keep it on one line or move labels above fields at constrained widths. This is a confirmed P2 layout issue and was not changed in this run.

The live sign-in screen was inspected in-session, but this capture was not added to the screenshot folder. The route-by-route critique and screenshots below are the 2026-12-15 source-and-capture review; other routes could not be re-opened from the empty dev profile.

## Desktop screen inventory and critique

### Shared shell

The shell is the most successful surface: left navigation, top search, content work area, optional right Now Playing/Queue pane, and bottom player bar are all recognisable. The live 1920 × 1200 view showed a useful song table and a clear selected row.

Issues:

- The right queue pane consumes a large fixed slice while the main table still carries a full-width player bar. When the pane is open, the user has two competing “current context” areas.
- The left rail mixes destinations, library filters, personal playlists, shared playlists, and Settings in one vertical stream. It works at full height but becomes ambiguous when the list is long or collapsed.
- The top bar search is well placed, but its visual weight is similar to the navigation controls and does not clearly announce that focusing it switches to the Search route.
- The bottom player bar is information-dense. The small icon cluster at the right is discoverable only through tooltips and is easy to miss when the queue is open.

Recommended shell adjustment: keep the rail and top bar, but make the main work area own the page title and primary action; treat Queue as a contextual inspector with a clear header and a compact queue summary line. Keep the player bar as transport only. This removes the awkward “three layers of current song” feeling.

### Home

Home has the right content vocabulary—continue listening, listening now, flow, top picks, mixes—but desktop should lead with a compact “resume” strip and the next useful action, not a phone-like vertical feed. Keep large artwork only for the active recommendation; use horizontal shelves for everything else. The desktop-specific `ListeningNowStrip` and `ContinueStrip` are the correct direction.

Physical placement: `IsobarWindField` belongs inside the Flow module as a compact preview of familiar versus fresh recommendations. It should remain a single explanatory visual, not a full hero that pushes the library below the fold.

### Shuffle / Smart Shuffle

The route has a distinctive product idea, but the mental model is currently spread between mode choice, prompt input, energy, why-these-songs, and the song table. The primary action should be obvious in the first viewport: choose Familiar or Discover, describe or adjust the mix, then Play/Reshuffle. “Why These Songs” is evidence, not a second dashboard.

Physical placement: the existing 3D brain map remains the signature move. Do not add another large animated instrument here. `HarmonographView` is appropriate only in the song deep-dive sheet, where it explains one track’s audio DNA.

### Jam

Jam is a live coordination surface. It needs a strong state line—who is connected, whose clock is leading, and whether playback is aligned—before the invite and participant details. A quiet empty state should explain how to start a room.

Physical placement: `VernierSyncRing` next to the sync state, not in the participant list. It should make drift legible at a glance and remain secondary to the join/share action.

### Stats

Stats contains useful data but risks becoming a vertical report. The first viewport should answer “how much did I listen?” and “when?”, then let the user inspect artists, songs, genres, and model health. Charts should share a common time window and selection state.

Physical placement: `StrataTimeline` replaces a generic history scrubber or complements the 7/30-day chart as one interactive density control. It must stay compact enough that the first meaningful chart and the date readout remain above the fold.

### Library

Library is the strongest desktop destination because its table is scannable and keyboard-friendly. The current live screen nevertheless shows an awkward amount of vertical pressure around the queue and the persistent player. Keep the song table row height, but give the table a visible page title, count, and one primary filter row. Preserve the grid/list toggle and column chooser.

Physical placement: `TensionQueueSpine` belongs at the top of Queue, not above every table. It should compress played/up-next state into a 48–64 px strip and allow the rest of the pane to be song rows.

### Search

Search should be a focused results workbench: query, grouped results, recent searches, and a clear empty state. Avoid decorative instruments here; search latency and result relevance are the signal.

### Settings

Settings is functionally broad and currently relies on long grouped lists. Desktop has room for a two-column layout: settings navigation or search on the left, the selected group on the right. High-risk actions and account/server state deserve stronger separation than ordinary toggles.

Physical placement: use instruments only where a value is inherently continuous or temporal. `PhaseBridgeRibbon.crossfade` fits under Playback. `EclipseDial` fits Sleep Timer. `CacheSedimentStrip` fits cache/storage. `NocturnalHorizonArc` fits quiet hours or overnight fetch. Keep ordinary toggles, text fields, and selects standard.

### Detail routes

- Album, artist, composer, playlist, favorites, and category pages should share one desktop grammar: identity header, primary action, then a song table or album shelf. Do not let the identity artwork and the table each behave like separate heroes.
- `CollaborationLoom` fits artist/composer credit detail because it encodes a relationship between songs, people, and films. It should be an expandable “Credits” section, not the first thing in the route.
- `RidgeSeismograph` fits Trending because ranked data benefits from a visual comparison, but it must not replace the accessible chart rows.
- History and Replay can carry richer visual signatures because the user is exploring their own listening story. `StrataTimeline` and `HarmonographView` belong here when the data is available.

### Utility and operational routes

- Status: Phase A defers `LatencyOscilloscope`. Keep service rows, copy diagnostics, and the last-known latency as text in the always-visible summary line. Never encode “down” by colour alone.
- Equalizer: `ChladniPlate` is the clearest instrument pairing in the set. Keep the six band controls keyboard-editable and use the plate as a live explanation of the curve.
- Song trim / Moments: `PhaseBridgeRibbon` is the right replacement for a generic range slider because replay hotspots and cut boundaries are meaningful.
- Recognize a Song: `SonarMembrane` fits the recording/identifying state; matched results must switch back to standard result actions.
- Smart Playlists: `OpticalSieveField` explains rule filtering, but the rule editor remains the source of truth.
- Album Overnight / downloads / cache: use `NocturnalHorizonArc` and `CacheSedimentStrip` only as compact summaries next to editable controls.
- Imports and Data Queue: `OpticalSieveField` can show matched versus diverted items in a batch summary. Do not animate every row.
- Updates, sign-in, pairing, and error states should remain calm, text-first, and conventional. No instrument is needed.

### Persistent overlays and player surfaces

- Now Playing panel: artwork, title, transport, and lyrics/about tabs are clear. The queue tab needs a stronger relationship to the current song and a more compact control row.
- Full-screen player: this is the one surface where artwork can dominate. The physical instruments should not compete with the cover or lyrics.
- Queue: `TensionQueueSpine` belongs here. Keep Save, Recent, Clear, shuffle, repeat, and autoplay in one predictable control band.
- Lyrics and About: keep reading-first layouts; no instrument.
- Sleep Timer: `EclipseDial` is a good tactile control, with an adjacent numeric value and keyboard increment/decrement.
- Playback tuning: `StrobeFlywheel` fits speed; `PhaseBridgeRibbon.crossfade` fits crossfade. Both need numeric labels and direct keyboard semantics.

## Physical-instrument adoption map

| Surface | Instrument | Signal | Placement | Density guardrail |
|---|---|---|---|---|
| Equalizer | ChladniPlate | EQ bands and headroom | beside/under curve | one plate, no repeated particles |
| Song deep dive | HarmonographView | track DNA | detail sheet | bounded height |
| Flow | IsobarWindField | familiar/fresh balance | compact Flow section | static/reduced-motion fallback |
| Jam | VernierSyncRing | clock drift | next to sync status | 48–64 px |
| Queue | TensionQueueSpine | played/current/up-next | top of pane | 48–64 px |
| Status | LatencyOscilloscope | service latency | expandable evidence section | rows remain visible |
| Trending | RidgeSeismograph | rank shape | chart companion | chart rows remain canonical |
| Credits | CollaborationLoom | film/artist relationship | expandable credits section | no full-page hero |
| History/Stats | StrataTimeline | listening density | date scrubber | selected date always textual |
| Playback | StrobeFlywheel | speed | tuning tile | numeric value + detents |
| Playback | PhaseBridgeRibbon | crossfade | tuning tile | 0–12 s labelled |
| Moments | PhaseBridgeRibbon | trim/hotspots | trim sheet | 5 s minimum span |
| Recognize | SonarMembrane | recording state | recognize sheet | no decorative motion while idle |
| Smart Playlists/imports | OpticalSieveField | match ratio | batch/rule summary | not per row |
| Storage | CacheSedimentStrip | LRU/cache fill | storage section | value and action beside it |
| Overnight/quiet hours | NocturnalHorizonArc | time window | settings section | direct text input remains available |
| Sleep timer | EclipseDial | remaining time | timer sheet | numeric value + keyboard |

## Impeccable heuristic scorecard

| Heuristic | Score | Next point |
|---|---:|---|
| Visibility of system status | 3/4 | Surface queue state, sync drift, and service status with one shared pattern. |
| Match to real world | 3/4 | Instruments improve the audio/measurement metaphors when paired with plain labels. |
| User control and freedom | 3/4 | Keep standard controls beside each instrument and make panes reversible. |
| Consistency and standards | 3/4 | Unify desktop detail headers, right-pane controls, and table actions. |
| Error prevention | 2/4 | Keep confirmation and recovery close to destructive/import operations. |
| Recognition over recall | 3/4 | Avoid icon-only meaning in the player and label every instrument’s signal. |
| Flexibility and efficiency | 3/4 | Preserve shortcuts, column chooser, resizable panes, and keyboard adjustment. |
| Aesthetic and minimalist design | 2/4 | The shell is restrained, but the queue/player/table stack creates visual competition. |
| Error recovery | 2/4 | Status and import flows need explicit next steps and preserved work. |
| Help and documentation | 2/4 | Tooltips exist, but instrument explanations and task-focused help are inconsistent. |

Total: 26/40. The main opportunity is not more visual richness; it is stronger grouping and clearer ownership of the desktop space.

## Persona red flags

- **Alex, power user:** The shell supports shortcuts and resizing, but the right-side actions and instrument controls need equivalent keyboard semantics. Avoid drag-only controls; expose arrows, Home/End, and readable values.
- **Sam, keyboard/screen-reader user:** Every canvas instrument needs a semantic summary, a labelled value, and a standard control fallback. Do not make rank, drift, EQ, or time visible only through geometry.
- **Jordan, first-timer:** “Smart Shuffle”, “Flow”, “Jam”, and “Why These Songs” are product terms that need one-sentence explanations at the point of choice. The first action on each route must be obvious without opening a tooltip.

## Implementation and verification gates

1. Graduate the tested `prototype/physical-instruments` instrument layer into `main` without changing the established theme or navigation model.
2. Keep instruments out of repeated song rows and out of search, sign-in, update, and lyrics surfaces.
3. Compact Status and Trending placement so their primary rows and actions remain visible in a 1000 px test viewport; Phase A now keeps the Status summary visible and Ridge collapsed by default.
4. Run focused instrument tests, `flutter analyze --no-pub lib`, the relevant feature tests, and the desktop golden suite.
5. Re-open Home, Shuffle, Jam, Stats, Library, Search, Settings, Queue, Status, Trending, Equalizer, Playback tuning, and at least one detail route in the running desktop app. Review at 1920 × 1200 and a reduced-height window. The 1920 × 1200 and approximately 1000 px screenshot passes are recorded above; the fresh build synced successfully, although the native inventory retained the installed app identity.
6. Run Impeccable’s changed-file detector once after the UI edits and record remaining setup limitations rather than hiding them.

## Open decisions

- Whether Queue should be a persistent pane or an on-demand inspector on narrow desktop widths.
- Whether the Flow instrument should default to a static frame for reduced motion or remain lightly animated at 30 fps.
- Whether the Smart Shuffle whitespace can be resolved within the explicit no-`ai_shuffle`-edits boundary.
