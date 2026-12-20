import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/playlist_cover/mood/mood_cover.dart';
import 'package:navivibe/features/playlist_cover/mood/playlist_mood.dart';
import 'package:navivibe/features/playlist_cover/playlist_image_providers.dart';
import 'package:navivibe/models/playlist.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/widgets/cover_art.dart';
import 'package:navivibe/widgets/ui/playlist_cover.dart';

Song _s(String id, String cover) => Song(
      id: id,
      title: id,
      artist: 'a',
      album: 'b',
      coverArt: cover,
      duration: 100,
      track: 1,
      year: 2024,
      suffix: 'flac',
      bitRate: 900,
    );

class _Svc extends Fake implements SubsonicService {
  final List<Song> songs;
  _Svc(this.songs);
  @override
  String getCoverArtUrl(String? id, {int? size}) => 'cover://$id';
  @override
  Future<List<Song>> getPlaylistSongs(String id, {bool forceRefresh = false}) async {
    return songs;
  }
}

Playlist _pl({String? cover}) => Playlist(id: 'p', name: 'P', comment: '', songCount: 9, duration: 100, coverArt: cover);

void main() {
  late Directory dir;
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('playlist_cover');
    Hive.init(dir.path);
    HiveBoxes.prefs = await Hive.openBox('prefs');
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('PlaylistCover', () {
    Widget app(Widget child, {required bool own, _Svc? svc}) => ProviderScope(
          overrides: [
            subsonicServiceProvider.overrideWithValue(svc ?? _Svc([_s('1', 'a')])),
            playlistHasOwnImageProvider.overrideWith((ref, id) => own),
            playlistMoodProvider.overrideWith((ref, key) => const PlaylistMood(shares: {'happy': 1}, coverage: 1)),
          ],
          child: MaterialApp(
            builder: (c, w) => ThemeTokens(tokens: AppThemeTokens.fallback, child: w!),
            home: Scaffold(body: Center(child: child)),
          ),
        );

    testWidgets('a playlist with a picture of its own shows just that', (tester) async {
      await tester.pumpWidget(app(PlaylistCover(playlist: _pl(cover: 'pl-p'), size: 120), own: true));
      expect(find.byType(CoverArt), findsOneWidget);
      expect(tester.widget<CoverArt>(find.byType(CoverArt)).url, 'cover://pl-p');
      expect(find.byType(MoodCover), findsNothing);
    });

    testWidgets('a picture with no cover id still asks for the playlist\'s own', (tester) async {
      await tester.pumpWidget(app(PlaylistCover(playlist: _pl(), size: 120), own: true));
      expect(tester.widget<CoverArt>(find.byType(CoverArt)).url, 'cover://pl-p');
    });

    testWidgets('without one it draws the mood cover, never the song mosaic', (tester) async {
      // Navidrome hands every playlist a cover id, even one that is only the
      // song grid; that id alone must not win.
      await tester.pumpWidget(app(PlaylistCover(playlist: _pl(cover: 'pl-p'), size: 120), own: false));
      expect(find.byType(MoodCover), findsOneWidget);
      expect(find.byType(CoverArt), findsNothing);
      expect(tester.getSize(find.byType(PlaylistCover)).width, 120);
    });

    testWidgets('only the page header prints the name on the cover', (tester) async {
      await tester.pumpWidget(app(PlaylistCover(playlist: _pl(), size: 300), own: false));
      expect(tester.widget<MoodCover>(find.byType(MoodCover)).showName, isFalse);
      await tester.pumpWidget(app(PlaylistCover(playlist: _pl(), size: 300, showName: true), own: false));
      expect(tester.widget<MoodCover>(find.byType(MoodCover)).showName, isTrue);
    });

    testWidgets('the corner radius carries through', (tester) async {
      await tester.pumpWidget(app(PlaylistCover(playlist: _pl(), size: 120, radius: 9), own: false));
      expect(tester.widget<MoodCover>(find.byType(MoodCover)).radius, 9);
    });

    testWidgets('inside a desktop shelf it takes the shelf\'s tile size', (tester) async {
      await tester.pumpWidget(app(ShelfSize(size: 176, child: PlaylistCover(playlist: _pl(), size: 120)), own: false));
      expect(tester.getSize(find.byType(PlaylistCover)).width, 176);
      expect(tester.widget<MoodCover>(find.byType(MoodCover)).size, 176);
    });
  });
}
