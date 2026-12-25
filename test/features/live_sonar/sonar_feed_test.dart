import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
import 'package:navivibe/features/live_sonar/live_sonar_feed.dart';
import 'package:navivibe/models/catalog.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/catalog_provider.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/widgets/instruments/live_sonar.dart';

class _Audio extends Fake implements AudioPlayer {
  Duration pos = const Duration(milliseconds: 250);
  @override
  Duration get position => pos;
}

class _Player extends StateNotifier<PlayerState> implements PlayerNotifier {
  final _Audio audio = _Audio();
  _Player(super.state);
  @override
  AudioPlayer get player => audio;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Catalog extends CatalogNotifier {
  final double? bpm;
  _Catalog(this.bpm);
  @override
  Future<CatalogDocument> build() async =>
      CatalogDocument(songs: {'s1': CatalogSong(id: 's1', bpm: bpm, beatOffset: 0.25)});
}

void main() {
  PlayerState state(bool playing) => PlayerState(
        queue: [Song(id: 's1', title: 'T', artist: 'A', album: 'B', coverArt: 's1', duration: 200, track: 1, year: 2024)],
        currentIndex: 0,
        isPlaying: playing,
        shuffleMode: false,
        autoplayMode: false,
        repeatMode: LoopMode.off,
        starredIds: const [],
      );

  Future<ProviderContainer> container({
    required bool on,
    bool playing = true,
    double? bpm = 120,
    NowPlayingVisual visual = NowPlayingVisual.sonar,
  }) async {
    final c = ProviderContainer(overrides: [
      playerProvider.overrideWith((ref) => _Player(state(playing))),
      catalogProvider.overrideWith(() => _Catalog(bpm)),
      visualStoreProvider.overrideWithValue(MapVisualStore({if (on) VisualStore.visualKey: visual.name})),
    ]);
    await c.read(catalogProvider.future);
    addTearDown(c.dispose);
    return c;
  }

  test('off: the feed rests', () async {
    final c = await container(on: false);
    expect(c.read(sonarFeedProvider).value.mode, SonarMode.idle);
  });

  test('on, playing, with a tempo and no live sound: it follows the beat', () async {
    final c = await container(on: true);
    final feed = c.read(sonarFeedProvider);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(feed.value.mode, SonarMode.beat);
    expect(feed.value.level, greaterThan(0.5), reason: '0.25 s is exactly on the first beat');
  });

  test('on but paused: it rests', () async {
    final c = await container(on: true, playing: false);
    final feed = c.read(sonarFeedProvider);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(feed.value.mode, SonarMode.idle);
  });

  test('on, playing, no tempo: it rests rather than inventing a beat', () async {
    final c = await container(on: true, bpm: null);
    final feed = c.read(sonarFeedProvider);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(feed.value.mode, SonarMode.idle);
  });

  Future<bool> runs(ProviderContainer c) async {
    final feed = c.read(sonarFeedProvider);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    return feed.value.mode == SonarMode.beat;
  }

  test('each visual turns the one feed on, and the plain cover turns it off', () async {
    final c = await container(on: true, visual: NowPlayingVisual.ascii);
    expect(await runs(c), isTrue);
    c.read(nowPlayingVisualProvider.notifier).choose(NowPlayingVisual.sonar);
    expect(await runs(c), isTrue);
    c.read(nowPlayingVisualProvider.notifier).choose(NowPlayingVisual.cover);
    expect(await runs(c), isFalse);
  });

  test('the full-screen view turns the feed on over a plain cover, and off when it closes', () async {
    final c = await container(on: false);
    expect(await runs(c), isFalse);
    c.read(asciiScreenOpenProvider.notifier).set(true);
    expect(await runs(c), isTrue);
    c.read(asciiScreenOpenProvider.notifier).set(false);
    expect(await runs(c), isFalse);
  });

  test('with nobody watching it stops, and starts again for the next reader', () async {
    final c = await container(on: true);
    final sub = c.listen(sonarFeedProvider, (_, _) {});
    // The session answer arrives a moment later and renews the feed.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    var frames = 0;
    sub.read().addListener(() => frames++);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(frames, greaterThan(2));
    sub.close();
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    frames = 0;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(frames, 0);
    final again = c.listen(sonarFeedProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(frames, greaterThan(2));
    again.close();
  });
}
