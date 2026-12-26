import 'dart:ui';

import '../ascii_cover.dart';
import '../ascii_glyphs.dart';
import '../ascii_pulse.dart';
import '../ascii_words.dart';

/// One way of drawing the song in characters. A scene owns its grid, its
/// glyph texture and its buffers; it is stepped once per frame and painted
/// once per frame, and allocates only when its size, cover or words change.
abstract class AsciiScene {
  /// The most characters it may draw (fewer on a TV or a weak phone).
  final int maxCells;
  AsciiScene({required this.maxCells});

  Size size = Size.zero;
  double dpr = 1;
  GlyphAtlas? atlas;

  /// Logical pixels per atlas pixel.
  double get unit => 1 / dpr;

  /// Lays the scene out for [size]. Cheap when nothing changed.
  void resize(Size size, double dpr) {
    if (size == this.size && dpr == this.dpr && atlas != null) return;
    this.size = size;
    this.dpr = dpr;
    layout();
  }

  /// Builds the grid and texture for the current [size] and [dpr].
  void layout();

  /// Makes the glyph texture for cells of this logical size.
  void useAtlas(double cellW, double cellH) {
    final w = (cellW * dpr).round().clamp(2, 200), h = (cellH * dpr).round().clamp(3, 320);
    if (atlas != null && atlas!.cellW == w && atlas!.cellH == h) return;
    atlas?.dispose();
    atlas = GlyphAtlas(w, h);
  }

  /// The playing cover. With [animate] the picture turns into the next one;
  /// without, it is simply there.
  void setCover(AsciiCover? cover, {required bool animate}) {}

  /// The words to show (the lyric lines, or the title).
  void setWords(AsciiWords words, {required bool animate}) {}

  void step(AsciiPulse pulse, double dt);

  /// True while something has to finish even though the music is paused.
  bool get busy => false;

  void paint(Canvas canvas, AsciiPulse pulse);

  void dispose() {
    atlas?.dispose();
    atlas = null;
  }
}

double smooth01(double v) {
  if (v <= 0) return 0;
  if (v >= 1) return 1;
  return v * v * (3 - 2 * v);
}
