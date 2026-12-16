# Smart Shuffle Page Audit (`AiShuffleScreen`)

Audit of `AiShuffleScreen` (`lib/features/ai_shuffle/**`) as currently implemented in the repository. Reports only what the code renders and does today.

---

## 1. Render Order per Platform

### Platform Branching Summary

| Flag / Branch | Source | Effect on `AiShuffleScreen` |
|---|---|---|
| `PlatformUtils.isDesktop` | `lib/utils/platform_utils.dart:73-74` | `true` on native desktop (`Windows`/`Linux`/`macOS`) or Web when `WebFormFactor.current.value == FormFactor.desktop` (`>= 800 px` fine-pointer). Switches `LargeTitlePage`, `_MixCard`, `NaviSegmented` width, `DescribeMixField` width, `TasteStudio` width/height, and `SongTableSliver` vs `SongTile` list. |
| `PlatformUtils.isTv` | `lib/utils/platform_utils.dart:34` | `true` on Android TV (`ShellKind.tv` in `lib/core/layout/window_size.dart:48`). **Note:** `PlatformUtils.isDesktop` is `false` on TV, and `LargeTitlePage` (`lib/widgets/ui/large_title_page.dart:66`) checks `ShellKind.ofContext(context) == ShellKind.sidebar` (`false` on TV). Therefore `AiShuffleScreen` renders its **phone** layout inside `TvFrame` (`1280x720`, `1.1` text scale) + `TvShell`. |
| `kIsWeb` | `lib/utils/platform_utils.dart:74, 108` | Delegates layout to `WebFormFactor.decide` (`lib/utils/web_form_factor.dart:45-55`): mobile UA / touch-only / `< 800 px` (exit `< 760 px`) uses phone layout; desktop browser `>= 800 px` uses desktop layout. Inside `smart_shuffle_status.dart:35`, `kIsWeb` prevents pushing `SmartShuffleLoginScreen` on health error. |
| `kPublicBuild` (`PUBLIC_BUILD`) | `lib/core/build_flavor.dart:7` | **No effect** inside `lib/features/ai_shuffle/**` or `AiShuffleScreen` widget order. Only gates `Constants.suggestedServerUrl` (`lib/core/constants.dart:11`) and `onlineFetchAvailableProvider` (`lib/features/online_fetch/logic/online_fetch_providers.dart:30`, which hides Search in the phone `_TabBar`). |

### Top-to-Bottom Widget Order by Platform

#### A. Android Phone (`ShellKind.phone`, `desk == false`)

1. **Shell top/bottom chrome** (`lib/widgets/app_scaffold.dart:222-256`): `TabNavigators` body above floating `GlassDock` (`_OfflineBanner` if offline, `FetchFinishedBanner`, `JamLivePill`, `AdaptiveMiniPlayer`, `_TabBar`).
2. **Navigation bar** (`lib/widgets/ui/large_title_page.dart:98-112`): `CupertinoSliverNavigationBar` with `largeTitle: Text('Smart Shuffle')`, `trailing: SmartShuffleStatusButton()` (`lib/features/ai_shuffle/ui/ai_shuffle_screen.dart:159`).
3. **Pull-to-refresh** (`lib/widgets/ui/large_title_page.dart:123-124`): `CupertinoSliverRefreshControl` calling `_fetch()`.
4. **Mix mode selector** (`lib/features/ai_shuffle/ui/ai_shuffle_screen.dart:162-178`): `SliverPadding` -> `NaviSegmented<PredictMode>` (`Familiar` / `Discover`), full width (`maxWidth: double.infinity`).
5. **Hero mix header (`_MixCard`, phone branch)** (`lib/features/ai_shuffle/ui/ai_shuffle_screen.dart:179-191, 410-448`):
   - `Row`: left `words` (`title` at `38 px` w800, `kind · details` subtitle in `t.title3`), right `MixFlow` (`112x112`, `ai_shuffle_screen.dart:330-335, 451`).
   - `MomentLine` (if `c?.timestampIst` parses an hour, `ai_shuffle_screen.dart:336, 361-364`).
   - `Closeness` (if `predict.context != null`, `ai_shuffle_screen.dart:365-368`).
   - Paired full-width `Row` of `50 px` `TintedButton`s (`ai_shuffle_screen.dart:298, 425-446`): `Play` (filled) and `Reshuffle` (unfilled).
6. **Spacer** (`ai_shuffle_screen.dart:192`): `SizedBox(height: Space.xl)`.
7. **Describe-a-mix input** (`ai_shuffle_screen.dart:193`, `describe_mix_field.dart:37-96`): `DescribeMixField` (`NaviSearchField` + optional `VoiceSearchButton` if `VoiceInput.engine.supportedPlatform` + status/error/`Tuned for ...` row).
8. **Session starter** (`ai_shuffle_screen.dart:194, 455-483`): `_StarterRow` (only when `starter != null`).
9. **State / Mix body** (`ai_shuffle_screen.dart:195-271`):
   - Either one state sliver (`syncing`, `loading && mix.isEmpty`, `error != null && mix.isEmpty`, or `mix.isEmpty`), OR:
   - `TasteStudio` (only when `fieldPoints.length >= 3`, `ai_shuffle_screen.dart:223-232`): `SectionHeader('Why These Songs')` -> `BrainField` (`height: 280`) -> `64 px` instruction/selected-song caption -> `EnergyDial` (only when `hasEnergySpread(points)` is `true`, `taste_studio.dart:51, 110-117`).
   - `SectionHeader(title: 'In This Mix')` (`ai_shuffle_screen.dart:233`).
   - `SliverFixedExtentList` (`itemExtent: 58`, `ai_shuffle_screen.dart:246-256`) of `RiseIn` -> `SongTile` (no `why` text shown).
   - Missing-tracks footnote (only when `missing > 0`, `ai_shuffle_screen.dart:257-270`).
10. **Bottom clearance** (`large_title_page.dart:126-130`): `SizedBox(height: dockClearance(context))`.

#### B. Android TV (`ShellKind.tv`, `desk == false`)

1. **TV frame & shell** (`lib/widgets/shell/tv_frame.dart:48-60`, `lib/widgets/shell/tv_shell.dart:101-138`): `1280x720` scaled canvas; `Row` with `TvRail` (`200 px` wide) on the left and `Column` (`TabNavigators` + `JamLivePill` + `TvPlayerBar`) on the right.
2. **Inside `AiShuffleScreen`**: Identical sliver order to **Android phone** (`desk == false`, `desktop == false` in `large_title_page.dart:66`), including `CupertinoSliverNavigationBar`, `CupertinoSliverRefreshControl`, full-width `NaviSegmented`, phone `_MixCard` (`112x112` `MixFlow`, `50 px` `TintedButton`s), `DescribeMixField`, `_StarterRow`, `TasteStudio` (`BrainField` `280 px`), and `SongTile` list.

#### C. Windows / Linux (`ShellKind.sidebar`, `desk == true`)

1. **Desktop shell chrome** (`lib/widgets/app_scaffold.dart:539-605`): `DesktopTopBar` -> `Row` (`LibraryRail` + `ResizeHandle`/`GroundDivider` + `TabNavigators` + optional `NowPlayingPanel` when width `>= 1200 px`) -> `PlayerBar`.
2. **Desktop title row** (`lib/widgets/ui/large_title_page.dart:69-95, 198-229`): `_DesktopTitle` (`Smart Shuffle` title left; `NaviIconButton` Refresh `(F5)` + `SmartShuffleStatusButton` right). No `CupertinoSliverNavigationBar` or pull-to-refresh.
3. **Mix mode selector** (`ai_shuffle_screen.dart:162-178`): `NaviSegmented<PredictMode>` left-aligned and constrained to `maxWidth: 360`.
4. **Hero mix header (`_MixCard`, desktop branch)** (`ai_shuffle_screen.dart:373-407`): `Row` (`crossAxisAlignment: CrossAxisAlignment.end`):
   - Left: `MixFlow` sized to `ArtSize.of(context).header`.
   - Right (`maxWidth: 560`): `words` (`title` at `56 px` w800, `kind · details`), `MomentLine`, `Closeness`, and `Wrap` of `36 px` height `TintedButton`s (`Play` filled, `Reshuffle` unfilled).
5. **Spacer** (`ai_shuffle_screen.dart:192`): `SizedBox(height: Space.xl)`.
6. **Describe-a-mix input** (`ai_shuffle_screen.dart:193`, `describe_mix_field.dart:44-47`): `DescribeMixField` left-aligned with `maxWidth: 640 + g * 2`.
7. **Session starter** (`ai_shuffle_screen.dart:194`): `_StarterRow` (when `starter != null`).
8. **State / Mix body** (`ai_shuffle_screen.dart:195-271`):
   - State sliver OR:
   - `TasteStudio` (`fieldPoints.length >= 3`, `taste_studio.dart:62, 125-126`): left-aligned `maxWidth: 480`, `BrainField` `height: 320`, `64 px` caption, `EnergyDial` (if `hasEnergySpread`).
   - `SectionHeader(title: 'In This Mix')`.
   - `SongTableSliver` (`ai_shuffle_screen.dart:234-244`) with `whyLabel: (s) => points[s.id]?.why.short` (`"Why"` column when width permits).
   - Missing-tracks footnote (if `missing > 0`).

#### D. Web (`kIsWeb == true`)

| Browser Form Factor (`WebFormFactor.decide`) | Rendered Order |
|---|---|
| Mobile browser, touch-only browser, or viewport `< 800 px` (`< 760 px` exit) | Same widget order as **Android phone** (`desk == false`), except `SmartShuffleStatusButton` opens `_StatusSheet` instead of `SmartShuffleLoginScreen` on error (`smart_shuffle_status.dart:35`), and `VoiceSearchButton` hides if browser speech is unsupported (`voice_search_button.dart:114`). |
| Desktop fine-pointer browser `>= 800 px` | Same widget order as **Windows / Linux** (`desk == true`), with `NaviTitleBar.enabled` differences in `DesktopTopBar` (`app_scaffold.dart:541-543`) and the same `kIsWeb` status/voice differences above. |

---

## 2. What Each Part Shows and Does

| Part | File & Lines | What the User Sees | Data / Endpoint / Provider | When Hidden | Tap / Drag / Focus Behavior |
|---|---|---|---|---|---|
| `MomentLine` | `lib/features/ai_shuffle/ui/widgets/moment_line.dart:26-113` | 49 half-hour vertical hairline ticks (`0..24`), labels `12 AM`, `6 AM`, `Noon`, `6 PM`; past hours bright, future dim, current hour tall `3 px` white tick. | `predict.context.timestampIst` parsed by `hourOfTimestamp` (`GET /predict/...`). | Hidden when `predict.context == null` or `hourOfTimestamp(timestampIst) == null`. | Display-only (`ExcludeSemantics` with `'Now <clockLabel>'`). No tap, drag, or focus. |
| `Closeness` | `lib/features/ai_shuffle/ui/widgets/moment_line.dart:117-149` | 4 ascending vertical bars (`6..15 px` tall), `4 - fallbackLevel` lit (`1..4`), beside plain text (e.g. `"Tuned from N plays at moments like this"` or `"Still learning your taste..."`). | `predict.context.fallbackLevel` and `nInProfile` (`GET /predict/...`). | Hidden when `predict.context == null`. | Display-only. No tap, drag, or focus. |
| `SessionStarter` (`_StarterRow`) | `lib/features/ai_shuffle/ui/ai_shuffle_screen.dart:151, 194, 455-483` | Sun icon + `"Your <timeArcLabel> opener: <title>"` + `"<sessionsStarted>×"`. | `shuffleState.batches` -> `NextResponse.sessionStarter` (`POST /next`, only after a `/next` reshuffle/intent batch returns one). | Hidden on initial `/predict` load and whenever `starter == null`. | Display-only. Tapping does nothing. |
| `pickWhy` | `lib/features/ai_shuffle/logic/pick_why.dart:28-73` | Short label (`PickWhy.short`, e.g. `"Your usual opener"`, `"Follows “...”"`, `"Sounds like now"`) or full sentence (`PickWhy.reasons.first`, fallback `"Fits your taste overall."`). | `RecommendedSong` fields (`isStarter`, `pairing`, `scores`, `loyalty`, `composer`, `isExplore`, `daysSincePlay`, `why`). | On phone/TV: **not shown in `SongTile` list** (`ai_shuffle_screen.dart:252`); only `reasons.first` appears when a neuron is tapped in `TasteStudio`. On desktop: shown in `SongTableSliver` (`ai_shuffle_screen.dart:240`) and on neuron tap. | Not independently interactive (`TasteStudio` caption is inside a `CupertinoButton` that plays the selected song). |
| Mix selector (`Familiar` / `Discover`) | `lib/features/ai_shuffle/ui/ai_shuffle_screen.dart:170-174`; `predict_response.dart:6-16` | Two-segment sliding pill: **`Familiar`** (`PredictMode.alwaysHear`) and **`Discover`** (`PredictMode.discovery`). **Note:** There is no third `"Reshuffle"` segment in `PredictMode`. | `predictQueueProvider` (`GET /predict/always-hear` or `GET /predict/discovery`). | Always visible on `AiShuffleScreen`. | Tap calls `_fetch(mode)`: resets `_pinned`, `_dial`, `mixIntentProvider`, clears `/next` preview, and fetches `/predict` for that mode. Uses `CupertinoSlidingSegmentedControl` (unconfirmed D-pad/Tab focus behavior; no `NaviFocusRing`). |
| `Play` + `Reshuffle` buttons | `lib/features/ai_shuffle/ui/ai_shuffle_screen.dart:392-398, 425-446` | `Play` (filled capsule `TintedButton` with play icon) and `Reshuffle` (unfilled capsule `TintedButton` with shuffle icon). Height `50 px` (phone/TV) or `36 px` (desktop). | `Play` uses `shown` (`mix` after `EnergyDial`); `Reshuffle` calls `shuffleQueueProvider.notifier.reshuffle(...)` (`POST /next` with `reshuffle: true`, `excludedTitles`). | Always visible. `Play` disabled when `mix.isEmpty` or `busy`; `Reshuffle` disabled when `loading`. | `Play`: pins mix, clears preview, calls `setQueue(mix, 0, playlistName: 'Smart Shuffle')`, opens Now Playing. `Reshuffle`: bans visible titles and fetches 16 new songs (either `smart` or `candidates` if a described mix is active). Both use `NaviFocusRing` via `CupertinoClickable`. |
| `DescribeMixField` | `lib/features/ai_shuffle/ui/widgets/describe_mix_field.dart:13-98`; `mix_intent_provider.dart:33-73` | `NaviSearchField` (`"Describe a mix, like “calm Tamil melodies”"` + optional mic icon) + status line below (`"Finding songs that fit…"` spinner, warning text on error, or `"Tuned for <summary> · N songs"` + `Clear` button). | `mixIntentProvider` -> `POST /intent` -> `POST /next` (`source: 'candidates'`). | Input always visible; status row is `SizedBox.shrink()` when idle with no result/error. | Submit calls `apply(q)`. `Clear` clears text and calls `_fetch()` (returns to `/predict`). Focusable text field (`CupertinoSearchTextField`) + focusable `Clear` (`CupertinoButton`). |
| `TasteStudio` (`BrainField`) | `lib/features/ai_shuffle/ui/widgets/taste_studio.dart:14-137`; `brain_field.dart:21-581` | **Note:** Currently renders `BrainField` (3D monochrome firing connectome brain), **not** the 2D `TasteField` scatter plot (`taste_field.dart` is absent on `main`). `SectionHeader('Why These Songs')` + `BrainField` (`280 px` phone / `320 px` desktop) + `64 px` instruction or selected song play button. | `fieldPoints` (`List<TastePoint>` from resolved `mix` songs + `RecommendedSong.audio`/`scores`). | Hidden when `fieldPoints.length < 3` (`ai_shuffle_screen.dart:223`), or during loading/sync/error/empty states. | Drag orbits 3D brain (`_yaw`/`_pitch`). Tap within `30 px` of a mapped cortical song node selects it and shows title + artist + `why.reasons.first` in a `CupertinoButton` (tapping that button plays the mix from that song). `BrainField` uses `GestureDetector` only (no `Focus` node). |
| `EnergyDial` | `lib/features/ai_shuffle/ui/widgets/energy_dial.dart:10-144` | Readout (`"As picked"` or `Calm`/`Easy`/`Steady`/`Upbeat`/`Lively`) + `Reset` button (when touched) + 21-tick bar (`Calm` to `Lively`) with hollow circle (untouched) or solid white disc (touched). | Initialized at `meanEnergy(points)`; touching updates `_dial` and re-sorts `mix` locally via `reshapeByEnergy` (`taste_math.dart:68-76`). | Hidden whenever `TasteStudio` is hidden, or when `hasEnergySpread(points)` is `false` (`points.length < 3` or `maxEnergy - minEnergy < 0.08`). | Tap / horizontal drag updates `_dial` (`HapticFeedback.selectionClick` every 10%). `Reset` clears `_dial`. Exposes `Semantics(slider: true)` increase/decrease, but `GestureDetector` has no `Focus` node for keyboard/D-pad; `Reset` is a `CupertinoButton`. |
| Auth / Status icon (`SmartShuffleStatusButton`) | `lib/features/ai_shuffle/ui/widgets/smart_shuffle_status.dart:19-116` | `NaviGlyph.smartShuffle` (`26 px`) with `9 px` status dot (`positive` when healthy, `textMuted` loading, `danger` on error). | `serverHealthProvider` (`GET /health`) for the dot; `_StatusSheet` also watches `modelStatusProvider` (`GET /model/status`). | Always shown in `LargeTitlePage.trailing`. | Tap when `health.hasError && !kIsWeb` pushes `SmartShuffleLoginScreen`; otherwise opens `_StatusSheet` (server status, weather/temp/humidity, `ModelStatusCard`). Uses `CupertinoButton`. |

---

## 3. States: Loading, Empty, Error, Library-Sync, and Signed-Out

All five states render in the **body slot directly below `DescribeMixField` and `_StarterRow`** (`lib/features/ai_shuffle/ui/ai_shuffle_screen.dart:195-221`). The segmented control, `_MixCard` (including `MomentLine`, `Closeness`, `Play`, `Reshuffle`), and `DescribeMixField` **remain rendered above them**.

| State | Condition (`ai_shuffle_screen.dart:125, 152-153, 195-221`) | Rendered Output & Position |
|---|---|---|
| **Library-sync** | `libraryEmpty && librarySyncProvider.syncing` (`syncing == true`). Checked **first**. | `LoadingState(label: 'Getting your library ready for Smart Shuffle…')` with `Space.xxl` top padding, below `DescribeMixField`. |
| **Loading (cold / empty)** | `!syncing && loading && mix.isEmpty` (`shuffleState.isLoading || predict.isLoading`). | `TrackListSkeleton()` with `Space.lg` top padding, below `DescribeMixField`. |
| **Loading (with existing picks)** | `loading && mix.isNotEmpty` (e.g., during `Reshuffle` or pull-to-refresh). | Existing `TasteStudio` + `"In This Mix"` list stays on screen; `Play` (`busy ? null : onPlay`) and `Reshuffle` (`loading ? null`) buttons disable (`ai_shuffle_screen.dart:186-188`). |
| **Error** | `!syncing && !(loading && mix.isEmpty) && error != null && mix.isEmpty`. | `MessageState.error(title: 'Smart Shuffle isn’t reachable', message: 'Check that your Smart Shuffle server is running, then try again.', onRetry: _fetch, illustration: 'ai')` below `DescribeMixField`. (If `mix.isNotEmpty` when `_reshuffle` fails, a toast is shown instead, lines `90-91`.) |
| **Empty (`"No picks yet"`)** | `!syncing && !loading && error == null && mix.isEmpty`. | `MessageState(title: 'No picks yet', message: predict.mode.emptyMessage, icon: NaviGlyph.signal, illustration: 'ai')` below `DescribeMixField`. |
| **Signed-out / 401** | `PredictQueueNotifier.fetchPredict` catches `ShuffleAuthError` (`shuffle_providers.dart:538-542`) and sets `errorMessage: 'Session expired. Please log in again.'`. | **On the page:** Renders the generic **Error** `MessageState` (`'Smart Shuffle isn’t reachable'`), not a dedicated login prompt. **Status button:** `SmartShuffleStatusButton` (`smart_shuffle_status.dart:35`) only pushes `SmartShuffleLoginScreen` when `serverHealthProvider.hasError && !kIsWeb`; note `smart_shuffle_login_screen.dart:3` states `/health` is public/unauthenticated, so a 401 alone does not make `serverHealthProvider` error (`unconfirmed` at runtime against a live server). |

---

## 4. Above the Fold on a `390x844` Phone

Calculated from layout constants in `theme.dart`, `large_title_page.dart`, `ai_shuffle_screen.dart`, `describe_mix_field.dart`, `moment_line.dart`, and `app_scaffold.dart` (actual runtime pixel measurement `unconfirmed` without a device screenshot):

- **Viewport height:** `844 pt`.
- **Top & bottom chrome:** Status bar (~`47-59 pt`, device-dependent) + collapsed/large `CupertinoSliverNavigationBar` (~`96 pt` large-title height) at top; floating `_TabBar` (`62 pt` + bottom safe area ~`34 pt` + padding ~`16 pt`, plus `AdaptiveMiniPlayer` when a track is loaded) at bottom -> roughly **`600-690 pt`** of visible scroll viewport.
- **Estimated cumulative heights inside `AiShuffleScreen`:**
  1. `NaviSegmented` + `SliverPadding` (`Space.xs` 4 + ~`32` + `Space.lg` 16): ~`52 pt`
  2. `_MixCard` top row (`words` `38 px` title + subtitle vs `112 px` `MixFlow`): `112-130 pt`
  3. `MomentLine` (`Space.xl` 24 + `40 pt`): `64 pt`
  4. `Closeness` (`Space.md` 12 + ~`18-32 pt`): ~`30-44 pt`
  5. `Play` / `Reshuffle` row (`Space.xl` 24 + `50 pt`): `74 pt`
  6. Spacer (`Space.xl` 24) + `DescribeMixField` (~`44 pt` + `16 pt` pad): ~`84 pt`
- **Result (`390x844`):**
  - **Visible without scrolling:** Large title (`Smart Shuffle`) + status icon, `Familiar` / `Discover` selector, `_MixCard` (`Late Morning`, `Your mix · ...`, `MixFlow`, `MomentLine`, `Closeness`, `Play` + `Reshuffle`), and `DescribeMixField` (just above or touching the bottom dock depending on whether `AdaptiveMiniPlayer` is open and whether `title` wraps to 2 lines).
  - **Below the fold:** `_StarterRow` (when present), `TasteStudio` (`"Why These Songs"`, `BrainField`, `EnergyDial`), `"In This Mix"` header, and the entire song list.

---

## 5. Overlaps

| Area | What Overlaps / Repeats | Code Location |
|---|---|---|
| **Mix modes vs `Reshuffle` vs `DescribeMixField`** | All three populate the **same** `"In This Mix"` list, but `NaviSegmented` (`Familiar` / `Discover`) stays highlighted on whichever `/predict` mode was last picked even after `Reshuffle` (`POST /next`) or `DescribeMixField` (`POST /intent` + `POST /next`) replaces the mix. | `ai_shuffle_screen.dart:128, 170-174, 188, 193` |
| **Song explanations & playback entry** | Tapping a neuron in `BrainField` previews title, artist, and `pickWhy`, and tapping that caption starts playback from that song — duplicating the `"In This Mix"` list immediately below (and on desktop, `SongTableSliver` already shows `pickWhy.short` per row). | `taste_studio.dart:78-105`; `ai_shuffle_screen.dart:239-255` |
| **Energy state** | `BrainField` uses `dial ?? meanEnergy` to scale neural firing activity (`_activityLevel`), while `EnergyDial` sits directly beneath it showing the same energy setting (`"As picked"` vs `Calm..Lively`). | `brain_field.dart:177-181`; `energy_dial.dart:10-53` |
| **Moment & context readouts** | Time/context appears across 4 adjacent elements: `_MixCard` title (`"Late Morning"`), `_MixCard` subtitle (`"Summer, Cloudy, 29°"`), `MomentLine` (`0..24` hour ruler), `Closeness` (`"Tuned from N plays..."`), plus `_StarterRow` (`"Your evening opener"`). | `ai_shuffle_screen.dart:321-368, 455-483` |
| **Weather** | Temperature and weather mood appear in `_MixCard` subtitle (`details`) and again inside `SmartShuffleStatusButton` -> `_StatusSheet` (`Weather`, `Temperature`, `Humidity`). | `ai_shuffle_screen.dart:323-326`; `smart_shuffle_status.dart:83-99` |
| **Refresh triggers** | On desktop, both `_DesktopTitle`'s Repeat/Refresh button (`F5`) and re-tapping the active `NaviSegmented`? (actually `CupertinoSlidingSegmentedControl` only fires `onValueChanged` when changing segment) — `F5`/Refresh icon and switching tabs/reloading call `_fetch()`. | `large_title_page.dart:73, 137`; `ai_shuffle_screen.dart:160` |

---

## 6. TV and Keyboard Focus

### Android TV (`TvShell`, `lib/widgets/shell/tv_shell.dart`)
- **Default focus target:** `TvRail` item matching the active `AppTab` (`autofocus: dest == tab`, `tv_shell.dart:195`), held by `_selectedItem`.
- **Shell focus order:** `TvRail` -> `Right` enters `TabNavigators` (`AiShuffleScreen`) -> `Left` from left edge returns to `TvRail` -> `TvPlayerBar` below (`tv_shell.dart:32-34, 103-135`). `Back` pops active tab route, or returns focus to `_selectedItem` on the rail (`tv_shell.dart:82-85`).
- **Inside `AiShuffleScreen`:**
  - `SmartShuffleStatusButton` (`CupertinoButton`), `Play` & `Reshuffle` (`TintedButton` -> `CupertinoClickable` -> `NaviFocusRing`), `DescribeMixField` (`CupertinoSearchTextField` + `VoiceSearchButton` `CupertinoClickable` + `Clear` `CupertinoButton`), `TasteStudio` caption (`CupertinoButton` when a neuron is selected), `EnergyDial` `Reset` (`CupertinoButton` when active), and `SongTile` rows participate in traversal.
  - **`BrainField`** and **`EnergyDial` track** use bare `GestureDetector` with **no `Focus` / `NaviFocusRing` / `onKeyEvent`**, so D-pad cannot orbit/tap neurons or slide `EnergyDial`.
  - `NaviSegmented` uses `CupertinoSlidingSegmentedControl` (D-pad focus traversal inside `CupertinoSlidingSegmentedControl`: `unconfirmed`).

### Windows / Linux Keyboard (`_DesktopShell`, `lib/widgets/app_scaffold.dart` & `focus_regions.dart`)
- **Global shortcuts:** `F5` refreshes `AiShuffleScreen` (`large_title_page.dart:135-139`); `F6` / `Shift+F6` cycles `FocusRegion`s (`Library` order 1 -> `Page` order 2 -> `Now Playing` -> `Player bar`, `focus_regions.dart:26-36`, `app_scaffold.dart:548-598`).
- **Default focus target on `Page` (`F6`):** `FocusRegion._focusFirst()` focuses the first traversable descendant (`focus_regions.dart:58-66`), which on `AiShuffleScreen` is `_DesktopTitle`'s Refresh `NaviIconButton` (then `SmartShuffleStatusButton`), followed top-to-bottom by `Play`, `Reshuffle`, `DescribeMixField` (`CupertinoSearchTextField`), `Clear` (if visible), `TasteStudio` caption (if a neuron was clicked), `EnergyDial` `Reset` (if active), and `SongTableSliver` rows.
- As on TV, `BrainField` and the `EnergyDial` slider track have no `Focus` node for keyboard control (`unconfirmed` for screen-reader `Semantics` slider actions).

---

## 7. Screenshots

| Platform | Status | Notes |
|---|---|---|
| **Windows (desktop)** | `unconfirmed` (not captured) | `flutter devices` shows `Windows` and `Edge` connected, but `AGENTS.md` prohibits running tools against a real server (`Do not run tests or tools against a real server`), and no Android phone, Android TV, or Linux devices are connected. |
| **Android phone** | `unconfirmed` (not captured) | No Android phone device/emulator connected in `flutter devices`. |
| **Android TV** | `unconfirmed` (not captured) | No Android TV device/emulator connected in `flutter devices`. |
| **Linux** | `unconfirmed` (not captured) | Host OS is Windows; no Linux runner available. |
| **Web (Edge)** | `unconfirmed` (not captured) | `Edge` is listed in `flutter devices`, not launched against a real server per `AGENTS.md`. |
