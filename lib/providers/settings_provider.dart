import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import '../core/constants.dart';
import '../core/hive_boxes.dart';
import '../core/web_session.dart';
import '../core/motion.dart' show MotionLevel;
import '../utils/platform_utils.dart';
import '../services/subsonic_service.dart';
import '../services/playlist_cache_service.dart';
import '../services/listening_event_collector.dart';
import '../services/cache_settings_service.dart';
import '../services/playback_tuning.dart';

import '../services/transcoding_service.dart';
import '../services/recommendation_service.dart';
import '../database/app_database.dart';
import '../widgets/mascot/microduck_mesh.dart' show MicroduckSkin;
import '../widgets/mascot/microduck_pose.dart' show cleanMicroduckName, cleanMicroduckSkin, defaultMicroduckName;
import 'library_provider.dart' show resetLibrarySyncClock;
import '../core/keep_fresh.dart';

// ---------------------------------------------------------------------------
// Shuffle Algorithm enum
// ---------------------------------------------------------------------------
enum ShuffleAlgorithm {
  /// Basic Fisher-Yates random shuffle.
  standard,

  /// True Shuffle: uniform random with a memory and nothing else. No ratings,
  /// plays, favourites or recommender; every song plays once before any plays
  /// twice, even across sessions (see ShuffleBag).
  trueRandom,

  /// Dithered Position Shuffle: assigns each song a floating-point position
  /// score (evenly spaced per group + random offset + small dither), then
  /// sorts globally. Guarantees same-category songs are maximally spread with
  /// no back-to-back leak — replaces the old round-robin balanced shuffle.
  spotify,

  /// YouTube-style weighted lottery: songs with higher play-counts, ratings,
  /// stars, or positive "Suggest More" feedback appear more often.
  /// Uses Efraimidis-Spirakis key trick — O(n log n), not O(n²).
  youtube,

  /// Album-Aware Shuffle: shuffles albums as atomic units so the internal
  /// track order of each album is preserved, but albums play in random order.
  albumAware,

  /// Merge-Shuffle: proven-optimal interleaving (Ruud van Asseldonk, 2023).
  /// Guarantees same-category songs are never consecutive when avoidable.
  mergeShuffle,

  /// Recency-Dampened Weighted Shuffle: like youtube but songs played
  /// recently in this session receive a 10× weight penalty, preventing
  /// repeats during long listening sessions.
  recencyDampened,

  /// Smart Shuffle via shuffle.subimusic.me — queries the hosted AI server
  /// for intelligent, context-aware song recommendations using the user's
  /// personal Navidrome listening history and real-time weather/time context.
  smartLocal;

  /// Name shown in Settings and the queue's shuffle-style sheet.
  String get label => switch (this) {
        standard => 'Random',
        trueRandom => 'True Shuffle',
        spotify => 'Balanced',
        youtube => 'Favorites First',
        albumAware => 'By Album',
        mergeShuffle => 'Evenly Mixed',
        recencyDampened => 'Fresh Mix',
        smartLocal => 'Smart Shuffle',
      };

  /// One line on what the listener will hear.
  String get summary => switch (this) {
        standard => 'Every song is equally likely to play next.',
        trueRandom => 'Pure random, no recommender: every song plays once before any plays twice, even tomorrow.',
        spotify => 'Spreads out songs from the same group so they never play back to back.',
        youtube => 'Leans toward songs you starred, rated highly or play most.',
        albumAware => 'Plays whole albums in order, with the albums shuffled.',
        mergeShuffle => 'Interleaves groups as evenly as mathematically possible.',
        recencyDampened => 'Like Favorites First, but holds back songs you heard this session.',
        smartLocal => 'Uses your Smart Shuffle server to pick songs for the time, weather and your habits.',
      };

  /// Whether [ShufflePreference] grouping applies to this style.
  bool get usesGrouping => this == spotify || this == mergeShuffle;
}

// ---------------------------------------------------------------------------
// Shuffle Preference enum
// ---------------------------------------------------------------------------
enum ShufflePreference {
  composer,
  genre;

  String get label => switch (this) { composer => 'Composer', genre => 'Genre' };
}

// ---------------------------------------------------------------------------
// Settings state
// ---------------------------------------------------------------------------
class SettingsState {
  final String serverUrl;
  final String username;
  final String password;
  final ShuffleAlgorithm shuffleAlgorithm;
  final ShufflePreference shufflePreference;

  /// When false the [ListeningEventCollector] is a no-op — no rows written.
  final bool dataCollectionEnabled;

  final bool allowHttp;

  /// When false the Now Playing artwork field stays still (no drift).
  /// Useful on low-end devices to save GPU and battery.
  final bool fluidBgEnabled;

  /// Settings ▸ Motion: Full plays decorative animation, Reduced skips it.
  final MotionLevel motionLevel;

  /// Volume normalisation from the file's ReplayGain tags.
  final ReplayGainMode replayGainMode;

  /// How loud normalised music plays; only used when [replayGainMode] is on.
  final LoudnessLevel loudnessLevel;

  /// Fade length between tracks in seconds; 0 keeps playback gapless.
  final int crossfadeSeconds;

  /// Playback rate, 0.5–2.0.
  final double playbackSpeed;

  /// Starts songs from a small low-bitrate copy, then swaps to the chosen
  /// streaming quality. On by default.
  final bool fastStart;

  /// The Microduck mascot (mini player, Now Playing, empty states, Replay).
  final bool microduckEnabled;

  /// What the listener calls the mascot; never empty.
  final String microduckName;

  /// Which robot colours it wears.
  final MicroduckSkin microduckSkin;

  /// Whether Microduck makes the odd remark about the song in a speech bubble.
  final bool microduckTalks;

  const SettingsState({
    required this.serverUrl,
    required this.username,
    required this.password,
    this.shuffleAlgorithm = ShuffleAlgorithm.standard,
    this.shufflePreference = ShufflePreference.composer,
    this.dataCollectionEnabled = true,
    this.allowHttp = false,
    this.fluidBgEnabled = true,
    this.motionLevel = MotionLevel.full,
    this.replayGainMode = ReplayGainMode.off,
    this.loudnessLevel = LoudnessLevel.normal,
    this.crossfadeSeconds = 0,
    this.playbackSpeed = 1.0,
    this.fastStart = false,
    this.microduckEnabled = false,
    this.microduckName = defaultMicroduckName,
    this.microduckSkin = MicroduckSkin.white,
    this.microduckTalks = true,
  });

  SettingsState copyWith({
    String? serverUrl,
    String? username,
    String? password,
    ShuffleAlgorithm? shuffleAlgorithm,
    ShufflePreference? shufflePreference,
    bool? dataCollectionEnabled,
    bool? allowHttp,
    bool? fluidBgEnabled,
    MotionLevel? motionLevel,
    ReplayGainMode? replayGainMode,
    LoudnessLevel? loudnessLevel,
    int? crossfadeSeconds,
    double? playbackSpeed,
    bool? fastStart,
    bool? microduckEnabled,
    String? microduckName,
    MicroduckSkin? microduckSkin,
    bool? microduckTalks,
  }) {
    return SettingsState(
      serverUrl: serverUrl ?? this.serverUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      shuffleAlgorithm: shuffleAlgorithm ?? this.shuffleAlgorithm,
      shufflePreference: shufflePreference ?? this.shufflePreference,
      dataCollectionEnabled:
          dataCollectionEnabled ?? this.dataCollectionEnabled,
      allowHttp: allowHttp ?? this.allowHttp,
      fluidBgEnabled: fluidBgEnabled ?? this.fluidBgEnabled,
      motionLevel: motionLevel ?? this.motionLevel,
      replayGainMode: replayGainMode ?? this.replayGainMode,
      loudnessLevel: loudnessLevel ?? this.loudnessLevel,
      crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      fastStart: fastStart ?? this.fastStart,
      microduckEnabled: microduckEnabled ?? this.microduckEnabled,
      microduckName: microduckName ?? this.microduckName,
      microduckSkin: microduckSkin ?? this.microduckSkin,
      microduckTalks: microduckTalks ?? this.microduckTalks,
    );
  }
}

// ---------------------------------------------------------------------------
// Settings notifier — uses Hive for instant sync reads
// ---------------------------------------------------------------------------
class SettingsNotifier extends StateNotifier<SettingsState> {
  SettingsNotifier()
    : super(const SettingsState(serverUrl: '', username: '', password: '')) {
    _loadFromHive();
    // Browser: Navidrome stopped accepting the session (it expired while the
    // tab slept). Dropping the stand-in password shows the sign-in screen.
    if (kIsWeb) {
      WebSession.onExpired = () {
        if (mounted) state = state.copyWith(password: '');
      };
    }
  }

  void _loadFromHive() {
    final auth = HiveBoxes.auth;
    final p = HiveBoxes.prefs;

    final algoName =
        p
            .get(HiveBoxes.kShuffleAlgorithm, defaultValue: 'standard')
            ?.toString() ??
        'standard';
    final prefName =
        p
            .get(HiveBoxes.kShufflePreference, defaultValue: 'composer')
            ?.toString() ??
        'composer';

    String getString(dynamic box, String key, String defaultValue) {
      final val = box.get(key)?.toString() ?? '';
      return val.isEmpty ? defaultValue : val;
    }

    state = SettingsState(
      serverUrl: getString(
        auth,
        HiveBoxes.kServerUrl,
        Constants.defaultServerUrl,
      ),
      username: getString(auth, HiveBoxes.kUsername, Constants.defaultUsername),
      // Browser: no password is stored; a live web session stands in for it.
      password: kIsWeb
          ? (WebSession.isActive ? WebSession.passwordPlaceholder : '')
          : auth.get(HiveBoxes.kPassword)?.toString() ?? '',
      shuffleAlgorithm: ShuffleAlgorithm.values.firstWhere(
        (e) => e.name == algoName,
        orElse: () => ShuffleAlgorithm.standard,
      ),
      shufflePreference: ShufflePreference.values.firstWhere(
        (e) => e.name == prefName,
        orElse: () => ShufflePreference.composer,
      ),
      dataCollectionEnabled:
          p.get(HiveBoxes.kDataCollectionEnabled, defaultValue: true) is bool
          ? p.get(HiveBoxes.kDataCollectionEnabled, defaultValue: true) as bool
          : true,
      allowHttp: p.get(HiveBoxes.kAllowHttp, defaultValue: false) == true,
      fluidBgEnabled:
          p.get(HiveBoxes.kFluidBgEnabled, defaultValue: true) is bool
          ? p.get(HiveBoxes.kFluidBgEnabled, defaultValue: true) as bool
          : true,
      motionLevel: MotionLevel.values.firstWhere(
        (e) => e.name == p.get(HiveBoxes.kMotionLevel)?.toString(),
        // Never chosen: a TV or low-RAM phone starts on Reduced (fewer frames,
        // fewer offscreen layers); anyone who picked a level keeps it.
        orElse: () => PlatformUtils.isConstrained ? MotionLevel.reduced : MotionLevel.full,
      ),
      replayGainMode: ReplayGainMode.values.firstWhere(
        (e) => e.name == p.get(HiveBoxes.kReplayGainMode)?.toString(),
        orElse: () => ReplayGainMode.off,
      ),
      loudnessLevel: LoudnessLevel.values.firstWhere(
        (e) => e.name == p.get(HiveBoxes.kLoudnessLevel)?.toString(),
        orElse: () => LoudnessLevel.normal,
      ),
      crossfadeSeconds: clampCrossfadeSeconds(
        p.get(HiveBoxes.kCrossfadeSeconds) is num
            ? (p.get(HiveBoxes.kCrossfadeSeconds) as num).round()
            : 0,
      ),
      playbackSpeed: clampPlaybackSpeed(
        p.get(HiveBoxes.kPlaybackSpeed) is num
            ? (p.get(HiveBoxes.kPlaybackSpeed) as num).toDouble()
            : 1.0,
      ),
      // Off until the listener turns it on: it plays a song's first seconds as a
      // low-bitrate copy, and where the full copy could not catch up the whole
      // song stayed low (listeners heard the quality drop). Lossless from the
      // first second is the default.
      fastStart: p.get(HiveBoxes.kFastStart) == true,
      // Off until the listener turns it on: the mascot animates on the phone's GPU.
      microduckEnabled: p.get(HiveBoxes.kMicroduckEnabled) == true,
      microduckName: cleanMicroduckName(p.get(HiveBoxes.kMicroduckName)?.toString()),
      microduckSkin: cleanMicroduckSkin(p.get(HiveBoxes.kMicroduckSkin)?.toString()),
      microduckTalks: p.get(HiveBoxes.kMicroduckTalks) != false,
    );
  }

  Future<void> saveSettings(String url, String user, String pass) async {
    final auth = HiveBoxes.auth;

    // A different server or account means the local library mirror belongs
    // to someone else: make the next library load a full sync.
    if (url != state.serverUrl || user != state.username) {
      await resetLibrarySyncClock();
      clearKeptAnswers();
    }

    await auth.put(HiveBoxes.kServerUrl, url);
    await auth.put(HiveBoxes.kUsername, user);
    // The browser build never writes a password (only the web-session
    // stand-in passes through here); see WebSession.
    if (!kIsWeb) await auth.put(HiveBoxes.kPassword, pass);

    state = state.copyWith(serverUrl: url, username: user, password: pass);
  }

  /// Browser only: ends the web session. The JWT is forgotten in memory and in
  /// browser storage; there is no stored password to delete.
  void signOutWeb() {
    WebSession.signOut();
    clearKeptAnswers();
    state = state.copyWith(password: '');
  }

  // State first, then persist: callers reshuffle straight after choosing a
  // style, and waiting on the disk write meant the reshuffle could still see
  // the old one.
  Future<void> setShuffleAlgorithm(ShuffleAlgorithm algo) async {
    state = state.copyWith(shuffleAlgorithm: algo);
    await HiveBoxes.prefs.put(HiveBoxes.kShuffleAlgorithm, algo.name);
  }

  Future<void> setShufflePreference(ShufflePreference pref) async {
    state = state.copyWith(shufflePreference: pref);
    await HiveBoxes.prefs.put(HiveBoxes.kShufflePreference, pref.name);
  }

  Future<void> setDataCollectionEnabled(bool enabled) async {
    await HiveBoxes.prefs.put(HiveBoxes.kDataCollectionEnabled, enabled);
    state = state.copyWith(dataCollectionEnabled: enabled);
  }

  Future<void> setAllowHttp(bool allow) async {
    await HiveBoxes.prefs.put(HiveBoxes.kAllowHttp, allow);
    state = state.copyWith(allowHttp: allow);
  }

  /// Persists and applies the fluid background toggle.
  Future<void> setFluidBgEnabled(bool enabled) async {
    await HiveBoxes.prefs.put(HiveBoxes.kFluidBgEnabled, enabled);
    state = state.copyWith(fluidBgEnabled: enabled);
  }

  Future<void> setMotionLevel(MotionLevel level) async {
    state = state.copyWith(motionLevel: level);
    await HiveBoxes.prefs.put(HiveBoxes.kMotionLevel, level.name);
  }

  Future<void> setMicroduckEnabled(bool enabled) async {
    state = state.copyWith(microduckEnabled: enabled);
    await HiveBoxes.prefs.put(HiveBoxes.kMicroduckEnabled, enabled);
  }

  /// A blank name falls back to the default rather than being stored empty.
  Future<void> setMicroduckName(String name) async {
    final clean = cleanMicroduckName(name);
    state = state.copyWith(microduckName: clean);
    await HiveBoxes.prefs.put(HiveBoxes.kMicroduckName, clean);
  }

  Future<void> setMicroduckTalks(bool talks) async {
    state = state.copyWith(microduckTalks: talks);
    await HiveBoxes.prefs.put(HiveBoxes.kMicroduckTalks, talks);
  }

  Future<void> setMicroduckSkin(MicroduckSkin skin) async {
    state = state.copyWith(microduckSkin: skin);
    await HiveBoxes.prefs.put(HiveBoxes.kMicroduckSkin, skin.name);
  }

  Future<void> setReplayGainMode(ReplayGainMode mode) async {
    await HiveBoxes.prefs.put(HiveBoxes.kReplayGainMode, mode.name);
    state = state.copyWith(replayGainMode: mode);
  }

  Future<void> setLoudnessLevel(LoudnessLevel level) async {
    await HiveBoxes.prefs.put(HiveBoxes.kLoudnessLevel, level.name);
    state = state.copyWith(loudnessLevel: level);
  }

  Future<void> setFastStart(bool on) async {
    await HiveBoxes.prefs.put(HiveBoxes.kFastStart, on);
    state = state.copyWith(fastStart: on);
  }

  Future<void> setCrossfadeSeconds(int seconds) async {
    final clamped = clampCrossfadeSeconds(seconds);
    await HiveBoxes.prefs.put(HiveBoxes.kCrossfadeSeconds, clamped);
    state = state.copyWith(crossfadeSeconds: clamped);
  }

  Future<void> setPlaybackSpeed(double speed) async {
    final clamped = clampPlaybackSpeed(speed);
    await HiveBoxes.prefs.put(HiveBoxes.kPlaybackSpeed, clamped);
    state = state.copyWith(playbackSpeed: clamped);
  }
}

// ---------------------------------------------------------------------------
// Providers
// ---------------------------------------------------------------------------
final settingsProvider = StateNotifierProvider<SettingsNotifier, SettingsState>(
  (ref) {
    return SettingsNotifier();
  },
);


/// Singleton [AppDatabase] — central Drift instance for the app.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

/// Singleton [PlaylistCacheService] — created once, shared across the app.
final playlistCacheServiceProvider = Provider<PlaylistCacheService>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return PlaylistCacheService(db);
});

/// Narrow provider that surfaces only the three fields that control which
/// [SubsonicService] instance we need.
final _credentialsProvider =
    Provider<({String serverUrl, String username, String password})>((ref) {
      final s = ref.watch(settingsProvider);
      return (
        serverUrl: s.serverUrl,
        username: s.username,
        password: s.password,
      );
    });

final subsonicServiceProvider = Provider<SubsonicService>((ref) {
  final creds = ref.watch(_credentialsProvider);
  final cache = ref.watch(playlistCacheServiceProvider);
  final service = SubsonicService(
    serverUrl: creds.serverUrl,
    username: creds.username,
    password: creds.password,
    cache: cache,
  );

  ref.onDispose(service.dispose);
  return service;
});

/// Singleton [ListeningEventCollector] — one instance for the app's lifetime.
final listenerCollectorProvider = Provider<ListeningEventCollector>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final collector = ListeningEventCollector(db);
  ref.onDispose(() => collector.dispose());
  return collector;
});

// ---------------------------------------------------------------------------
// New feature providers
// ---------------------------------------------------------------------------

class CacheSettings {
  final bool imageCacheEnabled;
  final bool musicCacheEnabled;
  final bool bpmCacheEnabled;

  const CacheSettings({
    required this.imageCacheEnabled,
    required this.musicCacheEnabled,
    required this.bpmCacheEnabled,
  });
}

class CacheSettingsNotifier extends Notifier<CacheSettings> {
  @override
  CacheSettings build() {
    final service = CacheSettingsService();
    return CacheSettings(
      imageCacheEnabled: service.getImageCacheEnabled(),
      musicCacheEnabled: service.getMusicCacheEnabled(),
      bpmCacheEnabled: service.getBpmCacheEnabled(),
    );
  }

  Future<void> setImageCacheEnabled(bool enabled) async {
    await CacheSettingsService().setImageCacheEnabled(enabled);
    state = CacheSettings(
      imageCacheEnabled: enabled,
      musicCacheEnabled: state.musicCacheEnabled,
      bpmCacheEnabled: state.bpmCacheEnabled,
    );
  }

  Future<void> setMusicCacheEnabled(bool enabled) async {
    await CacheSettingsService().setMusicCacheEnabled(enabled);
    state = CacheSettings(
      imageCacheEnabled: state.imageCacheEnabled,
      musicCacheEnabled: enabled,
      bpmCacheEnabled: state.bpmCacheEnabled,
    );
  }

  Future<void> setBpmCacheEnabled(bool enabled) async {
    await CacheSettingsService().setBpmCacheEnabled(enabled);
    state = CacheSettings(
      imageCacheEnabled: state.imageCacheEnabled,
      musicCacheEnabled: state.musicCacheEnabled,
      bpmCacheEnabled: enabled,
    );
  }
}

final cacheSettingsNotifierProvider = NotifierProvider<CacheSettingsNotifier, CacheSettings>(
  CacheSettingsNotifier.new,
);

/// Singleton [CacheSettingsService] — manages image/music/BPM cache toggles.
final cacheSettingsProvider = Provider<CacheSettingsService>((ref) {
  return CacheSettingsService();
});

/// [TranscodingService] — network-aware bitrate/format management.
/// ChangeNotifierProvider disposes the service itself; disposing it again in
/// onDispose asserted "used after being disposed" on teardown.
final transcodingProvider = ChangeNotifierProvider<TranscodingService>((ref) => TranscodingService());

/// [RecommendationService] — play pattern tracking and personalised feeds.
/// MEM-OPT: initialize() is NOT called here. The service lazy-loads its data
/// from SharedPreferences on the first call to trackSongPlay() or setEnabled(),
/// so profiles aren't decoded at startup.
final recommendationProvider = ChangeNotifierProvider<RecommendationService>((
  ref,
) {
  return RecommendationService();
});
