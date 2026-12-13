# Library and browsing

NaviVibe caches your Navidrome catalog into a local SQLite database (`Drift`) so browsing, sorting, smart playlists, and film-credit views stay fast and work offline.

---

## Home and library views

### What it does
- **Home (`HomeScreen`):** Displays server-backed and local shelves including Top Picks (`Favorites`, `Weekly Exploration`, `Highlights`, seasonal `Wrapped`), `Replay <year>`, `Trending`, `Flow` / `_ContinueStrip`, `ListeningNowStrip` (desktop), `Discover New Music`, `Smart Shuffle`, `Your Weekly Mix`, `New in Your Library`, `Back in Rotation`, `Recently Played`, `Albums For You`, and `HomeRecapSection`. Pull-to-refresh or press `F5` to reload; displays `_FirstRun` onboarding when the library is empty.
- **Library (`LibraryScreen` / `DesktopLibraryPage`):** Top **Pins** strip (`PinsGrid`, up to `6` pinned albums, artists, or playlists persisted in `prefs_v2['library_pins']`), shortcuts to **Favorites**, **Collab playlists**, **Downloaded** (native), **On This Device** (native), **Duplicates** (`DuplicatesScreen`), and **Shared Inbox** (`SharedInboxScreen`), plus browsable sections (`AlbumsPage`, `ArtistsPage`, `ComposersPage`, `PlaylistsPage`, `SongsPage`). On desktop, `LibraryRail` offers direct sidebar navigation.
- **Detail views (`AlbumDetailsScreen`, `ArtistScreen`, `ComposerScreen`, `CategoryScreen`, `FavoritesScreen`, `HistoryScreen`):**
  - `ArtistScreen` merges Navidrome artist albums, top songs, `releaseTimelineSlivers`, **Films** (`ArtistFilmsSection`), and **Songs With You** (`ArtistWithYou`).
  - `ComposerScreen` and `ComposersPage` filter and browse by composer metadata.
  - `HistoryScreen` paginates your listening history (`See All` on Recently Played).
- **Menus & multi-selection:**
  - `OptionsMenu` (`showSongActions`): opens via `⋯`, long-press, right-click, or `Menu` key; includes metadata/credits links, **Play Next/Last**, playlist & Jam actions, **Don't count this listening**, **Favorite**, **Download** (`!kIsWeb`), **Share**, **Play Highlights**, **Edit Moments**, **Start and End**, **Rest this song**, **Seasonal tag**, **Not this mood**, **Never Recommend**, **Go to Album/Artist/Film**, and **Remove from Playlist**.
  - `showCollectionActions` (`lib/widgets/collection_actions.dart`): **Play**, **Shuffle**, **Shuffle by Album**, **Play Highlights**, **Play Next/Last**, **History**, **Make a Copy**, **Move to Folder**, **Share**, **Pin/Unpin**, **Edit/Delete Playlist**.
  - `SongTableSliver` (Desktop & wide Web): multi-select via click, `Ctrl+Click`, `Shift+Click`, or `Ctrl+A`, unlocking a batch bar (**Play**, **Play Next**, **Add to Playlist**, **Remove**, **Clear**).

### Limits & how it works
- `LibrarySyncNotifier` (`librarySyncProvider` in `lib/providers/library_provider.dart`) syncs automatically post-frame when cached data is missing or older than `6` hours, paginating Subsonic `search3.view` in `500`-song pages (safety cap `2000` pages). Deleted server tracks are pruned locally only if the server returns at least `50%` of cached rows (protecting against partial outages).
- Song lists paginate `50` songs per SQLite query using `9` SQL indexes (`lib/database/app_database.dart`) and persist per-view sort orders (`lib/models/library_sort.dart`), filtering out hidden duplicates.

### Files
- `lib/screens/home_screen.dart`, `lib/screens/library_screen.dart`, `lib/screens/library/*.dart`, `lib/screens/album_details_screen.dart`, `lib/screens/artist_screen.dart`, `lib/screens/composer_screen.dart`, `lib/screens/favorites_screen.dart`, `lib/features/everyday/history_screen.dart`, `lib/widgets/options_menu.dart`, `lib/widgets/collection_actions.dart`, `lib/widgets/table/song_table.dart`, `lib/providers/library_provider.dart`, `lib/providers/pins_provider.dart`, `lib/providers/composer_provider.dart`, `lib/database/app_database.dart`

---

## Playlists, custom covers, folders, and version history

### What it does
- **Playlist browsing & editing (`PlaylistDetailsScreen`, `PlaylistEditor`, `SongPickerScreen`, `add_to_playlist_dialog.dart`):** Search within a playlist, stage song additions via **Add to Playlist…** (`lib/widgets/add_to_playlist_dialog.dart`) or `SongPickerScreen`, create/rename playlists, set public visibility, upload custom cover art (`POST /api/playlist/<id>/image`), or duplicate via **Make a Copy**. Uses form-encoded `setPlaylistSongs` when updating large playlists.
- **Playlist History (`showPlaylistHistory`):** Saves up to `20` local snapshots per playlist (`prefs_v2['playlistVersions_v1']`) whenever songs are removed or reordered, letting you restore removed tracks or revert to an earlier snapshot.
- **Playlist folders (`playlist_folders.dart`):** Client-side folders (`New Folder…`, `Move to Folder…`) stored in `prefs_v2['playlist_folders']`; folders can be pinned and expanded/collapsed; deleting a folder ungroups its playlists safely without deleting songs.

### Platform & limits
- `PlaylistEditor` custom image picking/preview uses native `dart:io` `File`, so cover image file uploads are disabled on Web (`!kIsWeb`).
- `PlaylistCache` caches server playlists for `5` minutes in Drift SQLite and falls back to offline downloaded playlists if disconnected.

### Files
- `lib/screens/playlist_details_screen.dart`, `lib/screens/playlist_editor.dart`, `lib/screens/song_picker_screen.dart`, `lib/features/playlist_cover/*`, `lib/features/everyday/playlist_versions*.dart`, `lib/features/everyday/playlist_history_sheet.dart`, `lib/features/smart_playlists/data/playlist_folders.dart`

---

## Local rule-based smart playlists

### What it does
Create dynamic client-side playlists under **Library -> Playlists -> New Smart Playlist…** evaluated locally against your synced library.

### How it works & limits
- Supports `15` metadata/playback fields, nested `AND`/`OR` rule groups, `9` sort orders, live match-count preview while editing, `moodOverridesProvider` integration, and `400`-day listening history queries in SQLite.
- Includes **Save as Playlist** to materialize a snapshot into a regular server playlist.

### Files
- `lib/features/smart_playlists/**`

---

## Films and credits index

### What it does
Explore songs grouped by **Film**, **Music Director**, **Lyricist**, **Singer**, or **Composer** on `SearchScreen` (`CreditsBrowseSection`, `FilmSearchSection`), `ArtistScreen`, **Song menu -> Go to Film**, `FilmScreen`, and `CreditScreen`.

### How it works & flavor rules
- Fetches `GET /credits/films` and caches responses with ETag headers inside `shuffle_cache_v2`, parsing records in a background `compute()` isolate.
- On personal builds (`!PUBLIC_BUILD`) with online-fetch capability, `FilmScreen` can also queue missing soundtrack songs from the film into the downloader.

### Files
- `lib/features/film_credits/**`

---

## Merge duplicates and Shared Inbox

### What it does
- **Merge Duplicates (`DuplicatesScreen`):** Finds probable duplicate tracks locally, hides chosen duplicate song IDs (`prefs_v2['library_hidden_duplicate_songs']`), and copies a clean-up list to your clipboard for server maintenance.
- **Shared Inbox (`SharedInboxScreen`):** Lists playlists shared with you by friends, tracking per-user seen (`shared_inbox_seen_*`) and dismissed (`shared_inbox_dismissed_*`) states.

### Files
- `lib/features/library_extras/**`

---

## Local music folders

### What it does
Scan audio folders directly on your device (`Android`, `Android TV`, `Windows`, `Linux`; not Web) to play local files (`On This Device`) or match local lossless copies against server tracks.

### How to use it
1. Open **Settings -> Downloads & storage -> Local Music** (or **Library -> On This Device -> Add Folder**).
2. Pick a folder (on Android, uses the Storage Access Framework via `com.navivibe/saf`).
3. NaviVibe scans metadata, cover thumbnails, and ReplayGain tags in an isolate into Drift's `local_songs` table.

### How it works & limits
- Automatically runs a startup scan `6 s` after launch and re-matches server songs whenever `librarySyncProvider` completes (matching title/artist/duration within `3 s`).
- Android persists Storage Access Framework tree URIs across reboots (`SafChannel.kt`) and releases access when a folder is removed.

### Files
- `lib/features/local_library/**`, `android/app/src/main/kotlin/com/navivibe/navivibe/SafChannel.kt`
