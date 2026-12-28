# Search

Unified search finds songs, albums, artists, playlists, films, credits, downloaded/local files, and matching lyrics from one entry point.

---

## What it does

- **Unified search (`SearchScreen`):** Queries Navidrome `search3.view` (debounced live input) plus optional lyrics full-text search, film credits, and local tracks. Previous hits stay visible while updated results load.
- **Recent searches:** Remembers up to `10` recent search queries; swipe a recent item to delete it (mobile).
- **Idle discovery view:** Before you type, `SearchScreen` displays recent searches, **Credits** (`CreditsBrowseSection`: Films, Composers, Lyricists, Singers), **Languages & Genres** category tiles (`CatalogNotifier` ETag-cached into `CategoryScreen`), and **Identify a Song** (`_IdentifyButton`, `!kIsWeb`).
- **Offline fallback:** When disconnected, switches to `LocalSearchSection` querying Drift SQLite (`song_metadata`, `local_songs`, and downloaded files).
- **Lyrics matches:** Queries `GET /search/lyrics` on queries of `>= 3` characters and surfaces matching lines (`Matches in Lyrics`); silently returns empty on `< 3` chars or errors.
- **Pasted playlist links & Search Online (`!PUBLIC_BUILD`):** Pasting a Spotify, Deezer, or YouTube playlist URL shows a direct import/send card (`SendPlaylistSheet`), a link to one YouTube video offers **Find Song**, and empty library results offer **Search Online** when enabled and granted.
- **Voice search (`VoiceSearchButton`):** Dictates search terms on Android, Android TV, and Windows (`20 s` listening cap, `3 s` pause timeout); unavailable on Linux and Web. TV remotes with hardware search/voice keys (`speechInputToggle` / `browserSearch`) open Search and start voice input immediately.

---

## How to use it

- **Phone / TV:** Tap the detached **Search** circle in the bottom dock (or press the TV Search/Voice remote button).
- **Desktop / wide Web:** Click the search field in `DesktopTopBar`, or press `Ctrl+K`, `Ctrl+F`, or `/` outside text fields. On Windows, press the system-wide global shortcut (`Ctrl+Alt+Space` default) to bring NaviVibe to the front and focus Search.

---

## Platforms and defaults

- Available on **all** platforms.
- Voice search button: Android, Android TV, Windows only.
- **Identify a Song** & local-folder search: all native builds (`!kIsWeb`).
- **Search Online** / URL playlist import: personal builds (`!PUBLIC_BUILD`) with server capability grant.

---

## Files

- `lib/screens/search_screen.dart`, `lib/screens/category_screen.dart`, `lib/providers/search_provider.dart`, `lib/providers/catalog_provider.dart`, `lib/lyrics/controllers/lyrics_search_provider.dart`, `lib/features/local_library/ui/local_search_section.dart`, `lib/features/film_credits/**`, `lib/services/voice_input.dart`, `lib/widgets/ui/voice_search_button.dart`, `lib/widgets/shell/desktop/top_bar.dart`
