import 'package:flutter/foundation.dart';

import '../../lyrics/models/lyric_line.dart';

/// What the lyrics scene shows at one moment: a block of one to three lines
/// that stays put while they are sung, and what comes after it.
@immutable
class AsciiWords {
  /// Lines on screen together; wrapped further if they don't fit.
  final List<String> lines;

  /// The ones being sung, [from] up to and including [to].
  final int from, to;

  /// The line after the block, for the eye to get ahead.
  final String? next;

  /// How long the block stays, in seconds.
  final double seconds;

  const AsciiWords(this.lines, {this.from = 0, this.to = 0, this.next, this.seconds = 10});

  AsciiWords.line(String text, {String? next, double seconds = 10}) : this([text], next: next, seconds: seconds);

  /// The words being sung now, for a screen reader.
  String get sung => lines.sublist(from, to + 1).join(' ');

  /// Whether [other] is the same picture, whichever of its lines is sung.
  bool sameBlock(AsciiWords other) => next == other.next && listEquals(lines, other.lines);

  @override
  bool operator ==(Object other) =>
      other is AsciiWords && other.from == from && other.to == to && other.seconds == seconds && sameBlock(other);
  @override
  int get hashCode => Object.hash(Object.hashAll(lines), from, to, next, seconds);
}

/// A song's lines cut into the blocks that are shown together. Lines that go
/// by too fast to be read one at a time share a block, so the page stands
/// still while the sung line moves down it. Which line is sung, and when, is
/// the lyrics' own timing.
class LyricBlocks {
  final List<LyricLine> lines;

  /// Per line: the first line of its block, and the one after its last.
  final List<int> _start, _end;

  LyricBlocks._(this.lines, this._start, this._end);

  /// A line shorter than this can't be read before it is gone.
  static const double quick = 1.8;
  static const int _most = 3, _letters = 72;

  factory LyricBlocks(List<LyricLine> lines) {
    final start = List.filled(lines.length, 0), end = List.filled(lines.length, 0);
    var i = 0;
    while (i < lines.length) {
      var j = i + 1, letters = lines[i].text.length;
      if (isSung(lines[i].text)) {
        while (j < lines.length &&
            j - i < _most &&
            _gap(lines, j - 1, j) < quick &&
            isSung(lines[j].text) &&
            letters + lines[j].text.length <= _letters) {
          letters += lines[j++].text.length;
        }
      }
      start.fillRange(i, j, i);
      end.fillRange(i, j, j);
      i = j;
    }
    return LyricBlocks._(lines, start, end);
  }

  static double _gap(List<LyricLine> lines, int a, int b) =>
      (lines[b].timestamp - lines[a].timestamp).inMicroseconds / 1e6;

  /// "♪" and the like mark a break.
  static bool isSung(String text) => text.contains(_letter);
  static final RegExp _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// What to show while line [index] is active (-1: before the first).
  AsciiWords at(int index, {required String title}) {
    if (index < 0 || index >= lines.length || !isSung(lines[index].text)) {
      final after = index + 1;
      return AsciiWords.line(songName(title), next: index < lines.length ? _sungAt(after) : null);
    }
    final from = _start[index], end = _end[index];
    // Lines with one timestamp (a line and its translation) are sung together.
    var first = index;
    while (first > from && lines[first - 1].timestamp == lines[index].timestamp) {
      first--;
    }
    return AsciiWords(
      [for (var i = from; i < end; i++) lines[i].text.trim()],
      from: first - from,
      to: index - from,
      next: _sungAt(end),
      seconds: end < lines.length ? _gap(lines, from, end) : 10,
    );
  }

  String? _sungAt(int i) => i < lines.length && isSung(lines[i].text) ? lines[i].text.trim() : null;
}

/// A song's own name: "Song (From "Film")" is too long to build.
String songName(String title) {
  final short = title.replaceFirst(RegExp(r'\s*[(\[].*$'), '').trim();
  return short.isEmpty ? title.trim() : short;
}
