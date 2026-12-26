// Now Playing, the mini players and the full-screen view with made-up songs,
// covers and sound, for the tests that look at pixels: `ascii_visuals_test.dart`
// (pictures) and `features/ascii_visuals/now_playing_ascii_test.dart` (what a
// picture must never show).

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/core/album_palette.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ascii_visuals/ascii_cover.dart';
import 'package:navivibe/features/ascii_visuals/ascii_screen.dart';
import 'package:navivibe/features/ascii_visuals/ascii_sources.dart';
import 'package:navivibe/features/ascii_visuals/ascii_words.dart';
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
import 'package:navivibe/features/ascii_visuals/surprise_state.dart';
import 'package:navivibe/features/live_sonar/live_sonar_feed.dart';
import 'package:navivibe/features/live_sonar/sonar_sources.dart' show beatFrame;
import 'package:navivibe/lyrics/controllers/lyrics_controller.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/player/artwork.dart';
import 'package:navivibe/player/artwork_field.dart';
import 'package:navivibe/providers/library_provider.dart' show connectivityStreamProvider;
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/now_playing_screen.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/live_sonar.dart';


Song track({String id = 'g', bool credits = false}) => Song(
      id: id,
      title: id == 'g' ? (credits ? 'Afterglow' : 'Hold the Night Open') : 'Paper Boats',
      artist: 'The Paper Lanterns',
      composer: credits ? 'Lumen' : '',
      album: 'Made up',
      coverArt: id,
      duration: 243,
      track: 1,
      year: 2024,
      suffix: 'flac',
      bitRate: 1411,
      bitDepth: 24,
      samplingRate: 96000,
    );

enum Tone { sunset, bright, grey, dark, pale, festival }

/// Lanterns, tiles and confetti, as busy at the foot as at the head.
Future<ui.Image> _drawFestival(int px) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(px / 100);
  final r = math.Random(4);
  c.drawRect(
    const Rect.fromLTWH(0, 0, 100, 100),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(60, 100),
          const [Color(0xFF1C2A6B), Color(0xFF8A2D7E), Color(0xFFF0803C)], const [0, 0.5, 1]),
  );
  const inks = [Color(0xFFFFC93C), Color(0xFFE8443A), Color(0xFF2FC3B5), Color(0xFFF58AB8), Color(0xFF7ED957), Color(0xFF4AA3FF)];
  for (var x = 0; x < 10; x++) {
    for (var y = 0; y < 3; y++) {
      c.drawRect(Rect.fromLTWH(x * 10, 70 + y * 10, 10, 10), Paint()..color = inks[(x * 2 + y * 3) % 6]);
      c.drawCircle(Offset(x * 10 + 5, 75 + y * 10), 3, Paint()..color = const Color(0xFFFFF6E0));
    }
  }
  for (final (x, y, s) in [(24.0, 30.0, 13.0), (58.0, 20.0, 9.0), (76.0, 44.0, 15.0), (44.0, 52.0, 9.0), (10.0, 58.0, 7.0)]) {
    final ink = inks[r.nextInt(6)];
    c.drawLine(Offset(x, 0), Offset(x, y - s), Paint()..color = const Color(0xFFFFF6E0)..strokeWidth = 0.7);
    c.drawOval(Rect.fromCenter(center: Offset(x, y), width: s * 1.7, height: s * 2), Paint()..color = ink);
    c.drawOval(Rect.fromCenter(center: Offset(x - s * 0.2, y), width: s * 0.6, height: s * 1.6), Paint()..color = const Color(0x99FFFFFF));
  }
  for (var i = 0; i < 90; i++) {
    c.drawCircle(Offset(r.nextDouble() * 100, r.nextDouble() * 70), 0.8, Paint()..color = inks[i % 6]);
  }
  final picture = rec.endRecording();
  final image = await picture.toImage(px, px);
  picture.dispose();
  return image;
}

/// A made-up cover with a clear subject: a lamp over dark hills, a low sun, or
/// (the same source at each exposure, so they compare) washed out, dark or grey.
/// [Tone.festival] is the hard one: full of colour and detail to its very edges.
Future<ui.Image> drawCover({required int px, required Tone tone}) async {
  if (tone == Tone.festival) return _drawFestival(px);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(px / 100);
  final bright = tone == Tone.bright;
  final grey = tone == Tone.grey;
  final pale = tone == Tone.pale;
  final scale = pale || tone == Tone.dark ? 0.14 : 1.0;
  final bias = pale ? 219.0 : 0.0;
  if (grey || scale < 1) {
    const luminance = [0.2126, 0.7152, 0.0722];
    final filter = ColorFilter.matrix([
      for (var i = 0; i < 3; i++) ...[
        for (var j = 0; j < 3; j++) grey ? luminance[j] : (i == j ? scale : 0.0),
        0, bias,
      ],
      0, 0, 0, 1, 0,
    ]);
    c.saveLayer(const Rect.fromLTWH(0, 0, 100, 100), Paint()..colorFilter = filter);
  }
  final sky = bright ? const [Color(0xFFFFFFFF), Color(0xFFF6E7C8)] : const [Color(0xFF16284E), Color(0xFFD9684A)];
  c.drawRect(
    const Rect.fromLTWH(0, 0, 100, 100),
    Paint()..shader = ui.Gradient.linear(const Offset(0, 0), const Offset(0, 80), sky),
  );
  c.drawCircle(const Offset(64, 40), 19, Paint()..color = bright ? const Color(0xFFE0452F) : const Color(0xFFFFE2A6));
  c.drawPath(
    Path()..moveTo(0, 74)..lineTo(26, 48)..lineTo(47, 70)..lineTo(66, 56)..lineTo(100, 82)..lineTo(100, 100)..lineTo(0, 100)..close(),
    Paint()..color = const Color(0xFF0E1424),
  );
  final ink = Paint()..color = bright ? const Color(0xFF20242E) : const Color(0xFFF4F4F4);
  c.drawRect(const Rect.fromLTWH(22, 26, 3, 60), ink);
  c.drawCircle(const Offset(23.5, 24), 8, ink);
  if (grey || scale < 1) c.restore();
  final picture = rec.endRecording();
  try {
    return await picture.toImage(px, px);
  } finally {
    picture.dispose();
  }
}

class _Audio extends Fake implements AudioPlayer {
  _Audio(this._player);
  final _Player _player;
  @override
  bool get playing => _player.now.isPlaying;
  @override
  Duration get position => const Duration(seconds: 71);
  @override
  Stream<Duration> get positionStream => Stream.value(position);
  @override
  Duration? get duration => null;
  @override
  Stream<Duration?> get durationStream => const Stream.empty();
  @override
  double get volume => 0.6;
  @override
  Stream<double> get volumeStream => Stream.value(0.6);
}

class _Player extends StateNotifier<PlayerState> implements PlayerNotifier {
  _Player(super.state);
  PlayerState get now => state;
  @override
  late final AudioPlayer player = _Audio(this);

  void change({List<Song>? queue, int? index, bool? playing}) =>
      state = state.copyWith(queue: queue, currentIndex: index, isPlaying: playing);
  @override
  Future<void> playNext() async => change(index: state.currentIndex + 1);
  @override
  String? get currentPlaylistName => null;
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

class _Settings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _Settings() : super(const SettingsState(serverUrl: 'https://music.example', username: 'u', password: 'p'));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Subsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => 'cover://$id';
}

class _Art extends NowPlayingArtworkNotifier {
  final ArtworkData data;
  _Art(this.data);
  @override
  ArtworkData? build() => data;
}

class _NoLyrics extends LyricsController {
  @override
  LyricsState build() => const LyricsState(status: LyricsStatus.empty);
}

/// The surprise at a moment the test chooses; its rules have their own tests.
class HeldSurprise extends SurpriseController {
  HeldSurprise(this.trackId, this.cover, this._elapsed);
  final String trackId;
  final AsciiCover cover;
  Duration _elapsed;

  @override
  SurpriseState? build() => _at();

  SurpriseState _at({bool running = true, Duration? left}) => SurpriseState(
        trackId: trackId,
        cover: cover,
        running: running && left == null,
        leaving: left != null,
        elapsed: () => _elapsed,
        left: () => left ?? Duration.zero,
      );

  void hold(Duration at, {bool running = true, Duration? left}) {
    _elapsed = at;
    state = _at(running: running, left: left);
  }

  void clear() => state = null;
}

/// Never: a player for tests that have no library to look favourites up in.
class NoSurprise extends SurpriseController {
  @override
  SurpriseState? build() => null;
}

/// The words of the lyrics scene; a test may change them as it goes.
final rigWords = StateProvider<AsciiWords>((ref) => AsciiWords.line('Hold the night open', next: 'Until the morning finds us'));

class AsciiRig {
  AsciiRig._(this.tester);
  final WidgetTester tester;
  late final _Player _player;
  late final AlbumPalette palette;
  late final ProviderContainer scope;
  HeldSurprise? surprise;
  late final ui.Image _art;
  final ValueNotifier<SonarFrame> _feed = ValueNotifier(SonarFrame.silent);

  static const Size phone = Size(390, 844), wide = Size(1280, 800);

  /// The phone's status bar, in logical pixels.
  static const double statusBar = 47;

  static Future<AsciiRig> mount(
    WidgetTester tester, {
    required Size size,
    required Widget home,
    NowPlayingVisual visual = NowPlayingVisual.ascii,
    AsciiSceneKind scene = AsciiSceneKind.relief,
    bool playing = true,
    Tone tone = Tone.sunset,
    bool credits = false,

    /// A second song after this one, with the bright cover.
    bool next = false,
    Duration? surpriseAt,
    bool popout = false,
    bool reduced = false,
    int coverPx = 600,
    AsciiWords? words,
  }) async {
    final rig = AsciiRig._(tester);
    debugDisableShadows = false;
    final dpr = size.width > 700 ? 1.0 : 2.0;
    PlatformUtils.debugDesktopOverride = size.width > 700 || popout;
    tester.view.physicalSize = size * dpr;
    tester.view.devicePixelRatio = dpr;
    if (dpr == 2 && (home is NowPlayingScreen || home is AsciiScreen)) {
      tester.view.padding = const FakeViewPadding(top: statusBar * 2, bottom: 68);
    }
    addTearDown(tester.view.reset);
    addTearDown(() {
      debugCoverImageOverride = null;
      PlatformUtils.debugDesktopOverride = null;
    });

    final song = track(credits: credits), second = track(id: 'n', credits: credits);
    late AsciiCover cover, cover2;
    late ArtworkData art;
    await tester.runAsync(() async {
      await ArtworkField.precache();
      Future<Uint8List> png(Tone tone) async {
        final image = await drawCover(px: coverPx, tone: tone);
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
        image.dispose();
        return bytes;
      }

      Future<AsciiCover> read(Song song, Tone tone) async {
        final image = await drawCover(px: 160, tone: tone);
        final cover = AsciiCover.fromRgba(coverCacheKey(song), Uint8List.sublistView((await image.toByteData())!), 160);
        image.dispose();
        return cover;
      }

      final first = await png(tone), other = await png(Tone.bright);
      debugCoverImageOverride = (url, key) => MemoryImage(url.startsWith('cover://n') ? other : first);
      cover = await read(song, tone);
      cover2 = await read(second, Tone.bright);
      final tiny = await drawCover(px: 64, tone: tone);
      final palette = albumPaletteFromInts(extractAlbumPalette(Uint8List.sublistView((await tiny.toByteData())!)));
      art = ArtworkData(key: coverCacheKey(song), image: tiny, palette: palette);
    });
    rig
      .._art = art.image
      ..palette = art.palette;
    if (surpriseAt != null) rig.surprise = HeldSurprise(song.id, cover, surpriseAt);
    final tokens = AppThemeTokens.fromPalette(art.palette);
    rig._player = _Player(PlayerState(
      queue: [song, if (next) second],
      currentIndex: 0,
      isPlaying: playing,
      shuffleMode: false,
      autoplayMode: false,
      repeatMode: LoopMode.off,
      starredIds: surpriseAt == null ? const [] : [song.id],
      syncMode: SyncMode.activeHere,
    ));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playerProvider.overrideWith((ref) => rig._player),
        settingsProvider.overrideWith((ref) => _Settings()),
        connectivityStreamProvider.overrideWith((ref) => const Stream.empty()),
        subsonicServiceProvider.overrideWithValue(_Subsonic()),
        nowPlayingArtworkProvider.overrideWith(() => _Art(art)),
        if (popout) coverPaletteProvider(song.coverArt).overrideWithValue(AsyncData(art.palette)),
        surpriseProvider.overrideWith(() => rig.surprise ?? NoSurprise()),
        lyricsControllerProvider.overrideWith(_NoLyrics.new),
        sonarFeedProvider.overrideWithValue(rig._feed),
        asciiCoverProvider.overrideWith(
            (ref) => ref.watch(playerProvider.select((s) => s.currentSong?.id)) == second.id ? cover2 : cover),
        asciiWordsProvider.overrideWith((ref) => ref.watch(rigWords)),
        visualStoreProvider.overrideWithValue(MapVisualStore({
          VisualStore.visualKey: (surpriseAt == null ? visual : NowPlayingVisual.cover).name,
          VisualStore.sceneKey: scene.name,
        })),
      ],
      child: ThemeTokens(
        tokens: tokens,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(tokens),
          builder: (context, child) => reduced
              ? MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!)
              : child!,
          home: home,
        ),
      ),
    ));
    rig.scope = ProviderScope.containerOf(tester.element(find.byWidget(home)), listen: false);
    if (words != null) rig.scope.read(rigWords.notifier).state = words;
    await rig.settleImages();
    return rig;
  }

  /// Lets plain covers decode, outside the fake clock.
  Future<void> settleImages() async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump();
    }
  }

  /// Plays the song's beat (120 a minute) from one second to another.
  Future<void> run(double from, double to) async {
    for (var f = (from * 30).round(); f < (to * 30).round(); f++) {
      _feed.value = beatFrame(position: Duration(microseconds: f * 1000000 ~/ 30), bpm: 120)!;
      await tester.pump(const Duration(microseconds: 33400));
    }
  }

  void skip() => _player.change(index: 1);
  void playing(bool on) => _player.change(playing: on);

  Future<ScreenPixels> look() async {
    late ScreenPixels out;
    await tester.runAsync(() async {
      final image = await captureImage(tester.element(find.byType(MaterialApp)));
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      out = ScreenPixels(bytes, image.width, image.width / (tester.view.physicalSize.width / tester.view.devicePixelRatio));
      image.dispose();
    });
    return out;
  }

  Future<void> close() async {
    debugDisableShadows = true;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    _feed.dispose();
    _art.dispose();
  }
}

/// A picture of the screen, read in logical pixels.
class ScreenPixels {
  ScreenPixels(this._rgba, this._width, this._scale);
  final Uint8List _rgba;
  final int _width;
  final double _scale;

  Color at(double x, double y) {
    final i = ((y * _scale).floor() * _width + (x * _scale).floor()) * 4;
    return Color.fromARGB(255, _rgba[i], _rgba[i + 1], _rgba[i + 2]);
  }

  /// Every pixel in [area].
  Iterable<Color> within(Rect area) sync* {
    for (var y = area.top; y < area.bottom; y += 1 / _scale) {
      for (var x = area.left; x < area.right; x += 1 / _scale) {
        yield at(x, y);
      }
    }
  }
}
