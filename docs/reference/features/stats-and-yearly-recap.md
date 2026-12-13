# Stats and yearly recap

NaviVibe tracks your playback locally and on the Shuffle Server to power live statistics dashboards, Replay discs, monthly stories, interactive Wrapped films, Peak Moments, Song Recognition, and 1080 px Share Cards.

---

## Listening Stats dashboard (`StatsScreen`)

### What it does
Displays listening summaries across `7 Days`, `30 Days`, and `All Time` under the **Stats** tab (`AppTab.stats`), keeping the previous period visible while switching ranges:
- `SummaryHero` (`GlassSheet`, `ListenerTypeLine`, `StreakTicket`)
- `FortnightChart` (14-day bar chart)
- `ListeningClock` (interactive 24-hour dial; tap or `180 ms` long-press drag to inspect each hour)
- `TrendChart`, `TopArtistsCard`, `TopSongsCard`, `GenreMixCard`, `YearGrid`, and `ModelStatusCard` (recommender health & training status from `GET /model/status`)

### Files
- `lib/screens/stats/stats_screen.dart`, `lib/screens/stats/widgets/*.dart`

---

## Listening telemetry & CSV export

### What it does
`ListeningEventCollector` records every listen into Drift SQLite (`listening_events`, `play_sessions`) with `500 ms` deduplication, a `2 s` minimum duration filter, and `30`-minute session grouping.

### How to manage it
Under **Settings -> Replay & history -> Your Listening Data**:
- **Export as CSV** (`!kIsWeb`): exports `play_events.csv` and `song_metadata.csv`.
- **Remove Skipped Plays**: deletes short/skipped entries from local analytics.

### Files
- `lib/services/listening_event_collector.dart`, `lib/database/tables/analytics_tables.dart`

---

## Replay and Your Month

- **Yearly & Monthly Replay (`ReplayScreen`):** Opened from Home (`Replay <year>`). Renders an interactive spinning 12-groove vinyl `YearRecord` (pan/tap grooves to jump across months), `YearPoster`, `MonthLedger`, `MonthSheet`, 5-card `YearStory`, and `YearReceipt` (`GET /replay`, `GET /replay/<year>/<month>`).
- **Your Month & Month Story (`MonthScreen`, `MonthStoryScreen`):** Opened from **Settings -> Smart Shuffle & Flow -> Your Month** or `MonthSheet -> Story`. Displays monthly highlights (`GET /stats/month`), a 5-slide auto-advancing story (tap left/right to step, hold to pause; auto-advance honors reduced motion), and a `1080 px` PNG share card.

### Files
- `lib/screens/replay/**`, `lib/providers/navivibe_replay_provider.dart`, `lib/features/month/**`

---

## Year-in-Review Wrapped (`WrappedScreen`)

### What it does
- Opens from Home Top Picks (during the active seasonal window) and `StatsScreen`.
- Loads monthly data progressively with 5 background workers (`"Gathering your year"` -> `"Adding your months"`) and renders ~23 animated canvas scenes (`WrappedStage`) with synchronized soundtrack audio and touch physics (tap left/right, hold to pause).
- **Share Hub & Android Video Export (`WrappedShareHub`):** Exports static summary cards everywhere (`SharePlus`, or `shareByCopying` fallback on Linux). On **Android phones only**, `WrappedChannel.kt` (`com.navivibe/wrapped`) encodes a `720x1280` `24 fps` MP4 video via `MediaCodec` and shares to Instagram/WhatsApp/Snapchat or saves to MediaStore.

### Files
- `lib/features/wrapped/**`, `android/app/src/main/kotlin/com/navivibe/navivibe/WrappedChannel.kt`

---

## Peak Moments (`HighlightsScreen` & `BestMomentsScreen`)

### What it does
- Bookmark custom `5–90 s` highlight segments on any track via the Now Playing bookmark button (`PeakMarkButton`) or **Song menu -> Edit Moments…** (`MomentsSheet`), persisted in `prefs_v2['peakMarks_v1']`.
- Automatically detects back-seeks `>= 3 s` (`seekLog_v1`) to surface frequently replayed song hotspots (`BestMomentsScreen`).
- Highlight markers render directly inside `PeakScrubber`; choosing **Play Highlights** on a song, album, or playlist plays just the best segments seamlessly via `SegmentGuard`.

### Files
- `lib/features/peak_moments/**`

---

## ListenBrainz linking and Daily Trending charts

- **ListenBrainz (`_LinkSheet`):** Under **Settings -> Replay & history -> ListenBrainz**, link or unlink your personal ListenBrainz token directly in Navidrome (`GET|PUT|DELETE /api/listenbrainz/link`).
- **Daily Trending (`TrendingScreen`):** Opened from Home **Trending** (`GET /fetch/trending*`). Displays Billboard and JioSaavn charts with expandable film/artist credits and (`!PUBLIC_BUILD` with grant) a `QueuePlaylistButton` to download/import a chart playlist.

### Files
- `lib/features/listenbrainz/**`, `lib/features/trending/**`

---

## Song Recognition ("Identify a Song")

### What it does
Captures `11 s` of `16 kHz` mono WAV microphone audio (`RecognizeSheet`), sends it to `POST /recognize` (AcoustID/backend fingerprinting), and handles matched, not-found, failed, and permission states (`!kIsWeb`: Android, TV, Windows, Linux). Matches link to **Play**, **Play Next**, **Go to Album**, or **Download** (`!PUBLIC_BUILD` with grant).

### Files
- `lib/features/recognize/**`

---

## Public Share Links and 1080 px Share Cards

- Open any song, album, or playlist menu and tap **Share…** (`showShareSheet` in `lib/features/share/share_sheet.dart`).
- Generates a time-limited (`1d`, `7d`, or `Never`) Subsonic share link (`createShare.view`) plus a rendered `1080 px` cover share card (`renderCardPng` in `lib/features/share/card_capture.dart`), handed off to OS sharing (or file-copy share on Linux).

### Files
- `lib/features/share/**`
