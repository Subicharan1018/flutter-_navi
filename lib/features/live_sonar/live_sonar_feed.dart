import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/theme.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/player_provider.dart';
import '../../utils/platform_utils.dart';
import '../../widgets/instruments/live_sonar.dart';
import 'sonar_sources.dart';
import 'sonar_toggle.dart';

/// Android only: the song's live sound, from a `Visualizer` on the player's
/// audio session (android/…/VisualizerChannel.kt).
class AndroidSonarSource {
  static const _method = MethodChannel('com.navivibe/visualizer');
  static const _events = EventChannel('com.navivibe/visualizer/fft');

  /// Frames from [sessionId] until the subscription is cancelled. Errors
  /// (no permission, a device without the effect) end the stream, and the
  /// feed falls back to the beat.
  static Stream<SonarFrame> frames(int sessionId) {
    late StreamController<SonarFrame> out;
    StreamSubscription<dynamic>? sub;
    out = StreamController<SonarFrame>(
      onListen: () async {
        try {
          final rate = await _method.invokeMethod<double>('start', {'sessionId': sessionId}) ?? 44100;
          sub = _events.receiveBroadcastStream().listen((bytes) {
            if (bytes is Uint8List) {
              out.add(spectrumFromFft(Int8List.sublistView(bytes), samplingRateHz: rate));
            }
          }, onError: out.addError);
        } catch (e) {
          out.addError(e);
        }
      },
      onCancel: () async {
        await sub?.cancel();
        await _method.invokeMethod<void>('stop').catchError((_) {});
      },
    );
    return out.stream;
  }
}

/// Whether Android lets the sonar read the live sound. Checked when the
/// sonar is turned on; elsewhere always false (no live source there).
class SonarMicAccess extends Notifier<bool> {
  @override
  bool build() {
    if (PlatformUtils.isAndroid) unawaited(_refresh());
    return false;
  }

  Future<void> _refresh() async {
    final granted = await Permission.microphone.isGranted;
    if (granted != state) state = granted;
  }

  /// Explains why, then asks Android for the permission. Asked only when the
  /// listener turns the sonar on, and never again after a no: the sonar then
  /// follows the song's beat instead.
  Future<void> askIfNeeded(BuildContext context) async {
    if (!PlatformUtils.isAndroid) return;
    final status = await Permission.microphone.status;
    if (status.isGranted) {
      state = true;
      return;
    }
    if (status.isPermanentlyDenied || _declined) return;
    if (!context.mounted) return;
    final go = await showSonarMicExplainer(context);
    if (go != true) {
      _declined = true;
      return;
    }
    state = (await Permission.microphone.request()).isGranted;
    if (!state) _declined = true;
  }

  bool _declined = false;
}

/// Why the sonar asks for the microphone, before Android's own prompt.
/// True when the listener chooses to go on.
Future<bool> showSonarMicExplainer(BuildContext context) async {
  final t = ThemeTokens.of(context);
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Let the sonar hear the song?', textAlign: TextAlign.center),
      content: const Text(
        'To move with the music as it plays, Android asks for microphone access. '
        'NaviVibe reads only the song it is playing, never the microphone. '
        'Without it, the sonar follows the song\u2019s beat instead.',
        textAlign: TextAlign.center,
      ),
      actionsAlignment: MainAxisAlignment.spaceEvenly,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text('Use the beat', style: t.body.copyWith(color: t.accent)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text('Continue', style: t.headline.copyWith(color: t.accent)),
        ),
      ],
    ),
  );
  return go == true;
}

final sonarMicProvider = NotifierProvider<SonarMicAccess, bool>(SonarMicAccess.new);

/// The player's Android audio session (0 or null until it has one).
final _sessionProvider = StreamProvider<int?>((ref) {
  if (!PlatformUtils.isAndroid) return Stream.value(null);
  final player = ref.read(playerProvider.notifier).player;
  return player.androidAudioSessionIdStream;
});

/// Where Now Playing's sonar reads the song from, best first:
///
/// 1. Android, permission given: the live sound.
/// 2. Any platform, the song has a tempo: its beat, from the playing position.
/// 3. Otherwise: a calm resting breath.
///
/// Runs only while the sonar is on and the song is playing.
final sonarFeedProvider = Provider<ValueListenable<SonarFrame>>((ref) {
  final feed = ValueNotifier<SonarFrame>(SonarFrame.silent);
  ref.onDispose(feed.dispose);

  final on = ref.watch(nowPlayingSonarProvider);
  final playing = ref.watch(playerProvider.select((s) => s.isPlaying));
  final songId = ref.watch(playerProvider.select((s) => s.currentSong?.id));
  if (!on || !playing || songId == null) return feed;

  final meta = ref.watch(catalogSongProvider(songId));
  final player = ref.read(playerProvider.notifier).player;

  Timer? beatTimer;
  void runBeat() {
    beatTimer?.cancel();
    if (meta?.bpm == null) {
      feed.value = SonarFrame.silent;
      return;
    }
    beatTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      final f = beatFrame(position: player.position, bpm: meta?.bpm, beatOffset: meta?.beatOffset);
      if (f != null) feed.value = f;
    });
  }

  ref.onDispose(() => beatTimer?.cancel());

  final session = ref.watch(_sessionProvider).asData?.value;
  final mic = ref.watch(sonarMicProvider);
  if (PlatformUtils.isAndroid && mic && session != null && session != 0) {
    final sub = AndroidSonarSource.frames(session).listen(
      (f) => feed.value = f,
      onError: (_) => runBeat(), // effect refused on this device: follow the beat
    );
    ref.onDispose(sub.cancel);
  } else {
    runBeat();
  }
  return feed;
});
