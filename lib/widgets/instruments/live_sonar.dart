import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'instrument_canvas.dart';

/// One reading of the playing song's sound: overall loudness and a coarse
/// spectrum, low frequencies first. Every value runs 0..1.
class SonarFrame {
  static const int bandCount = 32;

  final double level;
  final Float32List bands;

  /// True when the values come from the actual audio; false for the calm
  /// idle sweep shown where a platform gives no live sound.
  final bool live;

  SonarFrame({required this.level, required this.bands, this.live = true})
      : assert(bands.length == bandCount);

  static final SonarFrame silent = SonarFrame(level: 0, bands: Float32List(bandCount), live: false);
}

/// Full-size sonar for Now Playing: the Identify sonar's look (vernier rim,
/// acoustic membrane, echo rings, dust) driven by the song itself.
///
/// - The rim's 72 ticks are a radial spectrum: each grows with its band.
/// - The membrane's outline follows the spectrum, bass at the bottom and
///   treble at the top, mirrored left and right.
/// - A jump in loudness (a kick, a drop) sends an echo ring outward.
/// - Dust is pushed out by the overall level.
///
/// Reads [feed] once per frame at 30 fps; nothing is rebuilt while it runs.
class LiveSonar extends StatefulWidget {
  final ValueListenable<SonarFrame> feed;
  final Color ink;
  final bool running;

  const LiveSonar({super.key, required this.feed, required this.ink, this.running = true});

  @override
  State<LiveSonar> createState() => _LiveSonarState();
}

class _LiveSonarState extends State<LiveSonar> with SingleTickerProviderStateMixin {
  static const int _dustCount = 260;
  static const int _ringSlots = 8;
  static const double _ringLife = 1.5;

  late final InstrumentTicker _clock = InstrumentTicker(vsync: this, awakeFor: null, onTick: _step);
  final PointBuckets _dust = PointBuckets(460);
  final _SonarState _s = _SonarState(_dustCount, _ringSlots);

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _dustCount; i++) {
      final a = hash01(i * 11 + 3) * math.pi * 2;
      _s.dustUx[i] = math.cos(a);
      _s.dustUy[i] = math.sin(a);
      _s.dustR[i] = hash01(i * 23 + 7);
      _s.dustInt[i] = 0.2 + hash01(i * 31) * 0.65;
    }
    _s.rings.fillRange(0, _ringSlots, -99);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments && widget.running);
  }

  @override
  void didUpdateWidget(LiveSonar old) {
    super.didUpdateWidget(old);
    if (old.running != widget.running) _clock.setEnabled(widget.running);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  void _step(double dt) => _s.absorb(widget.feed.value, _clock.elapsed, dt);

  /// Lets a still render (tests, reduced motion) show a frame at rest.
  @visibleForTesting
  void settleTo(SonarFrame f) {
    for (var i = 0; i < 30; i++) {
      _s.absorb(f, i / 30, 1 / 30);
    }
    _clock.bump();
  }

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    return instrumentSemantics(
      label: 'Live sonar',
      value: widget.feed.value.live ? 'Moving with the song' : 'Resting',
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _LiveSonarPainter(clock: _clock, state: _s, dust: _dust, ink: widget.ink),
        ),
      ),
    );
  }
}

/// Smoothed audio state, kept between frames.
class _SonarState {
  final Float32List bands = Float32List(SonarFrame.bandCount);
  final Float32List dustUx, dustUy, dustR, dustInt;
  final Float64List rings;
  double level = 0;
  double avgLevel = 0;
  double lastRing = -99;
  int nextRing = 0;
  bool live = false;

  _SonarState(int dust, int ringSlots)
      : dustUx = Float32List(dust),
        dustUy = Float32List(dust),
        dustR = Float32List(dust),
        dustInt = Float32List(dust),
        rings = Float64List(ringSlots);

  void absorb(SonarFrame f, double time, double dt) {
    live = f.live;
    // Fast attack, slower release: peaks read, flicker doesn't.
    final up = 1 - math.exp(-dt * 28);
    final down = 1 - math.exp(-dt * 7);
    for (var i = 0; i < bands.length; i++) {
      final v = f.bands[i];
      bands[i] += (v - bands[i]) * (v > bands[i] ? up : down);
    }
    level += (f.level - level) * (f.level > level ? up : down);
    avgLevel += (f.level - avgLevel) * (1 - math.exp(-dt * 1.6));
    // Onset: loudness jumps clear of its recent average.
    if (f.level - avgLevel > 0.14 && time - lastRing > 0.22) {
      rings[nextRing] = time;
      nextRing = (nextRing + 1) % rings.length;
      lastRing = time;
    }
  }

  /// Band value at an angle (0 = top, clockwise), mirrored left/right with
  /// bass at the bottom; linearly blended between neighbouring bands.
  double bandAt(double frac) {
    final mirrored = frac <= 0.5 ? frac * 2 : (1 - frac) * 2; // 0 top .. 1 bottom
    final pos = (1 - mirrored) * (bands.length - 1);
    final i = pos.floor().clamp(0, bands.length - 1);
    final j = math.min(i + 1, bands.length - 1);
    final t = pos - i;
    return bands[i] + (bands[j] - bands[i]) * t;
  }
}

class _LiveSonarPainter extends CustomPainter {
  final InstrumentTicker clock;
  final _SonarState state;
  final PointBuckets dust;
  final Color ink;

  final Path _membrane = Path();
  final Path _inner = Path();
  final Paint _tick = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 1.4;
  final Paint _ring = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2;
  final Paint _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = 2.0;
  final Paint _fill = Paint();

  _LiveSonarPainter({required this.clock, required this.state, required this.dust, required this.ink})
      : super(repaint: clock);

  static const int _ticks = 72;
  static const int _segs = 144;

  @override
  void paint(Canvas canvas, Size size) {
    final time = clock.elapsed;
    final cx = size.width / 2, cy = size.height / 2;
    final c = Offset(cx, cy);
    final outer = size.shortestSide / 2 * 0.96;
    final baseR = outer * 0.40;
    final span = outer * 0.42;
    final level = state.level;
    final breathe = state.live ? 0.0 : 0.04 * math.sin(time * 1.4);

    // Soft dark well so the white lines read over any artwork.
    _fill.shader = RadialGradient(colors: [
      const Color(0xFF000000).withValues(alpha: 0.26 + level * 0.08),
      const Color(0xFF000000).withValues(alpha: 0),
    ]).createShader(Rect.fromCircle(center: c, radius: outer * 1.05));
    canvas.drawCircle(c, outer * 1.05, _fill);
    _fill.shader = null;

    // Rim: 72 ticks, each a spectrum bar pointing inward.
    final dirs = unitRingDirs(_ticks);
    for (var i = 0; i < _ticks; i++) {
      // unitRingDirs starts at angle 0 (3 o'clock); shift so frac 0 is top.
      final frac = ((i / _ticks) + 0.25) % 1.0;
      final v = state.bandAt(frac);
      final major = i % 6 == 0;
      final len = (major ? 9.0 : 4.0) + v * outer * 0.17;
      _tick.color = ink.withValues(alpha: (major ? 0.42 : 0.2) + v * 0.45);
      final ux = dirs[i * 2], uy = dirs[i * 2 + 1];
      canvas.drawLine(Offset(cx + ux * (outer - len), cy + uy * (outer - len)), Offset(cx + ux * outer, cy + uy * outer), _tick);
    }

    // Echo rings sent out by onsets.
    for (final born in state.rings) {
      final p = (time - born) / _LiveSonarState._ringLife;
      if (p < 0 || p >= 1) continue;
      final eased = 1 - math.pow(1 - p, 2.2);
      final rad = baseR + span * 0.6 + (outer - baseR - span * 0.6) * eased;
      _ring.color = ink.withValues(alpha: (1 - p) * 0.55);
      _ring.strokeWidth = 1.0 + (1 - p) * 1.6;
      canvas.drawCircle(c, rad, _ring);
    }
    // A slow resting ripple so the instrument never looks dead.
    final rp = (time * 0.35) % 1.0;
    _ring.color = ink.withValues(alpha: (1 - rp) * 0.18);
    _ring.strokeWidth = 1.0;
    canvas.drawCircle(c, baseR + (outer - baseR) * rp, _ring);

    // Membrane following the spectrum, plus a calmer inner echo of it.
    final d = unitRingDirs(_segs);
    _membrane.reset();
    _inner.reset();
    final wob = math.sin(time * 3.2);
    for (var i = 0; i < _segs; i++) {
      final frac = ((i / _segs) + 0.25) % 1.0;
      final v = state.bandAt(frac);
      final ripple = math.sin(i * 0.52 + time * 5.0) * (1.5 + level * 4.0);
      final r = baseR * (1 + breathe) + v * span + ripple + wob * level * 3.0;
      final ri = baseR * 0.82 + v * span * 0.45;
      final ux = d[i * 2], uy = d[i * 2 + 1];
      if (i == 0) {
        _membrane.moveTo(cx + ux * r, cy + uy * r);
        _inner.moveTo(cx + ux * ri, cy + uy * ri);
      } else {
        _membrane.lineTo(cx + ux * r, cy + uy * r);
        _inner.lineTo(cx + ux * ri, cy + uy * ri);
      }
    }
    _membrane.close();
    _inner.close();
    _fill.color = ink.withValues(alpha: 0.05 + level * 0.07);
    canvas.drawPath(_membrane, _fill);
    _line.color = ink.withValues(alpha: 0.92);
    _line.strokeWidth = 2.0 + level * 0.8;
    canvas.drawPath(_membrane, _line);
    _line.color = ink.withValues(alpha: 0.32);
    _line.strokeWidth = 1.1;
    canvas.drawPath(_inner, _line);

    // Dust grains, pushed outward by loudness.
    dust.clear();
    final rot = time * 0.1;
    final rc = math.cos(rot), rs = math.sin(rot);
    for (var i = 0; i < state.dustUx.length; i++) {
      final ux0 = state.dustUx[i], uy0 = state.dustUy[i];
      final ux = ux0 * rc - uy0 * rs, uy = ux0 * rs + uy0 * rc;
      final rr = baseR * 0.55 + state.dustR[i] * (outer - baseR * 0.55) + level * 18 * state.dustInt[i];
      if (rr > outer) continue;
      dust.add(cx + ux * rr, cy + uy * rr, state.dustInt[i] * (0.55 + level * 0.6));
    }
    dust.paint(canvas, ink, baseStroke: 1.1, peakStroke: 1.8);

    // Centre vernier.
    _tick.color = ink.withValues(alpha: 0.5);
    _tick.strokeWidth = 1.2;
    canvas.drawLine(Offset(cx - 7, cy), Offset(cx + 7, cy), _tick);
    canvas.drawLine(Offset(cx, cy - 7), Offset(cx, cy + 7), _tick);
    _tick.strokeWidth = 1.4;
  }

  @override
  bool shouldRepaint(_LiveSonarPainter old) => old.ink != ink || old.state != state;
}
