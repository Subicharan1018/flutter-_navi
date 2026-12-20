import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/features/playlist_cover/mood/cover_style.dart';
import 'package:navivibe/features/playlist_cover/mood/mood_cover.dart';
import 'package:navivibe/features/playlist_cover/mood/mood_cover_painter.dart';
import 'package:navivibe/features/playlist_cover/mood/playlist_mood.dart';
import 'package:navivibe/models/playlist.dart';

final _pl = Playlist(id: 'p1', name: 'Late Drive', comment: '', songCount: 4, duration: 800);
const _mood = PlaylistMood(shares: {'calm': 1}, coverage: 1, medianBpm: 80, energy: [.2, .3]);

Widget _app(Widget child, {List overrides = const []}) => ProviderScope(
      overrides: [
        playlistMoodProvider.overrideWith((ref, key) => _mood),
        ...overrides.cast(),
      ],
      child: MaterialApp(home: Scaffold(body: Center(child: child))),
    );

MoodCoverPainter _painter(WidgetTester t) =>
    t.widget<CustomPaint>(find.descendant(of: find.byType(MoodCover), matching: find.byType(CustomPaint)).first).painter!
        as MoodCoverPainter;

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('mood_cover');
    Hive.init(dir.path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });
  setUp(() async => HiveBoxes.prefs.clear());

  testWidgets('tiles show no name; a cover that stands alone shows it when it is big enough', (t) async {
    for (final (size, ask, named) in [
      (40.0, true, false),
      (100.0, true, false),
      (120.0, true, true),
      (400.0, true, true),
      (400.0, false, false),
      (190.0, false, false),
    ]) {
      await t.pumpWidget(_app(MoodCover(playlist: _pl, size: size, showName: ask)));
      expect(find.text('Late Drive'), named ? findsOneWidget : findsNothing, reason: '$size $ask');
      expect(t.getSize(find.byType(MoodCover)), Size.square(size));
    }
  });

  testWidgets('draws the playlist\'s mood in its chosen style', (t) async {
    await t.runAsync(() => HiveBoxes.prefs.put(playlistCoverStylesKey, {'p1': 'ripples'}));
    await t.pumpWidget(_app(MoodCover(playlist: _pl, size: 100)));
    expect(_painter(t).style, PlaylistCoverStyle.ripples);
    expect(_painter(t).mood, _mood);
  });

  testWidgets('a preview can force a style', (t) async {
    await t.pumpWidget(_app(MoodCover(playlist: _pl, size: 100, style: PlaylistCoverStyle.moodBlend)));
    expect(_painter(t).style, PlaylistCoverStyle.moodBlend);
  });

  testWidgets('screen readers skip it (the playlist name is read beside it)', (t) async {
    final h = t.ensureSemantics();
    await t.pumpWidget(_app(MoodCover(playlist: _pl, size: 300)));
    expect(find.bySemanticsLabel('Late Drive'), findsNothing);
    h.dispose();
  });

  test('a playlist whose songs changed is read again', () {
    expect(playlistCoverKey(_pl), isNot(playlistCoverKey(Playlist(id: 'p1', name: 'x', comment: '', songCount: 5, duration: 800))));
    expect(playlistCoverKey(_pl), playlistCoverKey(Playlist(id: 'p1', name: 'renamed', comment: '', songCount: 4, duration: 800)));
  });
}
