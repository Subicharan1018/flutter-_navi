import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce/hive.dart';

import '../../core/hive_boxes.dart';

import '../../core/focus/navi_focus.dart';
import '../../core/theme.dart';
import '../../widgets/art/navi_icons.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/desktop_dialogs.dart';
import '../../widgets/shell/desktop/desktop_layout.dart';
import '../../widgets/ui/action_sheet.dart';
import '../../widgets/ui/large_title_page.dart';
import '../../widgets/ui/media.dart';
import '../../widgets/ui/states.dart';
import '../../widgets/ui/sort_menu_button.dart';
import '../../widgets/ui/playlist_cover.dart';
import 'library_entries.dart';
import '../../features/library_extras/logic/library_extras_providers.dart' show duplicateCountProvider, sharedInboxProvider;
import '../../features/library_extras/ui/duplicates_screen.dart';
import '../../features/library_extras/ui/shared_inbox_screen.dart';
import '../../widgets/shell/nav_stack.dart' show navigateInApp;
import '../../utils/format.dart';
import '../../providers/pins_provider.dart';
import '../library_screen.dart' show PinsGrid;

// =============================================================================
// desktop_library_page.dart — Library on Windows: the whole collection as a
// page you can read, not a menu. Playlists, Albums or Artists, as tiles or as a
// sortable list, with right-click menus and a Play button on hover.
// =============================================================================

/// Append only: the choice is saved on the device by name.
enum LibSort {
  library,
  name,
  artist,
  count,
  duration,
  year,
  added,
  updated,
  played,
  plays;

  /// Dates and play counts open newest or most first; the rest as before.
  bool get opensAscending => switch (this) {
        added || updated || played || plays => false,
        _ => true,
      };
}

/// The Library page's sort for each tab, kept on the device.
class DesktopLibrarySort {
  static String _sortKey(LibKind k) => 'desktop_library_sort_${k.name}';
  static String _ascKey(LibKind k) => 'desktop_library_asc_${k.name}';

  static (LibSort, bool) read(LibKind kind) {
    if (!Hive.isBoxOpen('prefs')) return (LibSort.library, true);
    final name = HiveBoxes.prefs.get(_sortKey(kind));
    final sort = LibSort.values.where((s) => s.name == name).firstOrNull ?? LibSort.library;
    final asc = HiveBoxes.prefs.get(_ascKey(kind));
    return (sort, asc is bool ? asc : true);
  }

  static void write(LibKind kind, LibSort sort, bool asc) {
    if (!Hive.isBoxOpen('prefs')) return;
    HiveBoxes.prefs.put(_sortKey(kind), sort.name);
    HiveBoxes.prefs.put(_ascKey(kind), asc);
  }
}

/// A sort's direction in words, for the sort menu.
String _directionWords(LibSort s, bool asc) => switch (s) {
      LibSort.name || LibSort.artist => asc ? 'A to Z' : 'Z to A',
      LibSort.count || LibSort.plays => asc ? 'Fewest first' : 'Most first',
      LibSort.duration => asc ? 'Shortest first' : 'Longest first',
      LibSort.year || LibSort.added || LibSort.updated || LibSort.played => asc ? 'Oldest first' : 'Newest first',
      LibSort.library => '',
    };

class DesktopLibraryPage extends ConsumerStatefulWidget {
  const DesktopLibraryPage({super.key});

  @override
  ConsumerState<DesktopLibraryPage> createState() => _DesktopLibraryPageState();
}

class _DesktopLibraryPageState extends ConsumerState<DesktopLibraryPage> {
  LibKind _kind = LibKind.playlists;

  /// Each tab's sort, read from the device the first time the tab shows.
  final _sorts = <LibKind, (LibSort, bool)>{};
  (LibSort, bool) get _current => _sorts[_kind] ??= DesktopLibrarySort.read(_kind);
  LibSort get _sort => _current.$1;
  bool get _asc => _current.$2;

  void _pickSort(LibSort s) => setState(() {
        final next = _sort == s && s != LibSort.library ? (s, !_asc) : (s, s.opensAscending);
        _sorts[_kind] = next;
        DesktopLibrarySort.write(_kind, next.$1, next.$2);
      });

  List<LibEntry> _sorted(List<LibEntry> list) {
    if (_sort == LibSort.library) return list;
    int cmp(LibEntry a, LibEntry b) => switch (_sort) {
          LibSort.name => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          LibSort.artist => a.secondary.toLowerCase().compareTo(b.secondary.toLowerCase()),
          LibSort.count => a.count.compareTo(b.count),
          LibSort.duration => a.duration.compareTo(b.duration),
          LibSort.year => a.year.compareTo(b.year),
          LibSort.plays => a.plays.compareTo(b.plays),
          LibSort.added || LibSort.updated || LibSort.played || LibSort.library => 0,
        };
    DateTime? date(LibEntry e) => switch (_sort) {
          LibSort.added => e.added,
          LibSort.updated => e.updated,
          LibSort.played => e.played,
          _ => null,
        };
    final byDate = _sort == LibSort.added || _sort == LibSort.updated || _sort == LibSort.played;
    int ordered(LibEntry a, LibEntry b) {
      if (byDate) {
        // No date (the server didn't say) goes last, whichever way.
        final da = date(a), db = date(b);
        if (da == null || db == null) {
          if (da != null) return -1;
          if (db != null) return 1;
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        }
        final c = da.compareTo(db);
        return _asc ? c : -c;
      }
      return _asc ? cmp(a, b) : cmp(b, a);
    }

    // Sorting never mixes your playlists with other people's.
    return sortWithinSections(list, ordered);
  }

  /// "Shared with you" folds away.
  bool _sharedCollapsed = false;


  void _sortMenu() {
    showDesktopMenu<void>(
      context: context,
      width: 220,
      builder: (_) => SheetGroup(children: [
        for (final (s, label) in [
          (LibSort.library, 'Library order'),
          (LibSort.name, 'Name'),
          if (_kind == LibKind.albums) (LibSort.artist, 'Artist'),
          if (_kind == LibKind.albums) (LibSort.year, 'Year'),
          if (_kind != LibKind.artists) (LibSort.added, 'Recently added'),
          if (_kind == LibKind.playlists) (LibSort.updated, 'Recently updated'),
          if (_kind == LibKind.albums) (LibSort.played, 'Recently played'),
          if (_kind == LibKind.albums) (LibSort.plays, 'Most played'),
          if (_kind != LibKind.artists) (LibSort.count, 'Number of songs') else (LibSort.count, 'Number of albums'),
          if (_kind != LibKind.artists) (LibSort.duration, 'Length'),
        ])
          SheetAction(
            label: label,
            detail: _sort == s && s != LibSort.library ? _directionWords(s, _asc) : null,
            icon: _sort == s ? NaviGlyph.check : null,
            keepOpen: false,
            onTap: () => _pickSort(s),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    var entries = libraryEntries(context, ref, _kind);
    // In library order the sections still come first, in their order.
    entries = _sort == LibSort.library ? sortWithinSections(entries, (a, b) => 0) : _sorted(entries);
    final rows = sectionRows(entries, sharedCollapsed: _sharedCollapsed);
    void toggleShared() => setState(() => _sharedCollapsed = !_sharedCollapsed);
    final pins = ref.watch(pinsProvider);
    final columns = _columns(_kind, entries);
    final inbox = ref.watch(sharedInboxProvider);
    final toolbar = SliverToBoxAdapter(
      child: _Toolbar(
        kind: _kind,
        onKind: (k) => setState(() => _kind = k),
        onSort: _sortMenu,
        sort: _sort,
        asc: _asc,
        inboxTotal: inbox.entries.length,
        inboxNew: inbox.newCount,
        // Offered once the scan has found something, so a clean library shows no tool.
        hasDuplicates: ref.watch(duplicateCountProvider) > 0,
        onInbox: () => navigateInApp(context, const SharedInboxScreen(), title: 'Shared with you'),
        onDuplicates: () => navigateInApp(context, const DuplicatesScreen(), title: 'Merge Duplicates'),
      ),
    );
    final n = entries.length;
    final noun = switch (_kind) {
      LibKind.playlists => n == 1 ? 'playlist' : 'playlists',
      LibKind.albums => n == 1 ? 'album' : 'albums',
      LibKind.artists => n == 1 ? 'artist' : 'artists',
    };
    return LargeTitlePage(
      title: 'Library',
      // Title and count, one filter row, then the collection.
      desktopCount: '$n $noun',
      slivers: [
        // The filter row sits right under the title; in the list view it
        // follows the table's width so its sort and view buttons line up.
        ValueListenableBuilder<bool>(
          valueListenable: DesktopLayout.libraryGrid,
          builder: (context, grid, _) =>
              grid || entries.isEmpty ? toolbar : SliverConstrainedCrossAxis(maxExtent: _listMaxWidth, sliver: toolbar),
        ),
        if (pins.isNotEmpty) ...[
          const SliverToBoxAdapter(child: SectionHeader(title: 'Pinned')),
          PinsGrid(pins: pins),
          const SliverToBoxAdapter(child: SizedBox(height: Space.xl)),
        ],
        if (entries.isEmpty) ...[
          SliverToBoxAdapter(
            child: MessageState(
              icon: NaviGlyph.library,
              title: switch (_kind) {
                LibKind.playlists => 'No playlists yet',
                LibKind.albums => 'No albums yet',
                LibKind.artists => 'No artists yet',
              },
              message: 'What you add to your server appears here.',
            ),
          ),
        ] else
          ValueListenableBuilder<bool>(
            valueListenable: DesktopLayout.libraryGrid,
            builder: (context, grid, _) => grid
                // Tiles: as many columns as the width holds, so a wide window gets
                // more tiles, not bigger gaps.
                ? SliverMainAxisGroup(slivers: [
                    // Each section is its own grid under its own header.
                    for (final group in _groups(rows)) ...[
                      if (group.$1 != null) SliverToBoxAdapter(child: _PageSectionHeader(header: group.$1!, onToggle: toggleShared)),
                      if (group.$2.isNotEmpty) _Grid(entries: group.$2),
                    ],
                  ])
                // List: a table of a few short columns stops being readable when
                // stretched across 1900 px, so it stops at 1600 (left, on the
                // title's edge) and the toolbar's sort and view buttons follow it.
                : SliverConstrainedCrossAxis(
                    maxExtent: _listMaxWidth,
                    sliver: SliverMainAxisGroup(slivers: [
                      _ListHeader(kind: _kind, sort: _sort, asc: _asc, onSort: _pickSort, columns: columns),
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => switch (rows[i]) {
                            LibHeaderRow() => _PageSectionHeader(header: rows[i] as LibHeaderRow, onToggle: toggleShared),
                            LibEntryRow(:final entry) => SizedBox(height: 56, child: _ListRow(entry: entry, columns: columns)),
                          },
                          childCount: rows.length,
                        ),
                      ),
                    ]),
                  ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: Space.xxl)),
      ],
    );
  }
}

/// Rows as (header, entries under it) groups, for the tile view.
List<(LibHeaderRow?, List<LibEntry>)> _groups(List<LibRow> rows) {
  final out = <(LibHeaderRow?, List<LibEntry>)>[];
  for (final r in rows) {
    switch (r) {
      case LibHeaderRow():
        out.add((r, <LibEntry>[]));
      case LibEntryRow(:final entry):
        if (out.isEmpty) out.add((null, <LibEntry>[]));
        out.last.$2.add(entry);
    }
  }
  return out;
}

/// "Your playlists" / "Collab playlists" / "Shared with you" on the page: text,
/// no card. "Shared with you" folds away.
class _PageSectionHeader extends StatelessWidget {
  final LibHeaderRow header;
  final VoidCallback onToggle;
  const _PageSectionHeader({required this.header, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final row = Row(children: [
      Text(header.section.title, style: t.title3),
      const SizedBox(width: Space.sm),
      Text('${header.count}', style: t.footnote),
      if (header.collapsible) ...[
        const SizedBox(width: Space.xs),
        AnimatedRotation(
          turns: header.collapsed ? 0 : 0.25,
          duration: const Duration(milliseconds: 150),
          child: NaviIcon(NaviGlyph.chevron, size: 14, color: t.textMuted),
        ),
      ],
    ]);
    return Semantics(
      header: true,
      label: header.collapsible
          ? '${header.section.title}, ${header.count}, ${header.collapsed ? 'collapsed' : 'expanded'}'
          : header.section.title,
      child: Padding(
        padding: EdgeInsets.fromLTRB(pageGutter(context), Space.xl, pageGutter(context), Space.sm),
        child: header.collapsible
            ? NaviFocusable(radius: 6, onTap: onToggle, semanticLabel: header.section.title, child: row)
            : row,
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  final LibKind kind;
  final ValueChanged<LibKind> onKind;
  final VoidCallback onSort;
  final LibSort sort;
  final bool asc;
  final int inboxTotal;
  final int inboxNew;
  final bool hasDuplicates;
  final VoidCallback onInbox;
  final VoidCallback onDuplicates;
  const _Toolbar({
    required this.kind,
    required this.onKind,
    required this.onSort,
    required this.sort,
    required this.asc,
    required this.inboxTotal,
    required this.inboxNew,
    required this.hasDuplicates,
    required this.onInbox,
    required this.onDuplicates,
  });

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(pageGutter(context), Space.xs, pageGutter(context), Space.lg),
      child: Row(
        children: [
          Expanded(child: Wrap(runSpacing: Space.sm, children: [
          for (final (k, label) in const [
            (LibKind.playlists, 'Playlists'),
            (LibKind.albums, 'Albums'),
            (LibKind.artists, 'Artists'),
          ])
            Padding(
              padding: const EdgeInsets.only(right: Space.sm),
              child: Semantics(
                button: true,
                selected: kind == k,
                label: label,
                child: NaviFocusable(
                  radius: Radii.capsule,
                  hoverTint: false,
                  onTap: () => onKind(k),
                  child: Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                    decoration: BoxDecoration(
                      color: kind == k ? t.accentFill : t.fill,
                      borderRadius: BorderRadius.circular(Radii.capsule),
                    ),
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        label,
                        style: t.subheadline.copyWith(
                          color: kind == k ? t.bgBase : t.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // Tools, set apart from the kinds by their quieter text.
          if (inboxNew > 0)
            _ToolLink(label: 'Shared with you · $inboxNew new', onTap: onInbox),
          if (hasDuplicates) _ToolLink(label: 'Merge duplicates', onTap: onDuplicates),
        ])),
          SortMenuButton(
            label: switch (sort) {
              LibSort.library => 'Library order',
              LibSort.name => asc ? 'Name A–Z' : 'Name Z–A',
              LibSort.artist => asc ? 'Artist A–Z' : 'Artist Z–A',
              LibSort.count => asc ? 'Fewest first' : 'Most first',
              LibSort.duration => asc ? 'Shortest first' : 'Longest first',
              LibSort.year => asc ? 'Oldest first' : 'Newest first',
              LibSort.added => asc ? 'Added, oldest first' : 'Recently added',
              LibSort.updated => asc ? 'Updated, oldest first' : 'Recently updated',
              LibSort.played => asc ? 'Played, longest ago' : 'Recently played',
              LibSort.plays => asc ? 'Least played' : 'Most played',
            },
            onTap: onSort,
          ),
          const SizedBox(width: Space.xs),
          ValueListenableBuilder<bool>(
            valueListenable: DesktopLayout.libraryGrid,
            builder: (context, grid, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ViewToggle(glyph: NaviGlyph.gridView, label: 'Tiles', on: grid, onTap: () => DesktopLayout.setLibraryGrid(true)),
                _ViewToggle(glyph: NaviGlyph.listView, label: 'List', on: !grid, onTap: () => DesktopLayout.setLibraryGrid(false)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _ToolLink({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: Space.sm),
      child: Semantics(
        button: true,
        label: label,
        child: NaviFocusable(
          radius: Radii.capsule,
          onTap: onTap,
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            alignment: Alignment.center,
            child: Text(label, style: t.subheadline.copyWith(color: t.textSecondary, fontWeight: FontWeight.w600)),
          ),
        ),
      ),
    );
  }
}

class _ViewToggle extends StatelessWidget {
  final NaviGlyph glyph;
  final String label;
  final bool on;
  final VoidCallback onTap;
  const _ViewToggle({required this.glyph, required this.label, required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: on,
        label: label,
        child: NaviFocusable(
          radius: 8,
          hoverTint: !on,
          onTap: onTap,
          child: Container(
            width: 36,
            height: 32,
            decoration: BoxDecoration(color: on ? t.bgOverlay : Colors.transparent, borderRadius: BorderRadius.circular(8)),
            alignment: Alignment.center,
            child: NaviIcon(glyph, size: 18, color: on ? t.textPrimary : t.textSecondary),
          ),
        ),
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  final List<LibEntry> entries;
  const _Grid({required this.entries});

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: pageGutter(context)),
      sliver: SliverLayoutBuilder(
        builder: (context, c) {
          final (columns, card) = desktopTiles(c.crossAxisExtent, ArtSize.of(context).tile, Space.lg);
          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: Space.lg,
              mainAxisSpacing: Space.xl,
              mainAxisExtent: card + 48,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, i) {
                final e = entries[i];
                return MediaCard(
                  title: e.title,
                  subtitle: switch (e.kind) {
                    LibKind.playlists => songCount(e.count),
                    LibKind.albums => e.secondary,
                    LibKind.artists => 'Artist',
                  },
                  artUrl: e.artUrl,
                  art: e.playlist != null && e.artUrl == null ? PlaylistCover(playlist: e.playlist!, size: card) : null,
                  size: card,
                  circular: e.circular,
                  placeholderIcon: e.placeholder,
                  onTap: e.onTap,
                  onLongPress: e.onMenu,
                  onPlay: e.onPlay,
                );
              },
              childCount: entries.length,
            ),
          );
        },
      ),
    );
  }
}

/// One column of the list view.
class _Col {
  final String label;
  final LibSort sort;
  final double? width; // null: flexible
  final bool right;
  final String Function(LibEntry) text;
  const _Col(this.label, this.sort, this.text, {this.width, this.right = false});
}

/// The list stops growing here: wider than this the eye loses the row.
/// The one rule for width on Windows: a table fills its page (the extra goes to
/// the Name column) up to here, which a real window beside the rail rarely
/// reaches; a form (Settings) is a 720 column sitting 48 px after its nav.
const double _listMaxWidth = 1600;

List<_Col> _columns(LibKind kind, List<LibEntry> entries) {
  String time(LibEntry e) => e.duration <= 0 ? '' : formatLongDuration(e.duration);
  switch (kind) {
    case LibKind.playlists:
      return [
        // An Owner column with nobody in it is a gap, not information: only when
        // at least one playlist names an owner.
        if (entries.any((e) => e.secondary.trim().isNotEmpty)) _Col('Owner', LibSort.artist, (e) => e.secondary),
        _Col('Songs', LibSort.count, (e) => '${e.count}', width: 80, right: true),
        _Col('Time', LibSort.duration, time, width: 110, right: true),
      ];
    case LibKind.albums:
      return [
        _Col('Artist', LibSort.artist, (e) => e.secondary),
        _Col('Year', LibSort.year, (e) => e.year > 0 ? '${e.year}' : '', width: 70, right: true),
        _Col('Songs', LibSort.count, (e) => '${e.count}', width: 80, right: true),
        _Col('Time', LibSort.duration, time, width: 110, right: true),
      ];
    case LibKind.artists:
      return [_Col('Albums', LibSort.count, (e) => '${e.count}', width: 90, right: true)];
  }
}

class _ListHeader extends StatelessWidget {
  final LibKind kind;
  final LibSort sort;
  final bool asc;
  final void Function(LibSort) onSort;
  final List<_Col> columns;
  const _ListHeader({required this.kind, required this.sort, required this.asc, required this.onSort, required this.columns});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    Widget cell(String label, LibSort s) {
      final on = sort == s;
      return Semantics(
        button: true,
        label: 'Sort by $label',
        child: NaviFocusable(
          radius: 4,
          hoverTint: false,
          onTap: () => onSort(s),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 28, minWidth: 28),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: t.footnote.copyWith(color: on ? t.textPrimary : t.textSecondary, fontWeight: FontWeight.w600)),
                if (on) ...[
                  const SizedBox(width: 4),
                  Transform.rotate(angle: asc ? math.pi : 0, child: NaviIcon(NaviGlyph.chevronDown, size: 11, color: t.textPrimary)),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final g = pageGutter(context);
    return SliverToBoxAdapter(
      child: Container(
        height: 32,
        // The cover and the labels start at the page's left edge (the title's x); the row
        // wash, 8 px wider on each side, reaches just outside it.
        margin: EdgeInsets.symmetric(horizontal: g - Space.sm),
        padding: const EdgeInsets.symmetric(horizontal: Space.sm),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: t.outline, width: 0.5))),
        child: Row(
          children: [
            const SizedBox(width: 40 + Space.md),
            Expanded(flex: 5, child: Align(alignment: Alignment.centerLeft, child: cell('Name', LibSort.name))),
            for (final c in columns)
              c.width == null
                  ? Expanded(flex: 3, child: Align(alignment: Alignment.centerLeft, child: cell(c.label, c.sort)))
                  : SizedBox(width: c.width, child: Align(alignment: c.right ? Alignment.centerRight : Alignment.centerLeft, child: cell(c.label, c.sort))),
          ],
        ),
      ),
    );
  }
}

class _ListRow extends StatelessWidget {
  final LibEntry entry;
  final List<_Col> columns;
  const _ListRow({required this.entry, required this.columns});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final e = entry;
    final num = t.footnote.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: pageGutter(context) - Space.sm),
      child: HoverBuilder(
        builder: (context, hovered) => NaviFocusable(
          radius: 6,
          onTap: e.onTap,
          onSecondaryTap: e.onMenu,
          semanticLabel: '${e.title}, ${e.subtitle}',
          child: Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: Space.sm),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: Stack(
                    children: [
                      e.playlist != null && e.artUrl == null
                          ? PlaylistCover(playlist: e.playlist!, size: 40, radius: Radii.thumb, compact: true)
                          : e.artUrl == null
                          ? Container(
                              decoration: BoxDecoration(color: t.bgElevated, borderRadius: BorderRadius.circular(e.circular ? 20 : Radii.thumb)),
                              alignment: Alignment.center,
                              child: NaviIcon(e.placeholder, size: 20, color: t.textSecondary),
                            )
                          : CoverArt(url: e.artUrl, size: 40, radius: Radii.thumb, circular: e.circular, placeholderIcon: e.placeholder),
                      if (hovered)
                        Positioned.fill(
                          child: GestureDetector(
                            onTap: e.onPlay,
                            child: Tooltip(
                              message: 'Play ${e.title}',
                              child: DecoratedBox(
                                // A 9% white wash (not a black scrim) and a small solid disc that reads on any cover.
                                decoration: BoxDecoration(
                                  color: t.hover,
                                  borderRadius: BorderRadius.circular(e.circular ? 20 : Radii.thumb),
                                ),
                                child: Center(
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(color: t.accentFill, shape: BoxShape.circle),
                                    alignment: Alignment.center,
                                    child: NaviIcon(NaviGlyph.play, size: 12, filled: true, color: t.onAccent),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: Space.md),
                Expanded(
                  flex: 5,
                  child: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.subheadline.copyWith(color: t.textPrimary, fontWeight: FontWeight.w500)),
                ),
                for (final c in columns)
                  c.width == null
                      ? Expanded(flex: 3, child: Text(c.text(e), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.footnote))
                      : SizedBox(width: c.width, child: Text(c.text(e), textAlign: c.right ? TextAlign.right : TextAlign.left, style: num)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
