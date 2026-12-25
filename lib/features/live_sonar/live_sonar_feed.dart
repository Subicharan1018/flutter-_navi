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
import '../ascii_visuals/now_playing_visual.dart' show visualNeedsSoundProvider;
import 'sonar_sources.dart';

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
  /// listener turns a visual on, and never again after a no: it then follows
  /// the song's beat instead. [visual] names it in the explanation.
  Future<void> askIfNeeded(BuildContext context, {String visual = 'sonar'}) async {
    if (!PlatformUtils.isAndroid) return;
    final status = await Permission.microphone.status;
    if (status.isGranted) {
      state = true;
      return;
    }
    if (status.isPermanentlyDenied || _declined) return;
    if (!context.mounted) return;
    final go = await showSonarMicExplainer(context, visual: visual);
    if (go != true) {
      _declined = true;
      return;
    }
    state = (await Permission.microphone.request()).isGranted;
    if (!state) _declined = true;
  }

  bool _declined = false;
}

/// Why the sonar (or the ASCII [visual]) asks for the microphone, before Android's own prompt.
/// True when the listener chooses to go on.
Future<bool> showSonarMicExplainer(BuildContext context, {String visual = 'sonar'}) async {
  final t = ThemeTokens.of(context);
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Let the $visual hear the song?', textAlign: TextAlign.center),
      content: Text(
        'To move with the music as it plays, Android asks for microphone access. '
        'NaviVibe reads only the song it is playing, never the microphone. '
        'Without it, the $visual follows the song\u2019s beat instead.',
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

/// Where every visual reads the song from (the sonar and the ASCII ones share
/// this one feed), best first:
///
/// 1. Android, permission given: the live sound.
/// 2. Any platform, the song has a tempo: its beat, from the playing position.
/// 3. Otherwise: a calm resting breath.
///
/// Runs only while a visual is chosen or the full-screen view is open, the
/// song is playing, and something is really showing it: [_feedGrace] after the
/// last reader has gone (closed, covered, or in the background, see
/// [SoundFeed]) it stops, and it starts again with the next.
final sonarFeedProvider = Provider<ValueListenable<SonarFrame>>((ref) {
  final feed = ValueNotifier<SonarFrame>(SonarFrame.silent);
  ref.onDispose(feed.dispose);

  final on = ref.watch(visualNeedsSoundProvider);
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

  final session = ref.watch(_sessionProvider).asData?.value;
  final mic = ref.watch(sonarMicProvider);
  StreamSubscription<SonarFrame>? sound;
  var running = false;
  void start() {
    if (running) return;
    running = true;
    if (PlatformUtils.isAndroid && mic && session != null && session != 0) {
      sound = AndroidSonarSource.frames(session).listen(
        (f) => feed.value = f,
        onError: (_) => runBeat(), // effect refused on this device: follow the beat
      );
    } else {
      runBeat();
    }
  }

  void stop() {
    running = false;
    beatTimer?.cancel();
    beatTimer = null;
    sound?.cancel();
    sound = null;
  }

  Timer? grace;
  ref.onCancel(() {
    grace?.cancel();
    grace = Timer(_feedGrace, stop);
  });
  ref.onResume(() {
    grace?.cancel();
    start();
  });
  ref.onDispose(() {
    grace?.cancel();
    stop();
  });
  start();
  return feed;
});

/// How long the feed waits for another reader before it stops: long enough
/// for one visual to hand over to the next.
const Duration _feedGrace = Duration(seconds: 2);

/// Gives [builder] the sound feed while the app is on screen, and silence
/// (which lets the feed stop) while it is hidden.
class SoundFeed extends ConsumerStatefulWidget {
  final Widget Function(BuildContext context, ValueListenable<SonarFrame> feed) builder;
  const SoundFeed({super.key, required this.builder});

  @override
  ConsumerState<SoundFeed> createState() => _SoundFeedState();
}

class _SoundFeedState extends ConsumerState<SoundFeed> {
  static final ValueNotifier<SonarFrame> _silence = ValueNotifier(SonarFrame.silent);
  late final AppLifecycleListener _lifecycle;
  bool _showing = _shows(WidgetsBinding.instance.lifecycleState);

  /// An unfocused window (`inactive`) is still on screen.
  static bool _shows(AppLifecycleState? s) =>
      s == null || s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (s) {
      if (_shows(s) != _showing) setState(() => _showing = _shows(s));
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _showing ? ref.watch(sonarFeedProvider) : _silence);
}
