// The harmonograph ("song shape") sits in Smart Shuffle's Why These Songs
// section, for the highest-ranked pick whose every feature came from the
// server (energy, mood, acoustic, dance and tempo). Nothing is guessed.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/data/models/recommended_song.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_math.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_studio.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/instruments/harmonograph_view.dart';

Song _song(String id) => Song(id: id, title: 'Song $id', artist: 'Artist', album: 'A', coverArt: '', duration: 200, track: 1, year: 2020);

RecommendedSong _rec({Map<String, dynamic>? audio, double? tempo}) => RecommendedSong.fromPredictJson({
      'rank': 1,
      'title': 'x',
      'audio_features': {...?audio, 'tempo': ?tempo},
      'scores': {'final': .8},
    });

const _all = {'energy': .7, 'valence': .4, 'acousticness': .1, 'danceability': .65};

void main() {
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  group('features', () {
    test('a song has a shape only when every feature and the tempo came from the server', () {
      expect(TastePoint.of(_song('a'), _rec(audio: _all, tempo: 128)).hasShape, isTrue);
      expect(TastePoint.of(_song('a'), _rec(audio: _all)).hasShape, isFalse, reason: 'no tempo');
      expect(TastePoint.of(_song('a'), _rec(audio: _all, tempo: 0)).hasShape, isFalse, reason: 'tempo 0 is no reading');
      final noAcoustic = Map<String, dynamic>.of(_all)..remove('acousticness');
      expect(TastePoint.of(_song('a'), _rec(audio: noAcoustic, tempo: 128)).hasShape, isFalse, reason: 'a missing feature is not 0');
      expect(RecommendedSong.fromJson({'rank': 1, 'title': 'x'}).audio.complete, isFalse);
      expect(AudioFeatures.fromJson(_all).complete, isTrue);
    });
  });

  group('studio', () {
    final shaped = TastePoint.of(_song('s1'), _rec(audio: _all, tempo: 128));
    final flat = TastePoint.of(_song('s2'), _rec(audio: {..._all, 'energy': .2}));
    final third = TastePoint.of(_song('s3'), _rec(audio: {..._all, 'energy': .9}, tempo: 90));

    Future<void> pump(WidgetTester tester, {List<TastePoint>? points}) async {
      PlatformUtils.debugDesktopOverride = true;
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.build(AppThemeTokens.fallback),
        home: ThemeTokens(
          tokens: AppThemeTokens.fallback,
          child: Scaffold(
            body: SingleChildScrollView(
              child: TasteStudio(
                points: points ?? [flat, shaped, third],
                dial: null,
                onDial: (_) {},
                onResetDial: () {},
                onPlaySong: (_) {},
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
    }

    testWidgets('the top pick with every feature shows its shape, title and numbers, with no tap', (tester) async {
      await pump(tester);
      final h = tester.widget<HarmonographView>(find.byType(HarmonographView));
      expect((h.energy, h.valence, h.acousticness, h.danceability, h.tempo), (.7, .4, .1, .65, 128.0));
      expect(find.textContaining('Song s1'), findsOneWidget);
      expect(find.textContaining('128 BPM'), findsOneWidget);
    });

    testWidgets('no pick has a tempo: no song shape', (tester) async {
      await pump(tester, points: [flat, flat]);
      expect(find.byType(HarmonographView), findsNothing);
    });

    testWidgets('the shape turns with the arrow keys and says so', (tester) async {
      await pump(tester);
      final handle = tester.ensureSemantics();
      final shape = find.bySemanticsLabel(RegExp(r'^Song shape$'));
      expect(tester.getSemantics(shape).value, contains('tempo 128 beats per minute'));
      Focus.of(tester.element(find.descendant(of: find.byType(HarmonographView), matching: find.byType(CustomPaint)).first)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(tester.getSemantics(shape).value, contains('turned 15 degrees'));
      handle.dispose();
    });
  });
}
