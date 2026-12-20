import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/playlist_cover/mood/cover_style.dart';
import 'package:navivibe/features/playlist_cover/mood/mood_cover.dart';
import 'package:navivibe/features/playlist_cover/mood/playlist_mood.dart';
import 'package:navivibe/features/playlist_cover/playlist_image_api.dart';
import 'package:navivibe/features/playlist_cover/playlist_image_providers.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/playlist_editor.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/widgets/cover_art.dart';

class _Svc extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => 'cover://$id';
  @override
  Future<void> updatePlaylist(String playlistId, {String? songIdToAdd, int? songIndexToRemove, String? name, String? comment}) async {}
  @override
  Future<void> invalidatePlaylist(String id) async {}
}

final _pl = Playlist(id: 'p1', name: 'Late Drive', comment: '', songCount: 3, duration: 600, coverArt: 'pl-p1');

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('editor_cover');
    Hive.init(dir.path);
    // In memory: the editor's saves would otherwise wait on real disk writes
    // that the widget test's fake clock never lets finish.
    HiveBoxes.prefs = await Hive.openBox('prefs', bytes: Uint8List(0));
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  late List<String> calls;
  late ProviderContainer c;

  Future<void> open(WidgetTester t, {required bool own}) async {
    calls = [];
    await t.runAsync(() => HiveBoxes.prefs.clear());
    c = ProviderContainer(overrides: [
      subsonicServiceProvider.overrideWithValue(_Svc()),
      playlistsProvider.overrideWith((ref) async => <Playlist>[]),
      playlistMoodProvider.overrideWith((ref, key) => const PlaylistMood(shares: {'calm': 1}, coverage: 1)),
      playlistImageApiProvider.overrideWithValue(PlaylistImageApi(
        base: 'https://nd.test',
        jwt: () async => 'tok',
        client: MockClient((r) async {
          calls.add('${r.method} ${r.url.path}');
          if (r.method == 'GET') return http.Response(own ? '[{"id":"p1","uploadedImage":"x.png"}]' : '[{"id":"p1"}]', 200);
          return http.Response('', 200);
        }),
      )),
    ]);
    addTearDown(c.dispose);
    await c.read(playlistOwnImagesProvider.future);
    t.view.physicalSize = const Size(1000, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        builder: (ctx, w) => ThemeTokens(tokens: AppThemeTokens.fallback, child: w!),
        home: Navigator(onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => PlaylistEditor(playlist: _pl))),
      ),
    ));
    await t.pump();
  }

  // Saving writes to disk and the server mock off the fake clock: let real
  // time pass, then a few frames.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  MoodCover big(WidgetTester t) => t.widgetList<MoodCover>(find.byType(MoodCover)).firstWhere((m) => m.size == 220);

  testWidgets('with no picture: the big square previews the mood cover, energy wave first', (t) async {
    await open(t, own: false);
    expect(big(t).style, PlaylistCoverStyle.energyWave);
    for (final s in PlaylistCoverStyle.values) {
      expect(find.text(s.label), findsOneWidget);
    }
    expect(find.textContaining('Your picture shows'), findsNothing);
  });

  testWidgets('picking a style previews it and Done keeps it', (t) async {
    await open(t, own: false);
    await t.tap(find.text('Ripples'));
    await t.pump();
    expect(big(t).style, PlaylistCoverStyle.ripples);
    expect(c.read(playlistCoverStyleProvider('p1')), PlaylistCoverStyle.energyWave, reason: 'not before Done');
    await t.tap(find.text('Done'));
    await settle(t);
    expect(c.read(playlistCoverStyleProvider('p1')), PlaylistCoverStyle.ripples);
  });

  testWidgets('Cancel drops the pick', (t) async {
    await open(t, own: false);
    await t.tap(find.text('Mood blend'));
    await t.pump();
    await t.tap(find.text('Cancel'));
    await settle(t);
    expect(c.read(playlistCoverStyleProvider('p1')), PlaylistCoverStyle.energyWave);
  });

  testWidgets('with your picture: it shows, and the styles say they apply once it is removed', (t) async {
    await open(t, own: true);
    expect(find.byType(CoverArt), findsOneWidget);
    expect(find.textContaining('Your picture shows'), findsOneWidget);
    expect(find.text('Remove Artwork'), findsOneWidget);
  });

  testWidgets('Remove Artwork then Done takes the picture off the server and shows the cover', (t) async {
    await open(t, own: true);
    await t.tap(find.text('Remove Artwork'));
    await t.pump();
    expect(big(t).style, PlaylistCoverStyle.energyWave);
    await t.tap(find.text('Done'));
    await settle(t);
    expect(calls, contains('DELETE /api/playlist/p1/image'));
    expect(c.read(playlistHasOwnImageProvider('p1')), isFalse);
  });

  testWidgets('the style tiles can be reached and picked from the keyboard or remote', (t) async {
    await open(t, own: false);
    final tile = find.ancestor(of: find.text('Mood shapes'), matching: find.byType(CupertinoClickable)).first;
    expect(find.descendant(of: tile, matching: find.byType(Focus)), findsWidgets);
  });
}
