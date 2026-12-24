class Playlist {
  final String id;
  final String name;
  final String comment;
  final int songCount;
  final int duration;
  final String? coverArt;

  /// The username that owns it (Subsonic also lists other users' public
  /// playlists). Null when the server doesn't say.
  final String? owner;

  /// When it was made and last changed (Subsonic `created` and `changed`).
  final DateTime? created;
  final DateTime? changed;

  Playlist({
    required this.id,
    required this.name,
    required this.comment,
    required this.songCount,
    required this.duration,
    this.coverArt,
    this.owner,
    this.created,
    this.changed,
  });

  factory Playlist.fromJson(Map<String, dynamic> json) {
    return Playlist(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Unknown Playlist',
      comment: json['comment']?.toString() ?? '',
      songCount: json['songCount'] is int
          ? json['songCount']
          : int.tryParse(json['songCount']?.toString() ?? '') ?? 0,
      duration: json['duration'] is int
          ? json['duration']
          : int.tryParse(json['duration']?.toString() ?? '') ?? 0,
      coverArt: json['coverArt']?.toString(),
      owner: json['owner']?.toString(),
      created: DateTime.tryParse(json['created']?.toString() ?? ''),
      changed: DateTime.tryParse(json['changed']?.toString() ?? ''),
    );
  }

  /// The fields [Playlist.fromJson] reads, so a list kept on the device
  /// comes back the same.
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'comment': comment,
        'songCount': songCount,
        'duration': duration,
        if (coverArt != null) 'coverArt': coverArt,
        if (owner != null) 'owner': owner,
        if (created != null) 'created': created!.toIso8601String(),
        if (changed != null) 'changed': changed!.toIso8601String(),
      };

  /// What tells a kept copy of the songs apart from a changed playlist: the
  /// server's change time, the song count and the length. Two playlists with
  /// the same signature have the same songs, so the song list is fetched
  /// again only when this differs.
  String get signature => '${changed?.toIso8601String() ?? ''}|$songCount|$duration';

  /// Returns the best available cover-art ID for this playlist.
  ///
  /// Prefers the playlist's own [coverArt] field (populated by the server
  /// for server-side playlists). Falls back to the first non-empty
  /// [coverArt] from [songs] — used for user playlists that have songs
  /// but no explicit cover art set.
  ///
  /// Returns `null` only when neither the playlist nor any song has art
  /// (e.g. an empty user-created playlist) — callers should show a placeholder.
  String? resolvedCoverArtId([List<dynamic>? songs]) {
    if (coverArt != null && coverArt!.isNotEmpty) return coverArt;
    if (songs == null || songs.isEmpty) return null;
    for (final s in songs) {
      final art = (s as dynamic).coverArt as String?;
      if (art != null && art.isNotEmpty) return art;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Playlist &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          comment == other.comment &&
          songCount == other.songCount &&
          duration == other.duration &&
          coverArt == other.coverArt;

  @override
  int get hashCode =>
      Object.hash(id, name, comment, songCount, duration, coverArt);
}
