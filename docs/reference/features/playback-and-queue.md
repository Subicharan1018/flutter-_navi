# Playback and queue

Playback is NaviVibe's core listening loop: streaming or playing cached/local tracks, managing **Up Next** and **History**, shuffling locally or via Smart Shuffle, running endless **Flow** radio, and interacting with **Microduck**.

---

## Player engine and startup optimization

### What it does
- **Gapless queue playback (Android, Android TV, Web):** Plays consecutive tracks smoothly using `ConcatenatingAudioSource` up to a `100`-item sliding window (`maxConcatSources = 100`) with in-place reordering (`lib/services/navi_audio_handler.dart`). Android configures ExoPlayer to buffer `50–120 s`.
- **Single-source desktop bridge (Windows, Linux):** Loads one track at a time through `just_audio_media_kit` (`_isDesktopBridge`) and advances manually on track completion with retry and skip fallback to keep `libmpv` responsive. Volume uses `kCubicPlayerVolume` scaling.
- **Fast Start & Seamless Swap:** Begins playback quickly on a `192 kbps` MP3 stream (`kFastStartLowKbps`) while the target stream downloads in the background, then cross-swaps at the exact timestamp (`35 ms` tolerance, `240 ms` fade; `250 ms` rapid-skip settling debounce).
- **Head Start & `PlayCache` pre-warming:** Pre-fetches the first `1536 KB` (`.head`) of upcoming songs into `PlayCache` when **Cache Music** is enabled on native builds (`!kIsWeb`), then streams the remainder through `PlayCache`.
- **Stuck-player recovery & offline gating:** Recovers from `PlayerException` or `45 s` network stalls without skipping the current track when the network drops. `OfflineNoticeGate` debounces offline banners (`1.5 s` before showing, `5 s` before clearing).

### How to use it
- Toggle **Fast Start** under **Settings -> Playback -> Fast Start**.
- Toggle **Cache Music** under **Settings -> Downloads & storage -> Storage** (see [Downloads and offline](downloads-and-offline.md)).

### Platforms & defaults
- Gapless `ConcatenatingAudioSource`: Android phone, Android TV, Web.
- Single-source desktop bridge: Windows, Linux.
- `Fast Start`: `false` by default (All platforms).
- `Head Start`: automatic when `Cache Music` (`true`) is enabled (`!kIsWeb`).

### Files
- `lib/services/navi_audio_handler.dart`, `lib/providers/player_provider.dart`, `lib/services/fast_start.dart`, `lib/services/seamless_swap.dart`, `lib/services/head_start_source.dart`, `lib/services/play_cache.dart`, `lib/player/offline_notice.dart`, `packages/just_audio_media_kit/`

---

## Transport, scrubber, and visual surface

### What it does
- **Transport controls & gestures:** Play/pause, skip next/previous, scrub, star/favorite, shuffle, and repeat across `MiniPlayer`, `DesktopPlayerBar`, `TvPlayerBar`, and `NowPlayingScreen`. Dragging `NowPlayingScreen` down (`> 0.42 * height` or velocity `> 1100`) dismisses it; horizontal cover swipes skip tracks.
- **Peak Scrubber & quality badge:** `ProgressTimeline` rescales mismatched transcode durations cleanly, overlays saved **Peak Moments**, and displays `AudioQualityLabel` with real stream format info (for example `Lossless · FLAC · 24-bit/96 kHz` or `MP3 · 192 kbps (converted)`).
- **Living artwork background:** Renders `shaders/artwork_field.frag` at `1/6` resolution capped at `30 fps` behind `NowPlayingScreen` using hue-guarded `AlbumPalette` colors (steering away from `250°–340°`), with full-bleed cover art on tall screens when cover art is `>= 500 px`, falling back to a static gradient when reduced motion is active or paused.
- **Song Trim (`Start and End…`):** Marks custom intro/outro trim points per song (stored locally in `prefs_v2['songTrims_v1']`). Enforces a `>= 5 s` span and disables trimming on tracks shorter than `10 s`.

### Settings and defaults
- **Living Artwork (`prefs_v2['fluid_bg_enabled']`):** default `true`.
- **Motion (`prefs_v2['motion_level']`):** defaults to `reduced` on Android TV and low-RAM Android (`isLowRam`), `full` elsewhere.

### Files
- `lib/screens/now_playing_screen.dart`, `lib/widgets/mini_player.dart`, `lib/player/player_controls.dart`, `lib/player/playback_progress.dart`, `lib/player/audio_quality.dart`, `lib/player/artwork_field.dart`, `lib/player/full_bleed_art.dart`, `shaders/artwork_field.frag`, `lib/core/album_palette.dart`, `lib/features/peak_moments/ui/peak_scrubber.dart`, `lib/features/everyday/song_trim_sheet.dart`

---

## Queue management, persistence, and Autoplay

### What it does
- **Queue pane:** Shows **History**, currently playing track, and **Playing Next**. Supports drag reordering, swipe-to-remove (mobile) or close button (desktop), **Save** as playlist, **Recent** queues, **Clear**, and mode pills (**Shuffle**, **Repeat**, **Autoplay**, **Smart Reshuffle**). Locked read-only with `"Follows the Jam"` inside an active Jam room.
- **Queue persistence & offline staging:** Saves up to `100` songs around the current track per account (`session_v2['queueSnapshot_v1']` + `currentTrackId` + `lastPositionMs` saved every `5 s`). Non-downloaded queued tracks stage safely offline until connectivity returns.
- **Recent Queues (`showRecentQueues`):** Keeps up to `10` previously replaced queues (`lib/features/everyday/recent_queues.dart`) for instant restore.
- **Autoplay:** Automatically appends Smart Shuffle picks (or random library tracks when offline/disabled) as **Up Next** finishes.

### Settings and defaults
- **Autoplay (`prefs_v2['autoplay_enabled']`):** default `true` (All platforms).

### Files
- `lib/player/queue_pane.dart`, `lib/player/queue_persistence.dart`, `lib/player/queue_snapshot.dart`, `lib/player/resume_position.dart`, `lib/player/mode_buttons.dart`, `lib/features/everyday/recent_queues.dart`, `lib/features/everyday/recent_queues_sheet.dart`, `lib/features/everyday/save_as_playlist.dart`

---

## Local shuffle algorithms and Shuffle Bag

### What it does
Long-press Shuffle or Smart Reshuffle in `QueuePane` (or configure under **Settings -> Playback -> Shuffle Style**) to choose among six `compute()`-isolate local shuffles:
- `Random` (`standard`): draws from `ShuffleBag` (`prefs_v2['shuffleBags']`), ensuring every song plays once before repeats occur across sessions.
- `Balanced`: distributes tracks evenly by **Spread Songs By** (`composer`, `artist`, `genre`, `year`).
- `Favorites First`: weights starred/highly rated tracks earlier.
- `By Album`: keeps album tracks grouped while shuffling albums.
- `Evenly Mixed`: deterministic spread maximizing spacing between repeated values of the spread field.
- `Fresh Mix`: mixes unplayed/less-recently played songs toward the front.

### Settings and defaults
- **Shuffle Style (`prefs_v2['shuffleAlgorithm']`):** default `'standard'`.
- **Spread Songs By (`prefs_v2['shufflePreference']`):** default `'composer'` (shown for `Balanced` / `Evenly Mixed`).

### Files
- `lib/services/shuffle_algorithms.dart`, `lib/services/shuffle_bag.dart`, `lib/player/queue_pane.dart`

---

## Smart Shuffle, Describe a Mix, and Flow radio

### What it does
- **Smart Shuffle (`AiShuffleScreen`):** Fetches personalized `Familiar`, `Discover`, and `Reshuffle` mixes from the NaviVibe Shuffle Server (`POST /next`), displaying context (`MomentLine`, `Closeness`, `SessionStarter`, `pickWhy`). Shows `SmartShuffleLoginScreen` if Shuffle Server authentication fails on native builds. Switch between **Shuffle Up Next**, **Smart Reshuffle**, and quick shuffle styles from `_ShuffleModeSheet` (long-press Shuffle/Smart Reshuffle in `QueuePane`).
- **Describe a Mix & `TasteStudio`:** Lets listeners type a natural-language prompt (`POST /intent`, `40 s` timeout -> `POST /next`) or use the 3D brain (`BrainField`: drag to rotate, tap a song's neuron to see the song) and the Calm–Lively `EnergyDial` locally.
- **Flow endless radio (`FlowSection`, `FlowPill`):** Continuously appends `8`-track mood-matched mixes whenever `upNext <= 3` (retries up to `4` times on `21 s` backoff). Listeners pick `Any mood` or a mood chip via `FlowPill` / `FlowMoodButtons`, exclude mismatches via **Not this mood**, and admins can assign up to 2 canonical moods per song (`MoodPicker` -> `PUT /moods/songs/<id>`).
- **Flow languages (`FlowLanguagesScreen`):** Syncs preferred languages and **Try new languages** to `/flow/prefs` across devices with optimistic rollback on error.
- **Discovery, Weekly Mix, Rotation & Taste exclusions:**
  - `DiscoverSection`: merges chart arrivals and unplayed discoveries (`New in Your Library`).
  - `WeeklyMixScreen`: Monday personalized mix (`GET /mix/weekly`) with **Save as playlist**.
  - Playlist Suggestions: multi-cluster track suggestions at the bottom of editable playlists with `>= 2` songs (`POST /predict/playlist-suggestions`).
  - **Rest songs & Seasons:** Rest overplayed tracks (`2 weeks`, `1 month`, `3 months` via `showRestSheet` -> `/rotation/rest`), assign seasonal tags (`showSeasonSheet`), and resurface rested songs on Home (`BackInRotationSection`).
  - **Never Recommend & fallback engine:** Block song, artist, or composer (`/taste/exclusions`, `5 s` Undo toast); falls back to local `RecommendationService` when offline or recommendations toggle is off.

### Settings and defaults
- **Recommendations (`SharedPreferences['recommendations_enabled']`):** default `true`.
- **Flow languages (`/flow/prefs`):** languages `[]` (`Any`), **Try new languages** `true`.

### Files
- `lib/features/ai_shuffle/**`, `lib/features/flow/**`, `lib/features/moods/**`, `lib/features/discover/**`, `lib/features/weekly_mix/**`, `lib/screens/playlist_suggestions.dart`, `lib/features/rotation/**`, `lib/features/taste/**`, `lib/services/recommendation_service.dart`

---

## Microduck mascot and chat

### What it does
- Renders an optional 3D procedural robot (`Microduck`) in `MiniPlayer`, above the Now Playing scrubber, on empty illustrations, and in chat. Features 6 poses (`idle`, `walk`, `run`, `sit`, night `sleep` `00:00–05:00`, beat-synced `dance`) and 4 skins (`white`, `blue`, `grey`, `lilac`).
- Tapping Microduck opens `MicroduckChatSheet` with `6` contextual quick chips, free-text input matching `11` local keyword intents (`nowPlaying`, `composer`, `recognize`, `translate`, `neverArtist`, `neverSong`, `weekly`, `discover`, `flow`, `moreLikeThis`, `mix`), playable song cards, local song facts (`microduck_talk.dart`), and **New chat**. Microphone input in Microduck chat uses a no-op stub (`NoVoiceInput`).

### Settings and defaults
- **Microduck (`prefs_v2['microduck_enabled']`):** default `false`.
- **Name / Talks / Colour (`prefs_v2['microduck_name' / 'microduck_talks' / 'microduck_skin']`):** defaults `'Microduck'`, `true`, `'white'`.

### Files
- `lib/widgets/mascot/*.dart`, `lib/widgets/mascot/chat/*.dart`
