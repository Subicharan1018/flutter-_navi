import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/database/app_database.dart';
import 'package:navivibe/features/ascii_visuals/ascii_cover.dart';
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
import 'package:navivibe/features/ascii_visuals/surprise_state.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';

class _Audio extends Fake implements AudioPlayer {
  final processing = StreamController<ProcessingState>.broadcast(sync: true);
  final jumps = StreamController<PositionDiscontinuity>.broadcast(sync: true);

  @override
  Duration position = Duration.zero;
  @override
  Stream<ProcessingState> get processingStateStream => processing.stream;
  @override
  Stream<PositionDiscontinuity> get positionDiscontinuityStream => jumps.stream;
}

class _Player extends StateNotifier<PlayerState> implements PlayerNotifier {
  _Player()
    : super(
        const PlayerState(
          queue: [],
          currentIndex: 0,
          isPlaying: false,
          shuffleMode: false,
          autoplayMode: false,
          repeatMode: LoopMode.off,
          starredIds: [],
        ),
      );
  @override
  final _Audio player = _Audio();

  void start(String id, {bool starred = true, Duration? position}) {
    if (position != null) player.position = position;
    final song = Song(
      id: id,
      title: 'Track',
      artist: 'Artist',
      album: 'Album',
      coverArt: id,
      duration: 180,
      track: 1,
      year: 2024,
      starred: starred,
    );
    state = state.copyWith(queue: [song], isPlaying: true);
  }

  void playing(bool value) => state = state.copyWith(isPlaying: value);

  @override
  void dispose() {
    player.processing.close();
    player.jumps.close();
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(invocation.toString());
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late _Player player;
  late DateTime now;
  late Map<String, Object?> prefs;
  late ProviderContainer container;
  late Future<bool> Function() power;
  late Future<AsciiCover?> Function(String id) cover;

  /// Opens the app. [underway]: with a song already 19 seconds in.
  void launch({bool underway = false, AppDatabase? db}) {
    player = _Player();
    if (underway) {
      player.start('a');
      player.player.position = const Duration(seconds: 19);
    }
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) => db ?? (throw StateError('a starred song needs no database'))),
        visualStoreProvider.overrideWithValue(MapVisualStore(prefs)),
        playerProvider.overrideWith((_) => player),
        surpriseProvider.overrideWith(() => SurpriseController(
              now: () => now,
              batterySaver: () => power(),
              cover: (ref, song) => cover(song.id),
            )),
      ],
    );
    container.listen(surpriseProvider, (_, _) {});
  }

  SurpriseState? active() => container.read(surpriseProvider);
  SurpriseController controller() => container.read(surpriseProvider.notifier);
  void life(List<AppLifecycleState> states) => states.forEach(binding.handleAppLifecycleStateChanged);
  void hide() => life([AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
  void reveal() => life([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);

  setUp(() {
    now = DateTime.utc(2026);
    prefs = {};
    power = () async => false;
    cover = (id) async => AsciiCover.record(id);
  });

  /// A test in fake time: [pass] moves the wall clock and the timers together.
  void timed(String name, Future<void> Function(WidgetTester tester, Future<void> Function([Duration]) pass) body) {
    testWidgets(name, (tester) async {
      life([AppLifecycleState.resumed]);
      launch();
      Future<void> pass([Duration by = const Duration(milliseconds: 1)]) async {
        now = now.add(by);
        await tester.pump(by);
      }

      await pass();
      await body(tester, pass);
      container.dispose();
    });
  }

  const second = Duration(seconds: 1), minute = Duration(minutes: 1), hour = Duration(hours: 1);

  timed('only one that was really seen spends the six hours, and a restart does not give them back', (tester, pass) async {
    player.start('a');
    await pass();
    expect(active()?.shown, isFalse, reason: 'ready, not yet painted');
    expect(active()!.amount, 0);
    player.start('b');
    await pass();
    controller().seen('a');
    expect(active()?.shown, isFalse, reason: 'that was the old song');
    expect(prefs, isEmpty);
    controller().seen('b');
    expect(active()?.shown, isTrue);
    final spent = prefs[SurpriseController.lastShownKey];
    expect(spent, now.millisecondsSinceEpoch);

    // Another surface paints it a little later: still the same one.
    await pass(second);
    controller().seen('b');
    expect(prefs[SurpriseController.lastShownKey], spent);
    expect(active()!.elapsed, second);

    container.dispose();
    launch();
    await pass(hour * 6 - second - minute);
    player.start('c');
    await pass();
    expect(active(), isNull, reason: 'a minute early');
    await pass(minute);
    player.start('d');
    await pass();
    expect(active()?.trackId, 'd');
  });

  timed('nobody saw it in time: the moment passes and nothing is spent', (tester, pass) async {
    player.start('a');
    await pass();
    expect(active(), isNotNull);
    await pass(const Duration(milliseconds: 3100));
    expect(active(), isNull);
    controller().seen('a');
    expect(active(), isNull);
    expect(prefs, isEmpty);
    player.start('b');
    await pass();
    expect(active()?.trackId, 'b');
  });

  timed('a clock set back does not lock it out', (tester, pass) async {
    prefs[SurpriseController.lastShownKey] = now.add(const Duration(days: 400)).millisecondsSinceEpoch;
    player.start('a');
    await pass();
    expect(active(), isNotNull);
  });

  timed('it turns in two seconds; pausing freezes it at once and playing carries on from there', (tester, pass) async {
    player.start('a');
    await pass();
    controller().seen('a');
    await pass(const Duration(milliseconds: 530));
    expect(active()!.turning, isTrue);
    final amount = active()!.amount;
    expect(amount, inExclusiveRange(0, 1));
    player.playing(false);
    await pass(minute * 7);
    expect(active()!.running, isFalse);
    expect(active()!.turning, isFalse, reason: 'nothing left to draw');
    expect(active()!.elapsed, const Duration(milliseconds: 530));
    expect(active()!.amount, amount);
    player.playing(true);
    await pass(const Duration(milliseconds: 280));
    expect(active()!.elapsed, const Duration(milliseconds: 810));
    await pass(const Duration(milliseconds: 1200));
    expect(active()!.amount, 1);
    expect(active()!.turning, isFalse);
  });

  timed('a skip turns it back smoothly and then leaves nothing', (tester, pass) async {
    player.start('a');
    await pass();
    controller().seen('a');
    await pass(second * 5);
    player.start('b', starred: false, position: Duration.zero);
    await pass(Duration.zero);
    expect(active()!.trackId, 'a');
    expect(active()!.leaving, isTrue);
    expect(active()!.amount, 1, reason: 'no jump');
    var last = 1.0;
    for (var i = 0; i < 6; i++) {
      await pass(const Duration(milliseconds: 100));
      expect(active()!.amount, lessThan(last));
      last = active()!.amount;
    }
    await pass(const Duration(milliseconds: 60));
    expect(active()!.amount, 0);
    await pass(const Duration(milliseconds: 60));
    expect(active(), isNull);
  });

  timed('skipped halfway through turning, it goes back from where it was', (tester, pass) async {
    player.start('a');
    await pass();
    controller().seen('a');
    await pass(second);
    final amount = active()!.amount;
    controller().dismiss();
    expect(active()!.amount, amount);
    controller().dismiss();
    await pass(second);
    expect(active(), isNull);
  });

  timed('a song that began out of sight is not replayed on return', (tester, pass) async {
    hide();
    player.start('a');
    await pass();
    expect(active(), isNull);
    reveal();
    await pass();
    expect(active(), isNull);
    expect(prefs, isEmpty);
  });

  timed('hidden before it was seen, it is dropped; hidden after, it waits', (tester, pass) async {
    player.start('a');
    await pass();
    hide();
    expect(active(), isNull);
    reveal();
    await pass();
    expect(active(), isNull);
    expect(prefs, isEmpty);

    player.start('b');
    await pass();
    controller().seen('b');
    await pass(const Duration(milliseconds: 400));
    hide();
    await pass(minute);
    expect(active()!.running, isFalse);
    expect(active()!.turning, isFalse);
    expect(active()!.elapsed, const Duration(milliseconds: 400));
    reveal();
    expect(active()!.running, isTrue);
    expect(active()!.elapsed, const Duration(milliseconds: 400));
  });

  timed('an unfocused desktop window is still in sight', (tester, pass) async {
    life([AppLifecycleState.inactive]);
    player.start('a');
    await pass();
    expect(active(), isNotNull);
    life([AppLifecycleState.resumed]);
  });

  timed('reduced motion, in the app or the system, leaves it out', (tester, pass) async {
    prefs[HiveBoxes.kMotionLevel] = 'reduced';
    player.start('a');
    await pass();
    expect(active(), isNull);
    prefs.clear();
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    player.start('b');
    await pass();
    expect(active(), isNull);
    expect(prefs, isEmpty);
  });

  timed('so does a battery saver', (tester, pass) async {
    power = () async => true;
    player.start('a');
    await pass();
    expect(active(), isNull);
    expect(prefs, isEmpty);
  });

  timed('and characters already on; choosing a visual ends it without changing the choice', (tester, pass) async {
    final visual = container.read(nowPlayingVisualProvider.notifier);
    visual.choose(NowPlayingVisual.ascii);
    player.start('a');
    await pass();
    expect(active(), isNull);
    expect(container.read(nowPlayingVisualProvider), NowPlayingVisual.ascii);

    visual.choose(NowPlayingVisual.cover);
    player.start('b');
    await pass();
    controller().seen('b');
    expect(container.read(nowPlayingVisualProvider), NowPlayingVisual.cover);
    visual.choose(NowPlayingVisual.sonar);
    expect(active()!.leaving, isTrue);
    await pass(second);
    expect(active(), isNull);
    expect(container.read(nowPlayingVisualProvider), NowPlayingVisual.sonar);
  });

  timed('repeat-one ends it and never starts it again, however long the song goes round', (tester, pass) async {
    player.start('a');
    await pass();
    controller().seen('a');
    await pass(minute * 3);
    final event = PlaybackEvent(currentIndex: 0);
    player.player.jumps.add(PositionDiscontinuity(PositionDiscontinuityReason.autoAdvance, event, event));
    await pass(second);
    expect(active(), isNull);
    await pass(hour * 7);
    player.player.jumps.add(PositionDiscontinuity(PositionDiscontinuityReason.autoAdvance, event, event));
    player.playing(false);
    player.playing(true);
    await pass();
    expect(active(), isNull);
  });

  timed('seeking within the song does not end it', (tester, pass) async {
    player.start('a');
    await pass();
    controller().seen('a');
    final event = PlaybackEvent(currentIndex: 0);
    player.player.jumps.add(PositionDiscontinuity(PositionDiscontinuityReason.seek, event, event));
    expect(active()!.leaving, isFalse);
  });

  timed('the last song ending brings the cover back', (tester, pass) async {
    player.start('a');
    await pass();
    controller().seen('a');
    await pass(second * 3);
    player.player.processing.add(ProcessingState.completed);
    expect(active()!.leaving, isTrue);
    await pass(second);
    expect(active(), isNull);
  });

  timed('opening the app in the middle of a song is not its start', (tester, pass) async {
    container.dispose();
    launch(underway: true);
    await pass();
    expect(active(), isNull);
    player.start('b', position: Duration.zero);
    await pass();
    expect(active()?.trackId, 'b');
  });

  timed('an answer that comes late cannot bring back an earlier song', (tester, pass) async {
    final check = Completer<bool>();
    power = () => check.future;
    player.start('a');
    await pass();
    player.start('b');
    await pass();
    check.complete(false);
    await pass();
    expect(active()?.trackId, 'b');

    final slow = Completer<AsciiCover?>();
    cover = (id) => id == 'c' ? slow.future : Future.value(AsciiCover.record(id));
    player.start('c');
    await pass();
    player.playing(false);
    slow.complete(AsciiCover.record('c'));
    await pass();
    expect(active(), isNull, reason: 'paused by the time it was ready');
  });

  timed('no cover on the device, or a failure, means no surprise and nothing spent', (tester, pass) async {
    cover = (id) async => null;
    player.start('a');
    await pass();
    expect(active(), isNull);
    cover = (id) => Future.error(StateError('unreadable'));
    player.start('b');
    await pass();
    expect(active(), isNull);
    expect(prefs, isEmpty);
  });

  timed('the manual trigger ignores the six hours and does not spend them', (tester, pass) async {
    final last = prefs[SurpriseController.lastShownKey] = now.millisecondsSinceEpoch - 1000;
    player.start('a');
    await pass();
    expect(active(), isNull);
    controller().debugTrigger();
    await pass();
    controller().seen('a');
    expect(active()!.shown, isTrue);
    expect(prefs[SurpriseController.lastShownKey], last);
  });

  test('favourites are the stars and the 25 most played with at least ten plays, from the device', () async {
    life([AppLifecycleState.resumed]);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    Future<void> add(String id, int plays, {bool star = false}) => db.into(db.songMetadata).insert(
          SongMetadataCompanion.insert(
            songId: id,
            trackName: 'Track',
            artistName: 'Artist',
            albumName: 'Album',
            durationSec: 120,
            playCount: Value(plays),
            starred: Value(star),
            updatedAt: 1,
          ),
        );
    await add('nine', 9);
    await add('ten', 10);
    await add('star', 0, star: true);
    expect(await isCachedFavourite(db, 'nine'), isFalse);
    expect(await isCachedFavourite(db, 'ten'), isTrue);
    expect(await isCachedFavourite(db, 'unknown'), isFalse);
    for (var i = 0; i < 25; i++) {
      await add('top-$i', i + 11);
    }
    expect(await isCachedFavourite(db, 'ten'), isFalse, reason: 'now the 26th');
    expect(await isCachedFavourite(db, 'star'), isTrue);
    expect(await isCachedFavourite(db, 'top-0'), isTrue);

    launch(db: db);
    addTearDown(() => container.dispose());
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await db.customSelect('SELECT 1').get();
        await Future<void>.delayed(Duration.zero);
      }
    }

    player.start('nine', starred: false);
    await settle();
    expect(active(), isNull);
    expect(prefs, isEmpty);
    player.start('top-3', starred: false);
    await settle();
    expect(active()?.trackId, 'top-3');
  });
}
