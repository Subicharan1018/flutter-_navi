// =============================================================================
// session_sync_provider.dart — Riverpod providers for SessionSyncService
//
// Exposes the singleton SessionSyncService and its reactive streams to the app.
// Note: Intentionally non-autoDispose so socket connectivity persists across
// screen navigation (e.g. NowPlaying, Library, Settings).
//
// Connecting: the service connects as soon as there are credentials, drops
// the socket on sign-out, and reconnects at once when the app comes back to the
// foreground (a phone that slept lost its socket without being told).
// =============================================================================

import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart' show ConnectivityResult;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/hive_boxes.dart';
import '../core/web_session.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../services/session_sync_service.dart';
import '../utils/platform_utils.dart';
import 'library_provider.dart' show connectivityStreamProvider;
import 'settings_provider.dart';

/// A readable name for this device in the "Playing on" list, unless the person
/// set their own (`sync_device_name` in prefs).
String defaultSyncDeviceName() {
  try {
    final custom = HiveBoxes.prefs.get('sync_device_name')?.toString().trim() ?? '';
    if (custom.isNotEmpty) return custom;
  } catch (_) {}
  if (PlatformUtils.isWeb) return 'Web browser';
  if (PlatformUtils.isTv) return 'Android TV';
  if (PlatformUtils.isAndroid) return 'Android phone';
  if (PlatformUtils.isMobile) return 'iPhone';
  if (PlatformUtils.isWindows) return 'Windows PC';
  if (PlatformUtils.isMacOS) return 'Mac';
  if (PlatformUtils.isLinux) return 'Linux PC';
  return 'This device';
}

/// What this device calls itself in the list: the name the person set, else the
/// platform's own. A test build (`.dev`) sits next to the real app on the same
/// phone, so it says so.
Future<String> loadSyncDeviceName() async {
  try {
    final custom = HiveBoxes.prefs.get('sync_device_name')?.toString().trim() ?? '';
    if (custom.isNotEmpty) return custom;
  } catch (_) {}
  final name = await _platformDeviceName();
  try {
    if ((await PackageInfo.fromPlatform()).packageName.endsWith('.dev')) return '$name · dev';
  } catch (_) {}
  return name;
}

/// The model on a phone, the computer name on a PC, "Android TV (model)" on a
/// TV. Falls back to the generic name if the platform won't say.
Future<String> _platformDeviceName() async {
  try {
    final info = DeviceInfoPlugin();
    if (PlatformUtils.isWeb) {
      final b = (await info.webBrowserInfo).browserName.name;
      final browser = b == 'unknown' ? 'Web browser' : '${b[0].toUpperCase()}${b.substring(1)}';
      return '$browser (web)';
    }
    if (PlatformUtils.isAndroid) {
      final a = await info.androidInfo;
      final maker = a.manufacturer.trim();
      final model = a.model.trim();
      final full = model.toLowerCase().startsWith(maker.toLowerCase()) || maker.isEmpty
          ? model
          : '${maker[0].toUpperCase()}${maker.substring(1)} $model';
      return PlatformUtils.isTv ? 'Android TV ($model)' : full;
    }
    if (PlatformUtils.isWindows) return 'Windows PC (${(await info.windowsInfo).computerName})';
    if (PlatformUtils.isMacOS) return 'Mac (${(await info.macOsInfo).computerName})';
    if (PlatformUtils.isLinux) return 'Linux PC (${(await info.linuxInfo).name})';
  } catch (_) {}
  return defaultSyncDeviceName();
}

SyncDeviceType defaultSyncDeviceType() {
  if (PlatformUtils.isWeb) return SyncDeviceType.web;
  if (PlatformUtils.isTv) return SyncDeviceType.tv;
  if (PlatformUtils.isMobile) return SyncDeviceType.phone;
  if (PlatformUtils.isDesktop) return SyncDeviceType.desktop;
  return SyncDeviceType.unknown;
}

/// Central singleton provider for SessionSyncService.
///
/// Reads credentials from settingsProvider on demand and automatically disposes
/// when the ProviderContainer is destroyed.
final sessionSyncServiceProvider = Provider<SessionSyncService>((ref) {
  final service = SessionSyncService(
    deviceNameProvider: loadSyncDeviceName,
    deviceType: defaultSyncDeviceType(),
    jwtSupplier: ({bool forceRefresh = false}) {
      final settings = ref.read(settingsProvider);
      // Browser: the Navidrome JWT (the session server validates it).
      if (WebSession.isPlaceholder(settings.password)) {
        return forceRefresh ? WebSession.refresh() : WebSession.jwt;
      }
      if (settings.username.isNotEmpty && settings.password.isNotEmpty) {
        return base64Encode(
          utf8.encode('${settings.username}:${settings.password}'),
        );
      }
      return null;
    },
  );

  bool hasCredentials() {
    final s = ref.read(settingsProvider);
    return s.username.isNotEmpty && s.password.isNotEmpty;
  }

  if (hasCredentials()) service.connect().ignore();

  // Signing in, out, or switching account.
  ref.listen(settingsProvider.select((s) => (s.username, s.password)), (prev, next) {
    if (prev == next) return;
    // A different account: nothing of the old one (token, socket, devices) may carry over.
    service.resetAccount();
    if (next.$1.isNotEmpty && next.$2.isNotEmpty) service.connect().ignore();
  });

  // A socket that died while the device slept, or with the network it was opened
  // on, still counts as connected here until a ping goes unanswered: ask now.
  void check() {
    if (hasCredentials()) service.checkNow();
  }

  final lifecycle = AppLifecycleListener(onResume: check);
  ref.listen(connectivityStreamProvider, (prev, next) {
    final had = prev?.value;
    final has = next.value;
    // The first report is only what the network is, not a change.
    if (had == null || has == null || listEquals(had, has)) return;
    if (!has.contains(ConnectivityResult.none)) check();
  }, onError: (_, _) {});

  ref.onDispose(lifecycle.dispose);
  ref.onDispose(service.dispose);
  return service;
});

/// The signed-in account's playback state as the server holds it.
final syncPlaybackProvider = StreamProvider<PlaybackState>((ref) async* {
  final service = ref.watch(sessionSyncServiceProvider);
  yield service.currentState;
  yield* service.stateStream;
});

/// This account's connected devices, active one flagged.
final syncDevicesProvider = StreamProvider<List<SyncDevice>>((ref) async* {
  final service = ref.watch(sessionSyncServiceProvider);
  yield service.currentDevices;
  yield* service.devicesStream;
});

/// Whether the live link is up, coming up or down.
final syncConnectionProvider = StreamProvider<SyncConnection>((ref) async* {
  final service = ref.watch(sessionSyncServiceProvider);
  yield service.connection;
  yield* service.connectionStream;
});
