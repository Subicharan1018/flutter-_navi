# Equalizer and audio quality

Audio processing controls shape loudness, equalization, transitions, playback speed, sleep fade, and bandwidth conversion.

---

## 6-band graphic equalizer

### What it does
Shapes playback across 6 fixed frequency bands (`60 Hz`, `230 Hz`, `910 Hz`, `3.6 kHz`, `14–15 kHz` curve points, `±12 dB` range) with automatic headroom attenuation (`inputGain`) to avoid digital clipping. Includes `12` built-in presets (starting on `Flat`) and custom user presets saved in `prefs_v2['equalizer_custom_presets']`.

### How to use it
- Open **Settings -> Playback -> Equalizer** (`EqualizerScreen`) or **Now Playing -> `⋯` -> Equalizer** (`EqualizerPanel`).
- On Android TV, press **Select** on the EQ curve (`EqCurve`) to enter/exit band-editing mode with D-pad arrows.

### Platforms & how it works
- **Android / Android TV:** Applies native DSP via `com.navivibe/equalizer` (`EqChannel.kt`), preferring Android `DynamicsProcessing` (API 28+) and falling back to Android's legacy `Equalizer` API.
- **Windows / Linux:** Sends `af` peaking equalizer filters directly to `libmpv` via `just_audio_media_kit`.
- **Web:** Shows `"No equalizer here"` (unsupported in browser audio output).

### Settings and defaults
- `prefs_v2['equalizer_enabled']`: `false`
- `prefs_v2['equalizer_preset']`: `'Flat'`
- `prefs_v2['equalizer_curve']`: flat (`0.0` dB across bands)

### Files
- `lib/features/equalizer/**`, `android/app/src/main/kotlin/com/navivibe/navivibe/EqChannel.kt`, `packages/just_audio_media_kit/`

---

## Volume normalisation (ReplayGain) and loudness level

### What it does
Applies track or album ReplayGain tags (with peak limiting) so tracks play at a consistent volume without sudden loudness jumps. `PlayerVolume` multiplies normalisation gain by the loudness target and user volume cleanly.

### Settings and defaults
Under **Settings -> Playback**:
- **Volume Normalisation (`prefs_v2['replay_gain_mode']`):** `'off'` (options: `'off'`, `'track'`, `'album'`).
- **Loudness Level (`prefs_v2['loudness_level']`):** `'normal'` (shown when normalisation is not `'off'`; options: `Quiet` `0 dB`, `Normal` `+4 dB`, `Loud` `+7 dB`).

### Files
- `lib/services/playback_tuning.dart`, `lib/services/player_volume.dart`

---

## Crossfade, playback speed, and Sleep Timer

- **Crossfade (`prefs_v2['crossfade_seconds']`, default `0`, range `0–12 s`):** Smoothly blends between tracks, intentionally **skipping** crossfades between consecutive tracks of the same album to preserve gapless album transitions.
- **Playback Speed (`0.5x–2.0x`):** Adjusted in **Now Playing -> `⋯` -> Playback Speed** (`PlaybackSpeedTile`).
- **Sleep Timer:** Opened from **Now Playing -> `⋯` -> Sleep Timer** (`SleepTimerTile`). Supports presets (`5`, `15`, `30`, `45`, `60`, `90` min) or **End of this song**, pausing playback when triggered.

### Files
- `lib/services/playback_tuning.dart`, `lib/player/playback_tuning_tiles.dart`, `lib/player/sleep_timer.dart`

---

## Network-aware streaming quality (transcoding)

### What it does
Requests compressed Subsonic `stream.view` transcodes (`format` + `maxBitRate`) automatically based on network connectivity so cellular streaming uses less bandwidth while Wi-Fi can stream lossless FLAC/original files.

### Settings and defaults
Under **Settings -> Playback -> Audio Quality** (backed by Hive box `audio_v2`):
- **Convert While Streaming (`audio_v2['transcoding_enabled']`):** `false`
- **Wi-Fi Quality (`audio_v2['transcoding_wifi_bitrate']`):** `0` (`Original`, selectable `64`–`320 kbps`)
- **Cellular Quality (`audio_v2['transcoding_mobile_bitrate']`):** `0` (`Original`, selectable `64`–`320 kbps`)
- **Format (`audio_v2['transcoding_format']`):** `'mp3'` (options: `'raw'`, `'mp3'`, `'opus'`, `'aac'`)
- **Switch Automatically (`audio_v2['transcoding_smart_enabled']`):** `false` (monitors Wi-Fi vs cellular changes)

### Files
- `lib/services/transcoding_service.dart`, `lib/services/subsonic_service.dart`, `lib/player/audio_quality.dart`
