import 'package:flutter/foundation.dart';

// =============================================================================
// Library sort model
// Immutable, Hive-persisted sort preference for each library section.
// =============================================================================

/// Sort field for library sections.
///
/// Append only: the index is what is saved on the device.
enum LibrarySortField {
  name,
  recentlyAdded,
  playCount,
  duration,
  artistName,
  album,
  year,
  recentlyPlayed,
  songCount,

  /// A playlist's last change (Subsonic `changed`).
  updated,

  /// The order the list has on the server (a playlist's own order).
  playlistOrder;

  /// The direction a field opens in: dates and counts newest or most first,
  /// words A to Z, lengths shortest first.
  LibrarySortDirection get firstDirection => switch (this) {
        recentlyAdded || recentlyPlayed || playCount || updated || year || songCount => LibrarySortDirection.desc,
        name || artistName || album || duration || playlistOrder => LibrarySortDirection.asc,
      };
}

/// The direction of [field] in plain words ("Newest first", "A to Z").
String sortDirectionWords(LibrarySortField field, LibrarySortDirection direction) {
  final asc = direction == LibrarySortDirection.asc;
  return switch (field) {
    LibrarySortField.name || LibrarySortField.artistName || LibrarySortField.album => asc ? 'A to Z' : 'Z to A',
    LibrarySortField.recentlyAdded ||
    LibrarySortField.recentlyPlayed ||
    LibrarySortField.updated ||
    LibrarySortField.year =>
      asc ? 'Oldest first' : 'Newest first',
    LibrarySortField.playCount || LibrarySortField.songCount => asc ? 'Fewest first' : 'Most first',
    LibrarySortField.duration => asc ? 'Shortest first' : 'Longest first',
    LibrarySortField.playlistOrder => asc ? 'First to last' : 'Last to first',
  };
}

/// Sort direction.
enum LibrarySortDirection { asc, desc }

/// Immutable sort preference for one library section.
@immutable
class LibrarySortPreference {
  const LibrarySortPreference({
    this.field = LibrarySortField.name,
    this.direction = LibrarySortDirection.asc,
  });

  final LibrarySortField field;
  final LibrarySortDirection direction;

  LibrarySortPreference copyWith({
    LibrarySortField? field,
    LibrarySortDirection? direction,
  }) => LibrarySortPreference(
    field: field ?? this.field,
    direction: direction ?? this.direction,
  );

  /// Flip direction if same field tapped again, otherwise open the new field
  /// in its natural direction ([LibrarySortField.firstDirection]).
  LibrarySortPreference toggleField(LibrarySortField tapped) {
    if (tapped == field) {
      return copyWith(
        direction: direction == LibrarySortDirection.asc
            ? LibrarySortDirection.desc
            : LibrarySortDirection.asc,
      );
    }
    return LibrarySortPreference(field: tapped, direction: tapped.firstDirection);
  }

  // ── Persistence keys ──────────────────────────────────────────────────────

  static const _fieldKey = 'library_sort_field_';
  static const _dirKey = 'library_sort_dir_';

  String fieldHiveKey(String section) => '$_fieldKey$section';
  String dirHiveKey(String section) => '$_dirKey$section';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LibrarySortPreference &&
          runtimeType == other.runtimeType &&
          field == other.field &&
          direction == other.direction;

  @override
  int get hashCode => Object.hash(field, direction);
}
