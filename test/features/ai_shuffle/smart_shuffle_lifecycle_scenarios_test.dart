import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/features/ai_shuffle/data/models/feedback_request.dart';
import 'package:navivibe/features/ai_shuffle/data/models/next_response.dart';
import 'package:navivibe/features/ai_shuffle/data/models/recommended_song.dart';
import 'package:navivibe/features/ai_shuffle/data/repositories/shuffle_exception.dart';
import 'package:navivibe/features/ai_shuffle/data/repositories/shuffle_repository.dart';
import 'package:navivibe/features/ai_shuffle/logic/shuffle_providers.dart';
import 'package:navivibe/features/offline/logic/offline_providers.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/library_provider.dart' show isOfflineProvider;
import 'package:navivibe/providers/player_provider.dart' hide PlayerState;
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/listening_event_collector.dart';
import 'package:navivibe/services/navi_audio_handler.dart';
import 'package:navivibe/services/playlist_cache_service.dart';
import 'package:navivibe/services/scrobble_service.dart';
import 'package:navivibe/services/subsonic_service.dart';

// -----------------------------------------------------------------------------
// Helper: create Song
// -----------------------------------------------------------------------------
Song createTestSong({
  required String id,
  required String title,
  String artist = 'Test Artist',
  String album = 'Test Album',
  String genre = 'Rock',
  int duration = 200,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: album,
    genre: genre,
    composer: artist,
    coverArt: '',
    duration: duration,
    track: 1,
    year: 2024,
  );
}

// -----------------------------------------------------------------------------
// Helper: create RecommendedSong
// -----------------------------------------------------------------------------
RecommendedSong createTestRecommendation({
  required int rank,
  required String title,
  required String artist,
}) {
  return RecommendedSong(
    rank: rank,
    title: title,
    filePath: 'path/$title.mp3',
    genreBucket: 'Rock',
    composer: artist,
    audio: const AudioFeatures(
      energy: 0.8,
      valence: 0.7,
      acousticness: 0.1,
      danceability: 0.6,
    ),
    scores: const SongScores(
      contextHistory: 0.9,
      audioFit: 0.85,
      composerLoyalty: 0.8,
      finalScore: 0.88,
    ),
    why: 'Smart transition',
    artist: artist,
    album: 'Test Album',
  );
}

// -----------------------------------------------------------------------------
// Controlled Mocks
// -----------------------------------------------------------------------------
class MockPlaylistCacheService extends Fake implements PlaylistCacheService {}

class MockSubsonicService extends SubsonicService {
  MockSubsonicService(PlaylistCacheService cache)
      : super(serverUrl: '', username: '', password: '', cache: cache);

  @override
  String getStreamUrl(String id, {int? maxBitRate, String? format}) =>
      'https://test.example.com/stream/$id';

  @override
  String getCoverArtUrl(String? id, {int? size}) =>
      'https://test.example.com/cover/$id';

  @override
  Future<List<Song>> getSimilarSongs(String songId, {int count = 10}) async {
    return List.generate(
      count,
      (i) => createTestSong(
        id: 'autoplay_$i',
        title: 'Autoplay Song $i',
        artist: 'Autoplay Artist',
      ),
    );
  }

  @override
  Future<void> star(String id) async {}

  @override
  Future<void> unstar(String id) async {}

  @override
  Future<void> setRating(String id, int rating) async {}
}

class MockScrobbleService extends Fake implements ScrobbleService {
  @override
  Future<void> nowPlaying(String id) async {}

  @override
  void submit(String songId, {Song? song, String? playId, int? startedAtMs}) async {}
}

class ControlledAudioPlayer extends Fake implements AudioPlayer {
  final StreamController<int?> _currentIndexController =
      StreamController<int?>.broadcast(sync: true);
  final StreamController<PlaybackEvent> _playbackEventController =
      StreamController<PlaybackEvent>.broadcast(sync: true);
  final StreamController<PlayerState> _playerStateController =
      StreamController<PlayerState>.broadcast(sync: true);
  final StreamController<ProcessingState> _processingStateController =
      StreamController<ProcessingState>.broadcast(sync: true);
  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast(sync: true);

  int? _currentIndex = 0;
  Duration _position = Duration.zero;
  bool _playing = false;
  LoopMode _loopMode = LoopMode.off;

  int setAudioSourceCallCount = 0;
  int seekCallCount = 0;

  @override
  Duration get position => _position;

  void setPosition(Duration p) {
    _position = p;
    _positionController.add(p);
  }

  @override
  LoopMode get loopMode => _loopMode;

  @override
  Future<void> setLoopMode(LoopMode mode) async {
    _loopMode = mode;
  }

  @override
  bool get playing => _playing;

  @override
  Stream<int?> get currentIndexStream => _currentIndexController.stream;

  @override
  Stream<PlaybackEvent> get playbackEventStream =>
      _playbackEventController.stream;

  @override
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;

  @override
  Stream<ProcessingState> get processingStateStream =>
      _processingStateController.stream;

  @override
  ProcessingState get processingState => ProcessingState.ready;

  @override
  Duration? get duration => null;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<SequenceState> get sequenceStateStream => const Stream.empty();

  @override
  int? get currentIndex => _currentIndex;

  Future<void> emitCurrentIndex(int? index) async {
    _currentIndex = index;
    _currentIndexController.add(index);
  }

  Future<void> emitProcessingState(ProcessingState state) async {
    _processingStateController.add(state);
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    setAudioSourceCallCount++;
    _currentIndex = initialIndex ?? 0;
    _position = initialPosition ?? Duration.zero;
    return null;
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    seekCallCount++;
    if (position != null) _position = position;
    if (index != null) {
      _currentIndex = index;
      _currentIndexController.add(index);
    }
  }

  @override
  Future<void> play() async {
    _playing = true;
  }

  @override
  Future<void> pause() async {
    _playing = false;
  }

  @override
  Future<void> stop() async {
    _playing = false;
  }

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> dispose() async {}
}

class TestAudioHandler extends NaviAudioHandler {
  TestAudioHandler(super.subsonicService, {super.player}) {
    player.currentIndexStream.listen((index) {
      if (index != null && index >= 0 && index < currentQueue.length) {
        final song = currentQueue[index];
        mediaItem.add(MediaItem(
          id: song.id,
          album: song.album,
          title: song.title,
          artist: song.artist,
          duration: Duration(seconds: song.duration),
        ));
      }
    });
  }

  @override
  Future<void> setQueue(
    List<Song> songs,
    int startIndex, {
    List<Song>? unshuffledSongs,
  }) async {
    currentQueue = List<Song>.from(songs);
    unshuffledQueue.clear();
    unshuffledQueue.addAll(unshuffledSongs ?? songs);
  }

  int smartCommits = 0;

  @override
  Future<void> skipToNext() async {
    await (player as ControlledAudioPlayer).emitCurrentIndex(currentIndex + 1);
  }

  @override
  Future<void> commitSmartLocalOrder({
    required List<Song> pastAndPresent,
    required List<Song> orderedFuture,
    required int anchorIndex,
    bool preferMoveBasedReorder = false,
  }) async {
    smartCommits++;
    currentQueue = [...pastAndPresent, ...orderedFuture];
  }

  @override
  Future<void> updateQueuePreservingCurrent(
    List<Song> newQueue,
    int newCurrentIndex,
  ) async {
    currentQueue = List.from(newQueue);
  }
}

class MockListeningEventCollector extends Fake implements ListeningEventCollector {
  final List<String> startedSongTitles = [];
  final List<String> endedSongTitles = [];

  @override
  void onSongStarted({
    required Song song,
    required String sourceContext,
    Song? prevSong,
    Duration positionAtSwitch = Duration.zero,
    int queuePosition = 0,
    bool shuffleActive = false,
    String? playId,
  }) {
    startedSongTitles.add(song.title);
  }

  @override
  void onSongEnded(Song song, Duration position) {
    endedSongTitles.add(song.title);
  }

  @override
  void onSongRepeated() {}
}

/// A configurable mock repository for Smart Shuffle
/// The kept playlist list, without a Hive box behind it.
class _Saved implements SavedPlaylistsStore {
  const _Saved(this.list);
  final List<Playlist> list;

  @override
  List<Playlist>? read(String account) => list;

  @override
  void write(String account, List<Playlist> playlists) {}
}

class MockShuffleRepository extends Fake implements ShuffleRepository {
  /// History of calls to getNext
  final List<Map<String, dynamic>> getNextCalls = [];
  /// History of feedback requests
  final List<FeedbackRequest> feedbackRequests = [];

  /// Configurable response generator or delay
  Completer<void>? gate;
  Duration? artificialDelay;
  bool shouldThrowError = false;

  /// Knowledge of all songs in the test library to support reshuffle
  List<Song> allLibrarySongs = [];

  /// Custom order callback for candidates
  List<String> Function(List<String> candidates)? customOrderStrategy;

  /// What a request naming a playlist id is answered with.
  List<String>? playlistAnswer;

  @override
  Future<NextResponse> getNext({
    String source = 'smart',
    String? playlistId,
    int count = 15,
    int depth = 0,
    String? playlistName,
    String genreStreakType = '',
    int genreStreakCount = 0,
    List<String> playedTitles = const [],
    List<double> recentListenRatios = const [],
    String lastEndReason = '',
    List<String> candidates = const [],
    bool reshuffle = false,
    List<String> excludedTitles = const [],
    String seedTitle = '',
  }) async {
    getNextCalls.add({
      'source': source,
      'count': count,
      'depth': depth,
      'candidates': List<String>.from(candidates),
      'seedTitle': seedTitle,
      'playedTitles': List<String>.from(playedTitles),
      'excludedTitles': List<String>.from(excludedTitles),
      'reshuffle': reshuffle,
      'playlistId': playlistId,
    });

    if (gate != null) await gate!.future;
    if (artificialDelay != null) {
      await Future.delayed(artificialDelay!);
    }

    if (shouldThrowError) {
      throw ShuffleServerError(500);
    }

    final List<String> orderedTitles;
    if (playlistId != null && playlistAnswer != null) {
      orderedTitles = playlistAnswer!;
    } else if (customOrderStrategy != null) {
      orderedTitles = customOrderStrategy!(candidates);
    } else if (candidates.isNotEmpty) {
      orderedTitles = candidates.reversed.toList();
    } else {
      // Reshuffle case without candidates: pick up to 16 library songs not in excludedTitles
      final excludedSet = excludedTitles.toSet();
      orderedTitles = allLibrarySongs
          .where((s) => !excludedSet.contains(s.title))
          .take(16)
          .map((s) => s.title)
          .toList();
    }

    final recs = orderedTitles.mapIndexed((i, title) {
      return createTestRecommendation(
        rank: i + 1,
        title: title,
        artist: 'Test Artist',
      );
    }).toList();

    return NextResponse(
      mode: 'smart',
      source: source,
      queue: recs,
      reshuffle: reshuffle,
    );
  }

  @override
  Future<void> postFeedback(FeedbackRequest request) async {
    feedbackRequests.add(request);
  }

  @override
  Future<void> postImpressions({
    required List<String> shown,
    required List<String> played,
  }) async {}
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => Directory.systemTemp.path,
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (MethodCall methodCall) async => ['wifi'],
    );

    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('hive_smart_shuffle_scenarios');
    Hive.init(dir.path);
    HiveBoxes.auth = await Hive.openBox('auth');
    HiveBoxes.session = await Hive.openBox('session');
    HiveBoxes.prefs = await Hive.openBox('prefs');
    HiveBoxes.audio = await Hive.openBox('audio');

    // Persist default Smart Shuffle setting in Hive so SettingsNotifier initializes with it
    await HiveBoxes.prefs.put(
      HiveBoxes.kShuffleAlgorithm,
      ShuffleAlgorithm.smartLocal.name,
    );
    await HiveBoxes.prefs.put(HiveBoxes.kDataCollectionEnabled, false);
  });

  late MockPlaylistCacheService cache;
  late MockSubsonicService subsonicService;
  late ControlledAudioPlayer player;
  late TestAudioHandler handler;
  late MockListeningEventCollector collector;
  late MockShuffleRepository mockRepo;
  late ProviderContainer container;

  void setupContainer({List<Song>? librarySongs, List<Playlist>? saved, bool offline = false}) {
    cache = MockPlaylistCacheService();
    subsonicService = MockSubsonicService(cache);
    player = ControlledAudioPlayer();
    handler = TestAudioHandler(subsonicService, player: player);
    collector = MockListeningEventCollector();
    mockRepo = MockShuffleRepository();
    if (librarySongs != null) {
      mockRepo.allLibrarySongs = librarySongs;
    }

    container = ProviderContainer(
      overrides: [
        if (offline) isOfflineProvider.overrideWithValue(true),
        audioHandlerProvider.overrideWithValue(handler),
        subsonicServiceProvider.overrideWithValue(subsonicService),
        listenerCollectorProvider.overrideWithValue(collector),
        shuffleRepositoryProvider.overrideWithValue(mockRepo),
        scrobbleServiceProvider.overrideWithValue(MockScrobbleService()),
        if (saved != null) savedPlaylistsStoreProvider.overrideWithValue(_Saved(saved)),
      ],
    );
  }

  tearDown(() {
    container.dispose();
  });

  // Helper to generate a playlist of N songs
  List<Song> generatePlaylist(int count, {String prefix = 'Song'}) {
    return List.generate(
      count,
      (i) => createTestSong(
        id: 'id_$i',
        title: '$prefix ${i.toString().padLeft(2, '0')}',
        artist: 'Test Artist',
        album: 'Album 1',
      ),
    );
  }

  // Simulates a track completing naturally and advancing to nextIndex
  Future<void> simulateNaturalTrackCompletion(
    PlayerNotifier notifier, {
    required int nextIndex,
    required Song finishingSong,
  }) async {
    // Set position to song duration (100% listen ratio)
    player.setPosition(Duration(seconds: finishingSong.duration));
    await Future.delayed(const Duration(milliseconds: 15));

    // Emit completed state and new index
    await player.emitProcessingState(ProcessingState.completed);
    await player.emitCurrentIndex(nextIndex);
    await Future.delayed(const Duration(milliseconds: 25));
  }

  group('Smart Shuffle Lifecycle & Queue Scenarios', () {
    test('play and Next work before ranking; only the remaining tail changes', () async {
      final songs = generatePlaylist(350);
      setupContainer(librarySongs: songs);
      final gate = mockRepo.gate = Completer<void>();
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(songs, shuffle: true).timeout(const Duration(seconds: 2));
      final provisional = List.of(handler.currentQueue);
      final request = mockRepo.getNextCalls.single;
      final sample = request['candidates'] as List<String>;
      expect(player.playing, isTrue);
      expect(gate.isCompleted, isFalse);
      expect(provisional, hasLength(17));
      expect(sample.toSet(), hasLength(150));
      expect(sample, isNot(contains(provisional.first.title)));
      expect(request['count'], 16);
      await notifier.playNext();
      await Future<void>.delayed(Duration.zero);
      expect(handler.currentIndex, 1);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(handler.smartCommits, 1);
      expect(handler.currentQueue.take(2), provisional.take(2));
      expect(handler.currentQueue[2].title, sample.last);
      expect(handler.currentQueue, hasLength(17));
      expect(player.seekCallCount, 0);
      expect(player.playing, isTrue);

      await simulateNaturalTrackCompletion(notifier, nextIndex: 13, finishingSong: handler.currentQueue[1]);
      final refill = mockRepo.getNextCalls.last;
      expect(mockRepo.getNextCalls, hasLength(2));
      expect(refill['count'], 16);
      expect(refill['candidates'], hasLength(150));
      expect(handler.currentQueue.map((s) => s.id).toSet(), hasLength(33));
    });

    test('late reply cannot overwrite a new playlist or pollute its session', () async {
      final songs = generatePlaylist(200);
      setupContainer(librarySongs: songs);
      final gate = mockRepo.gate = Completer<void>();
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(songs, shuffle: true);
      final next = createTestSong(id: 'replacement', title: 'Replacement');
      await notifier.playPlaylist([next], shuffle: true);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(handler.currentQueue, [next]);
      expect(handler.smartCommits, 0);
      expect(container.read(shuffleQueueProvider).batches, isEmpty);
    });

    test('Play Next and append win over a pending response and stay out of refills', () async {
      final songs = generatePlaylist(35);
      setupContainer(librarySongs: songs);
      final gate = mockRepo.gate = Completer<void>();
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(songs, shuffle: true);
      final extras = songs.where((s) => !handler.currentQueue.contains(s)).take(2).toList();
      await notifier.insertNext(extras.first);
      await notifier.addToQueue(extras.last);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(handler.currentQueue[1], extras.first);
      expect(handler.currentQueue.last, extras.last);
      expect(handler.smartCommits, 0);
      await simulateNaturalTrackCompletion(notifier, nextIndex: 15, finishingSong: handler.currentQueue.first);
      expect(handler.currentQueue.map((s) => s.id), unorderedEquals(songs.map((s) => s.id)));
    });

    for (final offline in [true, false]) {
      test('local queue and refill survive ${offline ? "offline" : "failed ranking"}', () async {
        final songs = generatePlaylist(32);
        setupContainer(librarySongs: songs, offline: offline);
        mockRepo.shouldThrowError = true;
        final notifier = container.read(playerProvider.notifier);
        await notifier.playPlaylist([...songs, ...songs], shuffle: true);
        expect(player.playing, isTrue);
        expect(handler.currentQueue, hasLength(17));
        await simulateNaturalTrackCompletion(notifier, nextIndex: 13, finishingSong: handler.currentQueue.first);
        expect(mockRepo.getNextCalls, hasLength(offline ? 0 : 2));
        expect(handler.currentQueue.map((s) => s.id), unorderedEquals(songs.map((s) => s.id)));
      });
    }

    test('displaced songs return to the pool and all IDs appear exactly once', () async {
      final songs = generatePlaylist(47);
      setupContainer(librarySongs: songs);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(songs, shuffle: true);
      await Future<void>.delayed(Duration.zero);
      for (final i in [13, 29]) {
        await simulateNaturalTrackCompletion(notifier, nextIndex: i, finishingSong: handler.currentQueue[i - 1]);
      }
      expect(mockRepo.getNextCalls.map((r) => r['count']), [16, 16, 14]);
      expect(handler.unshuffledQueue, songs);
      expect(handler.currentQueue.map((s) => s.id), unorderedEquals(songs.map((s) => s.id)));
    });

    test('fast skips can refill before the first request completes', () async {
      final songs = generatePlaylist(200);
      setupContainer(librarySongs: songs);
      final gate = mockRepo.gate = Completer<void>();
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(songs, shuffle: true);
      final first = List.of(handler.currentQueue);
      mockRepo.gate = null;
      mockRepo.customOrderStrategy = (sample) => ['unknown', sample.last, sample.last];
      await simulateNaturalTrackCompletion(notifier, nextIndex: 13, finishingSong: first.first);
      expect(handler.currentQueue, hasLength(33));
      expect(handler.smartCommits, 1);
      expect(handler.currentQueue[17].title, mockRepo.getNextCalls.last['candidates'].last);
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(handler.currentQueue.take(17), first);
      expect(handler.smartCommits, 1);
      expect(container.read(shuffleQueueProvider).batches, hasLength(1));
      expect(handler.currentQueue.map((s) => s.id).toSet(), hasLength(33));
    });

    test('Scenario 1: Initial Playback with 16-song batch from large playlist', () async {
      final playlist = generatePlaylist(50);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      // User starts playlist with Smart Shuffle
      await notifier.playPlaylist(
        playlist,
        shuffle: true,
        playlistName: 'Melody Hits',
      );

      final state = container.read(playerProvider);

      // Queue should have: 1 seed song + 16 smart-ordered songs = 17 songs total
      expect(state.queue.length, equals(17));
      expect(state.currentIndex, equals(0));
      expect(state.shuffleMode, isTrue);

      // All 49 remaining songs compete for 16 slots.
      expect(mockRepo.getNextCalls.length, equals(1));
      final firstCall = mockRepo.getNextCalls.first;
      expect(firstCall['count'], equals(16));
      expect(firstCall['candidates'].length, equals(49));

      // Audio handler should match Riverpod state
      expect(handler.currentQueue.length, equals(17));
      expect(handler.currentQueue[0].id, equals(state.currentSong!.id));
    });

    test('Scenario 2: "Play Next" (insertNext) during active Smart Shuffle and subsequent completion', () async {
      final playlist = generatePlaylist(30);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);
      expect(container.read(playerProvider).queue.length, equals(17));

      final activeSong = container.read(playerProvider).currentSong!;
      final userSong = createTestSong(id: 'user_next_1', title: 'User Favorite Track');

      // User taps "Play Next"
      await notifier.insertNext(userSong);

      final stateAfterInsert = container.read(playerProvider);
      expect(stateAfterInsert.queue.length, equals(18));
      // Inserted song must be immediately after current playing song (index 1)
      expect(stateAfterInsert.queue[1].id, equals('user_next_1'));
      expect(stateAfterInsert.queue[0].id, equals(activeSong.id));

      // Natural track completion of active song
      await simulateNaturalTrackCompletion(
        notifier,
        nextIndex: 1,
        finishingSong: activeSong,
      );

      // Now Playing should be the user-inserted song
      final stateAtUserSong = container.read(playerProvider);
      expect(stateAtUserSong.currentIndex, equals(1));
      expect(stateAtUserSong.currentSong!.id, equals('user_next_1'));

      // User song finishes naturally
      await simulateNaturalTrackCompletion(
        notifier,
        nextIndex: 2,
        finishingSong: userSong,
      );

      // Smart shuffle resumes seamlessly with original smart song
      final stateAfterUserSong = container.read(playerProvider);
      expect(stateAfterUserSong.currentIndex, equals(2));
      expect(stateAfterUserSong.currentSong!.id, isNot('user_next_1'));
    });

    test('Scenario 3: Consecutive "Play Next" calls stack in proper reverse order', () async {
      final playlist = generatePlaylist(30);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);

      final songA = createTestSong(id: 'next_A', title: 'Song A');
      final songB = createTestSong(id: 'next_B', title: 'Song B');

      // Tap Play Next on A, then Play Next on B
      await notifier.insertNext(songA);
      await notifier.insertNext(songB);

      final state = container.read(playerProvider);
      // Expected: [Current, Song B, Song A, ...]
      expect(state.queue[1].id, equals('next_B'));
      expect(state.queue[2].id, equals('next_A'));
    });

    test('Scenario 4: "Add to Queue" (addToQueue) appends to tail and preserves order', () async {
      final playlist = generatePlaylist(40);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);
      expect(container.read(playerProvider).queue.length, equals(17));

      final tailSong = createTestSong(id: 'tail_song', title: 'User Tail Song');
      await notifier.addToQueue(tailSong);

      final state = container.read(playerProvider);
      expect(state.queue.length, equals(18));
      expect(state.queue.last.id, equals('tail_song'));
    });

    test('Scenario 5: Multi-Session Marathon (Hearing through 4 batches of 16 songs)', () async {
      // 70 songs playlist = Batch 1 (17) + Refill 1 (16) + Refill 2 (16) + Refill 3 (16) + Refill 4 (5)
      final playlist = generatePlaylist(70);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);
      expect(container.read(playerProvider).queue.length, equals(17));
      expect(mockRepo.getNextCalls.length, equals(1));

      // Advance through songs 0 to 13
      for (int i = 0; i < 13; i++) {
        final current = container.read(playerProvider).queue[i];
        await simulateNaturalTrackCompletion(
          notifier,
          nextIndex: i + 1,
          finishingSong: current,
        );
      }

      // At index 13: remainingAhead = 17 - 1 - 13 = 3 <= 3 -> REFILL 1 triggers
      await Future.delayed(const Duration(milliseconds: 50));

      expect(mockRepo.getNextCalls.length, equals(2),
          reason: 'Refill 1 should have fetched next 16 songs');
      // Queue expands: 17 + 16 = 33 songs
      expect(container.read(playerProvider).queue.length, equals(33));

      // Advance to index 29 (remainingAhead = 33 - 1 - 29 = 3 <= 3) -> REFILL 2 triggers
      for (int i = 13; i < 29; i++) {
        final current = container.read(playerProvider).queue[i];
        await simulateNaturalTrackCompletion(
          notifier,
          nextIndex: i + 1,
          finishingSong: current,
        );
      }

      await Future.delayed(const Duration(milliseconds: 50));
      expect(mockRepo.getNextCalls.length, equals(3),
          reason: 'Refill 2 should have fetched next 16 songs');
      // Queue expands: 33 + 16 = 49 songs
      expect(container.read(playerProvider).queue.length, equals(49));

      // Advance to index 45 (remainingAhead = 49 - 1 - 45 = 3 <= 3) -> REFILL 3 triggers
      for (int i = 29; i < 45; i++) {
        final current = container.read(playerProvider).queue[i];
        await simulateNaturalTrackCompletion(
          notifier,
          nextIndex: i + 1,
          finishingSong: current,
        );
      }

      await Future.delayed(const Duration(milliseconds: 50));
      expect(mockRepo.getNextCalls.length, equals(4),
          reason: 'Refill 3 should have fetched next 16 songs');

      // Total queue songs should now be grown cleanly without dropping active tracks
      final queue4 = container.read(playerProvider).queue;
      expect(queue4.isNotEmpty, isTrue);
      expect(container.read(playerProvider).currentSong, isNotNull);
    });

    test('Scenario 6: User jump near the end (user_selected) does NOT trigger premature refill', () async {
      final playlist = generatePlaylist(40);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);
      expect(mockRepo.getNextCalls.length, equals(1));

      // User jumps directly to song at index 15 (near the end of the 17-song queue)
      await notifier.jumpTo(15);
      await Future.delayed(const Duration(milliseconds: 50));

      // Should NOT fire refill immediately because transition was 'user_selected'
      expect(mockRepo.getNextCalls.length, equals(1),
          reason: 'Direct user jump should not fire instant premature refill');

      // Now let track 15 finish naturally
      final song15 = container.read(playerProvider).queue[15];
      await simulateNaturalTrackCompletion(
        notifier,
        nextIndex: 16,
        finishingSong: song15,
      );
      await Future.delayed(const Duration(milliseconds: 50));

      // Now that it finished naturally, refill should proceed
      expect(mockRepo.getNextCalls.length, equals(2));
    });

    test('Scenario 7: Server 500 error during refill falls back to raw pool order', () async {
      final playlist = generatePlaylist(35);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);
      expect(container.read(playerProvider).queue.length, equals(17));

      // Set server to fail on refill
      mockRepo.shouldThrowError = true;

      // Advance to trigger refill
      for (int i = 0; i < 14; i++) {
        final current = container.read(playerProvider).queue[i];
        await simulateNaturalTrackCompletion(
          notifier,
          nextIndex: i + 1,
          finishingSong: current,
        );
      }
      await Future.delayed(const Duration(milliseconds: 50));

      // Queue should STILL expand with the pool batch even though server failed
      final state = container.read(playerProvider);
      expect(state.queue.length, equals(33),
          reason: 'Fallback should append pool batch unordered on server failure');
      expect(state.currentSong, isNotNull);
    });

    test('Scenario 8: Smart Reshuffle preserves current song and replaces upcoming queue', () async {
      final playlist = generatePlaylist(40);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);
      final playingBeforeReshuffle = container.read(playerProvider).currentSong!;

      final outcome = await notifier.smartReshuffle(library: playlist);
      expect(outcome, ReshuffleOutcome.smart);

      final stateAfter = container.read(playerProvider);

      // Currently playing song is kept at index 0
      expect(stateAfter.currentIndex, equals(0));
      expect(stateAfter.currentSong!.id, equals(playingBeforeReshuffle.id));

      // The current song is banned from the new picks
      final lastCall = mockRepo.getNextCalls.last;
      expect(lastCall['reshuffle'], isTrue);
      expect(lastCall['excludedTitles'].contains(playingBeforeReshuffle.title), isTrue);
    });

    test('Smart Reshuffle also bans the songs already up next, so the queue changes', () async {
      final playlist = generatePlaylist(40);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);
      final before = container.read(playerProvider);
      final upNext = [for (final s in before.queue.skip(before.currentIndex + 1).take(16)) s.title];

      await notifier.smartReshuffle(library: playlist);
      final banned = List<String>.from(mockRepo.getNextCalls.last['excludedTitles'] as List);
      expect(banned, containsAll(upNext), reason: '40 songs leave room to ban all 16 coming up');

      // A second reshuffle bans what the first one put up next.
      final mid = container.read(playerProvider);
      final upNext2 = [for (final s in mid.queue.skip(mid.currentIndex + 1).take(16)) s.title];
      await notifier.smartReshuffle(library: playlist);
      expect(List<String>.from(mockRepo.getNextCalls.last['excludedTitles'] as List), containsAll(upNext2));
    });

    test('A short playlist bans only what still leaves a full batch to pick from', () async {
      final playlist = generatePlaylist(20);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);
      await notifier.smartReshuffle(library: playlist);
      final banned = mockRepo.getNextCalls.last['excludedTitles'] as List;
      // 19 candidates besides the song playing: room to ban 3, plus the current song.
      expect(banned.length, 4);
    });

    test('Scenario 9: Reordering and Removal in Up Next during Smart Shuffle', () async {
      final playlist = generatePlaylist(25);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);

      await notifier.playPlaylist(playlist, shuffle: true);

      final queueBefore = container.read(playerProvider).queue;
      final songAt2 = queueBefore[2];

      // Reorder track from index 2 to index 5
      await notifier.reorderQueue(2, 5);
      final queueAfterReorder = container.read(playerProvider).queue;
      expect(queueAfterReorder[5].id, equals(songAt2.id));

      // Remove track at index 3
      final songAt3 = queueAfterReorder[3];
      await notifier.removeFromQueue(3);
      final queueAfterRemove = container.read(playerProvider).queue;
      expect(queueAfterRemove.any((s) => s.id == songAt3.id), isFalse);
      expect(queueAfterRemove.length, equals(queueBefore.length - 1));
    });
  });

  group('Smart Reshuffle names a saved playlist instead of sending its titles', () {
    Playlist saved(String id, String name, int count) =>
        Playlist(id: id, name: name, comment: '', songCount: count, duration: count * 180);

    Future<List<Map<String, dynamic>>> reshuffle(List<Playlist> kept, {List<String>? answer}) async {
      final playlist = generatePlaylist(40);
      setupContainer(librarySongs: playlist, saved: kept);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(playlist, shuffle: true, playlistName: 'Road trip');
      mockRepo.getNextCalls.clear();
      mockRepo.playlistAnswer = answer;
      expect(await notifier.smartReshuffle(), ReshuffleOutcome.smart);
      return mockRepo.getNextCalls;
    }

    int titleBytes(List<Map<String, dynamic>> calls) =>
        calls.expand((c) => c['candidates'] as List<String>).fold(0, (n, t) => n + t.length);

    test('one request, the playlist id and no titles', () async {
      final calls = await reshuffle(
        [saved('p1', 'Road trip', 40)],
        answer: [for (var i = 39; i >= 0; i--) 'Song ${i.toString().padLeft(2, '0')}'].take(16).toList(),
      );
      expect(calls.length, 1);
      expect(calls.single['source'], 'playlist');
      expect(calls.single['playlistId'], 'p1');
      expect(titleBytes(calls), 0);
      expect(calls.single['reshuffle'], isTrue);
    });

    test('a server that could not read the playlist is asked once more with titles', () async {
      final calls = await reshuffle([saved('p1', 'Road trip', 40)], answer: ['Elsewhere 1', 'Elsewhere 2']);
      expect(calls.length, 2);
      expect(calls.last['source'], 'smart');
      expect(calls.last['playlistId'], isNull);
      expect(calls.last['candidates'], isNotEmpty);
    });

    for (final (why, kept) in [
      ('two playlists share the name', [saved('p1', 'Road trip', 40), saved('p2', 'Road trip', 40)]),
      ('the playlist is smaller than what is playing', [saved('p1', 'Road trip', 5)]),
      ('no playlist has the name (an album, a built queue)', [saved('p1', 'Other', 40)]),
    ]) {
      test('titles are sent when $why', () async {
        final calls = await reshuffle(kept);
        expect(calls.length, 1);
        expect(calls.single['playlistId'], isNull);
        expect(calls.single['candidates'], isNotEmpty);
      });
    }
  });

  group('Shuffle buttons — random vs smart, no races', () {
    List<String> ids(List<Song> q) => [for (final s in q) s.id];

    test('Shuffle toggle is local and instant: never calls /next, even with the Smart style', () async {
      final playlist = generatePlaylist(30);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(playlist);
      final current = container.read(playerProvider).currentSong!;

      await notifier.toggleShuffle();

      final st = container.read(playerProvider);
      expect(mockRepo.getNextCalls, isEmpty);
      expect(st.shuffleMode, isTrue);
      expect(st.currentSong!.id, current.id);
      expect(ids(st.queue).toSet(), ids(playlist).toSet()); // same songs, new order
    });

    test('Smart Reshuffle always asks the server (reshuffle:true) and turns shuffle on', () async {
      final playlist = generatePlaylist(30);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(playlist); // shuffle off
      final current = container.read(playerProvider).currentSong!;

      final outcome = await notifier.smartReshuffle();

      final st = container.read(playerProvider);
      expect(outcome, ReshuffleOutcome.smart);
      expect(mockRepo.getNextCalls.where((c) => c['reshuffle'] == true).length, 1);
      expect(st.shuffleMode, isTrue);
      expect(st.queue.first.id, current.id);
      expect(ids(st.queue).toSet().length, st.queue.length, reason: 'no duplicates');
      // The playlist's songs only — a reshuffle never leaves the context.
      expect(ids(st.queue).every(ids(playlist).contains), isTrue);
    });

    test('Rapid taps share one request (single-flight) — no bursts on the server', () async {
      final playlist = generatePlaylist(30);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(playlist);
      mockRepo.artificialDelay = const Duration(milliseconds: 60);

      final taps = [for (var i = 0; i < 6; i++) notifier.smartReshuffle()];
      expect(notifier.isSmartReshuffling, isTrue);
      expect(container.read(smartReshuffleBusyProvider), isTrue);
      final outcomes = await Future.wait(taps);

      expect(mockRepo.getNextCalls.where((c) => c['reshuffle'] == true).length, 1);
      expect(outcomes.toSet(), {ReshuffleOutcome.smart});
      expect(notifier.isSmartReshuffling, isFalse);
      expect(container.read(smartReshuffleBusyProvider), isFalse);
    });

    test('A queue change while the server thinks wins: stale smart picks are dropped', () async {
      final playlist = generatePlaylist(30);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(playlist);
      mockRepo.artificialDelay = const Duration(milliseconds: 80);

      final pending = notifier.smartReshuffle();
      await Future.delayed(const Duration(milliseconds: 10));
      await notifier.toggleShuffle(); // the listener shuffles randomly meanwhile
      final afterToggle = ids(container.read(playerProvider).queue);

      expect(await pending, ReshuffleOutcome.superseded);
      expect(ids(container.read(playerProvider).queue), afterToggle,
          reason: 'the late server answer must not overwrite the newer queue');
    });

    test('Track advancing during the request: picks are rebased onto the song now playing', () async {
      final playlist = generatePlaylist(30);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(playlist);
      mockRepo.artificialDelay = const Duration(milliseconds: 120);

      final first = container.read(playerProvider).currentSong!;
      final pending = notifier.smartReshuffle();
      await simulateNaturalTrackCompletion(notifier, nextIndex: 1, finishingSong: first);
      final nowPlaying = container.read(playerProvider).currentSong!;
      expect(nowPlaying.id, isNot(first.id));

      expect(await pending, ReshuffleOutcome.smart);
      final st = container.read(playerProvider);
      expect(st.currentIndex, 0);
      expect(st.queue.first.id, nowPlaying.id, reason: 'never jumps back to the old song');
      expect(ids(st.queue).toSet().length, st.queue.length, reason: 'no duplicates');
      expect(handler.currentQueue.first.id, nowPlaying.id);
    });

    test('Server down: falls back to a random shuffle and says so', () async {
      final playlist = generatePlaylist(30);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(playlist);
      final current = container.read(playerProvider).currentSong!;
      mockRepo.shouldThrowError = true;

      expect(await notifier.smartReshuffle(), ReshuffleOutcome.random);
      final st = container.read(playerProvider);
      expect(st.shuffleMode, isTrue);
      expect(st.currentSong!.id, current.id);
      expect(ids(st.queue).toSet(), ids(playlist).toSet());
    });

    test('Concurrent queue edits are serialised: no lost updates', () async {
      final playlist = generatePlaylist(20);
      setupContainer(librarySongs: playlist);
      final notifier = container.read(playerProvider.notifier);
      await notifier.playPlaylist(playlist);

      final extra = [for (var i = 0; i < 5; i++) createTestSong(id: 'x$i', title: 'Extra $i')];
      await Future.wait([
        for (final s in extra) notifier.addToQueue(s),
        notifier.toggleShuffle(),
        notifier.insertNext(createTestSong(id: 'n0', title: 'Next 0')),
      ]);

      final q = ids(container.read(playerProvider).queue);
      expect(q.length, 26);
      expect(q.toSet().length, 26);
      expect(q.toSet(), {...ids(playlist), ...ids(extra), 'n0'});
      expect(q, ids(handler.currentQueue), reason: 'state and audio handler agree');
    });
  });
}
