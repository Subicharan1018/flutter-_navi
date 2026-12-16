import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/hive_boxes.dart';

/// How a playlist's mood cover is drawn. Picked in Edit Playlist.
enum PlaylistCoverStyle {
  /// One line through the songs in play order, rising with their energy.
  energyWave('Energy wave'),

  /// Rings spreading from a point, packed tighter the faster the songs.
  ripples('Ripples'),

  /// One large shape whose outline follows the lead mood: sharp or soft.
  moodShapes('Mood shapes'),

  /// A shape for every mood, sized by its share, under a dot screen set by BPM.
  moodBlend('Mood blend');

  final String label;
  const PlaylistCoverStyle(this.label);

  static const fallback = PlaylistCoverStyle.energyWave;

  static PlaylistCoverStyle parse(Object? name) =>
      values.firstWhere((s) => s.name == name, orElse: () => fallback);
}

/// Hive key: playlist id → style name. Kept on this device only.
const playlistCoverStylesKey = 'playlist_cover_styles_v1';

class PlaylistCoverStylesNotifier extends Notifier<Map<String, PlaylistCoverStyle>> {
  @override
  Map<String, PlaylistCoverStyle> build() {
    try {
      final raw = HiveBoxes.prefs.get(playlistCoverStylesKey);
      if (raw is Map) {
        return {for (final e in raw.entries) e.key.toString(): PlaylistCoverStyle.parse(e.value)};
      }
    } catch (_) {}
    return const {};
  }

  Future<void> set(String playlistId, PlaylistCoverStyle style) async {
    state = {...state, playlistId: style};
    try {
      await HiveBoxes.prefs.put(playlistCoverStylesKey, {for (final e in state.entries) e.key: e.value.name});
    } catch (_) {}
  }
}

final playlistCoverStylesProvider =
    NotifierProvider<PlaylistCoverStylesNotifier, Map<String, PlaylistCoverStyle>>(PlaylistCoverStylesNotifier.new);

/// The style one playlist's cover is drawn in.
final playlistCoverStyleProvider = Provider.family<PlaylistCoverStyle, String>(
  (ref, id) => ref.watch(playlistCoverStylesProvider.select((m) => m[id] ?? PlaylistCoverStyle.fallback)),
);
