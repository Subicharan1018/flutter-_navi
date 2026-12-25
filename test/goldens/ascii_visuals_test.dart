// The ASCII visuals at fixed moments of a made-up song: on Now Playing (phone,
// square cover, wide) and full screen (every scene, phone and wide). The song
// is a 120 bpm beat stepped by the fake clock, so every run draws the same
// characters in the same places.
//
//   flutter test test/goldens/ascii_visuals_test.dart --update-goldens

@Tags(['golden'])
library;

import 'dart:async';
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
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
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

import 'golden_fonts.dart';

final _song = Song(
  id: 'g', title: 'Hold the Night Open', artist: 'The Paper Lanterns', album: 'Made up', coverArt: 'g',
  duration: 243, track: 1, year: 2024, suffix: 'flac', bitRate: 1411, bitDepth: 24, samplingRate: 96000,
);

/// A made-up cover with a clear subject: a lamp over dark hills, a low sun.
Future<ui.Image> _drawCover({required int px, bool bright = false}) {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(px / 100);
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
  return rec.endRecording().toImage(px, px);
}

class _Audio extends Fake implements AudioPlayer {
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
  @override
  final AudioPlayer player = _Audio();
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

const _phone = Size(390, 844), _wide = Size(1280, 800);

void main() {
  setUpAll(loadGoldenFonts);
  tearDown(() {
    debugCoverImageOverride = null;
    PlatformUtils.debugDesktopOverride = null;
  });

  Future<void> shot(
    WidgetTester tester,
    String name, {
    required Size size,
    required Widget home,
    AsciiSceneKind scene = AsciiSceneKind.relief,
    double seconds = 3.1, // just after a beat
    bool playing = true,
    bool bright = false,
    int coverPx = 600,
    Future<void> Function()? then,
  }) async {
    debugDisableShadows = false;
    final dpr = size.width > 700 ? 1.0 : 2.0;
    PlatformUtils.debugDesktopOverride = size.width > 700;
    tester.view.physicalSize = size * dpr;
    tester.view.devicePixelRatio = dpr;
    if (dpr == 2) tester.view.padding = const FakeViewPadding(top: 94, bottom: 68);
    addTearDown(tester.view.reset);

    late AsciiCover cover;
    late ArtworkData art;
    await tester.runAsync(() async {
      await ArtworkField.precache();
      final image = await _drawCover(px: coverPx, bright: bright);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      debugCoverImageOverride = (url, key) => MemoryImage(png);
      final small = await _drawCover(px: 160, bright: bright);
      cover = AsciiCover.fromRgba('g', Uint8List.sublistView((await small.toByteData())!), 160);
      final tiny = await _drawCover(px: 64, bright: bright);
      final palette = albumPaletteFromInts(extractAlbumPalette(Uint8List.sublistView((await tiny.toByteData())!)));
      art = ArtworkData(key: coverCacheKey(_song), image: tiny, palette: palette);
    });
    final feed = ValueNotifier<SonarFrame>(SonarFrame.silent);
    final tokens = AppThemeTokens.fromPalette(art.palette);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playerProvider.overrideWith((ref) => _Player(PlayerState(
              queue: [_song],
              currentIndex: 0,
              isPlaying: playing,
              shuffleMode: false,
              autoplayMode: false,
              repeatMode: LoopMode.off,
              starredIds: const [],
              syncMode: SyncMode.activeHere,
            ))),
        settingsProvider.overrideWith((ref) => _Settings()),
        connectivityStreamProvider.overrideWith((ref) => const Stream.empty()),
        subsonicServiceProvider.overrideWithValue(_Subsonic()),
        nowPlayingArtworkProvider.overrideWith(() => _Art(art)),
        lyricsControllerProvider.overrideWith(_NoLyrics.new),
        sonarFeedProvider.overrideWithValue(feed),
        asciiCoverProvider.overrideWith((ref) => cover),
        asciiWordsProvider.overrideWithValue('Hold the night open'),
        visualStoreProvider.overrideWithValue(MapVisualStore({
          VisualStore.visualKey: NowPlayingVisual.ascii.name,
          VisualStore.sceneKey: scene.name,
        })),
      ],
      child: ThemeTokens(
        tokens: tokens,
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: AppTheme.build(tokens), home: home),
      ),
    ));
    // Let the plain cover under it decode, outside the fake clock.
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump();
    }
    Future<void> run(double from, double to) async {
      for (var f = (from * 30).round(); f < (to * 30).round(); f++) {
        feed.value = beatFrame(position: Duration(microseconds: f * 1000000 ~/ 30), bpm: 120)!;
        await tester.pump(const Duration(microseconds: 33400));
      }
    }

    await run(0, seconds);
    if (then != null) {
      await then();
      await run(seconds, seconds + 0.5);
    }
    try {
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('ascii/$name.png'));
    } finally {
      debugDisableShadows = true;
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }
  }

  const player = NowPlayingScreen();
  testWidgets('on the art, phone, on a beat', (t) => shot(t, 'np_phone', size: _phone, home: player));
  testWidgets('on the art, phone, between beats', (t) => shot(t, 'np_phone_later', size: _phone, home: player, seconds: 3.45));
  testWidgets('on the art, phone, bright cover', (t) => shot(t, 'np_phone_bright', size: _phone, home: player, bright: true));
  testWidgets('on the art, square cover', (t) => shot(t, 'np_square', size: const Size(412, 700), home: player));
  testWidgets('on the art, paused and at rest', (t) => shot(t, 'np_phone_paused', size: _phone, home: player, playing: false));
  testWidgets('on the art, wide', (t) => shot(t, 'np_wide', size: _wide, home: player));
  testWidgets('the picker open, phone', (t) => shot(t, 'picker_phone', size: _phone, home: player, then: () => t.tap(find.bySemanticsLabel('Visuals: ASCII'))));
  testWidgets('the picker open, wide', (t) => shot(t, 'picker_wide', size: _wide, home: player, then: () => t.tap(find.bySemanticsLabel('Visuals: ASCII'))));

  for (final scene in AsciiSceneKind.values) {
    testWidgets('full screen, ${scene.name}, phone, with its controls',
        (t) => shot(t, 'full_${scene.name}_phone', size: _phone, home: const AsciiScreen(), scene: scene));
    testWidgets('full screen, ${scene.name}, wide, controls gone',
        (t) => shot(t, 'full_${scene.name}_wide', size: _wide, home: const AsciiScreen(), scene: scene, seconds: 4.6));
  }
  testWidgets('full screen, wide, with its controls', (t) => shot(t, 'full_controls_wide', size: _wide, home: const AsciiScreen()));
}
