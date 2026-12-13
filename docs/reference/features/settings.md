# Settings

This page is the one home for every row in **Settings** (`SettingsScreen`), organized into its nine priority-ordered folders.

---

## Opening and searching Settings

- **Phone / Android TV:** Open the **Person** button on **Home** (`SettingsScreen` renders 9 folder cards plus a search bar).
- **Desktop / wide Web:** Click the **Settings** item in `LibraryRail`, click the **Profile** button in `DesktopTopBar`, or press `Ctrl+,` (`232 px` folder rail + live search filter).

---

## Complete Settings reference

### 1. Playback
| Subsection | Row | Storage key | Default | Condition |
|---|---|---|---|---|
| Playback | `Autoplay` | `prefs_v2['autoplay_enabled']` | `true` | All |
| Playback | `Fast Start` | `prefs_v2['fast_start']` | `false` | All |
| Playback | `Volume Normalisation` | `prefs_v2['replay_gain_mode']` | `'off'` | All (`off`, `track`, `album`) |
| Playback | `Loudness Level` | `prefs_v2['loudness_level']` | `'normal'` | `replay_gain_mode != 'off'` |
| Playback | `Equalizer` | `prefs_v2['equalizer_*']` (`enabled`, `curve`, `preset`, `custom_presets`) | `false`, flat, `'Flat'`, `[]` | `!kIsWeb` |
| Playback | `Crossfade` | `prefs_v2['crossfade_seconds']` | `0` (`0–12 s`) | All |
| Playback | `Shuffle Style` | `prefs_v2['shuffleAlgorithm']` | `'standard'` | All |
| Playback | `Spread Songs By` | `prefs_v2['shufflePreference']` | `'composer'` | Balanced / Evenly Mixed |
| Audio Quality | `Convert While Streaming` | `audio_v2['transcoding_enabled']` | `false` | All |
| Audio Quality | `Wi-Fi Quality` | `audio_v2['transcoding_wifi_bitrate']` | `0` (`Original`) | Transcoding enabled |
| Audio Quality | `Cellular Quality` | `audio_v2['transcoding_mobile_bitrate']` | `0` (`Original`) | Transcoding enabled |
| Audio Quality | `Format` | `audio_v2['transcoding_format']` | `'mp3'` | Transcoding enabled |
| Audio Quality | `Switch Automatically` | `audio_v2['transcoding_smart_enabled']` | `false` | Transcoding enabled |
| Lyrics sources | `lrc.red` | `prefs_v2['lyrics_source_lrcred']` | `true` | All |
| Lyrics sources | `BetterLyrics` | `prefs_v2['lyrics_source_betterlyrics']` | `true` | All |
| Lyrics sources | `YouTube Music` | `prefs_v2['lyrics_source_ytmusic']` | `true` | All |
| Lyrics sources | `Spotify (unofficial)` | `prefs_v2['lyrics_source_paxsenix']` | `false` | All |

### 2. Downloads & storage
| Subsection | Row | Storage key | Default | Condition |
|---|---|---|---|---|
| Auto Downloads | `Download Songs I Replay` | `prefs_v2['auto_download_enabled']` | `false` | `!kIsWeb` |
| Auto Downloads | `Wi-Fi Only` | `prefs_v2['auto_download_wifi_only']` | `true` | Auto Downloads on |
| Auto Downloads | `Only While Charging` | `prefs_v2['auto_download_charging_only']` | `true` | Auto Downloads on |
| Auto Downloads | `Storage Limit` | `prefs_v2['auto_download_budget_mb']` | `2048` MB | Auto Downloads on |
| Auto Downloads | `What It Downloaded` | `prefs_v2['auto_download_ledger_v1']` | `[]` | Non-empty ledger |
| Storage | `Downloaded Songs` | Offline size readout | — | `!kIsWeb` |
| Storage | `Cache Artwork` | `prefs_v2['cache_images_enabled']` | `true` | All |
| Storage | `Cache Music` | `prefs_v2['cache_music_enabled']` | `true` | `!kIsWeb` |
| Storage | `Cache Tempo` | `prefs_v2['cache_bpm_enabled']` | `true` | All |
| Download Location | `Save Downloads To` | `prefs_v2['download_dir']` | `null` (`App storage`) | `!kIsWeb` |
| Download Location | `Free Space` | Readout (`DiskSpacePlus` / `Get-PSDrive` / `df`) | — | `!kIsWeb` |
| Local Music | *(Folder rows)*, `Add Folder`, `Scan Now` | `prefs_v2['local_music_folders']` | `[]` | `!kIsWeb` |
| Cached Songs | `Cache Size`, `Cache Limit`, `Clear Cached Songs` | `PlayCache` + `prefs_v2['cache_music_max_mb']` | `500` MB (`200–5000`) | `!kIsWeb` |
| *(Bottom action)* | `Delete All Downloads` | Destructive action | — | `!kIsWeb && downloads > 0` |

### 3. Smart Shuffle & Flow
| Subsection | Row | Storage key / server route | Default | Condition |
|---|---|---|---|---|
| Smart Shuffle | `Recommendations` | `SharedPreferences['recommendations_enabled']` | `true` | All |
| Flow languages | `Languages` | Server `GET|PUT /flow/prefs` | `[]` (`Any`) | All |
| Flow languages | `Try new languages` | Server `GET|PUT /flow/prefs` | `true` | All |
| Weekly Exploration | `Weekly Exploration` | Server `/weekly/exploration*` | `true` | `!PUBLIC_BUILD` + grant |
| Weekly Exploration | `Downloads a Week` | Server `/weekly/exploration*` | Server cap | `!PUBLIC_BUILD` + grant |
| Weekly Exploration | `Wi-Fi Only Previews` | `prefs_v2['weekly_exploration_wifi_only']` | `true` | `!PUBLIC_BUILD` + grant |
| Weekly Exploration | `Open Weekly Exploration` | Navigation row | — | `!PUBLIC_BUILD` + grant |
| Album Overnight | `Album Overnight`, `Film Albums Only`, `Songs a Night`, `Most Per Album`, `Queue` | Server `/exportify/album-overnight*` | `false`, `true`, `30`, `25` | `!PUBLIC_BUILD` + grant |
| *(Links & reset)* | `Taste`, `Your Month`, `Clear Recommendation Data` | Screens & reset | — | All |

### 4. Replay & history
| Subsection | Row | Backing store / route | Condition |
|---|---|---|---|
| Scrobbling | `ListenBrainz` | Server `/api/listenbrainz/link` | All |
| Import | `Import a Spotify Playlist` | `ExportifyImportScreen` | `!PUBLIC_BUILD` + grant |
| Import | `Import Listening History` | `HistoryImportScreen` | `!PUBLIC_BUILD` + grant |
| Import | `Import Spotify History` | `SpotifyImportScreen` | `!PUBLIC_BUILD && !kIsWeb` + grant |
| Import | `Data Queue` | `DataQueueScreen` | `!PUBLIC_BUILD` + admin |
| Your Listening Data | `Export as CSV` | `ListeningEventCollector` | `!kIsWeb` |
| Your Listening Data | `Remove Skipped Plays` | `ListeningEventCollector` | All |

### 5. Appearance
| Subsection | Row | Storage key | Default | Condition |
|---|---|---|---|---|
| Look & motion | `Living Artwork` | `prefs_v2['fluid_bg_enabled']` | `true` | All |
| Look & motion | `Motion` | `prefs_v2['motion_level']` | `reduced` (TV / low-RAM Android) / `full` | All |
| Mascot | `Microduck` | `prefs_v2['microduck_enabled']` | `false` | All |
| Mascot | `Name` | `prefs_v2['microduck_name']` | `'Microduck'` | Microduck on |
| Mascot | `Microduck talks` | `prefs_v2['microduck_talks']` | `true` | Microduck on |
| Mascot | `Microduck colour` | `prefs_v2['microduck_skin']` | `'white'` | Microduck on |

### 6. Social & Jam
| Row | Backing store | Default | Condition |
|---|---|---|---|
| `Friends & Sharing` | Server `/social/settings` | `false` | All |
| `Hide My Activity` | Server `/social/settings` | `false` | Social on |
| `Hide What I’m Listening To` | Server `/social/settings` | `false` | Social on |
| `Friend Alerts` | `prefs_v2['friend_alerts_v1']` | `false` | Social on |
| `Quiet Hours` & `Muted Friends` | `prefs_v2['friend_alerts_v1']` | `null/null`, `[]` | Friend Alerts on |

### 7. Notifications & system
| Subsection | Row | Storage key | Default | Condition |
|---|---|---|---|---|
| Notifications | `Notifications` | `prefs_v2['app_notifications']` | `true` | Android or Windows |
| Notifications | `System settings` | Opens Android channel settings | — | Android |
| Windows | `Keep playing in the tray` | `prefs_v2['windows_keep_in_tray']` | `true` | Windows |
| Windows | `Start with Windows` | `prefs_v2['windows_start_with_windows']` + HKCU Run | `false` | Windows |
| Windows | `Global shortcut` | `prefs_v2['windows_hotkey_enabled']` | `true` | Windows |
| Windows | `Shortcut` | `prefs_v2['windows_hotkey']` | `'Ctrl+Alt+Space'` | Windows |

### 8. Account & server
| Row | Backing store | Default | Condition |
|---|---|---|---|
| `Server`, `Username`, `Password` | `auth_v2` / `WebStorage` | `''` | `Password` hidden on Web |
| `Allow HTTP` | `prefs_v2['allow_http']` | `false` | `!kIsWeb` |
| `Sign in another device` | `SignInAnotherDeviceScreen` | — | `!kIsWeb` |
| `Who’s listening?` | `ProfilePickerScreen` (`auth_v2['profiles_v1']`) | — | `!kIsWeb` |
| `Sign Out` | `WebSession` | — | `kIsWeb` |

### 9. About & advanced
| Row | Purpose | Source / Condition |
|---|---|---|
| `Version` | Installed version + build number | `PackageInfo` (All) |
| `Connection & status` (`StatusScreen`) | Live `HealthLevel` (`ok`, `warn`, `down`, `checking`, `off`) for Navidrome, Shuffle, Session Sync, Outbox pending count, **Copy diagnostics** | All |
| `Updates` (`UpdatesScreen`) | Release URL (`prefs_v2['update_source_url']`), optional Token (`auth_v2['update_token']`), **Save and Check**, **Include pre-releases (beta)** (`false`), **Download on Wi-Fi only** (`true`) | Android or Windows |
| `Last error` (`LastErrorRow`) | Reads `<appDocs>/last_error.txt` (`4000`-char cap) with **Copy** and **Clear** | Shown only when a crash log exists (`!kIsWeb`) |

---

## Files

- `lib/screens/settings_screen.dart`, `lib/screens/settings_folders.dart`, `lib/features/status/ui/status_screen.dart`, `lib/features/updates/**`, `lib/core/crash_log.dart`, `lib/widgets/last_error_row.dart`, `lib/core/motion.dart`
