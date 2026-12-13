# Feature scout: what other music players do that NaviVibe doesn't (yet)

Research only (14 Nov 2026). Nothing here is implemented. This is the companion to
`docs/ui-innovation-research.md`: that report covers new UI ideas, and this one covers **concrete features
other projects have already shipped** that are worth adopting.

Effort: **S** ≈ one session, **M** ≈ 2–4 sessions, **L** ≈ a multi-session project.
Work: **Server** = shuffle server and/or tg-fetcher, **App** = Flutter (phone / TV / Windows), **Web** = the
planned subimusic.me frontend.

---

## 0. What was excluded because NaviVibe already has it

I checked `docs/ui-innovation-research.md` §1, `docs/backend/ARCHITECTURE.md`, `lib/features/`, `lib/player/`
and `lib/services/`. These are **not** proposed again:

- **Playback:** crossfade, gapless, album-continuity detection, ReplayGain modes, equalizer, playback speed,
  sleep timer (`playback_tuning.dart`, `sleep_timer.dart`); Subsonic scrobbling with an offline queue.
- **Listening:** Flow (moods, blend), Smart Shuffle (time-of-day, describe-a-mix), Weekly Mix, Discover,
  Trending charts, Taste / never-recommend, smart playlists with a rule editor, playlist folders.
- **Social:** Jam, Collab playlists, Blend, Recap, friend activity, share cards and Navidrome share links.
- **Look-back:** Replay, Month story, Stats.
- **Devices:** session sync and hand-over between devices (Spotify Connect-style devices sheet), phone↔TV
  pairing, Android Auto browse tree, Windows SMTC, tray, global hotkeys, mini-player.
- **Library:** downloads with a chosen location, local-file library merged with the server, duplicates
  finder, shared inbox, song recognition (AcoustID), lyrics with LRCLIB lookup, translate and pronounce.
- **Fetching:** search online, a fetch queue, playlist links sent to the fetcher (incl. Deezer links), a
  "karaoke" fetch kind, blocked-by-author handling.
- **Ideas already in the UI report:** song analysis / waveform-style seekbars, mood map, beat-matched
  transitions, energy curve, haptics, TV room mode, Live Updates for fetches.

---

## 1. Survey: the standout features, project by project

Only features beyond the basics are listed. → marks the ones that became a ranked item in §2.

### Open source

| Project | Standout features | Licence |
|---|---|---|
| [Feishin](https://github.com/jeffvli/feishin) (Navidrome/Jellyfin desktop + web) | Web and desktop from one codebase, MPV backend, internet radio, smart playlist editor for Navidrome's NSP rules, sidebar playlist folders. → 16 | GPL-3.0 |
| [Symfonium](https://symfonium.app) (Android, closed) | Chromecast / UPnP / Kodi output, auto-cache of what you're likely to play, smart filters, mixing local and server sources, Android Auto, rich widgets. → 6, 5 | proprietary |
| [Tempo](https://github.com/CappielloAntonio/tempo) / fork [Tempus](https://github.com/eddyizm/tempus) | Material You Subsonic client, podcasts and internet radio, instant mix. → 16 | GPL-3.0 |
| [Substreamer](https://substreamerapp.com) | Cross-platform client, offline sync, Chromecast. | proprietary |
| [Supersonic](https://github.com/dweymouth/supersonic) (desktop) | MPV with ReplayGain, peak meter, Jukebox mode control, play to UPnP/DLNA. → 6 | GPL-3.0 |
| [Sonixd](https://github.com/jeffvli/sonixd) | Predecessor of Feishin; multi-select bulk actions, column-configurable tables (NaviVibe has song tables). | GPL-3.0 |
| [Ultrasonic](https://gitlab.com/ultrasonic/ultrasonic), [DSub](https://github.com/daneren2005/Subsonic) | Podcasts, **bookmarks** (resume long tracks), server Jukebox control, internet radio, Chromecast/DLNA (DSub). → 16, 21 | GPL-3.0 |
| [Finamp](https://github.com/jmshrv/finamp) (Jellyfin, Flutter) | Download whole libraries/playlists with transcoded "download profiles", lyrics, **the closest Flutter peer** to look at for download sync code. → 5 | MPL-2.0 (file-level copyleft; reusable file by file) |
| [Plexamp](https://www.plex.tv/plexamp/) (commercial client, Plex server) | Sonic Analysis, Sonic Adventure, Sweet Fades (covered by UI report), **DJ modes** (Stretch, Gemini, Freeze, Contempo, Groupie, Twofer), **Time Travel Radio**, library/artist/style radios, headless player for a Raspberry Pi. → 11 | proprietary |
| [Funkwhale](https://www.funkwhale.audio) | **Federation (ActivityPub)**: follow libraries on other pods, uploads, channels/podcasts. → 13, 20 | AGPL-3.0 |
| [Ampache](https://github.com/ampache/ampache) | **Democratic play** (listeners vote on what plays next), catalog-level access, podcasts, localplay to MPD. → 17 | AGPL-3.0 |
| [Koel](https://github.com/koel/koel) | **Drag-and-drop upload in the web UI**, YouTube video panel next to the song, artist info from Last.fm. → 13 | MIT |
| [Lidarr](https://github.com/Lidarr/Lidarr) | **Monitored artists** auto-grab new releases, "wanted/missing" albums, **quality profiles with cutoff upgrades**. → 1, 2, 10 | GPL-3.0 |
| [beets](https://beets.io) | Import-time tagging, `missing` plugin (incomplete albums), `replaygain`, `chroma`, `lastgenre`, `duplicates`. → 10, 2 | MIT |
| [MusicBrainz Picard](https://picard.musicbrainz.org) | Fingerprint-based tagging, MBIDs on files (what ListenBrainz needs to map listens). → 9 | GPL-2.0 |
| [ListenBrainz](https://listenbrainz.org) | Open listen history, **[LB Radio](https://listenbrainz.org/explore/lb-radio/)** prompt-based radio, **[Fresh Releases](https://listenbrainz.org/explore/fresh-releases/)**, Weekly Jams/Exploration, Year in Music, **imports from Spotify/Last.fm**. → 1, 7, 9 | GPL-2.0 server; data CC0 |
| [Last.fm](https://www.last.fm/api) | Scrobble network, similar-artist/track graph, years of users' existing history. → 7, 9 | API terms |
| [Strawberry](https://github.com/strawberrymusicplayer/strawberry) / Clementine | Moodbar (covered by the UI report), album cover manager, multi-provider lyrics, scrobbler queue. | GPL-3.0 |
| [foobar2000 components](https://www.foobar2000.org/components) | DR meter, Playback Statistics, **skip-silence DSP**, waveform seekbar, crossfeed. → 2, 12 | mostly proprietary/freeware |
| [Poweramp](https://powerampapp.com) | Per-output EQ presets, **auto-resume on headset/Bluetooth connect**, MilkDrop. → 19 | proprietary |
| [Musicolet](https://krosbits.in/musicolet/) | **Up to 20 parallel queues**, built-in **lyrics editor**, tag editor, no-network design. → 14, 8 | proprietary |
| [AntennaPod](https://antennapod.org) | gpodder/Nextcloud **episode-action sync** (position, played) designed for offline-first devices; auto-download rules with a storage cap. → 5, 21 | GPL-3.0 |
| [Spotube](https://github.com/KRTirtho/spotube) (Flutter) | Plugin-based metadata/audio sources, local-first, Flutter desktop + mobile. | BSD-4-Clause (check repo) |
| [Harmony Music](https://github.com/anandnet/Harmony-Music) (Flutter) | YT Music source, background play, lyrics, **Flutter** reference for desktop+mobile. | GPL-3.0 |
| [ViMusic](https://github.com/vfsfitvnm/ViMusic) → [InnerTune](https://github.com/z-huang/InnerTune) → [Metrolist](https://github.com/mostafaalagamy/Metrolist) | **Skip silence**, loudness normalisation from source loudness, Listen Together, sync YT Music likes. → 12 | GPL-3.0 |
| [BlackHole](https://github.com/Sangwan5688/BlackHole) (Flutter) | **JioSaavn** as a source: strong Indian/Tamil catalogue with film, music-director, singer and year metadata. → 4 | copyleft (check LICENSE); JioSaavn API is unofficial |
| [Mopidy](https://mopidy.com) / [Snapcast](https://github.com/badaix/snapcast) | Headless server playback with extensions; **sample-accurate multi-room** sync. → 6 | Apache-2.0 / GPL-3.0 |
| [Music Assistant](https://music-assistant.io) | One library over many providers **including [Subsonic/OpenSubsonic](https://music-assistant.io/music-providers/subsonic/)**; plays to Chromecast, Sonos, AirPlay, DLNA, Snapcast, Squeezelite, with **speaker groups**. → 6 | Apache-2.0 |

### Commercial

| Service | Standout features (beyond what NaviVibe has) |
|---|---|
| Spotify | **Release Radar**, DJ voice host, **vertical preview feed** for discovery, song credits, Canvas, Jam guests by QR, extended streaming history export. → 1, 3, 7, 17 |
| Apple Music | **Sing** (adjustable vocal removal), credits, Classical's browse-by-work/composer model, Replay (have), AutoMix (UI report). → 4, 18 |
| YouTube Music | **Offline Mixtape** (auto-refreshed offline set), Samples (vertical previews), hum to search, Takeout history export. → 5, 3, 7 |
| Tidal | **Credits pages**: tap a producer or writer and see everything they did. → 4 |
| Deezer | Flow (have), SongCatcher (have), **public API with 30 s previews and artist release lists**. → 1, 3 |
| Qobuz | Digital booklets / liner notes, quality badges per track. → 2, 4 |
| Amazon Music | Weekly Vibe AI playlists (have equivalents), X-Ray lyrics. |
| Doppler (iOS) | **Wi-Fi transfer from a browser** into your own library. → 13 |
| Marvis Pro (iOS) | **Fully configurable Home** built from smart sections. → 15 |
| Sonos | Grouped rooms, hand-off from phone to speaker. → 6 |

---

## 2. Ranked shortlist (★ = top 5)

### ★ 1. Follow a composer or artist → new releases fetch themselves
- **What:** "Follow" an artist (A. R. Rahman, Anirudh, Sid Sriram…). The server checks for new releases daily,
  shows a *New for you* shelf, and (opt-in per artist) queues the fetch automatically.
- **From:** [Lidarr monitored artists](https://wiki.servarr.com/lidarr), Spotify Release Radar,
  [ListenBrainz Fresh Releases](https://listenbrainz.org/explore/fresh-releases/).
- **Why it fits:** NaviVibe already owns the hard half (tg-fetcher search, rank, download, import, scan). What's
  missing is *knowing* a release happened. Tamil film albums drop all at once on audio-launch day, which is
  exactly when people want them. Release data: [Deezer API](https://developers.deezer.com/api) `artist/{id}/albums`
  and the [iTunes Search API](https://performance-partners.apple.com/search-api) both cover Tamil well and are free;
  MusicBrainz is thin for Tamil. Reuse the trending-chart scheduler for the daily poll.
- **Effort / work:** M. Server (tg-fetcher: follows table, poller, auto-queue with the existing `fetch_access`
  grant and a per-user daily cap) + App (follow button on artist page, *New for you* shelf, notification).
- **Licence:** no code reuse needed; Lidarr is GPL-3.0 (ideas only).

### ★ 2. Quality guard: catch fake FLACs and upgrade them later
- **What:** On import, measure each file's real bandwidth (spectral cutoff) and loudness range. A "FLAC" that
  cuts off at 16 kHz is an upscaled MP3: tag it `quality=suspect`, show a small badge, and keep a *wanted
  upgrade* entry so the fetcher retries other candidates later (Lidarr's cutoff upgrade).
- **From:** [Spek](https://github.com/alexkay/spek) / foobar2000 DR meter (the check), [Lidarr quality
  profiles](https://wiki.servarr.com/lidarr/settings#quality-profiles) (the upgrade loop), Qobuz quality badges.
- **Why it fits:** tg-fetcher pulls FLACs from Telegram bots, where transcoded uploads are common; today nothing
  tells a user the "lossless" song is not. It's pure server work on files already in staging, and it makes
  `rank.py` smarter (penalise uploaders/bots whose files fail). Add `rsgain` at the same step so every fetched
  file arrives with ReplayGain tags (the app already honours them).
- **Effort / work:** S–M. Server (ffmpeg + numpy FFT on ~30 s of audio, a `quality` column in `fetch.db`,
  retry job) + tiny App badge.
- **Licence:** write our own (≈100 lines); Spek is GPL-3.0, rsgain is BSD-2 and can be called as a tool.

### ★ 3. Swipe to fetch: 30-second previews of songs you don't own
- **What:** A vertical feed of 30 s previews for songs that are *not* in the library: trending charts, new
  releases from item 1, "more from this film", friends' likes. Swipe up for the next one, tap ♥ to fetch.
- **From:** Spotify's discovery feed, YouTube Music Samples; previews from Deezer's `preview` field and iTunes'
  `previewUrl`.
- **Why it fits:** today a user must fetch a song to hear it, which costs Telegram downloads and fills the library
  with misses. Previews make the fetcher a discovery tool and give the recommender explicit yes/no signals before
  a download. Works naturally on phone; on TV it's a lean-back "next" button; on the web app it's a good landing
  page.
- **Effort / work:** M. Server (preview resolver + cache, feed endpoint mixing sources) + App (feed screen,
  audio player for previews that doesn't touch the main queue).
- **Licence:** API terms only (Deezer/Apple previews are meant for exactly this; don't store them long-term).

### ★ 4. Film and credits: browse by film, music director, lyricist and singer
- **What:** Treat Tamil film music the way Apple Music Classical treats composers and works: a *Film* page
  (year, director, music director, all songs, which you own), and credit pages for lyricists (Vairamuthu,
  Na. Muthukumar), singers and music directors, with "everything they did" (Tidal credits). Search understands
  "Rahman 1990s Vairamuthu".
- **From:** Tidal / Spotify credits, Apple Music Classical, Qobuz booklets; Tamil metadata as used by
  [BlackHole](https://github.com/Sangwan5688/BlackHole) via JioSaavn, plus Wikipedia/Wikidata soundtrack tables.
- **Why it fits:** for a Tamil-heavy library, *artist* is the wrong unit: the singer, the composer and the film are
  three different axes and people ask by all three. `catalog.db` already holds per-song language and features, so
  this is an enrichment column set plus new browse pages. It also unlocks film-aware features (anniversary
  shelves, "complete this soundtrack", item 10).
- **Effort / work:** L overall; M for the first slice (enrich catalog with film/year/music director/lyricist,
  one Film page and one credit page). Server (catalog pipeline enricher) + App/Web (pages).
- **Licence:** JioSaavn's API is unofficial (terms risk; cache, don't hammer); Wikidata is CC0 and the safest
  base.

### ★ 5. Offline Mixtape: a rotating set always downloaded
- **What:** Pick a size (e.g. 100 songs or 2 GB). Each night on Wi-Fi the phone swaps in a fresh set chosen by
  the shuffle server (favourites + recent + a few discoveries) and drops what you've skipped. TV/Windows don't
  need it; Android does.
- **From:** YouTube Music Offline Mixtape, Symfonium's auto-cache, AntennaPod's auto-download rules with a storage
  cap.
- **Why it fits:** NaviVibe has manual downloads and a strong recommender but no "it's just there when I lose
  signal" mode, which matters on Indian mobile networks and travel. The server already knows what to pick; the
  app already knows how to download.
- **Effort / work:** S–M. Server (`/mixtape` endpoint reusing Weekly/Flow scoring) + App (WorkManager-style
  nightly job, storage cap, a Library row).
- **Licence:** none needed (Finamp's download code is MPL-2.0 if a file is worth borrowing).

### 6. Speakers: play to Chromecast, Sonos, AirPlay, DLNA and multi-room groups
- **What:** In the existing devices sheet, list speakers next to NaviVibe devices, including grouped rooms.
- **From:** [Music Assistant](https://music-assistant.io) (has a Subsonic provider, so it reads Navidrome
  directly), [Snapcast](https://github.com/badaix/snapcast) for sync, Symfonium/DSub casting, Sonos groups.
- **Why it fits:** rather than writing four cast protocols in Flutter, run Music Assistant beside Navidrome and
  have the shuffle server (or app) drive it over its websocket API. Queues from Flow/Smart Shuffle become speaker
  queues.
- **Effort / work:** M. Server (Music Assistant container + a thin bridge) + App (speaker rows in
  `devices_sheet.dart`).
- **Licence:** Music Assistant Apache-2.0, Snapcast GPL-3.0 (run as services, no linking).

### 7. Bring your history: import Spotify, Last.fm and YouTube Music listens
- **What:** Upload Spotify's *extended streaming history* zip, a Last.fm username, or a Google Takeout file; the
  server matches tracks to the library and back-fills listening logs (marked imported).
- **From:** ListenBrainz importers, Spotify's privacy export.
- **Why it fits:** Smart Shuffle and Replay are cold for new users; most users have years of Spotify history.
  Unmatched tracks become a ready-made fetch list (feeds item 1/3).
- **Effort / work:** M. Server (parsers, matcher reuse from `library.py`, import flag) + App/Web (upload screen).
- **Licence:** own code.

### 8. Sync lyrics yourself and give them back
- **What:** When a song has plain or no lyrics, a tap-along editor (tap on each line as it's sung, nudge ±0.1 s)
  produces LRC; publish it to LRCLIB so the next person gets it.
- **From:** Musicolet's lyrics editor, [LRCLIB publish API](https://lrclib.net/docs) (proof-of-work challenge,
  no account).
- **Why it fits:** synced Tamil lyrics are scarce; the app already reads LRCLIB and has the big synced view,
  translate and pronounce. Store locally in `lyrics.db` first.
- **Effort / work:** M. App (editor; easiest on Windows/phone, not TV) + Server (store, publish).
- **Licence:** LRCLIB data is public domain-style; own code.

### 9. Turn on ListenBrainz / Last.fm forwarding and use what comes back
- **What:** Navidrome can forward scrobbles to Last.fm and ListenBrainz per user. Expose linking in Settings
  and pull back LB "Created for you" playlists and similar-artist data as Discover seeds.
- **From:** [Navidrome scrobbling](https://www.navidrome.org/docs/usage/), ListenBrainz, Picard MBIDs.
- **Why it fits:** almost free, gives users a portable history outside the box. Caveat: LB matching needs MBIDs
  and Tamil MusicBrainz coverage is thin, so treat its recommendations as a bonus, not a core source.
- **Effort / work:** S. Server config + App settings link.

### 10. Complete this soundtrack
- **What:** When you own 3 of 6 songs from a film album, the album page shows the missing 3 with one *Fetch the
  rest* button; a Library view lists incomplete albums.
- **From:** [beets `missing`](https://beets.readthedocs.io/en/stable/plugins/missing.html), Lidarr "wanted".
- **Why it fits:** tg-fetcher fetches song by song, so libraries are full of partial soundtracks. Track lists from
  Deezer/iTunes album lookups.
- **Effort / work:** S–M. Server (album track-list lookup + diff) + App (row on album page).

### 11. DJ modes on any queue, and Time Travel radio
- **What:** Toggles that reshape whatever is playing: *Twofer* (two by the same artist), *Stretch* (drift
  further from the seed), *Contempo* (only recent years), *Freeze* (only older), and *Time Travel*: start in a
  year and move forward a year every few songs (1990 → 2025 Tamil cinema).
- **From:** Plexamp DJs and Time Travel Radio.
- **Why it fits:** a cheap layer on the existing `/next` queue builder; years come from tags/catalog, and Tamil
  film eras are a strong way people think about music.
- **Effort / work:** S–M. Server (constraints in the queue builder) + App (mode chips in the queue pane).

### 12. Trim silent intros and outros
- **What:** Store each song's leading/trailing silence (and long dialogue-free gaps at the end) and skip them, so
  crossfade starts on music.
- **From:** InnerTune/Metrolist "skip silence", foobar2000 skip-silence DSP, Pocket Casts trim silence.
- **Why it fits:** fetched film rips often have seconds of silence or dead air; crossfade already exists and gets
  better with real start/end points. Server-computed offsets work on all three platforms (`just_audio`'s
  Android-only skip-silence doesn't).
- **Effort / work:** S. Server (ffmpeg `silencedetect` in the catalog pipeline) + App (apply clip offsets).

### 13. Upload from the browser
- **What:** On subimusic.me (and Windows), drag in files or a folder; the server fingerprints, de-duplicates,
  tags and drops them into the library the same way tg-fetcher imports do.
- **From:** Koel web upload, Funkwhale uploads, Doppler Wi-Fi transfer.
- **Why it fits:** songs that aren't on the Telegram bot (CD rips, old collections) have no way in today except
  server shell access. Reuse `importer.py`.
- **Effort / work:** M. Server (upload endpoint behind `fetch_access`, size caps, Cloudflare's 100 MB body limit
  means chunked upload) + Web/Windows (drop zone).
- **Licence:** Koel is MIT if any web code is borrowed.

### 14. More than one queue
- **What:** Keep several named queues (e.g. *Smart Shuffle*, *My manual queue*, *Jam*) and swap between them
  without losing position; starting a mix no longer wipes what you built.
- **From:** Musicolet (up to 20 queues).
- **Why it fits:** NaviVibe generates many queues (Flow, Smart Shuffle, Weekly, Discover, Jam); losing a
  hand-made queue to a tap is a common annoyance. Session sync should carry the active queue id.
- **Effort / work:** M. App (queue model + pane switcher) + small Server (session sync payload).

### 15. A Home you arrange, built from smart rules
- **What:** Pin any smart playlist rule as a Home shelf ("Unplayed 90s Rahman", "Added this week"), reorder or
  hide built-in shelves.
- **From:** Marvis Pro's configurable Home.
- **Why it fits:** the rule engine (`smart_evaluator.dart`) already exists; this just lets it feed Home. Fits the
  Apple-style canon (rows, no cards).
- **Effort / work:** S–M. App only.

### 16. Internet radio, including Tamil FM streams
- **What:** A Radio section using Navidrome's internet radio stations (admin-managed), with metadata
  (ICY now-playing) and a "fetch this song" action when the stream names one.
- **From:** Navidrome radio, Feishin, Tempo, DSub.
- **Why it fits:** Tamil FM/web stations are a daily habit; the ICY title → online search link ties radio into
  the fetcher.
- **Effort / work:** S. App (Subsonic `getInternetRadioStations`) + Server admin list.

### 17. Join a Jam without an account, by QR
- **What:** The host shows a QR; guests open subimusic.me, add songs and vote, without a Navidrome login (a
  scoped, expiring guest token tied to that Jam).
- **From:** Spotify Jam guests via QR, Ampache Democratic play.
- **Why it fits:** Jam exists but needs every participant to have an account; parties don't. Voting reorders the
  shared queue.
- **Effort / work:** M. Server (guest tokens in `jam.py`, rate limits) + Web (guest page). Security review
  needed: guests must never reach streaming of the whole library or `/fetch`.

### 18. Karaoke for any song
- **What:** A "vocals" slider on Now Playing (Apple Music Sing), backed by a server-side stem split cached per
  song on first request.
- **From:** Apple Music Sing; [Demucs](https://github.com/facebookresearch/demucs) for separation.
- **Why it fits:** karaoke is big in Tamil households (TV especially); the *karaoke* fetch kind only works when
  the bot has a karaoke version. CPU Demucs takes minutes per song, so make it on-demand + cached, or nightly for
  favourites.
- **Effort / work:** L. Server (worker, storage for stems) + App (dual-stream mixing or pre-mixed stream).
- **Licence:** Demucs MIT (models included); repo archived, forks maintained.

### 19. Bluetooth and output profiles
- **What:** Auto-resume when headphones/car connect; remember EQ, ReplayGain mode and crossfade per output.
- **From:** Poweramp, Symfonium.
- **Why it fits:** small Android-only polish on top of the existing tuning tiles.
- **Effort / work:** S–M. App (Android).

### 20. Friend libraries (federation)
- **What:** Follow a friend's NaviVibe server and stream songs you don't own from it, with their permission.
- **From:** Funkwhale federation.
- **Why it fits:** the social layer already exists between users of one server; this extends it between servers.
  Big legal and security surface, so it's last.
- **Effort / work:** L. Server (server-to-server auth, proxy) + App.
- **Licence:** Funkwhale is AGPL-3.0 (ideas only).

### Honourable mentions (not ranked)
- **Bookmarks for long tracks** (concerts, Ilaiyaraaja medleys): Subsonic `createBookmark`, as DSub/Ultrasonic do.
  S, App.
- **DJ voice between songs** (Spotify DJ): LLM-written Tamil/English trivia + TTS from the credits in item 4. L;
  only after item 4 exists.
- **Video song on TV** (Koel's YouTube panel): Tamil songs are film videos; an embed on TV would be loved, but
  YouTube ToS and the opaque, no-distraction canon argue against it.

### Considered and dropped
MilkDrop/visualizers (off-canon; the UI report covers analysis-driven visuals), Spotify Canvas, podcasts (not
what this library is for), hum-to-search (recognition already covers the common case; humming models are
heavy), Funkwhale-style channels.

---

## 3. Recommendation

Build **1 → 2 → 10** as one fetcher-side theme (*the library completes and cleans itself*), then **3** on top of
it (previews feed the same follows and wants), and **5** in parallel as an app-side win. **4** is the biggest
differentiator for a Tamil library; start with its first slice (catalog enrichment + Film page) once 1 gives a
reason to fetch release metadata anyway.

Cross-cutting rules: every new fetch path goes through `fetch_access` and the HMAC bridge (never let the app or
web talk to tg-fetcher directly); auto-fetching needs per-user daily caps so a follow can't drain the Telegram
account; third-party APIs (Deezer, iTunes, JioSaavn) are cached server-side and called from the server only, so
user IPs and tokens never leave the box.
