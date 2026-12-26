// Times real frames of every ASCII visual, with made-up sound and a made-up cover.
//
//   flutter build windows --profile --no-pub -t tool/ascii_profile.dart
//   build/windows/x64/runner/Profile/<app>.exe --allow-multiple
//
// Writes navi-ascii-profile.txt to the temp folder and closes itself. Touches
// no settings, account or server.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show PictureRecorder;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:navivibe/features/ascii_visuals/ascii_cover.dart';
import 'package:navivibe/features/ascii_visuals/ascii_pulse.dart';
import 'package:navivibe/features/ascii_visuals/ascii_view.dart';
import 'package:navivibe/features/ascii_visuals/ascii_words.dart';
import 'package:navivibe/features/ascii_visuals/now_playing_visual.dart';
import 'package:navivibe/features/ascii_visuals/scenes/ascii_scene.dart';
import 'package:navivibe/features/ascii_visuals/scenes/cover_scene.dart';
import 'package:navivibe/features/ascii_visuals/scenes/relief_scene.dart';
import 'package:navivibe/features/ascii_visuals/scenes/tunnel_scene.dart';
import 'package:navivibe/features/ascii_visuals/scenes/words_scene.dart';
import 'package:navivibe/widgets/instruments/live_sonar.dart';

const _warmUp = Duration(seconds: 2), _measure = Duration(seconds: 7);

AsciiCover _cover() {
  const n = 160;
  final px = Uint8List(n * n * 4);
  for (var i = 0; i < n * n; i++) {
    final x = i % n, y = i ~/ n;
    final ring = math.sin(math.sqrt((x - 80) * (x - 80) + (y - 70) * (y - 70)) * 0.22);
    px[4 * i] = (x * 255 ~/ n + 40 * ring).clamp(0, 255).round();
    px[4 * i + 1] = (y * 200 ~/ n + 50 * ring).clamp(0, 255).round();
    px[4 * i + 2] = (127 + 100 * math.sin(x * 0.11 + y * 0.05)).round();
    px[4 * i + 3] = 255;
  }
  return AsciiCover.fromRgba('fixture', px, n);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final report = File('${Directory.systemTemp.path}/navi-ascii-profile.txt');
  report.writeAsStringSync('mode=${kProfileMode ? 'profile' : 'NOT PROFILE'} times in us\n');

  final feed = ValueNotifier<SonarFrame>(SonarFrame.silent);
  var beat = 0;
  // 120 beats a minute over a loud, busy song: the expensive case.
  Timer.periodic(const Duration(milliseconds: 33), (_) {
    beat++;
    final hit = beat % 15 < 3;
    feed.value = SonarFrame(
      level: hit ? 0.95 : 0.55,
      bands: Float32List.fromList([
        for (var b = 0; b < SonarFrame.bandCount; b++)
          hit && b < 7 ? 1.0 : (0.42 + 0.28 * math.sin(beat / 5 + b)),
      ]),
    );
  });

  final timings = <FrameTiming>[];
  SchedulerBinding.instance.addTimingsCallback(timings.addAll);
  final cover = _cover();
  final view = PlatformDispatcher.instance.views.first;
  for (final kind in [null, ...AsciiSceneKind.values]) {
    runApp(Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery.fromView(
        view: view,
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: Center(
            child: SizedBox(
              width: kind == null ? 490 : double.infinity,
              height: kind == null ? 490 : double.infinity,
              child: AsciiStage(
                key: ValueKey(kind),
                scene: kind,
                playing: true,
                feed: feed,
                cover: cover,
                words: kind == AsciiSceneKind.words ? AsciiWords.line('Under a silver sky') : null,
              ),
            ),
          ),
        ),
      ),
    ));
    await Future<void>.delayed(_warmUp);
    timings.clear();
    await Future<void>.delayed(_measure);
    final seen = [...timings];
    String stats(String name, Duration Function(FrameTiming) of) {
      final us = [for (final t in seen) of(t).inMicroseconds]..sort();
      if (us.isEmpty) return '$name none';
      int at(double q) => us[((us.length - 1) * q).round()];
      return '$name avg=${us.reduce((a, b) => a + b) ~/ us.length} p50=${at(.5)} p90=${at(.9)} p99=${at(.99)}';
    }

    report.writeAsStringSync(
      '${kind?.name ?? 'art'} frames=${seen.length} dpr=${view.devicePixelRatio} '
      '${stats('build', (t) => t.buildDuration)} ${stats('raster', (t) => t.rasterDuration)} '
      'rss=${ProcessInfo.currentRss ~/ 1048576}MB\n',
      mode: FileMode.append,
    );
  }
  await _hotLoop(cover, report);
  exit(0);
}

/// The same work with nothing between frames, so the processor stays at one
/// speed: what stepping and painting one frame costs, scene by scene. The best
/// of many short rounds, which a busy computer disturbs least.
Future<void> _hotLoop(AsciiCover cover, File report) async {
  const size = Size(1280, 720), rounds = 25, frames = 60, dt = 1 / 30;
  final scenes = <String, AsciiScene Function()>{
    'art': () => CoverScene(maxCells: asciiCellBudget(null)),
    'relief': () => ReliefScene(maxCells: asciiCellBudget(AsciiSceneKind.relief)),
    'tunnel': () => TunnelScene(maxCells: asciiCellBudget(AsciiSceneKind.tunnel)),
    'words': () => WordsScene(maxCells: asciiCellBudget(AsciiSceneKind.words)),
  };
  for (final MapEntry(key: name, value: make) in scenes.entries) {
    final scene = make()..resize(name == 'art' ? const Size(490, 490) : size, 1);
    scene
      ..setCover(cover, animate: false)
      ..setWords(AsciiWords.line('Under a silver sky'), animate: false);
    final pulse = AsciiPulse();
    final times = <int>[];
    var f = 0;
    for (var round = 0; round < rounds; round++) {
      final watch = Stopwatch()..start();
      for (var i = 0; i < frames; i++, f++) {
        final hit = f % 15 < 3;
        pulse.step(
          SonarFrame(
            level: hit ? 0.95 : 0.55,
            bands: Float32List.fromList([
              for (var b = 0; b < SonarFrame.bandCount; b++) hit && b < 7 ? 1.0 : (0.42 + 0.28 * math.sin(f / 5 + b)),
            ]),
          ),
          dt,
          playing: true,
        );
        scene.step(pulse, dt);
        final recorder = PictureRecorder();
        scene.paint(Canvas(recorder), pulse);
        recorder.endRecording().dispose();
      }
      times.add(watch.elapsedMicroseconds ~/ frames);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    times.sort();
    scene.dispose();
    report.writeAsStringSync('hot $name best=${times.first} median=${times[rounds ~/ 2]}\n', mode: FileMode.append);
  }
}
