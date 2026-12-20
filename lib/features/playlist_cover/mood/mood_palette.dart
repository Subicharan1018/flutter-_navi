import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show HSLColor;

import '../../../core/album_palette.dart';
import '../../../widgets/art/generated_cover.dart' show fnv1a;
import 'playlist_mood.dart';

// =============================================================================
// Colours for a playlist's moods. Chosen from how people match colour to music:
// agitated music reads saturated, red and dark; happy music light and yellow;
// calm and sad music in dark greys and blues (Whiteford, Schloss & Palmer 2018).
// Each mood has a deep and a light tone; the cover's gradient runs between them.
// =============================================================================

@immutable
class MoodTone {
  final Color deep;
  final Color light;
  const MoodTone(this.deep, this.light);
}

const moodTones = <String, MoodTone>{
  'sad': MoodTone(Color(0xFF16213D), Color(0xFF5B7DB1)),
  'romantic': MoodTone(Color(0xFF4E1636), Color(0xFFE47C9E)),
  'happy': MoodTone(Color(0xFFD9781A), Color(0xFFFFD45C)),
  'energetic': MoodTone(Color(0xFFA8231B), Color(0xFFFF8A3D)),
  'calm': MoodTone(Color(0xFF0D4644), Color(0xFF7CC6B8)),
  'devotional': MoodTone(Color(0xFF55190F), Color(0xFFE3A72F)),
  'angry': MoodTone(Color(0xFF16080A), Color(0xFFD3122C)),
};

/// Moods below this share don't get a shape of their own.
const minPartShare = 0.12;

typedef MoodPart = ({String mood, MoodTone tone, double share});

@immutable
class MoodPalette {
  /// Gradient stops, the lead mood's deep tone first.
  final List<Color> colors;

  /// The moods drawn as parts, largest first (empty without a mood).
  final List<MoodPart> parts;

  /// The colour under the playlist name (the bottom of the cover).
  final Color textGround;

  /// White or near-black, whichever reads on [textGround].
  final Color ink;

  const MoodPalette._(this.colors, this.parts, this.textGround, this.ink);

  factory MoodPalette.of(PlaylistMood mood, {required String seed}) {
    if (!mood.hasMood) return _neutral(seed);
    final parts = <MoodPart>[
      for (final m in mood.ordered)
        if (moodTones.containsKey(m) && mood.shares[m]! >= minPartShare)
          (mood: m, tone: moodTones[m]!, share: mood.shares[m]!),
    ];
    if (parts.isEmpty) return _neutral(seed);
    final lead = parts.first.tone;
    final colors = <Color>[
      lead.deep,
      if (parts.length > 1) ...[parts[1].tone.light, parts[1].tone.deep] else lead.light,
      if (parts.length > 2) parts[2].tone.light,
    ];
    return _finish(colors, parts);
  }

  /// The page colours for a playlist shown with this cover, in the roles the
  /// rest of the app tints with: a deep ground in the lead colour and an
  /// accent from the cover's light tone, lifted until it reads on the ground.
  AlbumPalette get albumPalette {
    final lead = colors.first;
    final light = colors.length > 1 ? colors[1] : lead;
    final h = HSLColor.fromColor(lead);
    final deep = h.withLightness(math.min(h.lightness, .1)).toColor();
    var vibrant = HSLColor.fromColor(light);
    for (var i = 0; i < 12 && _contrast(vibrant.toColor(), deep) < 4.5; i++) {
      vibrant = vibrant.withLightness(math.min(1, vibrant.lightness + .06));
    }
    final accent = _contrast(vibrant.toColor(), deep) >= 4.5 ? vibrant.toColor() : const Color(0xFFFFFFFF);
    return AlbumPalette(deep: deep, base: lead, vibrant: accent, glow: light);
  }

  static MoodPalette _neutral(String seed) {
    final hue = (fnv1a('cover|$seed') % 360).toDouble();
    final deep = HSLColor.fromAHSL(1, hue, 0.22, 0.16).toColor();
    final light = HSLColor.fromAHSL(1, (hue + 28) % 360, 0.30, 0.48).toColor();
    return _finish([deep, light], const []);
  }

  static MoodPalette _finish(List<Color> colors, List<MoodPart> parts) {
    // The name sits at the bottom, over the darker end of the gradient blended
    // with a scrim the painter draws there.
    final ground = Color.lerp(colors.first, colors.last, 0.35)!;
    const white = Color(0xFFFFFFFF), black = Color(0xFF0B0B0B);
    final ink = _contrast(white, ground) >= _contrast(black, ground) ? white : black;
    // The painter lays a scrim of the opposite of the ink under the name, so
    // the effective ground is pushed further from the ink.
    final scrimmed = Color.lerp(ground, ink == white ? black : white, 0.45)!;
    return MoodPalette._(List.unmodifiable(colors), List.unmodifiable(parts), scrimmed, ink);
  }

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }
}
