/// Phone screenshots (390x844 @2x) of Search > Identify's listening sheet
/// through one clip: a soft intro, a loud chorus, the end of the clip, then
/// identifying, plus a near-silent room. Not goldens: nothing is compared.
/// Runs only when IDENTIFY_SHOTS_DIR names a folder:
///
///   IDENTIFY_SHOTS_DIR=/tmp/shots flutter test test/goldens/identify_sonar_shots_test.dart
@Tags(['golden'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/online_fetch/logic/online_fetch_providers.dart';
import 'package:navivibe/features/recognize/data/recognize_models.dart';
import 'package:navivibe/features/recognize/logic/recognize_controller.dart';
import 'package:navivibe/features/recognize/ui/recognize_sheet.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/desktop_dialogs.dart';

import 'golden_fonts.dart';

final _dir = Platform.environment['IDENTIFY_SHOTS_DIR'];
const _phone = Size(390, 844);
const _dpr = 2.0;
final _key = GlobalKey();

/// Plays the sheet's phases by hand and feeds a made-up room loudness.
class _Scripted extends RecognizeController {
  final StreamController<double> feed = StreamController<double>.broadcast();
  @override
  RecognizeState build() => const RecognizeState(RecognizePhase.listening);
  void set(RecognizePhase p, {RecognizeResult? result}) => state = RecognizeState(p, result: result);
  @override
  Future<void> start() async {}
  @override
  Future<void> cancel() async {}
  @override
  Stream<double> levels() => feed.stream;
}

class _Subsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

Future<void> _save(WidgetTester tester, String name) async {
  final boundary =
      _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final ui.Image img = await boundary.toImage(pixelRatio: _dpr);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// A dim Search page under the sheet, like the phone shows it.
class _Host extends StatelessWidget {
  const _Host();
  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Scaffold(
      backgroundColor: t.bgBase,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Search', style: t.largeTitle),
              const SizedBox(height: 16),
              Text('Recently Searched', style: t.title3),
              for (final s in [
                'gta',
                'scene',
                'tame impala',
                'mannipa',
                'Taylor',
                'sai',
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(s, style: t.body),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<_Scripted> _open(WidgetTester tester) async {
  tester.view.physicalSize = _phone * _dpr;
  tester.view.devicePixelRatio = _dpr;
  addTearDown(tester.view.reset);
  final ctl = _Scripted();
  final tokens = AppThemeTokens.fallback;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
      recognizeProvider.overrideWith(() => ctl),
      subsonicServiceProvider.overrideWithValue(_Subsonic()),
      onlineFetchEnabledProvider.overrideWith((ref) async => true),
    ],
      child: RepaintBoundary(
        key: _key,
        child: ThemeTokens(
          tokens: tokens,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.build(tokens),
            home: const _Host(),
          ),
        ),
      ),
    ),
  );
  final host = tester.element(find.byType(_Host));
  unawaited(
    showPlatformSheet<void>(
      context: host,
      maxHeight: 640,
      builder: (_) => RecognizeSheet(hostContext: host),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return ctl;
}

/// Feeds [seconds] of loudness from [level] (time in s -> 0..1), 60 ms apart.
Future<double> _play(
  WidgetTester tester,
  _Scripted ctl,
  double from,
  double seconds,
  double Function(double t) level,
) async {
  var t = from;
  final end = from + seconds;
  while (t < end) {
    ctl.feed.add(level(t).clamp(0.0, 1.0));
    await tester.pump(const Duration(milliseconds: 60));
    t += 0.06;
  }
  return t;
}

double _noise(double t, int seed) =>
    (math.sin(t * 37.1 + seed) * math.sin(t * 13.7 + seed * 3)).abs();

void main() {
  setUpAll(loadGoldenFonts);
  setUp(() {
    PlatformUtils.debugDesktopOverride = false;
    RecognizeController.listenFor = const Duration(seconds: 11);
  });
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  final skip = _dir == null;

  testWidgets('one clip of music, then identifying', skip: skip, (
    tester,
  ) async {
    final ctl = await _open(tester);
    // Soft intro: a quiet passage of the song.
    var t = await _play(tester, ctl, 0, 3.2, (t) => 0.16 + 0.10 * _noise(t, 1));
    await _save(tester, 'identify_1_quiet_part');
    // Chorus: loud, with a beat about twice a second.
    t = await _play(tester, ctl, t, 4.6, (t) {
      final beat = math
          .pow(math.max(0.0, math.cos(t * math.pi * 2 * 2.05)), 6)
          .toDouble();
      return 0.58 + 0.34 * beat + 0.08 * _noise(t, 2);
    });
    await _save(tester, 'identify_2_loud_part');
    t = await _play(tester, ctl, t, 3.1, (t) => 0.45 + 0.25 * _noise(t, 3));
    await _save(tester, 'identify_3_clip_done');
    ctl.set(RecognizePhase.identifying);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await _save(tester, 'identify_4_identifying');
    ctl.set(RecognizePhase.notFound);
    await tester.pump(const Duration(milliseconds: 400));
    await _save(tester, 'identify_6_not_found');
    ctl.set(RecognizePhase.found,
        result: RecognizeResult.fromJson({'recognized': true, 'title': 'Hukum', 'artist': 'Anirudh Ravichander', 'album': 'Jailer', 'library': <Object>[]}));
    await tester.pump(const Duration(milliseconds: 400));
    await _save(tester, 'identify_7_found');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a near-silent room', skip: skip, (tester) async {
    final ctl = await _open(tester);
    await _play(tester, ctl, 0, 4.2, (t) => 0.02 + 0.03 * _noise(t, 4));
    await tester.pump(const Duration(milliseconds: 300));
    await _save(tester, 'identify_5_silent_room');
    await tester.pumpWidget(const SizedBox());
  });
}
