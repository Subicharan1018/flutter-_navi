import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/features/playlist_cover/mood/cover_style.dart';

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('cover_style');
    Hive.init(dir.path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });
  setUp(() async => HiveBoxes.prefs.clear());

  test('four styles, energy wave first and the default', () {
    expect(PlaylistCoverStyle.values.map((s) => s.label), ['Energy wave', 'Ripples', 'Mood shapes', 'Mood blend']);
    expect(PlaylistCoverStyle.fallback, PlaylistCoverStyle.energyWave);
  });

  test('a playlist with no choice uses energy wave', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(playlistCoverStyleProvider('p1')), PlaylistCoverStyle.energyWave);
  });

  test('a choice is kept per playlist and survives a restart', () async {
    final c = ProviderContainer();
    await c.read(playlistCoverStylesProvider.notifier).set('p1', PlaylistCoverStyle.moodBlend);
    expect(c.read(playlistCoverStyleProvider('p1')), PlaylistCoverStyle.moodBlend);
    expect(c.read(playlistCoverStyleProvider('p2')), PlaylistCoverStyle.energyWave);
    c.dispose();

    final again = ProviderContainer();
    addTearDown(again.dispose);
    expect(again.read(playlistCoverStyleProvider('p1')), PlaylistCoverStyle.moodBlend);
  });

  test('an unknown stored name falls back to energy wave', () async {
    await HiveBoxes.prefs.put(playlistCoverStylesKey, {'p1': 'neon'});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(playlistCoverStyleProvider('p1')), PlaylistCoverStyle.energyWave);
  });
}
