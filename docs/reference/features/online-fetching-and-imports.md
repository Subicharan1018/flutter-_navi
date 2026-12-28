# Online fetching and imports

Online fetching, preview feeds, and third-party playlist/history imports let granted users request missing music for the server's Navidrome library and import listening taste.

> [!IMPORTANT]
> Every feature on this page requires a **personal build** (`!PUBLIC_BUILD`, i.e., `--dart-define=PUBLIC_BUILD=false`) **and** a server capability grant (`GET /me/capabilities` returns `download: true`), unless noted below (admin-only features additionally require `NAVIVIBE_ADMIN_USERS`). See [Configuration](../configuration.md) and [Server overview](../server.md).

---

## Search Online (`OnlineSearchSheet` / `OnlineSearchPage`)

### What it does
Searches external music bots/channels via `tg-fetcher` (proxied through the Shuffle Server `/fetch/searches*`) and queues lossless FLAC downloads into the server library.

### How to use it
- **Phone / TV:** Open **Search -> Search Online** (or `NoLibraryResults`, **Identify a Song**, or missing film soundtrack rows) to open `OnlineSearchSheet`.
- **Desktop:** Opens full-page `OnlineSearchPage` with sortable `FetchResultsTable`, recording-kind badges, and `In your library` detection.
- Select one or more candidates and tap **Download**.

### Limits & how it works
Polls `GET /fetch/searches/<id>` every `1.5 s` up to an `8`-minute timeout; duplicate tracks already owned in Navidrome are flagged `In your library`.

With `search-first-v1` on the server a search is asked even while the server's own work rests the music bot. When the bot gives no answer the search ends in about 90 seconds with "The music bot isn't answering right now. Try again later."; no results still means the bot answered with nothing.

Switching the result type (Songs, Albums, Playlists) starts a new search and drops the running one, in the app and on the server. Switching back searches again.

### Files
- `lib/features/online_fetch/data/{online_fetch_api.dart,server_capabilities.dart}`, `lib/features/online_fetch/logic/online_fetch_providers.dart`, `lib/features/online_fetch/ui/{online_search_sheet.dart,online_search_page.dart,widgets/fetch_results_table.dart}`

---

## Send Playlist Link

### What it does
Parses public **Spotify**, **Deezer**, or **YouTube / YouTube Music** playlist URLs, matches tracks against the server library, downloads missing tracks via `POST /fetch/batches`, and builds an ordered Navidrome playlist once complete (`SendPlaylistSheet`, `QueuePlaylistButton`).

### How to use it
- Paste a Spotify, Deezer, or YouTube playlist URL into **Search** and select the link card, open **Send a Link** from `OnlineSearchSheet` / `FetchQueueSheet`, or tap `QueuePlaylistButton` on `TrendingScreen`.

### Limits
- Server-side limits enforce URL validation (`https`, max `500` chars), refuse YouTube personal/mix lists (`RD`, `LL`, `LM`, `WL`, `UU`), and cap playlists at `MAX_PLAYLIST_TRACKS` (`3000`).

### Files
- `lib/features/online_fetch/ui/{send_playlist_sheet.dart,queue_playlist_button.dart}`, `lib/features/online_fetch/logic/fetch_playlists.dart`

---

## One YouTube video

### What it does
A link to one YouTube video finds that song in the usual lossless sources (server package `youtube-song-v1`). Only the video's title, channel and length are read; nothing is downloaded from YouTube.

### How to use it
- Paste the link into **Search** (**Find Song**), into **Search Online**, or into the **Send a Link** sheet (the same sheet as playlist links).
- The sheet shows the video's own title and up to three matches with their length. Nothing downloads before a tap on **Get**.
- A song the library already has is offered with **Play**. With no match the sheet says so and downloads nothing.

### Limits
- Accepted: `youtube.com/watch?v=`, `youtu.be/`, `music.youtube.com/watch?v=`, `m.youtube.com`, `/shorts/`. A link that also has a `list=` is a playlist link.
- On a server without `youtube-song-v1` the sheet says the server can't look up single videos yet (`kVideoLinksUnsupported`).
- The link rules exist twice and must match: `linkProblem` / `isVideoLink` in `fetch_models.dart` and `tgfetch/youtube_song.py`.

### Files
- `lib/features/online_fetch/ui/widgets/video_match_view.dart`, `lib/features/online_fetch/data/fetch_models.dart`, `test/features/online_fetch/video_link_test.dart`

---

## Fetch progress ring, banner, and queue (`FetchQueueSheet`)

### What it does
Tracks active and queued server download jobs in real time (`FetchActivityRing` in Search/Rail, auto-dismissing `FetchFinishedBanner` after `6 s`, `FetchDownloadsSheet`, and `FetchQueueSheet`). Users can **Cancel** or **Retry** their own jobs; admins can promote jobs via **Move to Top**.

### Polling cadence
- Active session jobs poll at `2 s * active` (backing off to `30 s`, stopping after `15 min` stall).
- `FetchQueueSheet` polls `GET /fetch/queue` every `3 s` while open.

### Files
- `lib/features/online_fetch/ui/{fetch_activity.dart,fetch_queue_sheet.dart}`, `lib/features/online_fetch/logic/fetch_queue_providers.dart`

---

## Weekly Exploration

### What it does
Presents a weekly batch of `30`-second song previews for unowned discoveries generated on the server (`WeeklyExplorationScreen`), with **Keep** (queues server download), **Skip**, and **Restore**.

### How to use it & settings
- Open from Home **Weekly Exploration** or **Settings -> Smart Shuffle & Flow -> Open Weekly Exploration**.
- Uses a dedicated preview audio player that pauses main playback while auditioning.
- Settings under **Settings -> Smart Shuffle & Flow -> Weekly Exploration**:
  - Enable/disable **Weekly Exploration** (`/weekly/exploration/prefs`)
  - **Downloads a Week** (server cap)
  - **Wi-Fi Only Previews** (`prefs_v2['weekly_exploration_wifi_only']`, default `true`)
- Polls every `6 s` while the server builds a new Monday batch.

### Files
- `lib/features/weekly_exploration/**`

---

## Discover New Music (`PreviewFeedScreen`)

### What it does
A rapid `30`-second preview swipe feed (`PreviewFeedEntry` on Home) for auditioning unowned recommendations (`GET /preview-feed`). Hearting a preview records a signal (`POST /preview-feed/signal`) and queues the song for library download up to the server daily cap (`PREVIEW_FEED_DAILY_CAP`, default `25`; handles HTTP `429`).

### Platforms
- Phone & TV: full-screen vertical `PageView` (`900 ms` TV auto-advance on decision).
- Desktop (`isDesktop && !isTv`): scrollable list (`PreviewFeedList`) with keyboard navigation.

### Files
- `lib/features/preview_feed/**`

---

## Album Overnight completion

### What it does
Configures automatic overnight completion of partially owned film albums (`1:00–7:00 am`), queuing and monitoring album batches under **Settings -> Smart Shuffle & Flow -> Album Overnight** (`AlbumOvernightScreen`).

### Settings & defaults
Synced via `/exportify/album-overnight*`: **Album Overnight** (`false`), **Film Albums Only** (`true`), **Songs a Night** (`30`), **Most Per Album** (`25`).

### Files
- `lib/features/album_overnight/**`

---

## Imports and Admin Data Queue

- **Import a Spotify Playlist (Exportify CSV + Wishlist):** Upload an Exportify `.csv` (`<= 8 MB`) under **Settings -> Replay & history -> Import -> Import a Spotify Playlist** (`ExportifyImportScreen`). Matches owned tracks into a new playlist, saves unmatched songs to a nightly Wishlist (`tg-fetcher-exportify.timer`), and polls job details every `5 s` (`ImportFinishedCheck` notifies on completion).
- **Import Listening History (`HistoryImportScreen`):** Imports **ListenBrainz** or **Last.fm** scrobble history page-by-page into your taste profile and optional Wishlist, with pause/resume, rate-limit countdown, and **Undo**.
- **Import Spotify Extended Streaming History (`SpotifyImportScreen`):** Available on native platforms (`!kIsWeb`, uses `File.openRead`). Parses Spotify `.zip` / `endsong*.json` in `Isolate.run`, strips IP addresses, platform identifiers, podcasts, and incognito streams locally, and uploads `1000`-play pages with **Undo**.
- **Admin Data Queue (`DataQueueScreen`):** Visible only to admin users under **Import -> Data Queue**. Generates `200`-song batches missing Spotify audio features, exports CSV/TXT for Exportify, imports results, and releases completed batches.

### Files
- `lib/features/exportify_import/**`, `lib/features/history_import/**`, `lib/features/spotify_import/**`, `lib/features/data_queue/**`
