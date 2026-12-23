import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

/// Turns a microphone reading in dBFS into a 0..1 loudness.
///
/// -60 dBFS (a quiet room) is 0 and -10 dBFS (music played loud close by) is 1.
/// Returns null for the all-zero reading the recorder gives on a platform that
/// can't measure level, so a missing reading never shows as a loud room.
double? soundLevelFromDbfs(double current, {double? max}) {
  if (current == 0 && (max ?? 0) == 0) return null;
  return ((current + 60) / 50).clamp(0.0, 1.0);
}

/// Where the microphone permission stands.
enum MicAccess {
  granted,

  /// Not granted, but the system will still ask.
  denied,

  /// Refused for good: only the system Settings can turn it on.
  blocked,
}

/// The microphone, as the recognition flow needs it. A seam so tests drive
/// the flow without a device.
abstract class MicRecorder {
  /// Current permission; with [request] true, asks the person if still allowed.
  Future<MicAccess> access({required bool request});

  /// Starts recording to a new temporary file and returns its path.
  Future<String> start();

  /// Loudness of the room, 0..1, a few times a second while recording.
  /// Empty where the platform can't measure it.
  Stream<double> levels();

  /// Stops and returns the finished file's path (null if nothing was kept).
  Future<String?> stop();

  /// Stops and throws the recording away.
  Future<void> cancel();

  /// Opens the system page where the permission can be turned on.
  Future<void> openSettings();

  Future<void> dispose();
}

/// [MicRecorder] on the device microphone: 16 kHz mono WAV. That is what
/// the fingerprinter works from anyway (it resamples to 11 kHz), and 12
/// seconds stay around 350 KB.
class DeviceMicRecorder implements MicRecorder {
  final AudioRecorder _recorder = AudioRecorder();
  String? _path;

  @override
  Future<MicAccess> access({required bool request}) async {
    // Linux has no per-app microphone permission, and permission_handler has no
    // Linux plugin (it threw). A missing recorder shows up in [start].
    if (Platform.isLinux) return MicAccess.granted;
    var status = await Permission.microphone.status;
    if (!status.isGranted && request) {
      status = await Permission.microphone.request();
    }
    if (status.isGranted) return MicAccess.granted;
    if (status.isPermanentlyDenied) return MicAccess.blocked;
    return MicAccess.denied;
  }

  @override
  Future<String> start() async {
    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}${Platform.pathSeparator}recognize_${DateTime.now().millisecondsSinceEpoch}.wav';
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: path,
    );
    _path = path;
    return path;
  }

  @override
  Stream<double> levels() => _recorder
      .onAmplitudeChanged(const Duration(milliseconds: 60))
      .map((a) => soundLevelFromDbfs(a.current, max: a.max))
      .where((v) => v != null)
      .cast<double>()
      .handleError((Object _) {});

  @override
  Future<String?> stop() async {
    final path = await _recorder.stop();
    _path = null;
    return path;
  }

  @override
  Future<void> cancel() async {
    final path = _path;
    _path = null;
    try {
      await _recorder.cancel();
    } catch (_) {}
    if (path != null) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
  }

  @override
  Future<void> openSettings() async {
    await openAppSettings();
  }

  @override
  Future<void> dispose() => _recorder.dispose();
}
