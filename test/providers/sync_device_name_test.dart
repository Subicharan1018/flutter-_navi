// A test build next to the real app must be told apart in the device list.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/providers/session_sync_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('hive_device_name').path);
    HiveBoxes.prefs = await Hive.openBox('prefs_device_name');
  });
  setUp(() => HiveBoxes.prefs.clear());

  void app(String id) => PackageInfo.setMockInitialValues(
      appName: 'NaviVibe', packageName: id, version: '3.0.0', buildNumber: '3', buildSignature: '');

  test('a .dev build says so, the real app does not', () async {
    app('com.navivibe.navivibe');
    final real = await loadSyncDeviceName();
    app('com.navivibe.navivibe.dev');
    expect(await loadSyncDeviceName(), '$real · dev');
    expect(real, isNot(contains('dev')));
  });

  test('a name the person set stays as it is', () async {
    app('com.navivibe.navivibe.dev');
    await HiveBoxes.prefs.put('sync_device_name', 'Kitchen');
    expect(await loadSyncDeviceName(), 'Kitchen');
  });
}
