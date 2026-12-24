import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:navivibe/core/pointer_anchor.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/models/download_state.dart';
import 'package:navivibe/models/library_sort.dart';
import 'package:navivibe/models/song.dart';
import 'package:navivibe/providers/catalog_provider.dart';
import 'package:navivibe/providers/download_provider.dart';
import 'package:navivibe/providers/player_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/utils/platform_utils.dart';
import 'package:navivibe/widgets/now_playing_bars.dart';
import 'package:navivibe/widgets/table/song_table.dart';

Song _s(int i, {int dur = 200, String? album}) => Song(
      id: 's$i',
      title: 'Song ${String.fromCharCode(64 + i)}',
      artist: 'Artist $i',
      album: album ?? 'Album ${(i % 3) + 1}',
      coverArt: 's$i',
      duration: dur + i * 10,
      track: i,
      year: 2024,
      suffix: 'flac',
      bitRate: 900,
      created: DateTime(2024, i, 5),
    );

class _FakePlayer extends StateNotifier<PlayerState> implements PlayerNotifier {
  _FakePlayer({List<Song> queue = const [], int index = -1})
      : super(PlayerState(
          queue: queue,
          currentIndex: index,
          isPlaying: true,
          shuffleMode: false,
          autoplayMode: false,
          repeatMode: LoopMode.off,
          starredIds: const [],
          history: const [],
          syncMode: SyncMode.activeHere,
        ));
  @override
  dynamic noSuchMethod(Invocation i) => i.isMethod ? Future<void>.value() : null;
}

class _FakeSubsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

/// Downloads asked for, by song id; [start] seeds what is already on the device.
class _FakeDownloads extends DownloadStateNotifier {
  _FakeDownloads(this.start, this.asked);
  final Map<String, SongDownloadStatus> start;
  final List<String> asked;

  @override
  Map<String, SongDownloadState> build() => {
        for (final e in start.entries) e.key: SongDownloadState(songId: e.key, status: e.value),
      };

  void put(String id, SongDownloadStatus status, [double progress = 0]) =>
      state = {...state, id: SongDownloadState(songId: id, status: status, progress: progress)};

  void drop(String id) => state = {...state}..remove(id);

  @override
  Future<void> downloadPlaylist(List<Song> songs) async {
    final todo = [for (final s in songs) if (statusOf(s.id) == SongDownloadStatus.notDownloaded) s];
    asked.addAll([for (final s in todo) s.id]);
    state = {...state, for (final s in todo) s.id: SongDownloadState(songId: s.id, status: SongDownloadStatus.queued)};
  }

  @override
  Future<void> downloadSong(Song song, {bool notify = true}) async {
    final st = statusOf(song.id);
    if (st != SongDownloadStatus.notDownloaded && st != SongDownloadStatus.failed) return;
    asked.add(song.id);
    state = {...state, song.id: SongDownloadState(songId: song.id, status: SongDownloadStatus.queued)};
  }
}

class _Harness {
  final downloads = <String>[];
  Map<String, SongDownloadStatus> onDevice = {};
  final played = <String>[];
  List<String> playedQueue = [];
  final removed = <String>[];
  final moves = <(List<int>, int)>[];
}

Widget _app(
  _Harness h,
  List<Song> songs, {
  bool remove = true,
  bool reorder = true,
  String? playlistId = 'pl',
  bool dates = true,
  List<Song> queue = const [],
  int playing = -1,
  LibrarySortPreference? sort,
  void Function(LibrarySortField field)? onSort,
}) =>
    PointerAnchor(
      child: ProviderScope(
        overrides: [
          playerProvider.overrideWith((ref) => _FakePlayer(queue: queue, index: playing)),
          subsonicServiceProvider.overrideWithValue(_FakeSubsonic()),
          catalogSongProvider.overrideWith((ref, id) => null),
          downloadStateProvider.overrideWith(() => _FakeDownloads(h.onDevice, h.downloads)),
        ],
        child: MaterialApp(
          theme: AppTheme.build(AppThemeTokens.fallback),
          builder: (c, child) => ThemeTokens(tokens: AppThemeTokens.fallback, child: child!),
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SongTableSliver(
                        songs: songs,
                        playlistId: playlistId,
                        showDateAdded: dates,
                        onPlay: (s, ordered) {
                          h.played.add(s.id);
                          h.playedQueue = [for (final o in ordered) o.id];
                        },
                        onRemove: remove ? (l) => h.removed.addAll([for (final s in l) s.id]) : null,
                        onReorder: reorder ? (from, before) => h.moves.add((from, before)) : null,
                        sort: sort,
                        onSort: onSort,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

Future<void> _size(WidgetTester tester, double w, double h) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(w, h);
  addTearDown(tester.view.reset);
}

Finder _row(String title) => find.text(title);

Future<void> _click(WidgetTester tester, Finder f, {bool ctrl = false, bool shift = false}) async {
  if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.tap(f);
  await tester.pump(const Duration(milliseconds: 350)); // let the double-tap window close
  await tester.pump();
  if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
}

bool _selected(WidgetTester tester, String title) {
  final sem = tester.getSemantics(find.ancestor(of: find.text(title), matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.selected != null)).first);
  return sem.flagsCollection.isSelected.toBoolOrNull() ?? false;
}

void main() {
  late _Harness h;
  late List<Song> songs;

  setUp(() {
    PlatformUtils.debugDesktopOverride = true;
    h = _Harness();
    songs = [for (var i = 1; i <= 6; i++) _s(i)];
  });
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PointerAnchor.reset();
  });

  group('selection', () {
    testWidgets('a click selects one row, Ctrl adds, Shift takes a range', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song A'));
      expect(_selected(tester, 'Song A'), isTrue);
      expect(_selected(tester, 'Song B'), isFalse);
      await _click(tester, _row('Song C'), ctrl: true);
      expect(_selected(tester, 'Song A'), isTrue);
      expect(_selected(tester, 'Song C'), isTrue);
      expect(_selected(tester, 'Song B'), isFalse);
      await _click(tester, _row('Song E'), shift: true);
      for (final t in ['Song C', 'Song D', 'Song E']) {
        expect(_selected(tester, t), isTrue, reason: t);
      }
      expect(h.played, isEmpty, reason: 'a single click only selects');
    });

    testWidgets('Ctrl+A selects everything, Esc clears it', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song B'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      for (final s in songs) {
        expect(_selected(tester, s.title), isTrue, reason: s.title);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_selected(tester, 'Song A'), isFalse);
    });

    testWidgets('arrow keys move the selection, Shift+arrow extends it', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song B'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(_selected(tester, 'Song C'), isTrue);
      expect(_selected(tester, 'Song B'), isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(_selected(tester, 'Song C'), isTrue);
      expect(_selected(tester, 'Song D'), isTrue);
    });
  });

  group('playing and removing', () {
    testWidgets('double-click plays that row with the rows as shown', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await tester.tap(_row('Song C'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(_row('Song C'));
      await tester.pumpAndSettle();
      expect(h.played, ['s3']);
      expect(h.playedQueue.length, 6);
    });

    testWidgets('Enter plays the selected row', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song D'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(h.played, ['s4']);
    });

    testWidgets('Delete removes the selection from a playlist', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song B'));
      await _click(tester, _row('Song D'), ctrl: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(h.removed, ['s2', 's4']);
    });

    testWidgets('Delete does nothing where songs cannot be removed', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs, remove: false));
      await _click(tester, _row('Song B'));
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(h.removed, isEmpty);
    });
  });

  group('sorting and finding', () {
    List<String> order(WidgetTester tester) {
      final ys = {for (final s in songs) s.title: tester.getTopLeft(find.text(s.title)).dy};
      return (ys.entries.toList()..sort((a, b) => a.value.compareTo(b.value))).map((e) => e.key).toList();
    }

    testWidgets('a header click sorts, again reverses, a third restores the order', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs.reversed.toList()));
      expect(order(tester).first, 'Song F');
      await tester.tap(find.text('Title'));
      await tester.pump();
      expect(order(tester).first, 'Song A');
      await tester.tap(find.text('Title'));
      await tester.pump();
      expect(order(tester).first, 'Song F');
      await tester.tap(find.text('Title'));
      await tester.pump();
      expect(order(tester).first, 'Song F');
    });

    testWidgets('a sort kept outside: a header click asks for it, and the rows stay as given', (tester) async {
      await _size(tester, 1366, 768);
      final asked = <LibrarySortField>[];
      await tester.pumpWidget(_app(
        h,
        songs.reversed.toList(),
        sort: const LibrarySortPreference(field: LibrarySortField.duration, direction: LibrarySortDirection.desc),
        onSort: asked.add,
      ));
      expect(
        find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Sort by Time' && w.properties.value == 'descending'),
        findsOneWidget,
        reason: 'the header shows the page\'s sort',
      );
      await tester.tap(find.text('Title'));
      await tester.pump();
      await tester.tap(find.text('Added'));
      await tester.pump();
      expect(asked, [LibrarySortField.name, LibrarySortField.recentlyAdded]);
      expect(order(tester).first, 'Song F', reason: 'the page sorts; the table shows what it is given');
    });

    testWidgets('sorting by time puts the shortest first', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs.reversed.toList()));
      await tester.tap(find.text('Time'));
      await tester.pump();
      expect(order(tester).first, 'Song A');
    });

    testWidgets('playing from a sorted table queues the sorted order', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs.reversed.toList()));
      await tester.tap(find.text('Title'));
      await tester.pump();
      await _click(tester, _row('Song B'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(h.playedQueue.first, 's1');
      expect(h.played, ['s2']);
    });

    testWidgets('Ctrl+F opens find and narrows the rows', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song A'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'song c');
      await tester.pump();
      expect(find.text('Song C'), findsOneWidget);
      expect(find.text('Song A'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Song A'), findsOneWidget);
    });

    testWidgets('the global Ctrl+F hook finds the table on screen', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      expect(SongTableSliver.tryFind(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
    });
  });

  group('right-click', () {
    testWidgets('on one row opens the song menu at the cursor', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      final at = tester.getCenter(_row('Song B'));
      await tester.tapAt(at, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Play Next'), findsOneWidget);
    });

    testWidgets('on a multi-selection opens a group menu', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song B'));
      await _click(tester, _row('Song D'), ctrl: true);
      await tester.tapAt(tester.getCenter(_row('Song D')), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Play 2 Songs'), findsOneWidget);
      expect(find.text('Remove 2 from Playlist'), findsOneWidget);
      await tester.tap(find.text('Remove 2 from Playlist'));
      await tester.pumpAndSettle();
      expect(h.removed, ['s2', 's4']);
    });

    testWidgets('a held mouse button does not open a menu', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      final g = await tester.startGesture(tester.getCenter(_row('Song B')), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(seconds: 1));
      await g.up();
      await tester.pumpAndSettle();
      expect(find.text('Play Next'), findsNothing);
    });
  });

  group('drag', () {
    testWidgets('dragging a row onto another reorders, with its index and the drop place', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      final g = await tester.startGesture(tester.getCenter(_row('Song B')), kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(0, 20));
      await g.moveTo(tester.getCenter(_row('Song E')) + const Offset(0, 14)); // lower half of E
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(h.moves.single.$1, [1]);
      expect(h.moves.single.$2, 5);
    });

    testWidgets('no reordering in a list that has no playlist (Songs, Favorites)', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs, reorder: false, playlistId: null));
      final g = await tester.startGesture(tester.getCenter(_row('Song B')), kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(0, 20));
      await g.moveTo(tester.getCenter(_row('Song E')));
      await g.up();
      await tester.pumpAndSettle();
      expect(h.moves, isEmpty);
    });
  });

  group('playing mark', () {
    testWidgets('a song in the list twice is marked on the row actually playing, by queue position', (tester) async {
      await _size(tester, 1366, 768);
      final a = _s(1), b = _s(2), c = _s(3);
      final list = [a, b, a, c]; // "Song A" twice
      await tester.pumpWidget(_app(h, list, queue: list, playing: 2));
      final bars = find.byType(NowPlayingBars);
      expect(bars, findsOneWidget);
      expect(find.text('3'), findsNothing);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
    });

    testWidgets('with a queue that is not this table, the first row with that song is marked', (tester) async {
      await _size(tester, 1366, 768);
      final a = _s(1), b = _s(2);
      await tester.pumpWidget(_app(h, [b, a, a], queue: [a], playing: 0));
      expect(find.byType(NowPlayingBars), findsOneWidget);
      expect(find.text('2'), findsNothing, reason: 'row 2 (first "Song A") is the playing one');
      expect(find.text('3'), findsOneWidget);
    });
  });

  group('auto-scroll while dragging', () {
    testWidgets('holding a dragged row near the bottom edge scrolls the list, near the top scrolls back', (tester) async {
      await _size(tester, 1366, 500);
      final many = [for (var i = 1; i <= 60; i++) _s(i % 26 + 1)];
      await tester.pumpWidget(_app(h, many));
      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable).first);
      expect(scrollable.position.pixels, 0);
      final g = await tester.startGesture(tester.getCenter(find.textContaining('Song ').first), kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(0, 20));
      await g.moveTo(const Offset(600, 490)); // the bottom edge
      await tester.pump(const Duration(milliseconds: 600));
      final down = scrollable.position.pixels;
      expect(down, greaterThan(100));
      await g.moveTo(const Offset(600, 60)); // the top edge, below the header
      await tester.pump(const Duration(milliseconds: 600));
      expect(scrollable.position.pixels, lessThan(down));
      await g.up();
      await tester.pump(const Duration(seconds: 1));
      final stopped = scrollable.position.pixels;
      await tester.pump(const Duration(milliseconds: 300));
      expect(scrollable.position.pixels, stopped, reason: 'it stops when the drag ends');
    });
  });

  group('width', () {
    testWidgets('columns drop as the window narrows; the table never overflows', (tester) async {
      for (final w in [1920.0, 1366.0, 1100.0, 860.0, 600.0, 420.0]) {
        await _size(tester, w, 700);
        await tester.pumpWidget(_app(h, songs));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'width $w');
        expect(find.text('Added').evaluate().isNotEmpty, w - 0 >= 900, reason: 'Added at $w');
        expect(find.text('Album').evaluate().isNotEmpty, w >= 640, reason: 'Album at $w');
        expect(find.text('Title'), findsOneWidget);
      }
    });

    testWidgets('hovering a row shows its play button in the # column', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      expect(find.byTooltip('Play'), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('Song C')));
      await tester.pump();
      expect(find.byTooltip('Play'), findsOneWidget);
    });
  });

  group('download state on a row', () {
    Finder inRow(String title, Finder what) =>
        find.descendant(of: find.ancestor(of: find.text(title), matching: find.byType(Listener)).first, matching: what);
    _FakeDownloads downloads(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(SongTableSliver))).read(downloadStateProvider.notifier) as _FakeDownloads;

    testWidgets('each state has its mark; a song not on the device has none', (tester) async {
      h.onDevice = {
        's2': SongDownloadStatus.downloaded,
        's3': SongDownloadStatus.queued,
        's4': SongDownloadStatus.downloading,
        's5': SongDownloadStatus.failed,
      };
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      expect(find.byTooltip('Downloaded'), findsOneWidget);
      expect(inRow('Song B', find.byTooltip('Downloaded')), findsOneWidget);
      expect(inRow('Song C', find.byTooltip('Waiting to download')), findsOneWidget);
      expect(inRow('Song D', find.byTooltip('Downloading')), findsOneWidget);
      expect(inRow('Song E', find.byTooltip('Download failed')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Song B.*Downloaded', dotAll: true)), findsOneWidget, reason: 'a screen reader hears it with the row');
    });

    testWidgets('it comes when a download finishes and goes when it is removed, moving nothing', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      final time = tester.getRect(find.text('3:40')); // Song B
      final title = tester.getRect(_row('Song B'));
      expect(find.byTooltip('Downloaded'), findsNothing);

      downloads(tester).put('s2', SongDownloadStatus.downloading, 0.4);
      await tester.pump();
      expect(inRow('Song B', find.byTooltip('Downloading')), findsOneWidget);
      downloads(tester).put('s2', SongDownloadStatus.downloaded);
      await tester.pump();
      expect(inRow('Song B', find.byTooltip('Downloaded')), findsOneWidget);
      expect(tester.getRect(_row('Song B')), title);
      expect(tester.getRect(find.text('3:40')).right, time.right);

      downloads(tester).drop('s2');
      await tester.pump();
      expect(find.byTooltip('Downloaded'), findsNothing);
    });

    testWidgets('a progress tick rebuilds only that song\'s mark', (tester) async {
      h.onDevice = {'s1': SongDownloadStatus.downloaded, 's2': SongDownloadStatus.downloading};
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      final rebuilt = <String>[];
      debugOnRebuildDirtyWidget = (e, _) => rebuilt.add('${e.widget.runtimeType}');
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      downloads(tester).put('s2', SongDownloadStatus.downloading, 0.5);
      await tester.pump();
      debugOnRebuildDirtyWidget = null;
      expect(rebuilt.where((w) => w == 'DownloadBadge'), hasLength(1));
      expect(rebuilt.where((w) => w == '_Row' || w == 'SongTableSliver'), isEmpty);
    });

    testWidgets('it fits a narrow window, long times and large text', (tester) async {
      h.onDevice = {for (final s in songs) s.id: SongDownloadStatus.downloaded};
      final long = [_s(1, dur: 6000), ...songs.skip(1)];
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final w in [1366.0, 600.0, 420.0]) {
        await _size(tester, w, 700);
        await tester.pumpWidget(_app(h, long));
        expect(tester.takeException(), isNull, reason: 'width $w');
        expect(find.byTooltip('Downloaded'), findsNWidgets(6), reason: 'width $w');
        final time = tester.getRect(find.text('100:10'));
        expect(time.height, tester.getRect(find.text('3:40')).height, reason: 'one line at $w');
        expect(tester.getRect(inRow('Song A', find.byTooltip('Downloaded'))).right, lessThanOrEqualTo(time.left), reason: 'width $w');
      }
    });
  });

  group('pick several and download', () {
    testWidgets('the bar acts on the songs picked now, not an earlier pick of the same size', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song C'));
      await _click(tester, _row('Song D'), shift: true); // C, D
      await _click(tester, _row('Song B'), shift: true); // B, C: still two
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.text('Download 2'));
      await tester.pump();
      expect(h.downloads, ['s2', 's3']);
      await tester.tap(find.text('Play'));
      await tester.pump();
      expect(h.playedQueue, ['s2', 's3']);
      await tester.tap(find.text('Remove'));
      await tester.pump();
      expect(h.removed, ['s2', 's3']);
    });

    Finder check(String title) => find.bySemanticsLabel('Select $title');

    testWidgets('a row\'s checkbox adds it to the selection without clearing the rest', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song B'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_row('Song D')));
      await tester.pump();
      await _click(tester, check('Song D'));
      expect(_selected(tester, 'Song B'), isTrue);
      expect(_selected(tester, 'Song D'), isTrue);
      expect(h.played, isEmpty, reason: 'ticking a box never plays');
      // With two picked every row shows its box; ticking again takes it out.
      await _click(tester, check('Song F'));
      expect(_selected(tester, 'Song F'), isTrue);
      await _click(tester, check('Song D'));
      expect(_selected(tester, 'Song D'), isFalse);
      expect(_selected(tester, 'Song B'), isTrue);
    });

    testWidgets('the header box selects every row, and clears them again', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, find.bySemanticsLabel('Select all'));
      for (final s in songs) {
        expect(_selected(tester, s.title), isTrue, reason: s.title);
      }
      expect(find.text('6 selected'), findsOneWidget);
      await _click(tester, find.bySemanticsLabel('Select all'));
      expect(_selected(tester, 'Song A'), isFalse);
      expect(find.text('6 selected'), findsNothing);
    });

    testWidgets('the selection bar downloads the picked songs not yet on the device', (tester) async {
      h.onDevice = {'s4': SongDownloadStatus.downloaded, 's5': SongDownloadStatus.failed};
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song B'));
      await _click(tester, _row('Song E'), shift: true);
      expect(find.text('4 selected'), findsOneWidget);
      expect(find.text('Download 3'), findsOneWidget, reason: 'one of the four is already downloaded');
      await tester.tap(find.text('Download 3'));
      await tester.pump();
      expect(h.downloads..sort(), ['s2', 's3', 's5'], reason: 'a failed one is tried again');
      expect(find.text('Downloading 1 of 4'), findsOneWidget, reason: 'the one already on the device counts as done');
    });

    testWidgets('a picked set already on the device reads Downloaded', (tester) async {
      h.onDevice = {'s1': SongDownloadStatus.downloaded, 's2': SongDownloadStatus.downloaded};
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song A'));
      await _click(tester, _row('Song B'), ctrl: true);
      expect(find.text('Downloaded'), findsOneWidget);
      expect(find.textContaining('Download '), findsNothing);
    });

    testWidgets('the right-click menu on a multi-selection downloads it', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song B'));
      await _click(tester, _row('Song D'), ctrl: true);
      await tester.tapAt(tester.getCenter(_row('Song D')), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download 2 Songs'));
      await tester.pumpAndSettle();
      expect(h.downloads, ['s2', 's4']);
    });

    testWidgets('Ctrl+Space ticks the row the keyboard is on', (tester) async {
      await _size(tester, 1366, 768);
      await tester.pumpWidget(_app(h, songs));
      await _click(tester, _row('Song A'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(_selected(tester, 'Song A'), isTrue);
      expect(_selected(tester, 'Song B'), isFalse);
      expect(_selected(tester, 'Song C'), isTrue);
    });

    testWidgets('the selection bar fits a narrow window', (tester) async {
      h.onDevice = {'s3': SongDownloadStatus.downloading};
      for (final w in [1366.0, 860.0, 600.0, 420.0]) {
        await _size(tester, w, 700);
        await tester.pumpWidget(const SizedBox()); // a fresh table each width, nothing picked
        await tester.pumpWidget(_app(h, songs));
        await _click(tester, find.bySemanticsLabel('Select all'));
        expect(tester.takeException(), isNull, reason: 'width $w');
        expect(find.bySemanticsLabel(RegExp('Download')), findsWidgets, reason: 'width $w');
      }
    });
  });
}
