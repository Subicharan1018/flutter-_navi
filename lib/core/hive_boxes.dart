import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:convert';

import 'build_flavor.dart';
import '../utils/platform_utils.dart';
import 'keyringless_key.dart';

// =============================================================================
// HiveBoxes — Central Hive initialization
//
// Call [HiveBoxes.init()] once from main() before runApp().
// All boxes are opened synchronously during startup so that reads are instant
// throughout the app lifecycle — no async gaps on cold start.
//
// On first launch, any existing SharedPreferences data is migrated into the
// appropriate Hive boxes and then deleted from SharedPreferences.
// =============================================================================

class HiveBoxes {
  static const _authBox = 'auth_v2';
  static const _sessionBox = 'session_v2';
  static const _prefsBox = 'prefs_v2';
  static const _audioBox = 'audio_v2';

  static late Box auth;
  static late Box session;
  static late Box prefs;
  static late Box audio;
  static late Box shuffleCache;

  /// Plays waiting to reach the servers (see features/play_outbox).
  static late Box playOutbox;

  /// Initialize Hive and open all boxes. Must be called before runApp().
  static Future<void> init() async {
    await Hive.initFlutter(kNaviVibeDevProfile ? 'NaviVibe Dev' : null);

    auth = await _openAuthBox();
    session = await Hive.openBox(_sessionBox);
    prefs = await Hive.openBox(_prefsBox);
    audio = await Hive.openBox(_audioBox);
    shuffleCache = await Hive.openBox('shuffle_cache_v2');
    playOutbox = await Hive.openBox('play_outbox_v1');

    // One-time migration from SharedPreferences → Hive
    await _migrateFromSharedPreferences();
    await _dropRetiredKeys();
  }

  /// Settings of removed features (WebDAV upload, scheduled Replay upload).
  /// Deleting a key that isn't there writes nothing, so this is free after
  /// the first launch; it also takes the old WebDAV password off the device.
  static Future<void> _dropRetiredKeys() async {
    try {
      await auth.deleteAll(const ['webdavUsername', 'webdavPassword']);
      await prefs.deleteAll(const [
        'webdavUrl',
        'uploadDirectory',
        'analytics_upload_schedule',
        'analytics_last_upload',
      ]);
    } catch (e) {
      debugPrint('[Hive] ❌ Dropping retired keys: $e');
    }
  }

  /// Credentials box, encrypted with a key kept in the Android Keystore.
  /// On some phones the Keystore entry becomes unreadable (restored backup,
  /// OS update, a security-chip reset) and reading it throws; that used to end
  /// the app before the first screen. Then the unreadable box is dropped and
  /// recreated: the user signs in again instead of the app closing.
  static Future<Box> _openAuthBox() async {
    // Linux keeps the key in the desktop's keyring (Secret Service). Not every
    // desktop runs one; without this the app died before its first screen.
    if (PlatformUtils.isLinux) {
      try {
        await _getEncryptionKey();
      } catch (e) {
        debugPrint('[Hive] ⚠️ No usable keyring ($e). Sign-in is encrypted with a key file readable only by this user.');
        final key = await readOrCreateKeyFile(await getApplicationSupportDirectory());
        // Its own box: whatever the keyring protects is left untouched.
        return Hive.openBox(_keyringlessAuthBox, encryptionCipher: HiveAesCipher(key));
      }
    }
    try {
      return await Hive.openBox(_authBox, encryptionCipher: HiveAesCipher(await _getEncryptionKey()));
    } catch (e) {
      debugPrint('[Hive] ❌ Credentials box unreadable, recreating it: $e');
      await Hive.deleteBoxFromDisk(_authBox);
      try {
        await const FlutterSecureStorage().delete(key: _keyName);
      } catch (_) {}
      return Hive.openBox(_authBox, encryptionCipher: HiveAesCipher(await _getEncryptionKey()));
    }
  }

  static const _keyName =
      kNaviVibeDevProfile ? 'hive_encryption_key_dev' : 'hive_encryption_key';
  static const _keyringlessAuthBox = 'auth_v2_nokeyring';

  static Future<List<int>> _getEncryptionKey() async {
    const storage = FlutterSecureStorage();
    final encodedKey = await storage.read(key: _keyName);
    if (encodedKey == null) {
      final key = Hive.generateSecureKey();
      await storage.write(key: _keyName, value: base64UrlEncode(key));
      return key;
    }
    return base64Url.decode(encodedKey);
  }

  // ---------------------------------------------------------------------------
  // Auth keys
  // ---------------------------------------------------------------------------
  static const kServerUrl = 'serverUrl';
  static const kUsername = 'username';
  static const kPassword = 'password';

  // ---------------------------------------------------------------------------
  // Session keys
  // ---------------------------------------------------------------------------
  static const kCurrentTrackId = 'currentTrackId';
  static const kLastPositionMs = 'lastPositionMs';

  /// When that song last played here (server clock, ms); 0: not known. Decides
  /// whether this device or another one has the newer session.
  static const kLastPlayedAtMs = 'lastPlayedAtMs';

  /// The queue as one json string (see player/queue_snapshot.dart).
  static const kQueueSnapshot = 'queueSnapshot_v1';

  // ---------------------------------------------------------------------------
  // Prefs keys
  // ---------------------------------------------------------------------------
  static const kShuffleAlgorithm = 'shuffleAlgorithm';
  static const kShufflePreference = 'shufflePreference';
  static const kAutoplayPreference = 'autoplay_enabled';
  static const kDataCollectionEnabled = 'dataCollectionEnabled';
  static const kImageCacheEnabled = 'cache_images_enabled';
  static const kMusicCacheEnabled = 'cache_music_enabled';
  static const kMusicCacheMaxMb = 'cache_music_max_mb';
  static const kBpmCacheEnabled = 'cache_bpm_enabled';
  static const kSearchHistory = 'search_history';
  static const kLocalFolders = 'local_music_folders';
  static const kDownloadDir = 'download_dir';
  // App updates (features/updates). The token lives in the encrypted auth box.
  static const kNotificationsEnabled = 'app_notifications';
  static const kKeepPlayingInTray = 'windows_keep_in_tray';
  static const kGlobalHotkeyEnabled = 'windows_hotkey_enabled';
  static const kGlobalHotkey = 'windows_hotkey';
  static const kUpdateNotifiedBuild = 'update_notified_build';
  static const kUpdateSource = 'update_source';
  static const kUpdateToken = 'update_token';
  static const kUpdateWifiOnly = 'update_wifi_only';
  static const kUpdateBeta = 'update_include_prereleases';
  static const kUpdateDismissed = 'update_dismissed_build';
  static const kRecommendationsEnabled = 'recommendations_enabled';
  static const kAllowHttp = 'allow_http';
  static const kFluidBgEnabled = 'fluid_bg_enabled';
  static const kMotionLevel = 'motion_level';
  static const kMicroduckEnabled = 'microduck_enabled';
  static const kMicroduckName = 'microduck_name';
  static const kMicroduckSkin = 'microduck_skin';
  static const kMicroduckTalks = 'microduck_talks';
  static const kLastServerUrl = 'last_server_url';
  static const kReplayGainMode = 'replay_gain_mode';
  static const kCrossfadeSeconds = 'crossfade_seconds';
  static const kPlaybackSpeed = 'playback_speed';
  static const kFastStart = 'fast_start';
  static const kEqualizerEnabled = 'equalizer_enabled';
  static const kEqualizerCurve = 'equalizer_curve'; // six gains, dB
  static const kEqualizerPreset = 'equalizer_preset';
  static const kEqualizerPresets = 'equalizer_custom_presets';
  static const kLoudnessLevel = 'loudness_level';

  // ---------------------------------------------------------------------------
  // Audio keys
  // ---------------------------------------------------------------------------
  static const kTranscodingEnabled = 'transcoding_enabled';
  static const kSmartSwitchEnabled = 'transcoding_smart_enabled';
  static const kWifiBitrate = 'transcoding_wifi_bitrate';
  static const kMobileBitrate = 'transcoding_mobile_bitrate';
  static const kTranscodeFormat = 'transcoding_format';
  static const kConnectionType = 'transcoding_connection_type';


  // ---------------------------------------------------------------------------
  // One-time migration from SharedPreferences → Hive
  // ---------------------------------------------------------------------------
  static const _kMigrationDone = '_hive_migration_v1_done';

  static Future<void> _migrateFromSharedPreferences() async {
    if (prefs.get(_kMigrationDone) == true) return;

    debugPrint('[Hive] 🔄 Migrating SharedPreferences → Hive...');
    try {
      final sp = await SharedPreferences.getInstance();

      // Auth
      await _migrateString(sp, 'serverUrl', auth, kServerUrl);
      await _migrateString(sp, 'username', auth, kUsername);
      await _migrateString(sp, 'password', auth, kPassword);

      // Prefs
      await _migrateString(sp, 'shuffleAlgorithm', prefs, kShuffleAlgorithm);
      await _migrateString(sp, 'shufflePreference', prefs, kShufflePreference);
      await _migrateBool(
        sp,
        'dataCollectionEnabled',
        prefs,
        kDataCollectionEnabled,
      );
      await _migrateBool(sp, 'cache_images_enabled', prefs, kImageCacheEnabled);
      await _migrateBool(sp, 'cache_music_enabled', prefs, kMusicCacheEnabled);
      await _migrateBool(sp, 'cache_bpm_enabled', prefs, kBpmCacheEnabled);
      await _migrateBool(
        sp,
        'recommendations_enabled',
        prefs,
        kRecommendationsEnabled,
      );

      // Audio — transcoding
      await _migrateBool(sp, 'transcoding_enabled', audio, kTranscodingEnabled);
      await _migrateBool(
        sp,
        'transcoding_smart_enabled',
        audio,
        kSmartSwitchEnabled,
      );
      await _migrateInt(sp, 'transcoding_wifi_bitrate', audio, kWifiBitrate);
      await _migrateInt(
        sp,
        'transcoding_mobile_bitrate',
        audio,
        kMobileBitrate,
      );
      await _migrateString(sp, 'transcoding_format', audio, kTranscodeFormat);
      await _migrateInt(
        sp,
        'transcoding_connection_type',
        audio,
        kConnectionType,
      );


      // Search history
      final searchHistory = sp.getStringList('search_history');
      if (searchHistory != null) {
        await prefs.put(kSearchHistory, searchHistory);
        await sp.remove('search_history');
      }

      // BPM cache — migrate all bpm_ keys
      for (final key in sp.getKeys()) {
        if (key.startsWith('bpm_')) {
          final val = sp.getInt(key);
          if (val != null) {
            await audio.put(key, val);
            await sp.remove(key);
          }
        }
      }

      await prefs.put(_kMigrationDone, true);
      debugPrint('[Hive] ✅ Migration complete');
    } catch (e) {
      debugPrint('[Hive] ❌ Migration error: $e');
    }
  }

  static Future<void> _migrateString(
    SharedPreferences sp,
    String spKey,
    Box box,
    String hiveKey,
  ) async {
    final val = sp.getString(spKey);
    if (val != null) {
      await box.put(hiveKey, val);
      await sp.remove(spKey);
    }
  }

  static Future<void> _migrateBool(
    SharedPreferences sp,
    String spKey,
    Box box,
    String hiveKey,
  ) async {
    final val = sp.getBool(spKey);
    if (val != null) {
      await box.put(hiveKey, val);
      await sp.remove(spKey);
    }
  }

  static Future<void> _migrateInt(
    SharedPreferences sp,
    String spKey,
    Box box,
    String hiveKey,
  ) async {
    final val = sp.getInt(spKey);
    if (val != null) {
      await box.put(hiveKey, val);
      await sp.remove(spKey);
    }
  }

}
