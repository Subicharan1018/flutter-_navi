import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'instrument_canvas.dart';

/// Where a [SonarFrame] came from.
enum SonarMode {
  /// The song's actual output, read as it plays.
  live,

  /// Timed to the song's tempo (its BPM from the shuffle server), where the
  /// platform can't give the live sound.
  beat,

  /// Nothing to follow: a calm resting breath.
  idle,
}

/// One reading of the playing song's sound: overall loudness and a coarse
/// spectrum, low frequencies first. Every value runs 0..1.
class SonarFrame {
  static const int bandCount = 32;

  final double level;
  final Float32List bands;
  final SonarMode mode;

  SonarFrame({required this.level, required this.bands, this.mode = SonarMode.live})
      : assert(bands.length == bandCount);

  /// True when the values follow the song (its sound or its beat).
  bool get live => mode != SonarMode.idle;

  static final SonarFrame silent = SonarFrame(level: 0, bands: Float32List(bandCount), mode: SonarMode.idle);
}

/// Full-size sonar for Now Playing, driven by the song itself. No rim, no
/// dial: everything is the sound's own shape.
///
/// - The membrane follows the spectrum, bass at the bottom and treble at the
///   top, mirrored left and right, filled with the album's own colour and
///   layered inside with quieter contours, like a depth chart of the sound.
/// - A jump in loudness (a kick, a drop) sends that moment's shape outward as
///   an echo, which relaxes into a circle as it fades.
/// - Motes drift out from the membrane, faster when the song is loud.
///
/// Reads [feed] once per frame at 30 fps; nothing is rebuilt while it runs.
class LiveSonar extends StatefulWidget {
  final ValueListenable<SonarFrame> feed;
  final Color ink;

  /// The album's colour for the membrane's body; null keeps it monochrome.
  final Color? tint;
  final bool running;

  const LiveSonar({super.key, required this.feed, required this.ink, this.tint, this.running = true});

  @override
  State<LiveSonar> createState() => _LiveSonarState();
}

class _LiveSonarState extends State<LiveSonar> with SingleTickerProviderStateMixin {
  static const int _moteCount = 96;
  static const int _echoSlots = 6;
  static const double _echoLife = 1.6;

  late final InstrumentTicker _clock = InstrumentTicker(vsync: this, awakeFor: null, onTick: _step);
  final PointBuckets _motes = PointBuckets(200);
  final _SonarState _s = _SonarState(_moteCount, _echoSlots);

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _moteCount; i++) {
      _s.moteA[i] = hash01(i * 11 + 3);
      _s.moteP[i] = hash01(i * 23 + 7);
      _s.moteI[i] = 0.35 + hash01(i * 31) * 0.65;
    }
    _s.echoBorn.fillRange(0, _echoSlots, -99);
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

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    return instrumentSemantics(
      label: 'Live sonar',
      value: widget.feed.value.live ? 'Moving with the song' : 'Resting',
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _LiveSonarPainter(clock: _clock, state: _s, motes: _motes, ink: widget.ink, tint: widget.tint),
        ),
      ),
    );
  }
}

const int _segs = 144;

/// Smoothed audio state, kept between frames.
class _SonarState {
  final Float32List bands = Float32List(SonarFrame.bandCount);
  final Float32List moteA, moteP, moteI;
  final Float64List echoBorn;
  final List<Float32List> echoShape;
  double level = 0;
  double avgLevel = 0;
  double lastEcho = -99;
  int nextEcho = 0;
  bool live = false;

  _SonarState(int motes, int echoes)
      : moteA = Float32List(motes),
        moteP = Float32List(motes),
        moteI = Float32List(motes),
        echoBorn = Float64List(echoes),
        echoShape = List.generate(echoes, (_) => Float32List(_segs));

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
    // Onset: loudness jumps clear of its recent average. Keep that moment's
    // shape so the echo carries it outward.
    if (f.level - avgLevel > 0.14 && time - lastEcho > 0.22) {
      final shape = echoShape[nextEcho];
      for (var i = 0; i < _segs; i++) {
        shape[i] = bandAt(((i / _segs) + 0.25) % 1.0);
      }
      echoBorn[nextEcho] = time;
      nextEcho = (nextEcho + 1) % echoBorn.length;
      lastEcho = time;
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
  final PointBuckets motes;
  final Color ink;
  final Color? tint;

  final Path _path = Path();
  final Float32List _r = Float32List(_segs);
  final Paint _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round;
  final Paint _fill = Paint();

  _LiveSonarPainter({required this.clock, required this.state, required this.motes, required this.ink, this.tint})
      : super(repaint: clock);

  /// Traces a closed outline through [radii] around [c], each pulled toward
  /// [toward] by [t] and scaled by [k].
  void _trace(Offset c, Float32List radii, Float32List dirs, {double k = 1, double t = 0, double toward = 0}) {
    _path.reset();
    for (var i = 0; i < _segs; i++) {
      var r = radii[i] * k;
      if (t > 0) r += (toward - r) * t;
      final x = c.dx + dirs[i * 2] * r, y = c.dy + dirs[i * 2 + 1] * r;
      i == 0 ? _path.moveTo(x, y) : _path.lineTo(x, y);
    }
    _path.close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final time = clock.elapsed;
    final c = size.center(Offset.zero);
    final edge = size.shortestSide / 2 - 4; // nothing is drawn past this
    final level = state.level;
    final breathe = state.live ? 1 + level * 0.04 : 1 + 0.03 * math.sin(time * 1.4);
    final baseR = edge * 0.34 * breathe;
    final span = edge * 0.40;
    final body = Color.lerp(tint ?? ink, ink, 0.25)!;
    final dirs = unitRingDirs(_segs);

    // The membrane's radii this frame.
    var maxR = 0.0;
    for (var i = 0; i < _segs; i++) {
      final v = state.bandAt(((i / _segs) + 0.25) % 1.0);
      final ripple = math.sin(i * 0.52 + time * 5.0) * (1.0 + level * 2.0);
      final r = math.min(edge * 0.82, baseR + v * span + ripple);
      _r[i] = r;
      if (r > maxR) maxR = r;
    }

    // Echoes: a loud moment's shape travelling out, relaxing into a circle.
    for (var e = 0; e < state.echoBorn.length; e++) {
      final p = (time - state.echoBorn[e]) / _LiveSonarState._echoLife;
      if (p < 0 || p >= 1) continue;
      final eased = 1 - math.pow(1 - p, 3).toDouble();
      final shape = state.echoShape[e];
      _path.reset();
      for (var i = 0; i < _segs; i++) {
        final r0 = math.min(edge * 0.82, baseR + shape[i] * span);
        final r = r0 + (edge - r0) * eased;
        final x = c.dx + dirs[i * 2] * r, y = c.dy + dirs[i * 2 + 1] * r;
        i == 0 ? _path.moveTo(x, y) : _path.lineTo(x, y);
      }
      _path.close();
      _stroke
        ..color = ink.withValues(alpha: (1 - p) * (1 - p) * 0.42)
        ..strokeWidth = 0.8 + (1 - p) * 1.0;
      canvas.drawPath(_path, _stroke);
    }

    // Body: the album's colour, deepening toward the outline.
    _trace(c, _r, dirs);
    _fill.shader = RadialGradient(colors: [
      body.withValues(alpha: 0.06 + level * 0.06),
      body.withValues(alpha: 0.22 + level * 0.18),
    ], stops: const [0.25, 1.0]).createShader(Rect.fromCircle(center: c, radius: maxR));
    canvas.drawPath(_path, _fill);
    _fill.shader = null;

    // Depth: quieter contours of the same shape inside, like a sounding chart.
    for (final (k, a) in const [(0.78, 0.22), (0.58, 0.15), (0.38, 0.1)]) {
      _trace(c, _r, dirs, k: k, t: 0.35, toward: maxR * k * 0.92);
      _stroke
        ..color = ink.withValues(alpha: a + level * 0.08)
        ..strokeWidth = 1.0;
      canvas.drawPath(_path, _stroke);
    }

    // The outline itself.
    _trace(c, _r, dirs);
    _stroke
      ..color = ink.withValues(alpha: 0.96)
      ..strokeWidth = 2.1 + level * 0.7;
    canvas.drawPath(_path, _stroke);

    // Motes leaving the membrane, quicker and brighter when it's loud.
    motes.clear();
    final speed = 0.06 + level * 0.32;
    for (var m = 0; m < state.moteA.length; m++) {
      final a = state.moteA[m];
      final idx = (a * _segs).floor() % _segs;
      final from = _r[idx] + 4;
      final p = (state.moteP[m] + time * speed) % 1.0;
      final rr = from + (edge - from) * p;
      final ux = dirs[idx * 2], uy = dirs[idx * 2 + 1];
      motes.add(c.dx + ux * rr, c.dy + uy * rr, state.moteI[m] * (1 - p) * (0.5 + level * 0.6));
    }
    motes.paint(canvas, ink, baseStroke: 1.2, peakStroke: 2.0);
  }

  @override
  bool shouldRepaint(_LiveSonarPainter old) => old.ink != ink || old.tint != tint || old.state != state;
}
