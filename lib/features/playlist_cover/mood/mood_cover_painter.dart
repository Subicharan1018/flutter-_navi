import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../widgets/art/generated_cover.dart' show fnv1a;
import 'cover_style.dart';
import 'mood_palette.dart';
import 'playlist_mood.dart';

// =============================================================================
// The generated cover of a playlist with no picture of its own, drawn from the
// mood of its songs in one of four styles. Static on every platform (nothing
// moves, so TV and reduced motion need nothing special), and a pure function
// of (mood, style, seed), so the same playlist looks the same everywhere.
//
// Deliberately not the Weekly Mix look (grey ground, white ink, no hues): here
// the colour *is* the mood.
// =============================================================================

/// How sharp a mood's edges are: 1 jagged (energetic, angry) .. 0 soft (calm,
/// sad). A playlist with no mood gets a middling edge.
const moodEdge = <String, double>{
  'energetic': 1,
  'angry': 1,
  'happy': .6,
  'devotional': .45,
  'romantic': .25,
  'calm': .1,
  'sad': .05,
};

class MoodCoverPainter extends CustomPainter {
  final PlaylistMood mood;
  final MoodPalette palette;
  final PlaylistCoverStyle style;
  final String seed;

  const MoodCoverPainter({required this.mood, required this.palette, required this.style, required this.seed});

  double get _leadEdge => moodEdge[mood.lead] ?? .3;

  /// 0 slow .. 1 fast: the median BPM where known, else the songs' energy.
  double get _pace => mood.medianBpm != null ? bpmEnergy(mood.medianBpm!) : mood.averageEnergy;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);
    final rng = _Rng(fnv1a('$seed|${style.name}'));
    switch (style) {
      case PlaylistCoverStyle.energyWave:
        _energyWave(canvas, size, rng);
      case PlaylistCoverStyle.ripples:
        _ripples(canvas, size, rng);
      case PlaylistCoverStyle.moodShapes:
        _moodShapes(canvas, size, rng);
      case PlaylistCoverStyle.moodBlend:
        _moodBlend(canvas, size, rng);
    }
    canvas.restore();
  }

  void _ground(Canvas canvas, Size size, {double tilt = 0}) {
    final c = palette.colors;
    final a = Alignment(-1 + tilt, -1);
    final b = Alignment(1 - tilt, 1);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = LinearGradient(begin: a, end: b, colors: c.length == 1 ? [c[0], c[0]] : c).createShader(Offset.zero & size),
    );
  }

  Color get _light => palette.colors.length > 1 ? palette.colors[1] : palette.colors.first;

  // ---------------------------------------------------------------------------
  // Energy wave: the songs' energy in play order as one bright line across the
  // cover, the area under it lit. Small tiles get a coarser line so it reads.
  void _energyWave(Canvas canvas, Size size, _Rng rng) {
    _ground(canvas, size, tilt: rng.next() * .6);
    final w = size.width, h = size.height;
    final points = w < 80 ? 12 : 40;
    final raw = mood.energy.isEmpty ? [for (var i = 0; i < 8; i++) .45 + .1 * math.sin(i + rng.next() * 6)] : mood.energy;
    // Few songs: curve straight through them; many: average down so a small
    // tile still reads as one wave.
    final e = raw.length == 1 ? [raw.first, raw.first] : raw.length <= points ? raw : _resample(raw, points);
    final pts = [for (var i = 0; i < e.length; i++) Offset(w * i / (e.length - 1), h * (.86 - .56 * e[i]))];
    final line = _smooth(pts);

    final area = Path.from(line)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_light.withValues(alpha: .55), _light.withValues(alpha: .05)],
        ).createShader(Offset.zero & size),
    );
    // A faint echo above, so the wave has depth on big covers.
    final echo = _smooth([for (final p in pts) p.translate(0, -h * .07)]);
    canvas.drawPath(
      echo,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, w * .008)
        ..color = Colors.white.withValues(alpha: .28),
    );
    if (w >= 120) {
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * .05
          ..color = _light.withValues(alpha: .45)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * .03),
      );
    }
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = math.max(1.5, w * .026)
        ..color = Colors.white.withValues(alpha: .92),
    );
  }

  // ---------------------------------------------------------------------------
  // Ripples: rings spreading from one point, closer together the faster the
  // songs are.
  void _ripples(Canvas canvas, Size size, _Rng rng) {
    canvas.drawRect(Offset.zero & size, Paint()..color = palette.colors.first);
    final w = size.width, h = size.height;
    final focus = Offset(w * (.25 + rng.next() * .5), h * (.25 + rng.next() * .5));
    final reach = math.sqrt(w * w + h * h);
    canvas.drawCircle(
      focus,
      reach * .6,
      Paint()
        ..shader = RadialGradient(colors: [_light, palette.colors.first])
            .createShader(Rect.fromCircle(center: focus, radius: reach * .6)),
    );
    final rings = (w < 80 ? 4 : 6) + (_pace * (w < 80 ? 3 : 10)).round();
    final step = reach / rings;
    final tones = palette.colors;
    for (var i = 1; i <= rings; i++) {
      final fade = 1 - i / (rings + 1);
      canvas.drawCircle(
        focus,
        step * i,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1, step * (.18 + .25 * fade))
          ..color = Color.lerp(Colors.white, tones[i % tones.length], .35)!.withValues(alpha: .15 + .55 * fade),
      );
    }
    canvas.drawCircle(focus, math.max(2, w * .035), Paint()..color = Colors.white.withValues(alpha: .9));
  }

  // ---------------------------------------------------------------------------
  // Mood shapes: one big shape whose outline is the lead mood (spiky for
  // energetic or angry, soft for calm or sad), a second for the next mood.
  void _moodShapes(Canvas canvas, Size size, _Rng rng) {
    _ground(canvas, size, tilt: .3);
    final w = size.width;
    final parts = palette.parts;
    if (parts.length > 1) {
      final c2 = Offset(w * (.62 + rng.next() * .15), w * (.6 + rng.next() * .15));
      final p2 = _blob(c2, w * .26, moodEdge[parts[1].mood] ?? .3, rng);
      canvas.drawPath(p2, Paint()..color = parts[1].tone.light.withValues(alpha: .8));
    }
    final c = Offset(w * (.38 + rng.next() * .12), w * (.38 + rng.next() * .12));
    final r = w * .34;
    final path = _blob(c, r, _leadEdge, rng);
    final lead = parts.isEmpty ? MoodTone(palette.colors.first, _light) : parts.first.tone;
    canvas.drawPath(
      path,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.3, -.3),
          colors: [Color.lerp(lead.light, Colors.white, .25)!, lead.light, lead.deep],
          stops: const [0, .55, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r * 1.3)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, w * .01)
        ..color = Colors.white.withValues(alpha: .5),
    );
  }

  // ---------------------------------------------------------------------------
  // Mood blend: one colour shape per mood, sized by its share and edged by its
  // mood, under a dot screen that gets finer the faster the songs are.
  void _moodBlend(Canvas canvas, Size size, _Rng rng) {
    final w = size.width, h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = Color.lerp(palette.colors.first, Colors.black, .35)!);
    final parts = palette.parts.isEmpty
        ? <MoodPart>[(mood: '', tone: MoodTone(palette.colors.first, _light), share: 1)]
        : palette.parts;
    final spots = [const Offset(.32, .34), const Offset(.7, .62), const Offset(.28, .76), const Offset(.74, .24)];
    for (var i = parts.length - 1; i >= 0; i--) {
      final p = parts[i];
      final s = spots[i % spots.length];
      final c = Offset(w * (s.dx + (rng.next() - .5) * .12), h * (s.dy + (rng.next() - .5) * .12));
      final r = w * (.22 + .4 * math.sqrt(p.share));
      final path = _blob(c, r, moodEdge[p.mood] ?? .3, rng);
      canvas.drawPath(
        path,
        Paint()
          ..shader = RadialGradient(colors: [p.tone.light, p.tone.light.withValues(alpha: .75), p.tone.deep.withValues(alpha: .0)], stops: const [0, .6, 1])
              .createShader(Rect.fromCircle(center: c, radius: r * 1.15)),
      );
    }
    // Dot screen. Skipped where the dots would be smaller than a pixel or two.
    final spacing = w / (9 + 15 * _pace);
    if (spacing < 3) return;
    final dot = Paint()..color = palette.ink.withValues(alpha: .2);
    for (var y = spacing / 2; y < h; y += spacing) {
      final row = ((y / spacing).floor().isOdd) ? spacing / 2 : 0.0;
      for (var x = spacing / 2 + row; x < w; x += spacing) {
        final r = spacing * (.12 + .26 * (y / h));
        canvas.drawCircle(Offset(x, y), r, dot);
      }
    }
  }

  // ---------------------------------------------------------------------------

  /// A closed organic shape around [c]: a star with straight edges when
  /// [edge] is high, a smooth wobble when low.
  static Path _blob(Offset c, double r, double edge, _Rng rng) {
    final sharp = edge >= .5;
    final lobes = 5 + (rng.next() * 4).floor();
    final n = sharp ? lobes * 2 : lobes;
    final turn = rng.next() * math.pi * 2;
    final pts = <Offset>[];
    for (var i = 0; i < n; i++) {
      final a = turn + i / n * math.pi * 2;
      final amp = sharp ? (.1 + .25 * edge) * (i.isEven ? 1 : -1) : (.08 + .1 * (1 - edge)) * (rng.next() * 2 - 1);
      final rr = r * (1 + amp);
      pts.add(c + Offset(math.cos(a), math.sin(a)) * rr);
    }
    if (sharp) return Path()..addPolygon(pts, true);
    return _smooth(pts, closed: true);
  }

  /// A smooth path through [pts] (midpoint quadratic curves).
  static Path _smooth(List<Offset> pts, {bool closed = false}) {
    final p = Path();
    if (pts.length < 3) {
      p.addPolygon(pts, closed);
      return p;
    }
    Offset mid(Offset a, Offset b) => Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
    if (closed) {
      p.moveTo(mid(pts.last, pts.first).dx, mid(pts.last, pts.first).dy);
      for (var i = 0; i < pts.length; i++) {
        final m = mid(pts[i], pts[(i + 1) % pts.length]);
        p.quadraticBezierTo(pts[i].dx, pts[i].dy, m.dx, m.dy);
      }
      p.close();
    } else {
      p.moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length - 1; i++) {
        final m = mid(pts[i], pts[i + 1]);
        p.quadraticBezierTo(pts[i].dx, pts[i].dy, m.dx, m.dy);
      }
      p.lineTo(pts.last.dx, pts.last.dy);
    }
    return p;
  }

  /// [v] at [n] evenly spaced points (averaging down, interpolating up).
  static List<double> _resample(List<double> v, int n) {
    if (v.length == 1) return List.filled(n, v.first);
    return [
      for (var i = 0; i < n; i++)
        () {
          final x = i / (n - 1) * (v.length - 1);
          final lo = x.floor(), hi = math.min(lo + 1, v.length - 1);
          return v[lo] + (v[hi] - v[lo]) * (x - lo);
        }(),
    ];
  }

  @override
  bool shouldRepaint(MoodCoverPainter old) => old.mood != mood || old.style != style || old.seed != seed;
}

/// Mulberry32: a small seeded generator, so a cover never changes.
class _Rng {
  int _s;
  _Rng(int seed) : _s = seed & 0xFFFFFFFF;
  double next() {
    _s = (_s + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _s;
    t = ((t ^ (t >> 15)) * (t | 1)) & 0xFFFFFFFF;
    t ^= (t + (((t ^ (t >> 7)) * (t | 61)) & 0xFFFFFFFF)) & 0xFFFFFFFF;
    return ((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296;
  }
}
