import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show GestureBinding, PointerCancelEvent, PointerEvent, PointerMoveEvent, PointerUpEvent, kPrimaryButton, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/focus/navi_focus.dart';
import '../shell/desktop/desktop_layout.dart';
import '../../core/theme.dart';
import '../../models/library_sort.dart';
import '../ui/navi_icon_button.dart';
import '../ui/sliver_width_builder.dart';
import '../ui/states.dart';
import '../../features/online_fetch/ui/fetch_activity.dart' show showAddSongsToPlaylist;
import '../../models/download_state.dart';
import '../../models/song.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/download_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../utils/format.dart';
import '../../utils/platform_utils.dart';
import '../../utils/queue_actions.dart';
import '../art/navi_icons.dart';
import '../cover_art.dart';
import '../desktop_dialogs.dart';
import '../download_badge.dart';
import '../now_playing_bars.dart';
import '../options_menu.dart';
import '../ui/action_sheet.dart';
import '../ui/collection_hero.dart' show CollectionDownloadProgress;

// =============================================================================
// song_table.dart — the Windows song list.
//
// A table, not tall cards: #, title + artist, album, date added, duration, with
// a pinned header you can sort by. Rows are 48 px. Click selects, Ctrl/Shift
// extend, a row's box (shown on hover, and on every row once two are picked)
// ticks it in or out, the header box picks all; with two or more picked the
// header becomes a bar that plays, queues, downloads or removes them. Double-click
// or Enter plays, right-click opens the menu, rows drag to
// reorder (in a playlist) or onto a playlist in the sidebar. Phones, tablets and
// TVs keep [SongTile]; pages choose with [useSongTable].
// =============================================================================

/// Windows and Linux windows get the table, at any width. A narrow window drops
/// columns; it never falls back to phone rows.
bool useSongTable() => PlatformUtils.isDesktop;

/// What is being dragged out of a table: the selected songs, and the playlist
/// they came from (so dropping inside it reorders instead of adding).
class SongDrag {
  final List<Song> songs;
  final List<int> indexes;
  final String? sourcePlaylistId;
  const SongDrag(this.songs, this.indexes, this.sourcePlaylistId);
}

enum SongSort { none, title, album, added, duration }

class SongTableSliver extends ConsumerStatefulWidget {
  final List<Song> songs;

  /// Plays [song] with [ordered] (the rows as shown, sorted and filtered) as the queue.
  final void Function(Song song, List<Song> ordered) onPlay;

  final String? playlistId;

  /// Delete / "Remove from Playlist". Null where songs cannot be removed.
  final void Function(List<Song> songs)? onRemove;

  /// Reorder by drag: move the rows at [from] (indexes into [songs]) so they sit
  /// before [before] (an index into [songs], `songs.length` for the end).
  final void Function(List<int> from, int before)? onReorder;

  final bool showArtwork;
  final bool showAlbum;

  /// "Added": when the song entered the library. Shown where the list is not
  /// one album's tracks.
  final bool showDateAdded;

  /// A short reason per row ("You play it on weekday evenings"), shown as a "Why"
  /// column where there is room. Null = no such column.
  final String? Function(Song song)? whyLabel;

  /// A sort the page keeps (and remembers): the headers show it, a header click
  /// asks [onSort] for it, and [songs] are shown in the order given. Null: the
  /// table sorts by its headers itself, until it is closed.
  final LibrarySortPreference? sort;
  final void Function(LibrarySortField field)? onSort;

  const SongTableSliver({
    super.key,
    required this.songs,
    required this.onPlay,
    this.playlistId,
    this.onRemove,
    this.onReorder,
    this.showArtwork = true,
    this.showAlbum = true,
    this.showDateAdded = false,
    this.whyLabel,
    this.sort,
    this.onSort,
  });

  @override
  ConsumerState<SongTableSliver> createState() => SongTableState();

  static const double rowHeight = 48;
  static const double headerHeight = 32;

  /// Ctrl+F: finds in the table on screen. Returns false when there is none.
  static bool tryFind() {
    for (final s in SongTableState._live.toList().reversed) {
      if (s._visible) {
        s.openFind();
        return true;
      }
    }
    return false;
  }
}

class SongTableState extends ConsumerState<SongTableSliver> {
  static final _live = <SongTableState>[];

  final _focus = FocusNode(debugLabel: 'SongTable');
  final _find = TextEditingController();
  final _findFocus = FocusNode();
  bool _finding = false;

  SongSort _sort = SongSort.none;
  bool _asc = true;

  /// Selected rows, as indexes into [_rows]; [_anchor] and [_cursor] drive Shift ranges and arrows.
  final _selected = <int>{};
  int _anchor = -1;
  int _cursor = -1;
  List<String> _idsAtSelection = const [];
  final _rowContexts = <int, BuildContext>{};

  bool get _visible => mounted && TickerMode.valuesOf(context).enabled;

  @override
  void initState() {
    super.initState();
    _live.add(this);
    _idsAtSelection = [for (final s in widget.songs) s.id];
    _find.addListener(() => setState(_clearSelection));
    _focus.addListener(() => setState(() {})); // the cursor outline follows focus
    DesktopLayout.hiddenColumns.addListener(_columnsChanged);
  }

  @override
  void dispose() {
    _live.remove(this);
    DesktopLayout.hiddenColumns.removeListener(_columnsChanged);
    _unroute();
    _stopAutoScroll();
    _focus.dispose();
    _find.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  void _columnsChanged() {
    if (mounted) setState(() {});
  }

  void openFind() {
    setState(() => _finding = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _findFocus.requestFocus());
  }

  void _closeFind() {
    setState(() {
      _finding = false;
      _find.clear();
    });
    _focus.requestFocus();
  }

  // ── The rows as shown ─────────────────────────────────────────────────────

  List<Song> _rowsCache = const [];
  List<Song>? _rowsFrom;
  SongSort _rowsSort = SongSort.none;
  bool _rowsAsc = true;
  String _rowsQuery = '';

  List<Song> get _rows {
    final q = _find.text.trim().toLowerCase();
    if (identical(_rowsFrom, widget.songs) && _rowsSort == _sort && _rowsAsc == _asc && _rowsQuery == q) {
      return _rowsCache;
    }
    var list = widget.songs;
    if (q.isNotEmpty) {
      list = [
        for (final s in list)
          if (s.title.toLowerCase().contains(q) || s.artist.toLowerCase().contains(q) || s.album.toLowerCase().contains(q))
            s,
      ];
    }
    if (_sort != SongSort.none) {
      int cmp(Song a, Song b) => switch (_sort) {
            SongSort.title => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
            SongSort.album => a.album.toLowerCase().compareTo(b.album.toLowerCase()),
            SongSort.added => (a.created ?? DateTime(0)).compareTo(b.created ?? DateTime(0)),
            SongSort.duration => a.duration.compareTo(b.duration),
            SongSort.none => 0,
          };
      list = [...list]..sort(_asc ? cmp : (a, b) => cmp(b, a));
    }
    _rowsFrom = widget.songs;
    _rowsSort = _sort;
    _rowsAsc = _asc;
    _rowsQuery = q;
    return _rowsCache = list;
  }

  /// Rows may be dragged to reorder only in the playlist's own order.
  bool get _canReorder => widget.onReorder != null && _sort == SongSort.none && _find.text.trim().isEmpty;

  @override
  void didUpdateWidget(SongTableSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = [for (final s in widget.songs) s.id];
    if (!_sameIds(ids, _idsAtSelection)) _clearSelection();
    _idsAtSelection = ids;
  }

  /// True when [b] is [a] with more rows added at the end (a list that paged
  /// in): the selection survives that, and nothing else.
  static bool _sameIds(List<String> a, List<String> b) {
    if (b.length > a.length) return false;
    for (var i = 0; i < b.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _clearSelection() {
    _selected.clear();
    _anchor = _cursor = -1;
  }

  // ── Which row is playing ──────────────────────────────────────────────────

  /// Whether the row at [index] showing [song] is the one playing. A song can
  /// be in a playlist twice, so the song id alone is not enough: when the queue
  /// is this table's rows in this order, the queue position says which row.
  /// Otherwise the first row with that song is the playing one.
  bool _isPlayingRow(PlayerState s, Song song, int index) {
    if (s.currentSong?.id != song.id) return false;
    final rows = _rows;
    if (s.queue.length == rows.length) {
      var same = true;
      for (var i = 0; i < rows.length && same; i++) {
        same = s.queue[i].id == rows[i].id;
      }
      if (same) return s.currentIndex == index;
    }
    return rows.indexWhere((r) => r.id == song.id) == index;
  }

  // ── Auto-scroll while dragging ────────────────────────────────────────────

  Timer? _autoScroll;
  double _autoScrollSpeed = 0;

  /// Called as a dragged row moves: near the top or bottom edge of the list the
  /// page scrolls, faster the closer the pointer is to the edge.
  void _dragMoved(Offset global) {
    final scrollable = Scrollable.maybeOf(context);
    final box = scrollable?.context.findRenderObject();
    if (scrollable == null || box is! RenderBox || !box.attached) return;
    final local = box.globalToLocal(global);
    const zone = 72.0;
    // The pinned header covers the top rows; start a little below it.
    final top = SongTableSliver.headerHeight + 8;
    double speed = 0;
    if (local.dy < top + zone) {
      speed = -((top + zone - local.dy) / zone).clamp(0.0, 1.5) * 18;
    } else if (local.dy > box.size.height - zone) {
      speed = ((local.dy - (box.size.height - zone)) / zone).clamp(0.0, 1.5) * 18;
    }
    _autoScrollSpeed = speed;
    if (speed == 0) {
      _stopAutoScroll();
      return;
    }
    _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      final p = scrollable.position;
      final next = (p.pixels + _autoScrollSpeed).clamp(p.minScrollExtent, p.maxScrollExtent);
      if (next != p.pixels) p.jumpTo(next);
    });
  }

  /// A drag began. Its source row may scroll out of view and be disposed (which
  /// silences the row's own drag callbacks), so the pointer is followed here instead.
  void _dragStarted() {
    if (_routed) return;
    _routed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  bool _routed = false;

  void _unroute() {
    if (!_routed) return;
    _routed = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
  }

  void _onPointer(PointerEvent e) {
    if (e is PointerMoveEvent) {
      _dragMoved(e.position);
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      _unroute();
      _stopAutoScroll();
    }
  }

  void _stopAutoScroll() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _autoScrollSpeed = 0;
  }

  // ── Selection ─────────────────────────────────────────────────────────────

  void _select(int i, {bool ctrl = false, bool shift = false}) {
    setState(() {
      if (shift && _anchor >= 0) {
        final lo = math.min(_anchor, i), hi = math.max(_anchor, i);
        if (!ctrl) _selected.clear();
        _selected.addAll([for (var k = lo; k <= hi; k++) k]);
      } else if (ctrl) {
        if (!_selected.remove(i)) _selected.add(i);
        _anchor = i;
      } else {
        _selected
          ..clear()
          ..add(i);
        _anchor = i;
      }
      _cursor = i;
    });
    _focus.requestFocus();
  }

  /// A row's box: tick [i] in or out, keeping the rest (Shift ticks the range).
  void _toggle(int i, {bool shift = false}) => _select(i, ctrl: true, shift: shift);

  /// The header box: everything, or (when everything is picked) nothing.
  void _toggleAll() {
    final n = _rows.length;
    setState(() {
      if (n > 0 && _selected.length < n) {
        _selected
          ..clear()
          ..addAll([for (var i = 0; i < n; i++) i]);
        _anchor = 0;
        _cursor = n - 1;
      } else {
        _clearSelection();
      }
    });
    _focus.requestFocus();
  }

  /// The header box's state: true all, false none, null some.
  bool? get _allState {
    final n = _rows.length;
    final picked = _selected.where((i) => i < n).length;
    if (picked == 0) return false;
    return picked == n ? true : null;
  }

  List<Song> get _selectedSongs {
    final rows = _rows;
    final idx = _selected.where((i) => i < rows.length).toList()..sort();
    return [for (final i in idx) rows[i]];
  }

  void _move(int delta, {bool shift = false}) {
    final n = _rows.length;
    if (n == 0) return;
    final to = (_cursor < 0 ? (delta > 0 ? 0 : n - 1) : _cursor + delta).clamp(0, n - 1);
    if (shift) {
      _select(to, shift: true);
    } else {
      _select(to);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(to));
  }

  /// Scroll [i] into view, below the pinned header.
  void _reveal(int i) {
    final ctx = _rowContexts[i];
    final box = ctx?.findRenderObject();
    if (box is RenderBox && box.attached) {
      box.showOnScreen(
        rect: Rect.fromLTRB(0, -SongTableSliver.headerHeight, box.size.width, box.size.height),
        duration: const Duration(milliseconds: 80),
      );
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final rows = _rows;
    if (ctrl && !shift && (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp)) {
      // Ctrl+arrow walks the cursor and leaves the selection; Ctrl+Space ticks the row.
      final n = rows.length;
      if (n == 0) return KeyEventResult.handled;
      final d = k == LogicalKeyboardKey.arrowDown ? 1 : -1;
      final to = (_cursor < 0 ? (d > 0 ? 0 : n - 1) : _cursor + d).clamp(0, n - 1);
      setState(() => _cursor = to);
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(to));
    } else if (ctrl && k == LogicalKeyboardKey.space) {
      if (_cursor >= 0 && _cursor < rows.length) _toggle(_cursor);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      _move(1, shift: shift);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _move(-1, shift: shift);
    } else if (k == LogicalKeyboardKey.pageDown) {
      _move(10, shift: shift);
    } else if (k == LogicalKeyboardKey.pageUp) {
      _move(-10, shift: shift);
    } else if (k == LogicalKeyboardKey.home && rows.isNotEmpty) {
      _select(0, shift: shift);
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(0));
    } else if (k == LogicalKeyboardKey.end && rows.isNotEmpty) {
      _select(rows.length - 1, shift: shift);
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(rows.length - 1));
    } else if (ctrl && k == LogicalKeyboardKey.keyA) {
      setState(() {
        _selected
          ..clear()
          ..addAll([for (var i = 0; i < rows.length; i++) i]);
        _anchor = 0;
        _cursor = rows.length - 1;
      });
    } else if (ctrl && k == LogicalKeyboardKey.keyF) {
      openFind();
    } else if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      if (_cursor >= 0 && _cursor < rows.length) widget.onPlay(rows[_cursor], rows);
    } else if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
      final remove = widget.onRemove;
      if (remove == null || _selected.isEmpty) return KeyEventResult.ignored;
      final songs = _selectedSongs;
      setState(_clearSelection);
      remove(songs);
    } else if (k == LogicalKeyboardKey.escape && _selected.isNotEmpty) {
      setState(_clearSelection);
    } else if (k == LogicalKeyboardKey.contextMenu && _cursor >= 0) {
      _menu(_cursor);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ── Menus ─────────────────────────────────────────────────────────────────

  void _menu(int i) {
    final rows = _rows;
    if (i >= rows.length) return;
    if (!_selected.contains(i)) _select(i);
    final songs = _selectedSongs;
    if (songs.length <= 1) {
      final song = rows[i];
      showSongActions(
        context,
        song,
        playlistId: widget.playlistId,
        onRemoveFromPlaylist: widget.onRemove == null ? null : () => widget.onRemove!([song]),
      );
      return;
    }
    final page = context;
    showDesktopMenu<void>(
      context: context,
      builder: (_) => SheetGroup(children: [
        SheetAction(
          label: 'Play ${songs.length} Songs',
          hint: 'Enter',
          icon: NaviGlyph.play,
          onTap: () => widget.onPlay(songs.first, songs),
        ),
        SheetAction(
          label: 'Play Next',
          icon: NaviGlyph.playNext,
          onTap: () => queueSongs(page, ref, songs, next: true),
        ),
        SheetAction(
          label: 'Add to Queue',
          icon: NaviGlyph.queue,
          onTap: () => queueSongs(page, ref, songs, next: false),
        ),
        SheetAction(
          label: 'Add to a Playlist…',
          icon: NaviGlyph.addToPlaylist,
          onTap: () => showAddSongsToPlaylist(page, songs),
        ),
        if (PlatformUtils.supportsOfflineFiles && _notOnDevice(ref.read(downloadStateProvider), songs) > 0)
          SheetAction(
            label: _notOnDevice(ref.read(downloadStateProvider), songs) == 1
                ? 'Download 1 Song'
                : 'Download ${_notOnDevice(ref.read(downloadStateProvider), songs)} Songs',
            icon: NaviGlyph.downloadCircle,
            onTap: () => downloadPicked(ref, songs),
          ),
        if (widget.onRemove != null)
          SheetAction(
            label: 'Remove ${songs.length} from Playlist',
            hint: 'Del',
            icon: NaviGlyph.minus,
            destructive: true,
            onTap: () {
              setState(_clearSelection);
              widget.onRemove!(songs);
            },
          ),
      ]),
    );
  }

  // ── Several rows selected: a count and what to do with them ───────────────

  Widget _selectionBar(List<Song> songs) {
    final page = context;
    return LayoutBuilder(builder: (context, box) {
      final t = ThemeTokens.of(context);
      // Under ~640 px the actions keep their icons and drop their words (a tooltip
      // and the screen-reader label still name them).
      final compact = box.maxWidth < 640;
      return Row(
        children: [
          SizedBox(
            width: _Columns.check,
            child: Align(alignment: Alignment.centerLeft, child: _TickBox(value: _allState, label: 'Select all', onTap: _toggleAll)),
          ),
          const SizedBox(width: 6),
          Text('${songs.length} selected', style: t.footnote.copyWith(color: t.textPrimary, fontWeight: FontWeight.w700)),
          SizedBox(width: compact ? Space.sm : Space.lg),
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _BarAction(label: 'Play', icon: NaviGlyph.play, compact: compact, onTap: () => widget.onPlay(songs.first, songs)),
                  _BarAction(
                    label: 'Add to…',
                    icon: NaviGlyph.addToPlaylist,
                    compact: compact,
                    onTap: () {
                      showDesktopMenu<void>(
                        context: page,
                        builder: (_) => SheetGroup(children: [
                          SheetAction(label: 'Play Next', icon: NaviGlyph.playNext, onTap: () => queueSongs(page, ref, songs, next: true)),
                          SheetAction(label: 'Add to Queue', icon: NaviGlyph.queue, onTap: () => queueSongs(page, ref, songs, next: false)),
                          SheetAction(label: 'A Playlist…', icon: NaviGlyph.addToPlaylist, onTap: () => showAddSongsToPlaylist(page, songs)),
                        ]),
                      );
                    },
                  ),
                  if (PlatformUtils.supportsOfflineFiles) _DownloadPicked(songs: songs, compact: compact),
                  if (widget.onRemove != null)
                    _BarAction(
                      label: 'Remove',
                      icon: NaviGlyph.minus,
                      compact: compact,
                      danger: true,
                      onTap: () {
                        setState(_clearSelection);
                        widget.onRemove!(songs);
                      },
                    ),
                ],
              ),
            ),
          ),
          const Spacer(),
          _BarAction(label: 'Clear', icon: NaviGlyph.close, compact: compact, onTap: () => setState(_clearSelection)),
        ],
      );
    });
  }

  // ── Which columns show ────────────────────────────────────────────────────

  void _columnsMenu() {
    showDesktopMenu<void>(
      context: context,
      width: 200,
      builder: (_) => SheetGroup(children: [
        if (widget.showAlbum)
          SheetAction(
            label: 'Album',
            icon: DesktopLayout.hiddenColumns.value.contains('album') ? null : NaviGlyph.check,
            keepOpen: false,
            onTap: () => DesktopLayout.toggleColumn('album'),
          ),
        if (widget.showDateAdded)
          SheetAction(
            label: 'Date added',
            icon: DesktopLayout.hiddenColumns.value.contains('added') ? null : NaviGlyph.check,
            keepOpen: false,
            onTap: () => DesktopLayout.toggleColumn('added'),
          ),
      ]),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  /// The header that matches a page's sort, if one does.
  static SongSort _headerFor(LibrarySortField f) => switch (f) {
        LibrarySortField.name => SongSort.title,
        LibrarySortField.album => SongSort.album,
        LibrarySortField.recentlyAdded => SongSort.added,
        LibrarySortField.duration => SongSort.duration,
        _ => SongSort.none,
      };

  static LibrarySortField? _fieldFor(SongSort s) => switch (s) {
        SongSort.title => LibrarySortField.name,
        SongSort.album => LibrarySortField.album,
        SongSort.added => LibrarySortField.recentlyAdded,
        SongSort.duration => LibrarySortField.duration,
        SongSort.none => null,
      };

  void _toggleSort(SongSort s) {
    final ask = widget.onSort;
    if (ask != null) {
      final f = _fieldFor(s);
      if (f == null) return;
      setState(_clearSelection);
      ask(f);
      return;
    }
    _toggleLocalSort(s);
  }

  void _toggleLocalSort(SongSort s) => setState(() {
        _clearSelection();
        if (_sort != s) {
          _sort = s;
          _asc = true;
        } else if (_asc) {
          _asc = false;
        } else {
          _sort = SongSort.none;
          _asc = true;
        }
      });

  /// Rebuilt when this State builds (selection, sort, rows, columns) or the
  /// width changes; not on every frame of a scroll (see [SliverWidthBuilder]).
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return SliverWidthBuilder(builder: (context, w) => _table(rows, w));
  }

  Widget _table(List<Song> rows, double w) {
    final hidden = DesktopLayout.hiddenColumns.value;
    final cols = _Columns(
      album: widget.showAlbum && w >= 640 && !hidden.contains('album'),
      added: widget.showDateAdded && w >= 900 && !hidden.contains('added'),
      why: widget.whyLabel != null && w >= 760,
      width: w,
    );
    final picked = _selectedSongs;
    return SliverMainAxisGroup(
      slivers: [
        if (_finding) SliverToBoxAdapter(child: _FindBar(controller: _find, focus: _findFocus, onClose: _closeFind)),
        SliverPersistentHeader(
          pinned: true,
          delegate: _HeaderDelegate(
            columns: cols,
            sort: widget.sort != null ? _headerFor(widget.sort!.field) : _sort,
            asc: widget.sort != null ? widget.sort!.direction == LibrarySortDirection.asc : _asc,
            focus: _focus,
            onKey: _onKey,
            onSort: _toggleSort,
            showArtwork: widget.showArtwork,
            onColumns: (widget.showAlbum || widget.showDateAdded) ? _columnsMenu : null,
            selectionCount: picked.length,
            rowCount: rows.length,
            allState: _allState,
            onSelectAll: rows.isEmpty ? null : _toggleAll,
            selectionBar: picked.length > 1 ? _selectionBar(picked) : null,
          ),
        ),
        if (rows.isEmpty && _find.text.isNotEmpty)
          SliverToBoxAdapter(
            child: MessageState(
              icon: NaviGlyph.search,
              art: EmptyArtKind.noResults,
              title: 'No songs match “${_find.text.trim()}”',
              message: 'Check the spelling or use fewer words.',
              actionLabel: 'Clear search',
              onAction: _find.clear,
            ),
          )
        else
          SliverFixedExtentList(
            itemExtent: SongTableSliver.rowHeight,
            delegate: SliverChildBuilderDelegate(
              (context, i) => _Row(
                key: ValueKey('row_${rows[i].id}_$i'),
                table: this,
                index: i,
                song: rows[i],
                columns: cols,
              ),
              childCount: rows.length,
            ),
          ),
      ],
    );
  }
}

/// Which columns fit, and how wide the fixed ones are.
class _Columns {
  final bool album;
  final bool added;
  final bool why;
  final double width;
  const _Columns({required this.album, required this.added, this.why = false, required this.width});

  static const double num = 56;

  /// The tick box at the start of the # column (rows and header).
  static const double check = 24;
  static const double dateW = 112;
  static const double durW = 64;
  static const double menuW = 44;
}

class _HeaderDelegate extends SliverPersistentHeaderDelegate {
  final _Columns columns;
  final SongSort sort;
  final bool asc;
  final FocusNode focus;
  final KeyEventResult Function(FocusNode, KeyEvent) onKey;
  final void Function(SongSort) onSort;
  final bool showArtwork;
  final VoidCallback? onColumns;

  /// With several rows picked the header becomes this bar (a count, Play, Add to, Remove).
  final Widget? selectionBar;
  final int selectionCount;

  /// The header's tick box: all rows (true), none (false) or some (null).
  final int rowCount;
  final bool? allState;
  final VoidCallback? onSelectAll;

  _HeaderDelegate({
    required this.columns,
    required this.sort,
    required this.asc,
    required this.focus,
    required this.onKey,
    required this.onSort,
    required this.showArtwork,
    this.onColumns,
    this.selectionBar,
    this.selectionCount = 0,
    this.rowCount = 0,
    this.allState = false,
    this.onSelectAll,
  });

  @override
  double get minExtent => SongTableSliver.headerHeight;
  @override
  double get maxExtent => SongTableSliver.headerHeight;

  @override
  bool shouldRebuild(_HeaderDelegate old) =>
      old.columns.album != columns.album ||
      old.columns.added != columns.added ||
      old.sort != sort ||
      old.asc != asc ||
      old.selectionCount != selectionCount ||
      old.rowCount != rowCount ||
      old.allState != allState ||
      // The bar holds the picked songs, and is a new widget whenever the table
      // builds: the same count can be other songs.
      !identical(old.selectionBar, selectionBar) ||
      old.showArtwork != showArtwork;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final t = ThemeTokens.of(context);
    Widget cell(String label, SongSort? s, {TextAlign align = TextAlign.left}) {
      final on = s != null && sort == s;
      final text = Text(
        label,
        style: t.caption1.copyWith(color: on ? t.textPrimary : t.textSecondary, fontWeight: FontWeight.w600),
      );
      final content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          text,
          if (on) ...[
            const SizedBox(width: 4),
            Transform.rotate(angle: asc ? math.pi : 0, child: NaviIcon(NaviGlyph.chevronDown, size: 11, color: t.textPrimary)),
          ],
        ],
      );
      if (s == null) return content;
      // A real control: focusable (Tab, then Enter or Space sorts), labelled, with the
      // sort direction named for a screen reader and drawn on the active column.
      return Semantics(
        button: true,
        label: 'Sort by $label',
        value: on ? (asc ? 'ascending' : 'descending') : null,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: NaviPressable(
            onTap: () => onSort(s),
            radius: 4,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 28, minWidth: 28),
              child: Center(widthFactor: 1, child: content),
            ),
          ),
        ),
      );
    }

    return Focus(
      focusNode: focus,
      onKeyEvent: onKey,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.bgBase.withValues(alpha: 0.94),
          border: Border(bottom: BorderSide(color: t.outline, width: 0.5)),
        ),
        child: Padding(
          // No inset: the labels start at the page's left edge, like the title above them.
          padding: EdgeInsets.zero,
          child: selectionBar != null
              ? SizedBox(height: SongTableSliver.headerHeight, child: selectionBar)
              :
              Row(
            children: [
              SizedBox(
                width: _Columns.num,
                child: Row(
                  children: [
                    SizedBox(
                      width: _Columns.check,
                      child: onSelectAll == null
                          ? null
                          : Align(alignment: Alignment.centerLeft, child: _TickBox(value: allState, label: 'Select all', onTap: onSelectAll)),
                    ),
                    cell('#', null),
                  ],
                ),
              ),
              Expanded(flex: 4, child: Align(alignment: Alignment.centerLeft, child: cell('Title', SongSort.title))),
              if (columns.album) Expanded(flex: 3, child: Align(alignment: Alignment.centerLeft, child: cell('Album', SongSort.album))),
              if (columns.why) Expanded(flex: 3, child: Align(alignment: Alignment.centerLeft, child: cell('Why', null))),
              if (columns.added) SizedBox(width: _Columns.dateW, child: Align(alignment: Alignment.centerLeft, child: cell('Added', SongSort.added))),
              SizedBox(width: _Columns.durW, child: Align(alignment: Alignment.centerRight, child: cell('Time', SongSort.duration))),
              SizedBox(
                width: _Columns.menuW,
                child: onColumns == null
                    ? null
                    : Align(
                        alignment: Alignment.centerRight,
                        child: Tooltip(
                          message: 'Choose columns',
                          child: Semantics(
                            button: true,
                            label: 'Choose columns',
                            child: NaviPressable(
                              onTap: onColumns,
                              radius: 6,
                              child: SizedBox(
                                width: 32,
                                height: 28,
                                child: Center(child: NaviIcon(NaviGlyph.listView, size: 15, color: t.textSecondary)),
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FindBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback onClose;
  const _FindBar({required this.controller, required this.focus, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, Space.xs, 0, Space.sm),
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): onClose},
        child: SizedBox(
          height: 34,
          child: TextField(
            controller: controller,
            focusNode: focus,
            style: t.subheadline.copyWith(color: t.textPrimary),
            cursorColor: t.textPrimary,
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Find in this list',
              hintStyle: t.subheadline,
              filled: true,
              fillColor: t.fill,
              contentPadding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 8),
              prefixIcon: Padding(
                padding: const EdgeInsets.all(8),
                child: NaviIcon(NaviGlyph.search, size: 16, color: t.textSecondary),
              ),
              prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              suffixIcon: NaviIconButton(glyph: NaviGlyph.close, tooltip: 'Close (Esc)', onTap: onClose, size: 14),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
            ),
          ),
        ),
      ),
    );
  }
}

class _Row extends ConsumerStatefulWidget {
  final SongTableState table;
  final int index;
  final Song song;
  final _Columns columns;
  const _Row({super.key, required this.table, required this.index, required this.song, required this.columns});

  @override
  ConsumerState<_Row> createState() => _RowState();
}

class _RowState extends ConsumerState<_Row> {
  bool _hover = false;

  /// While a drag is over this row: show the insertion line above or below it.
  bool? _dropBelow;

  SongTableState get _t => widget.table;
  bool get _selected => _t._selected.contains(widget.index);

  /// The row the keyboard is on: outlined while the table has focus and keys,
  /// not the mouse, are driving.
  bool get _cursorRow =>
      _t._cursor == widget.index &&
      _t._focus.hasFocus &&
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  @override
  void initState() {
    super.initState();
    _t._rowContexts[widget.index] = context;
  }

  @override
  void dispose() {
    if (_t._rowContexts[widget.index] == context) _t._rowContexts.remove(widget.index);
    super.dispose();
  }

  void _down(PointerDownEvent e) {
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (e.buttons == kPrimaryButton && e.localPosition.dx < _Columns.check) {
      // The row's box: tick in or out, never clearing the others.
      _t._toggle(widget.index, shift: shift);
      return;
    }
    if (e.buttons == kPrimaryButton) {
      // Pressing inside a multi-selection keeps it, so it can be dragged as a group.
      if (_selected && !ctrl && !shift && _t._selected.length > 1) {
        _t._focus.requestFocus();
        return;
      }
      _t._select(widget.index, ctrl: ctrl, shift: shift);
    } else if (e.buttons == kSecondaryButton && !_selected) {
      _t._select(widget.index);
    }
  }

  @override
  Widget build(BuildContext context) {
    _t._rowContexts[widget.index] = context;
    final t = ThemeTokens.of(context);
    final song = widget.song;
    final cols = widget.columns;
    final selected = _selected;
    final isCurrent = ref.watch(playerProvider.select((s) => _t._isPlayingRow(s, song, widget.index)));
    final isPlaying = isCurrent && ref.watch(playerProvider.select((s) => s.isPlaying));
    final artist = shortArtists(displayArtist(song, ref.watch(catalogSongProvider(song.id))));
    final svc = ref.read(subsonicServiceProvider);
    final rows = _t._rows;

    // The box shows on hover, on a picked row, and on every row once two are
    // picked, so more can be ticked with the mouse alone.
    final showBox = _hover || selected || _t._selected.length > 1;
    final numCell = SizedBox(
      width: _Columns.num,
      child: Row(
        children: [
          SizedBox(
            width: _Columns.check,
            child: showBox
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: _TickBox(
                      value: selected,
                      label: 'Select ${song.title}',
                      onTap: () => _t._toggle(widget.index),
                      rowHandlesPointer: true,
                    ),
                  )
                : null,
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _hover
                  ? MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _t.widget.onPlay(song, rows),
                        child: Tooltip(
                          message: 'Play',
                          child: SizedBox(width: 32, height: 32, child: Center(child: NaviIcon(NaviGlyph.play, size: 16, color: t.textPrimary, filled: true))),
                        ),
                      ),
                    )
                  : isCurrent
                      ? NowPlayingBars(isPlaying: isPlaying, color: t.textPrimary, size: 14)
                      : Text(
                          '${widget.index + 1}',
                          style: t.footnote.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
            ),
          ),
        ],
      ),
    );

    final title = Expanded(
      flex: 4, // Title 4 : Album 3, so Album is not pushed 600 px away from the title
      child: Row(
        children: [
          if (_t.widget.showArtwork) ...[
            CoverArt(
              url: svc.getCoverArtUrl(song.coverArt.isNotEmpty ? song.coverArt : song.id),
              size: 36,
              radius: 4,
            ),
            const SizedBox(width: Space.md),
          ],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.subheadline.copyWith(
                    color: isCurrent ? t.accent : t.textPrimary,
                    fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.footnote),
              ],
            ),
          ),
        ],
      ),
    );

    // The row's text starts exactly at the page's left edge (the same x as the page
    // title); the hover / selected wash and the focus outline reach [_wash] px beyond it.
    const wash = 8.0;
    late Widget Function() content; // the row's columns, defined just below
    Widget body = SizedBox(
      height: SongTableSliver.rowHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: -wash,
            right: -wash,
            top: 0,
            bottom: 0,
            child: DecoratedBox(
              // Three states that cannot be mistaken for each other: hover is a 9% wash,
              // selected a stronger 16% fill, the keyboard cursor a 2 px outline inside the row.
              decoration: BoxDecoration(
                color: selected
                    ? t.selected
                    : (_hover ? t.hover : Colors.transparent),
                borderRadius: BorderRadius.circular(6),
                border: _dropBelow == null
                    ? null
                    : Border(
                        top: _dropBelow! ? BorderSide.none : BorderSide(color: t.textPrimary, width: 2),
                        bottom: _dropBelow! ? BorderSide(color: t.textPrimary, width: 2) : BorderSide.none,
                      ),
              ),
              position: DecorationPosition.background,
              child: _cursorRow
                  ? DecoratedBox(
                      key: const Key('row-cursor'),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: t.accent, width: 2)),
                    )
                  : null,
            ),
          ),
          Positioned.fill(child: Builder(builder: (_) => content())),
        ],
      ),
    );

    content = () => Row(
        children: [
          numCell,
          title,
          if (cols.album)
            Expanded(
              flex: 3,
              child: Padding(
                padding: const EdgeInsets.only(right: Space.md),
                child: Text(song.album, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.footnote),
              ),
            ),
          if (cols.why)
            Expanded(
              flex: 3,
              child: Padding(
                padding: const EdgeInsets.only(right: Space.md),
                child: Text(_t.widget.whyLabel?.call(song) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.footnote),
              ),
            ),
          if (cols.added)
            SizedBox(
              width: _Columns.dateW,
              child: Text(song.created == null ? '' : _date(song.created!), style: t.footnote),
            ),
          SizedBox(
            width: _Columns.durW,
            // The download mark sits in the time column's free left side, so it
            // comes and goes without moving anything.
            child: Row(
              children: [
                DownloadBadge(songId: song.id),
                Expanded(
                  child: Text(
                    formatTrackDuration(song.duration),
                    maxLines: 1,
                    textAlign: TextAlign.right,
                    style: t.footnote.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: _Columns.menuW,
            // Built only while shown: a hidden button per visible row was a
            // focusable, tooltip and ink for ~25 rows, rebuilt as rows scroll in.
            child: _hover || selected
                ? NaviIconButton(glyph: NaviGlyph.more, tooltip: 'More', onTap: () => _t._menu(widget.index))
                : null,
          ),
        ],
      );

    body = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _down,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: () => _t.widget.onPlay(song, rows),
        onSecondaryTapUp: (_) => _t._menu(widget.index),
        child: body,
      ),
    );

    // Drag out: this row, or the whole selection if it is part of one.
    final dragged = selected ? _t._selectedSongs : [song];
    final dragIdx = selected ? (_t._selected.toList()..sort()) : [widget.index];
    body = Draggable<SongDrag>(
      data: SongDrag(dragged, dragIdx, _t.widget.playlistId),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      maxSimultaneousDrags: 1,
      onDragStarted: _t._dragStarted,
      onDragEnd: (_) => _t._stopAutoScroll(),
      onDraggableCanceled: (_, _) => _t._stopAutoScroll(),
      onDragCompleted: _t._stopAutoScroll,
      feedback: _DragChip(label: dragged.length == 1 ? song.title : '${dragged.length} songs'),
      childWhenDragging: Opacity(opacity: 0.45, child: body),
      child: body,
    );

    if (_t._canReorder) {
      final inner = body;
      body = DragTarget<SongDrag>(
        onWillAcceptWithDetails: (d) => d.data.sourcePlaylistId != null && d.data.sourcePlaylistId == _t.widget.playlistId,
        onMove: (d) {
          final box = context.findRenderObject() as RenderBox?;
          if (box == null) return;
          final below = box.globalToLocal(d.offset).dy > box.size.height / 2;
          if (_dropBelow != below) setState(() => _dropBelow = below);
        },
        onLeave: (_) => setState(() => _dropBelow = null),
        onAcceptWithDetails: (d) {
          final below = _dropBelow ?? false;
          setState(() => _dropBelow = null);
          _t.widget.onReorder!(d.data.indexes, widget.index + (below ? 1 : 0));
        },
        builder: (_, _, _) => inner,
      );
    }

    return Semantics(
      selected: selected,
      button: true,
      label: '${song.title}, $artist${isCurrent ? ', now playing' : ''}',
      // A screen reader plays the row, or opens its menu.
      onTap: () => _t.widget.onPlay(song, rows),
      onLongPress: () => _t._menu(widget.index),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: body,
      ),
    );
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static String _date(DateTime d) => '${_months[d.month - 1]} ${d.day}, ${d.year}';
}

class _DragChip extends StatelessWidget {
  final String label;
  const _DragChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Material(
      color: Colors.transparent,
      child: Container(
        margin: const EdgeInsets.only(left: 12, top: 12),
        padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 6),
        constraints: const BoxConstraints(maxWidth: 260),
        decoration: BoxDecoration(
          color: t.bgElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: t.separatorOpaque, width: 1),
        ),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.subheadline.copyWith(color: t.textPrimary)),
      ),
    );
  }
}


// ── Picking several songs ────────────────────────────────────────────────────

/// How many of [songs] are not on the device (never downloaded, or failed).
int _notOnDevice(Map<String, SongDownloadState> dl, List<Song> songs) {
  var n = 0;
  for (final s in songs) {
    final st = dl[s.id]?.status ?? SongDownloadStatus.notDownloaded;
    if (st == SongDownloadStatus.notDownloaded || st == SongDownloadStatus.failed) n++;
  }
  return n;
}

/// Downloads the picked [songs] that are not on the device yet: new ones join
/// the queue as a batch, failed ones are tried again.
void downloadPicked(WidgetRef ref, List<Song> songs) {
  final n = ref.read(downloadStateProvider.notifier);
  final dl = ref.read(downloadStateProvider);
  final failed = [for (final s in songs) if (dl[s.id]?.status == SongDownloadStatus.failed) s];
  unawaited(n.downloadPlaylist(songs));
  for (final s in failed) {
    unawaited(n.downloadSong(s));
  }
}

/// A small tick box: filled with a check when on, a dash when some (header).
/// The row's own pointer handler does the ticking; [onTap] is for a screen
/// reader, and in the header for the pointer too.
class _TickBox extends StatelessWidget {
  final bool? value;
  final String label;
  final VoidCallback? onTap;

  /// In a row the row's pointer handler ticks the box, so a click here must not
  /// tick it a second time.
  final bool rowHandlesPointer;
  const _TickBox({required this.value, required this.label, this.onTap, this.rowHandlesPointer = false});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final on = value != false;
    final box = Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: on ? t.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        border: on ? null : Border.all(color: t.textSecondary, width: 1.4),
      ),
      alignment: Alignment.center,
      child: value == true
          ? NaviIcon(NaviGlyph.check, size: 12, color: t.onAccent)
          : value == null
              ? Container(width: 8, height: 2, decoration: BoxDecoration(color: t.onAccent, borderRadius: BorderRadius.circular(1)))
              : null,
    );
    return Semantics(
      container: true,
      checked: value == true,
      mixed: value == null,
      label: label,
      onTap: onTap,
      child: Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 600),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          // Swallows the row's double-click (which plays) on the box; quick
          // clicks on the box only tick.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: rowHandlesPointer ? () {} : onTap,
            onDoubleTap: () {},
            child: SizedBox(width: 22, height: 28, child: Align(alignment: Alignment.centerLeft, child: box)),
          ),
        ),
      ),
    );
  }
}

/// One action in the selection bar: icon and word, or the icon alone when [compact].
class _BarAction extends StatelessWidget {
  final String label;
  final NaviGlyph icon;
  final VoidCallback? onTap;
  final bool danger;
  final bool compact;
  final Widget? leading;
  final String? semanticLabel;
  const _BarAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
    this.compact = false,
    this.leading,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final color = onTap == null ? t.textSecondary : (danger ? t.danger : t.textPrimary);
    Widget child = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 28, minWidth: 28),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : Space.sm),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            leading ?? NaviIcon(icon, size: 15, color: color),
            if (!compact) ...[
              const SizedBox(width: 6),
              Text(label, style: t.footnote.copyWith(color: color, fontWeight: FontWeight.w600)),
            ],
          ],
        ),
      ),
    );
    child = onTap == null ? child : NaviPressable(onTap: onTap!, radius: 6, child: child);
    if (compact) child = Tooltip(message: semanticLabel ?? label, child: child);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      child: child,
    );
  }
}

/// The selection bar's download: "Download 3" (the picked songs not on the
/// device), then "Downloading" while they go, then "Downloaded".
class _DownloadPicked extends ConsumerWidget {
  final List<Song> songs;
  final bool compact;
  const _DownloadPicked({required this.songs, required this.compact});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final dl = ref.watch(downloadStateProvider);
    final left = _notOnDevice(dl, songs);
    final p = CollectionDownloadProgress.of(songs, dl);
    if (left > 0) {
      return _BarAction(
        label: 'Download $left',
        semanticLabel: left == 1 ? 'Download 1 song' : 'Download $left songs',
        icon: NaviGlyph.download,
        compact: compact,
        onTap: () => downloadPicked(ref, songs),
      );
    }
    if (p.running) {
      return _BarAction(
        label: 'Downloading ${p.done} of ${p.total}',
        semanticLabel: 'Downloading, ${p.done} of ${p.total} done',
        icon: NaviGlyph.download,
        compact: compact,
        onTap: null,
        leading: SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
            value: p.fraction > 0 ? p.fraction : null,
            strokeWidth: 2,
            color: t.textPrimary,
            backgroundColor: t.fill,
          ),
        ),
      );
    }
    return _BarAction(label: 'Downloaded', icon: NaviGlyph.check, compact: compact, onTap: null);
  }
}
