# Lyrics

NaviVibe supports word-by-word karaoke sweep, line-synced 3D drum scrolling, plain text lyrics, translation, pronunciation guides, and server-side lyric text search.

---

## 5-step lyrics waterfall

### What it does
When opening Lyrics (`NowPlayingScreen`, `DesktopPlayerBar`, or `MiniPlayer`), `LyricsRepository` checks five sources in strict order until lyrics are found:
0. **Local file / tags:** `.lrc` sidecar or embedded audio tags for local/downloaded tracks.
1. **Device cache:** `SharedPreferences` keys prefixed with `lyrics_v2_`.
2. **Navidrome / OpenSubsonic:** `getLyricsBySongId.view` (and fallback `getLyrics.view`).
3. **NaviVibe Shuffle Server:** `GET /lyrics/fetch` (proxies enabled providers: `lrc.red`, `BetterLyrics`, `YouTube Music`, optional `Spotify (unofficial)` / Paxsenix).
4. **LRCLIB public API:** `GET /api/get` (`NAVIVIBE_LRCLIB_URL`) using title, artist, album, and duration.

### States & limits
- Shows a loading skeleton while fetching, an empty view with **Search again** (`20 s` cooldown to prevent spamming) if all 5 steps miss, or an error banner with **Try again**.
- `LyricsSourceChip` labels the active format and source (`WORD` for word-timed, `SYNC` for line-timed LRC, `TEXT` for unsynced).

---

## Word-by-word sweep, 3D scroll, and gaps

- **Word sweep (`LyricWordSweep`):** When word-level timestamps exist, a ticker drives continuous syllable/word highlighting synced to player position.
- **3D drum perspective (`LyricsPane`, `lyrics_motion.dart`):** Active lines scale and scroll with smooth 3D drum easing. Manual scrolling pauses auto-scroll for `4 s` before smoothly re-engaging.
- **Instrumental gaps (`LyricGapDots`):** Displays animated countdown dots during instrumental breaks `>= 4 s`.
- **Tap to seek:** Tapping any synced line seeks playback immediately to that line's start timestamp.

---

## Translation and Latin pronunciation

- Two pill toggles at the top of `LyricsPane`: **Translate** (English) and **Pronounce** (Latin script transliteration for non-Latin scripts such as Tamil).
- Calls `POST /lyrics/translate` (`90 s` timeout) on the NaviVibe Shuffle Server (`lyrics-v1`–`v3` backed by `GROQ_API_KEY`).
- Persists toggle state across tracks (`prefs_v2['lyrics_show_translation']`, `prefs_v2['lyrics_show_pronunciation']`) and caches results for the current session. Shows `"Working on it…"`, `"Already in English"`, or a retry prompt if unavailable.

---

## Settings and defaults

Under **Settings -> Playback -> Lyrics sources** (`lib/lyrics/ui/lyrics_sources_section.dart`):

| Toggle | Hive key (`prefs_v2`) | Default |
|---|---|---|
| `lrc.red` | `lyrics_source_lrcred` | `true` |
| `BetterLyrics` | `lyrics_source_betterlyrics` | `true` |
| `YouTube Music` | `lyrics_source_ytmusic` | `true` |
| `Spotify (unofficial)` | `lyrics_source_paxsenix` | `false` |

*(For lyrics full-text search across your library, see [Search](search.md).)*

---

## Files

- `lib/lyrics/services/lyrics_repository.dart`, `lib/lyrics/services/lrc_parser.dart`, `lib/lyrics/services/lrclib_service.dart`, `lib/lyrics/services/lyrics_server_api.dart`, `lib/lyrics/controllers/lyrics_controller.dart`, `lib/lyrics/controllers/lyrics_sources_provider.dart`, `lib/lyrics/controllers/lyrics_translation_controller.dart`, `lib/lyrics/ui/lyrics_sources_section.dart`, `lib/player/lyrics_pane.dart`, `lib/player/lyrics_motion.dart`, `lib/player/lyric_word_sweep.dart`, `lib/player/lyric_gap_dots.dart`, `lib/player/lyrics_source_chip.dart`
