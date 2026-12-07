/// Where the bridge's files live and how they are written. Linux only.
library;

import 'dart:io';

/// `$XDG_RUNTIME_DIR/navivibe`, else `~/.cache/navivibe`. Null with neither.
String? queueBridgeDir(Map<String, String> env) {
  final runtime = env['XDG_RUNTIME_DIR'];
  if (runtime != null && runtime.isNotEmpty) return '$runtime/navivibe';
  final home = env['HOME'];
  if (home != null && home.isNotEmpty) return '$home/.cache/navivibe';
  return null;
}

/// Dart has no chmod of its own.
Future<void> _chmod(String mode, String path) async {
  if (!Platform.isLinux) return;
  await Process.run('chmod', [mode, path]);
}

Future<void> ensurePrivateDir(String path) async {
  await Directory(path).create(recursive: true);
  await _chmod('700', path);
}

/// Temp file in the same folder, mode 0600, then rename over the target, so a
/// reader never sees half a file.
Future<void> writePrivateAtomic(String path, List<int> bytes) async {
  final tmp = File('$path.tmp');
  await tmp.writeAsBytes(bytes, flush: true);
  await _chmod('600', tmp.path);
  await tmp.rename(path);
}
