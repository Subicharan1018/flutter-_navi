import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../core/theme.dart';
import '../../widgets/art/navi_icons.dart';
import '../../models/library_sort.dart';
import '../../providers/library_provider.dart';
import '../../widgets/desktop_dialogs.dart';
import '../../widgets/ui/action_sheet.dart';
import '../../widgets/ui/sort_menu_button.dart';
import '../../utils/platform_utils.dart';

/// What each sort is called unless a list names it its own way.
const sortLabels = <LibrarySortField, String>{
  LibrarySortField.name: 'Title',
  LibrarySortField.artistName: 'Artist',
  LibrarySortField.album: 'Album',
  LibrarySortField.year: 'Year',
  LibrarySortField.recentlyAdded: 'Recently Added',
  LibrarySortField.recentlyPlayed: 'Recently Played',
  LibrarySortField.playCount: 'Most Played',
  LibrarySortField.duration: 'Length',
  LibrarySortField.songCount: 'Number of Songs',
  LibrarySortField.updated: 'Recently Updated',
  LibrarySortField.playlistOrder: 'Playlist Order',
};

/// Nav-bar "Sort" button for a library section; opens the sort options with
/// a check on the current one. Picking it again flips the direction. The
/// choice is kept on the device, per section.
class SortButton extends ConsumerWidget {
  final LibraryFilter section;
  final List<LibrarySortField> fields;

  /// Names that differ from [sortLabels] in this list ("Name" for playlists).
  final Map<LibrarySortField, String> labels;
  const SortButton({super.key, required this.section, required this.fields, this.labels = const {}});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SortPicker(
      pref: librarySortProvider.select((m) => m[section] ?? const LibrarySortPreference()),
      fields: fields,
      labels: labels,
      onPick: (f) => ref.read(librarySortProvider.notifier).setSort(section, f),
    );
  }
}

/// A Sort control for any list whose sort lives in [pref]: a "Sort" button on
/// phones, tablets and TV; on desktop the current sort and a chevron.
class SortPicker extends ConsumerWidget {
  final ProviderListenable<LibrarySortPreference> pref;
  final List<LibrarySortField> fields;
  final Map<LibrarySortField, String> labels;
  final void Function(LibrarySortField field) onPick;

  /// On phones: the list's usual sort. In any other, the button names the
  /// sort ("Sort: Artist"), so a list out of its usual order says so.
  final LibrarySortField? usual;
  const SortPicker({super.key, required this.pref, required this.fields, required this.onPick, this.labels = const {}, this.usual});

  String _label(LibrarySortField f) => labels[f] ?? sortLabels[f] ?? f.name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    void open({bool menu = false}) => showPlatformSheet(
          context: context,
          menu: menu,
          builder: (_) => _SortSheet(pref: pref, fields: fields, label: _label, onPick: onPick),
        );
    // Desktop: the current sort and a chevron, opening a menu at the pointer.
    if (PlatformUtils.isDesktop) {
      final p = ref.watch(pref);
      final field = fields.contains(p.field) ? p.field : fields.first;
      return SortMenuButton(label: _label(field), onTap: () => open(menu: true));
    }
    final p = usual == null ? null : ref.watch(pref);
    final named = p != null && fields.contains(p.field) && p.field != usual;
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(44, 44),
      onPressed: open,
      child: Text(named ? 'Sort: ${_label(p.field)}' : 'Sort', style: t.body.copyWith(color: t.accent)),
    );
  }
}

class _SortSheet extends ConsumerWidget {
  final ProviderListenable<LibrarySortPreference> pref;
  final List<LibrarySortField> fields;
  final String Function(LibrarySortField) label;
  final void Function(LibrarySortField field) onPick;
  const _SortSheet({required this.pref, required this.fields, required this.label, required this.onPick});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ThemeTokens.of(context);
    final p = ref.watch(pref);
    // A field this list doesn't offer (saved by an older version) reads as the first.
    final current = fields.contains(p.field) ? p.field : fields.first;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Space.md),
          child: MenuMode.of(context) ? const SizedBox.shrink() : Text('Sort By', style: t.headline),
        ),
        SheetGroup(children: [
          for (final f in fields)
            SheetAction(
              label: label(f),
              detail: current == f ? sortDirectionWords(f, p.field == f ? p.direction : f.firstDirection) : null,
              trailing: current == f ? NaviIcon(NaviGlyph.check, size: 18, color: t.accent) : null,
              onTap: () => onPick(f),
            ),
        ]),
        const SizedBox(height: Space.sm),
      ],
    );
  }
}
