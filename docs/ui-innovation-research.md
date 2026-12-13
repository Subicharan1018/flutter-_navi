# UI innovation research: what to build next

Research only (14 Nov 2026). Nothing here is implemented. It is meant for choosing the next UI work.
Every idea has been checked against `PRODUCT.md` and `DESIGN.md`. The rules it keeps to are: Apple Music played straight, a monochrome white accent, a black ground with album tint, opaque chrome, no cards, no glows or gradient text, honest data, reduced motion honoured, and each platform on its own rules.

---

## 1. What NaviVibe already has (so we don't re-propose it)

| Area | What exists | Where |
|---|---|---|
| Now Playing field | A GPU shader that flows the cover's own pixels at about 1/6 resolution, capped at 30fps, with a `uEnergy` uniform (the light follows play and pause). | `shaders/artwork_field.frag`, `lib/player/artwork_field.dart` |
| Lyrics | Apple-style big, left-aligned synced lines, with Translate and Pronounce switches and breathing dots for intros. | `lib/player/lyrics_pane.dart` |
| Generated art | Eight procedural cover motifs (spiral, lens grid, topo rings, orbits, circular spectrum…). | `lib/widgets/art/cover_motifs.dart`, `generated_cover.dart` |
| Mascot | Microduck: a hand-built mesh rig. It dances to the cached BPM (half or double time), sleeps from midnight to 05:00, hops, waves, looks and bows, has skins, a chat and empty states. | `lib/widgets/mascot/` |
| Smart listening | Flow with moods and blend, Smart Shuffle with describe-a-mix intents, Weekly Mix, Discover, Trending charts, Taste and never-recommend. | `lib/features/flow`, `ai_shuffle`, `weekly_mix`, `discover`, `trending`, `taste` |
| Social | Jam (roles, sync, hints, reactions), Collab playlists, Blend, Recap, friend activity, share cards. | `lib/features/social` |
| Look-back | Replay, Month story pager, Stats (Fitness-style charts, year grid). | `lib/screens/replay`, `lib/features/month`, `lib/screens/stats` |
| Desktop | Top bar, library rail, song table, Now Playing panel, player bar, SMTC media controls, mini-player. | `lib/widgets/shell/desktop/` |
| Server data | The nightly `catalog.db` holds language, mood and audio features per song; the shuffle server holds listening history; the BPM cache is on the app. | `docs/backend/ARCHITECTURE.md` |

**Audio stack fact that shapes every visual idea below.** Playback is `just_audio` (Android) and `just_audio_media_kit` (Windows/Linux). Neither gives the app a PCM or FFT tap. Android's `Visualizer` API needs `RECORD_AUDIO`, and it goes silent under offload or tunnel playback; projectM documents this exact failure. So **live on-device FFT is the wrong path**: it would mean a permission, broken output on many phones, battery drain, and no TV or Windows parity. The idea that unlocks most of this report is the opposite: **analyse each song once on the server and play the analysis back in sync with the position stream** (idea 1).

---

## 2. State of the art, briefly

- **Apple Music (iOS 26):** AutoMix, beat-matched AI transitions that are on by default (extended to AirPlay in 26.1). Lyrics translation and pronunciation. Animated full-screen lock-screen art. Sing on tvOS turns the iPhone into a microphone for Apple TV. Music Haptics (iOS 18) lets you feel a song through the Taptic Engine as taps, textures and vibrations. Later 26.x releases added offline lyrics and a beta Playlist Playground. *NaviVibe already matches translation and pronunciation; it has no transitions, haptics or animated art.*
- **Spotify (2025–26):** DJ voice and text requests in more languages. User-made **mix transitions** (volume, EQ and effect curves between tracks) launched on mobile in 2025 and reached desktop in May 2026. Request to Jam from Messages. Prompted Playlists. **About the Song** story cards and **SongDNA** are in beta. *The trend is toward explaining and shaping the music itself, not just listing it.*
- **YouTube Music:** Ask Music conversational radio and an AI Playlist generator by text or voice (Feb 2026), plus AI artwork themes for playlists. **Amazon Music:** AI "Weekly Vibe" playlists. **Tidal:** I found nothing notable for 2026.
- **Plexamp:** the model for what a self-hosted player can do. *Sonic Analysis* builds an embedding of the library, which drives **Sonic Adventure** (pick two songs and it builds a path between them) and Sweet Fades. Sweet Fades analyses the end of one track and the start of the next instead of using a fixed crossfade. This is the closest peer to NaviVibe's server, and NaviVibe's catalog already holds the features to go further.
- **Poweramp / projectM:** MilkDrop presets and skinnable seekbars. These are powerful but look like the 2000s, and they sit outside NaviVibe's calm, exact canon.
- **Research and indie:** maps of music libraries are an active idea. A UPF/SMC 2022 user study found an embedding map of a personal collection to be "a good alternative" to metadata browsing. *Audio Atlas* uses CLAP embeddings, so you can search the map by text. *Toposonico* (HN, May 2026) is a navigable map of 17M tracks. A known caveat: UMAP distorts global distances, so only local neighbourhoods can be trusted.
- **Platforms:**
  - **Android 16:** Material 3 Expressive and *Live Updates* with `Notification.ProgressStyle` (segments, points, a tracker icon). Media notifications are excluded and stay on MediaStyle, but **download/fetch queues fit ProgressStyle exactly**. Predictive back is available.
  - **Windows 11:** third-party Widgets Board widgets use Adaptive Card templates through a native widget provider. A Flutter app would need a native C#/C++ bridge. Mica is ruled out by the opaque canon.
  - **Flutter:** fragment shaders run on both Impeller and Skia, and `ImageFilter.shader` is Impeller-only. Uniforms are set per frame with `setFloat`, which is cheap. `audio_flux` exists but needs `flutter_soloud` playback, so it is not usable with our player.

---

## 3. Ranked shortlist

Effort: **S** ≈ one session, **M** ≈ 2–4 sessions, **L** ≈ a multi-session project.
Surfaces: **P** = Android phone, **TV** = Android TV, **W** = Windows.

### ★ 1. Song Score: every song carries its own shape (the foundation)
**What the user sees.** Nothing new at first. Then the whole app starts to know the song:
- The Now Playing field **breathes on the beat**: a small lift of the existing light on each downbeat.
- The field **opens at the chorus and cools at the bridge**.
- The scrubber becomes the **song's silhouette** (a loudness envelope) with faint chorus ticks.
- The duck dances to the real beat grid, and it **freezes for a breakdown and launches at the drop**.
- Lyrics show the breathing dots for any instrumental gap, not just the intro.

**What the user does.**
- **Hold the scrubber** to snap to the next chorus.
- **Double-tap the cover** to skip a long intro (a Tamil film song's 40-second prelude), with an optional "always skip intros" setting.

**Why it's new.** Every commercial app that reacts to audio either fakes it (random pulses) or needs a mic or FFT. NaviVibe owns the server, so it can be **honest and free on the device**: the analysis is real, computed once, and costs nothing to play back. It is also the data layer for ideas 2, 3, 5, 9, 10 and 12.

**Surfaces.** P, TV and W, all identical, because the score is just data.

**Flutter technique.**
- Add three uniforms to `artwork_field.frag`: `uPulse` (beat envelope, 0..1), `uSection` (a 0..1 intensity per section) and `uLift`. Evaluate them from `position` with an `AnimationController`-free ticker that is already in the field.
- Draw the silhouette scrubber with `CustomPainter` from a cached `Path`, repainting only the played/unplayed split.
- Microduck: replace `danceTempo` with a beat-grid lookup.

**Server/data.** A nightly `catalog.db` job:
- `librosa.beat.beat_track` and `onset_strength` give the beat times.
- RMS at 10 Hz gives the envelope, quantised to a byte.
- `librosa.segment` / `msaf` structural segmentation plus a chorus heuristic (repetition plus loudness) gives the sections.
- Optionally, intro and outro boundaries.

Endpoint: `GET /score/<songId>`, about 4–12 KB of gzipped JSON. The app caches it in the local DB next to the BPM cache.

On cost: librosa takes roughly 2–6 s per song on CPU. That is a one-time backfill, then incremental. This is my estimate; measure it on the server.

**Effort.** M (server M; each app consumer S).

**Risks and notes.**
- The pulse must stay **subtle**: a few percent of light, never a flash. A beat-strobing field breaks "calm and exact" and is an accessibility hazard. Under reduced motion it is off.
- Sections are a heuristic and will sometimes be wrong. Label them only as ticks, never with named words like "Chorus", unless confidence is high ("Honest").
- Battery: the cost is only a few extra uniforms on a shader that already runs.

### ★ 2. Mood Atlas: your library as a place, and a path you draw through it
**What the user sees.** A dark map. Every song is a point, tinted with its album's hue-guarded colour. Similar songs cluster into regions, and the regions are named from the mood tags the server already has ("late-night melody", "kuthu", "acoustic"). The playing song glows as a white point. Friends' recent listens show as faint rings.

**What the user does.**
- Pinch and pan the map.
- Tap a cluster to preview it.
- **Draw a line with a finger** from one region to another: NaviVibe plays a journey that walks that line, one song at a time.
- Or **pick two songs** and get the bridge between them (Plexamp's Sonic Adventure, made visual and steerable).
- On Windows, lasso a region to make a playlist.

**Why it's new.** Library maps exist in research and on the web, but no mainstream mobile player ships one for a *personal* library. Drawing your route is a gesture nobody else has. It turns Flow from a mode into a place.

**Surfaces.**
- W is the best surface, with a big canvas, hover previews and lasso.
- P works with gestures.
- TV uses a d-pad that jumps cluster to cluster, with a "fly" camera. No free cursor.

**Flutter technique.**
- One `CustomPainter` with `drawRawPoints` / `drawVertices` for 5–30k points in a single draw call.
- A quadtree for hit tests.
- `InteractiveViewer`-style transforms on the phone. The Windows shell uses a wheel zoom instead, with no physics.
- Region labels as a level-of-detail overlay.
- Optionally, a fragment shader for a soft density field under the points.

**Server/data.**
- Per-song embeddings: the existing audio features as a baseline. CLAP (LAION-CLAP) is better and also allows **text search on the map** ("rainy violin").
- UMAP to 2D, done nightly. The positions are stable if UMAP is seeded with the previous layout.
- `GET /atlas` returns compact Float16 positions.
- The path endpoint returns the k nearest songs sampled along the polyline in embedding space, not in 2D, because UMAP distorts global distance. Its output goes into the existing Flow queue.

**Effort.** L (server M, app M–L).

**Risks.**
- UMAP's global distortion: trust only the local neighbourhoods. The path is computed in high-dimensional space, which avoids the problem.
- Large libraries on low-end phones need LOD and one draw call. Never use one widget per point.
- CLAP inference for a big library is slow on CPU. Start with the existing features.

### ★ 3. Moments: reactions pinned to a second of a song
**What the user sees.** On the scrubber (the silhouette from idea 1), small marks show **where you and your friends loved this song**: "Priya ♥ 2:41". When playback reaches a moment, a tiny avatar chip rises beside the time label for two seconds, then sinks. In Jam, a reaction appears on everyone's scrubber **at that second** and stays there. Replay gets "your favourite 15 seconds of the year". Share cards start the clip at your moment.

**What the user does.** Long-press the scrubber, or tap ♥ while listening, to drop a moment. In Jam, reactions are already moments.

**Why it's new.** SoundCloud has public timed comments. Nothing does **private, friends-only, asynchronous** moments that travel with the song across your social graph. It makes Jam's social layer last after the session ends. The data is honest: real taps by real friends.

**Surfaces.** P (the scrubber, and a mini-player flash), W (marks on the player-bar seek bar with hover names), TV (a moment toast in the corner).

**Flutter technique.** Moment marks are drawn into the scrubber's `CustomPainter`. The rising chip uses `AnimatedSlide` and opacity, with Microduck's heart pose for your own moments.

**Server/data.** One `moments` table (user, song, ms, kind) in `social_db`, shared by friendship ACLs. The existing Jam reaction path writes there. Replay aggregates it.

**Effort.** M.

**Risks.** Clutter on popular songs: cap the visible marks and cluster them. Privacy: you choose who sees your moments, with friends-only as the default.

### 4. Duet lyrics: Tamil film duets, sung as a conversation
**What the user sees.** For duets, the lines alternate **leading and trailing**: the male voice left-aligned and the female voice right-aligned, with the chorus centred, like a chat. Lines are word-synced, so the active word fills white left to right. Background vocals are a smaller indented line, and pronunciation sits under the Tamil script when it is on.

**Why it's new.** Apple's lyrics distinguish background vocals, but nobody lays out *who sings what*. For this audience (Tamil film music, where the duet is the default form), that is a real, felt difference.

**Surfaces.** P, TV (huge, two columns), W (Now Playing panel).

**Technique.**
- Word timing: from enhanced LRC when present. Otherwise the server runs WhisperX forced alignment on the vocals stem.
- Singer split: Demucs vocals, then pitch-register clustering (f0 median per line), with manual correction in the lyrics editor.
- Rendering: `ShaderMask` or a clipped `TextPainter` for the per-word wipe. Never animate the font size (the existing rule).

**Server.** Demucs plus WhisperX are GPU-hungry, so run them in a nightly batch for the most-played songs only.

**Effort.** L.

**Risks.** Wrong singer assignment is worse than none. Show the split only above a confidence threshold, otherwise fall back to today's layout.

### 5. Draw the next hour: an energy curve for Flow
**What the user sees.** In Flow's mood sheet, a strip with a line you drag: *start calm, peak at 30 minutes, land soft*. The curve stays visible as a thin line over the Flow pill's progress. The queue keeps the shape even when you skip.

**Why.** Spotify lets you shape transitions *between* two songs. This shapes the *arc of a session*: a DJ set you sketch, which makes Flow tactile.

**Surfaces.** P, W. On TV, three presets (Wind down, Build, Steady) instead of drawing.

**Technique.** A `CustomPainter` with a draggable spline (five control points). Haptic ticks on the phone as you cross energy bands.

**Server.** Flow already picks by mood. Add a target-energy-per-slot constraint using the catalog's energy feature (or RMS and tempo from idea 1).

**Effort.** S–M.

**Risks.** Few. The energy feature quality decides whether it feels right.

### 6. Seamless transitions with a visible seam (NaviVibe's answer to AutoMix and Sweet Fades)
**What the user sees.** Between two songs, the cover deck slides *during* the overlap, not after it, and the two silhouettes overlap on the scrubber so you can *see* the blend. On Windows, the queue shows a small join icon between rows: a fade, a beat-matched mix, or gapless.

**Why.** AutoMix is invisible. Showing the seam, honestly, is the NaviVibe twist.

**Surfaces.** P, W, TV.

**Technique.**
- just_audio has no native crossfade. Use two players with volume ramps. This exists in the community but is fiddly with `audio_service`.
- media_kit (Windows) can do the same with two `Player`s.
- The visual part is cheap.

**Server.** Mix points come from idea 1: the outro start and the next song's intro, with beat alignment only when the BPMs are within ±6%.

**Effort.** M–L. Playback is the hard part.

**Risks.**
- Gapless albums must never crossfade (album mode stays gapless).
- Two decoders cost memory and battery on low-end phones, so make it opt-in.

### 7. Microduck as your Jam avatar
**What the user sees.** In a Jam room, every participant is a duck in their own skin, standing on a shared floor under the cover. All the ducks dance on the **same beat grid**, because Jam sync shares the position. Reactions burst from the duck that sent them. A host's duck wears the headphones. Someone who left sits down and fades out.

**What the user does.** Tap a friend's duck to see what they added. Drag a song onto your duck to queue it.

**Why.** Jam presence today is avatars and lists everywhere (Spotify included). A synchronised dancing crowd is memorable, a little joyful, and **uses an asset nobody else has**.

**Surfaces.** P (the Jam room), W (the Jam page and Now Playing panel), TV (big floor, the room on screen as a party view).

**Technique.**
- The existing `microduck_rig` / `microduck_painter`, many instances drawn in one `CustomPainter` pass (one shared `Ticker`, with each duck's pose offset by a seed).
- Cap it at about 8 ducks and show "+5" beyond that.

**Server.** Skins already exist per user. Add the skin to the Jam participant payload.

**Effort.** M.

**Risks.**
- Per-frame cost of several meshes on low-end phones: drop to 30fps and simpler poses beyond 4 ducks.
- Keep it out of non-social screens so the mascot doesn't become noise.

### 8. TV Room mode: the living room as a screen
**What the user sees.** After 30 seconds idle on the TV Now Playing, the chrome fades. What remains is the full-screen living artwork (idea 1 makes it breathe), huge lyrics in the lower third, and the next song's cover softly at the edge 20 seconds before the change. **Up/Down** cycles Lyrics, Field only, and Info (credits, format, who in the Jam added it). On a pause, the field dims, and on the user's paired phone, the lyrics follow along.

**Why.** TV apps treat Now Playing as a remote-control screen. This treats it as a **room light**. Apple's Sing goes in the karaoke direction; this goes ambient, which suits evening listening.

**Surfaces.** TV only. W gets a similar "Full screen" mode from the player bar.

**Technique.** The same shader at TV resolution (keep the 1/6 render scale). An `AnimatedOpacity` chrome. Remote focus traps.

**Server.** None beyond idea 1.

**Effort.** S–M.

**Risks.** Burn-in on OLED TVs: drift the lyrics' position slowly, and dim fully after an hour without input.

### 9. Feel it: optional beat haptics on the phone
**What the user sees and feels.** With headphones on, an opt-in setting makes the phone tap lightly on downbeats and give a longer texture at the drop. A small glyph under the scrubber (as in Apple Music Haptics) shows it is on.

**Why.** Apple shipped Music Haptics as an accessibility feature for deaf and hard-of-hearing listeners. It is Apple-only and catalogue-only. NaviVibe can offer it for **your own files**, on Android.

**Surfaces.** P only.

**Technique.** `HapticFeedback` is too coarse. Use a small platform channel to `VibratorManager` with `VibrationEffect.Composition` (PRIMITIVE_TICK / THUD, API 30+), scheduled from the score's beat grid with a look-ahead of 50 ms.

**Server.** Idea 1.

**Effort.** S, once idea 1 exists.

**Risks.**
- Battery: vibration motors cost real power. Limit it to downbeats or bars, never every onset.
- Many cheap phones have poor actuators. Hide the setting when `areAllPrimitivesSupported` is false.

### 10. A river of your years (Replay as a timeline you can scrub)
**What the user sees.** In Stats or Replay, a horizontal river where time flows left to right. Its width is the hours listened. Its colour is the hue-guarded tint of what you played, laid down as solid segments, not gradients. Bends are labelled with your era's top artist ("Anirudh summer 2025"). Drag to scrub: the cover stack above shows that week. Tap to play "that week again".

**Why.** Wrapped and Replay are slideshows. This is **one continuous object you can explore**, Fitness-like, on the page with no cards.

**Surfaces.** P (vertical river), W (wide, the best surface), TV (left/right scrubbing).

**Technique.** A `CustomPainter` `Path` with per-week segments, plus a cached `Picture` for the static river. Only the playhead repaints.

**Server.** The listening history already exists in the shuffle server. Add a weekly aggregate endpoint (hours, top artist, dominant ground colour precomputed with the hue guard).

**Effort.** M.

**Risks.** The colour per week must come from the same hue guard. Sparse histories look thin, so it needs a few months of data before it appears.

### 11. Windows: a command bar that understands intent
**What the user sees.** Ctrl+K already opens Search. Typing a sentence ("something calm in Tamil for coding", "more like what Priya added yesterday", "skip intros tonight") shows an **Intent** row above the results that previews the plan ("Flow · Calm · Tamil · 60 min"). Enter starts it. It is quiet and keyboard-first, exactly what a desktop user expects.

**Why.** Spotify and YouTube Music put AI prompts behind a button on the phone. On desktop, the command palette is the native place for them. The shuffle server already has `intent_response` and `describe_mix_field`.

**Surfaces.** W (and Linux). The phone keeps its describe-a-mix field.

**Technique.** An extra provider row in the existing search page, debounced at 350 ms, with an intent call only when the query looks like a sentence (more than three words or a known mood word).

**Server.** The existing intent endpoint. Map the results to Flow, Smart Shuffle or Moments filters.

**Effort.** S.

**Risks.** Latency: show the normal search results first and let the intent row arrive later.

### 12. Windows: a taskbar and desktop presence
**What the user sees.**
- The **taskbar button's progress bar shows the song's progress** (`ITaskbarList3::SetProgressValue`, in the normal colour).
- Thumbnail-toolbar previous / play / next.
- An optional **Glance window**: an always-on-top 320×88 strip with the cover, the title, the silhouette scrubber and the current lyric line. It is opaque, uses the album ground, and can be dragged to a screen edge.

Later: a Widgets Board widget (an Adaptive Card with the cover, title and controls).

**Why.** Small, but Windows-native, which most Flutter apps never bother with.

**Surfaces.** W.

**Technique.**
- A small Win32 plugin through the existing `windows/runner`. The taskbar APIs are a few calls.
- The Glance window is a second `window_manager` window, or a resizable compact mode of the main window.
- The widget needs a COM widget provider (C++/WinRT) and a packaged app identity (MSIX), which is significant work.

**Server.** None.

**Effort.** S (taskbar), M (Glance), L (Widgets Board).

**Risks.** The Widgets Board needs MSIX packaging. Check how that fits the current installer and the `updates` (bspatch) pipeline before committing.

### 13. Android: fetch and download as a Live Update
**What the user sees.** When songs are fetched online or downloaded, a single **segmented progress notification** shows one segment per song. Finished segments are white, a failed one is a point marker, and the tracker icon is the Microduck. It is promoted as a Live Update on Android 16. Media playback keeps its MediaStyle notification, as Android requires.

**Why.** It turns a pile of per-file notifications into one honest, glanceable object, and it uses the newest platform surface correctly.

**Surfaces.** P (Android 16+, with fallback to the current notification).

**Technique.** A platform channel to `Notification.ProgressStyle`, fed from the fetch queue providers.

**Server.** None (the fetch queue already exists).

**Effort.** S–M.

**Risks.** Promotion rules for Live Updates are strict (it must be user-initiated and time-bound), so check the developer docs against the shipping Android 16 behaviour.

### 14. Predictive back that lands in the mini player
**What the user sees.** During Android's predictive back gesture on Now Playing, the cover **shrinks along the real path to the mini player's thumbnail**, following the finger. The field dims as the gesture progresses. Release completes the flight; cancel springs back. On collection pages, the edge-to-edge art shrinks back toward the tile you came from.

**Why.** Most apps get the generic scale-down. A shared-element predictive back is the Apple-grade finish the canon asks for.

**Surfaces.** P.

**Technique.** `PredictiveBackEvent` progress through `PopScope` / `onPopInvokedWithResult`, plus the back-gesture progress stream that Flutter's predictive-back route transitions expose. Drive the existing cover `Hero`-like flight manually.

**Server.** None.

**Effort.** S–M.

**Risks.** The API surface in Flutter's stable channel has changed between versions. Verify it against the pinned Flutter version.

### 15. The colour of today
**What the user sees.** Under Home's large title, a 4px strip of solid segments: the guarded ground colour of every song played today, in order, each as wide as its play time. Tap it to see today's songs. At midnight it rolls into Replay as one row of the year's "colour calendar".

**Why.** It is the brand line "Alive: the app takes its colour from whatever is playing" made into a personal artefact. It is tiny, quiet and personal.

**Surfaces.** P, W (the top of Home), TV (Home header).

**Technique.** A `CustomPainter` of rects, with grounds already computed per song by the isolate palette.

**Server.** None. It is local history.

**Effort.** S.

**Risks.** Keep it solid segments, so it never becomes a gradient bar. It must read as data, not decoration.

---

## 4. Recommendation: build these three first

1. **Song Score (idea 1).** It is the foundation. One server job unlocks the breathing field, the silhouette scrubber, skip-intro and jump-to-chorus, a real-beat duck, haptics (9), transitions (6), Moments' scrubber (3) and the Room mode's life (8). It is cross-platform and costs no battery or permission, which is the honest version of audio-reactive. The first visible win is the breathing field plus the silhouette scrubber.
2. **Moments (idea 3).** It is the most *social* new idea, fits Jam with almost no new UI, gives Replay a new highlight, and builds on idea 1's scrubber. The server change is a single table.
3. **Mood Atlas with a drawn path (idea 2).** It is the headline "nobody else has this" feature, especially on Windows. Start with the existing audio features and UMAP, and add CLAP text search as phase 2.

Strong next tier: **Duet lyrics (4)** for the Tamil audience, **Draw the next hour (5)** as a cheap Flow upgrade, and **Microduck Jam avatars (7)** for delight.

Suggested order: idea 1 (server job, then field and scrubber) → idea 3 → idea 15 (one session, a quick win) → idea 2 phase 1 → ideas 5 and 9 as small add-ons.

---

## 5. Cross-cutting guardrails

- **No glows, flashes or strobing.** Audio-reactive means light *breathing*, a few percent at most. Reduced motion turns every reactive effect off and leaves the static field.
- **Honest data.** Show section names, singer splits and transitions only when the analysis is confident. Otherwise show a plain mark or nothing.
- **Hue guard everywhere.** The atlas points, river segments, the colour strip and duck skins all go through the same guard, so there is never purple or pink.
- **One draw call per dense view.** The atlas, the river and the Jam ducks are each a single `CustomPainter` pass, with no widget per item.
- **Platform rules.** Gestures (drawing a path, long-press moments, predictive back) are phone-only. Windows gets hover, lasso, the keyboard and tooltips. TV gets d-pad focus jumps and presets. Never stretch one platform's layout onto another.

---

## Sources

- Apple Music iOS 26 (AutoMix, translation and pronunciation, animated art, Sing): [9to5Mac – everything new](https://9to5mac.com/2025/09/24/heres-everything-new-for-apple-music-in-ios-26/), [9to5Mac – AutoMix](https://9to5mac.com/2025/06/16/automix-apple-music-ios-26/), [TechRadar – WWDC](https://www.techradar.com/audio/apple-music/apple-music-is-getting-automix-and-music-pins-plus-lyrics-translation-pronunciation-and-your-iphone-can-become-a-mic-in-sing-on-tvos), [iThinkDiff – lock screen art](https://www.ithinkdiff.com/apple-music-ios-26-lock-screen-pinned-content/)
- Music Haptics: [Engadget](https://www.engadget.com/mobile/smartphones/apple-music-brings-its-audio-haptics-feature-to-all-users-as-part-of-ios-18-184753345.html), [Cult of Mac](https://www.cultofmac.com/how-to/music-haptics), [heise](https://heise.de/-10386127)
- Spotify: [25 features of 2025](https://newsroom.spotify.com/2025/12/29/year-in-features/), [TechCrunch – custom transitions](https://techcrunch.com/2025/08/19/spotifys-latest-feature-lets-you-add-your-own-transitions-to-playlists), [MBW – DJ voice requests](https://www.musicbusinessworldwide.com/spotify-expands-ai-dj-feature-with-voice-based-music-requests-for-premium-users), [pulse.bot – About the Song / SongDNA](https://www.pulse.bot/music/news/spotify-launches-three-new-features-to-deepen-listener-engagement-7e6e7f72-5c44-4302-9854-6d86b7b1c9d0/)
- YouTube Music / Amazon: [Android Authority – AI playlists](https://www.androidauthority.com/youtube-music-ai-playlists-3639489), [Chrome Unboxed – Ask Music](https://chromeunboxed.com/youtube-music-is-rolling-out-an-ai-radio-feature-called-ask-music/), [ppc.land](https://ppc.land/youtube-keeps-its-upgraded-ask-music-ai-chat-ad-free-and-subscriber-only/)
- Plexamp: [Plex forum – Sweet Fades](https://forums.plex.tv/t/sweet-fades-not-working-as-i-expected/910185/2), [Plex forum – Sonic features](https://forums.plex.tv/t/music-sonic-feature/822588.md)
- Poweramp / projectM: [Poweramp](https://powerampapp.com/), [projectM release notes (Tunnel Player limitation)](https://www.apkmirror.com/apk/sperl-heavy-industries/projectm-music-visualizer/projectm-music-visualizer-4-22-release)
- Music maps: [Tovstogan et al., UPF/SMC 2022](https://repositori.upf.edu/items/a9da39cc-b7fb-4571-9dfd-ac3a38b8973a), [Audio Atlas (arXiv 2412.00591)](https://export.arxiv.org/pdf/2412.00591), [Toposonico (HN)](https://www.hnshowcase.com/post/48035569/toposonico-a-music-recommender-you-can-navigate), [klustr](https://medium.com/@hanoi7/klustr-a-tool-for-dimensionality-reduction-and-visualization-of-large-audio-datasets-c3e958c0856c)
- Android 16: [ProAndroidDev – Live Updates](https://proandroiddev.com/live-updates-in-android-16-exploring-the-next-evolution-of-notifications-1a5cf5de2068), [Android Authority – media players excluded](https://androidauthority.com/android-16-live-updates-music-player-3573487), [9to5Google – M3 Expressive](https://9to5google.com/2025/05/13/android-16-material-3-expressive-redesign/)
- Windows widgets: [Microsoft Learn – widgets design](https://learn.microsoft.com/windows/apps/design/widgets)
- Flutter shaders: [Flutter docs – fragment shaders](https://docs.flutter.dev/ui/design/graphics/fragment-shaders), [audio_flux](https://pub.dev/packages/audio_flux)

*Not verified in this pass:* any 2026 Tidal changes; current Marvis Pro and Doppler features (no results found, so nothing is claimed about them); the exact Flutter predictive-back API in the pinned Flutter version; librosa timing on the actual server.
