# Recipes

Step-by-step patterns for common changes, each verified directly against existing source files.

---

## Recipe 1: Add a persistent setting row

*Real example:* `fastStart` (`HiveBoxes.kFastStart`, `SettingsState`, `SettingsNotifier.setFastStart` in `lib/providers/settings_provider.dart`, and `GroupedSwitchRow` under `SettingsSection.playback` in `lib/screens/settings_screen.dart`). *(Note: `Autoplay` uses `HiveBoxes.kAutoplayPreference` and `PlayerNotifier.toggleAutoplay()` in `lib/providers/player_provider.dart` rather than `SettingsNotifier`.)*

1. **Add the key constant** in the single `HiveBoxes` class (`lib/core/hive_boxes.dart`) using the `static const k...` naming convention (under `Prefs keys` for `HiveBoxes.prefs`, `Audio keys` for `HiveBoxes.audio`, or `Auth keys` for `HiveBoxes.auth`).
2. **Extend `SettingsState` and `SettingsNotifier`** (`SettingsNotifier extends StateNotifier<SettingsState>`, exposed as `settingsProvider`) in `lib/providers/settings_provider.dart`:
   - Add the field, constructor default, and `copyWith(...)` parameter on `SettingsState`.
   - Read the stored value in `SettingsNotifier._loadFromHive()` (e.g., `p.get(HiveBoxes.kFastStart, defaultValue: false) == true`).
   - Add an `async` setter (e.g., `setFastStart(bool on)`) that writes `await HiveBoxes.prefs.put(HiveBoxes.kFastStart, on)` and updates `state = state.copyWith(...)`.
3. **Add the Settings UI row** inside the matching `SettingsSection` block in `lib/screens/settings_screen.dart` (for example, `SettingsSection.playback: GroupedSection(...)` using `GroupedSwitchRow` or `GroupedRow` with `onChanged: notifier.setFastStart`), keeping platform guards (`!kIsWeb`, `PlatformUtils.isWindows`, etc.) consistent.
4. **Add search keywords** to that `SettingsSection` enum constant's `words` string in `lib/screens/settings_folders.dart` so Settings search finds the new row.
5. **Add or update tests:** Check `test/widgets/settings_order_test.dart`, `test/widgets/settings_toggle_row_test.dart`, and `test/providers/library_settings_select_test.dart`.
6. **Document the key and default** in [Settings](features/settings.md).

---

## Recipe 2: Add a compile-time `--dart-define` flag

*Real example:* `kPublicBuild` (`lib/core/build_flavor.dart`) and `Endpoints` (`lib/core/endpoints.dart`).

1. Read the flag via `bool.fromEnvironment`, `String.fromEnvironment`, or `int.fromEnvironment` with a safe default under `lib/core/`. Never commit secrets or private hostnames.
2. Thread build overrides through `.github/workflows/release.yml` and `.github/workflows/linux.yml` if CI builds need custom values.
3. Add a unit test checking flag behavior and visibility gating (following `test/features/online_fetch/public_build_test.dart`).
4. Document the flag name and default in [Configuration](configuration.md).

---

## Recipe 3: Add a Subsonic or Shuffle Server API call

*Real examples:* `SubsonicService` (`lib/services/subsonic_service.dart`) for `/rest/*`, and `createShuffleDio` / `ShuffleApiService` (`lib/features/ai_shuffle/data/services/shuffle_api_service.dart`, also shared by `lib/features/online_fetch/`) for the Shuffle Server (`Endpoints.shuffle`).

1. **For Navidrome `/rest/*` calls:** Add a method on `SubsonicService` using `_buildUrl(...)` (fresh random salt via `_authParams(stable: false)`) and throw typed `AppException` subtypes (`NetworkException`, `AuthException`, `ServerException`, `TimeoutException`, `SubsonicApiException`) defined in `lib/core/app_exception.dart` (tested in `test/core/app_exception_test.dart`). Never add new uncached API calls directly inside widgets.
2. **For Shuffle Server (`:5500`) calls:** Reuse `shuffleApiServiceProvider` / `ShuffleApiService` or build a shared `Dio` with `createShuffleDio(credentialsSupplier, logTag: ...)` in `lib/features/ai_shuffle/data/services/shuffle_api_service.dart` (which applies `Endpoints.shuffle` from `lib/core/endpoints.dart`, attaches Basic auth or `WebSession` JWT, and handles retries). See `FilmInfosNotifier` (`filmInfosProvider` in `lib/features/film_credits/logic/film_credits_providers.dart`) for an example calling `shuffleApiServiceProvider` cleanly.
3. **Caching & parsing:** Cache infrequently changing JSON indexes with ETag headers inside `HiveBoxes.shuffleCache` (`shuffle_cache_v2`, as `filmInfosProvider` does with `_kBody` / `_kEtag`) and parse large payloads in `compute()` isolates.
4. **Tests:** Mock HTTP cleanly using `test/helpers/fake_http.dart` as in `test/services/subsonic_retry_test.dart`. Never call a real server in tests.

---

## Recipe 4: Add a desktop keyboard shortcut

*Real example:* `NaviKeyboardShortcuts` and `ShellCommands` (`lib/core/keyboard_shortcuts.dart`) plus `showShortcutsHelp` (`lib/widgets/shell/shortcuts_help.dart`).

1. Add the shortcut binding inside `lib/core/keyboard_shortcuts.dart`, guarding printable keys (`Space`, `/`, `M`, `S`, `R`, `L`) when a text field holds focus.
2. If Windows hardware media keys are touched, route through `MediaKeyGate` (`lib/services/media_key_gate.dart`, tested in `test/services/media_key_gate_test.dart`) to avoid duplicate SMTC/key triggers.
3. Add the shortcut label to `showShortcutsHelp` (`lib/widgets/shell/shortcuts_help.dart`) and document it in [Desktop](features/desktop.md).

---

## Recipe 5: Add an Android platform channel method

*Real example:* `SafChannel.kt` (`com.navivibe/saf`) and `MainActivity.kt` (`com.navivibe/android`) paired with `lib/services/android_integration.dart`.

1. Register the `MethodChannel` handler under `android/app/src/main/kotlin/com/navivibe/navivibe/`, strictly validating arguments (schemes, bounds, allowed paths) and closing native file descriptors (`closeFd` pattern in `SafChannel.kt`).
2. Add the Dart wrapper under `lib/services/android_integration.dart` (or the feature bridge), guarded by `PlatformUtils.isAndroid` so desktop/Web/VM tests do not touch `MethodChannel` unintentionally.
3. Test Dart serialization and error handling with `TestDefaultBinaryMessengerBinding` following `test/android_integration_test.dart`.

---

## Recipe 6: Add a Drift database column or table

*Real example:* schema upgrades tested in `test/database/audio_format_migration_test.dart` and `test/database/replaygain_migration_test.dart`.

1. Update table definitions under `lib/database/tables/` or `lib/database/app_database.dart`, bump `schemaVersion`, add an `onUpgrade` migration step, and add SQL indexes where sorted queries need them (`test/database/sort_indexes_test.dart`).
2. Regenerate `lib/database/app_database.g.dart` with `dart run build_runner build --delete-conflicting-outputs`.
3. Add a migration test in `test/database/` verifying existing data upgrades cleanly.
4. Check `tool/web/drift_worker.dart` if Web worker messages change, and run `flutter test --no-pub test/database`.

---

## Recipe 7: Add a `tool/server/` incremental server patch package

*Real example:* `tool/server/preview-feed-v1/` (patch + Python module + `tests_repo/test_patch.py`) and `tool/server/power-guard-v1/` (host daemon + `test.sh`). *(Base backend changes to the external `navivibe-backend` / `tg-fetcher` repos cannot be written here without stopping to ask the user; self-contained server additions inside this checkout live under `tool/server/`.)*

1. Place files under `tool/server/<feature>-v1/` with a `README.md`, `install.sh` (`--check` scratch dry-run, backups, `py_compile`, and pytest with rollback), and unit tests.
2. Never hardcode private IPs, tokens, usernames, or server domains.
3. Record package dependencies in `tool/server/INSTALL-ORDER.md` if install sequencing matters.
4. Run standalone tests locally (`pytest` on `tests_repo/` or `PYTHONPATH`-isolated suites, or `bash test.sh`) without touching live hosts.
