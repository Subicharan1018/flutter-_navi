import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_adjust.dart';
import 'instrument_canvas.dart';

/// Monochrome damped-pendulum Harmonograph / Lissajous signature driven by
/// track audio features (`energy`, `valence`, `acousticness`, `danceability`,
/// `tempo`). Drag to rotate phase; ticks briefly on arrival then rests.
class HarmonographView extends StatefulWidget {
  final double energy;
  final double valence;
  final double acousticness;
  final double danceability;
  final double tempo;
  final double height;

  const HarmonographView({
    super.key,
    required this.energy,
    required this.valence,
    required this.acousticness,
    required this.danceability,
    required this.tempo,
    this.height = 220,
  });

  @override
  State<HarmonographView> createState() => _HarmonographViewState();
}

class _HarmonographViewState extends State<HarmonographView> with SingleTickerProviderStateMixin {
  static const int _samples = 1400;

  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 5),
    onTick: _onTick,
  );
  final PointBuckets _dust = PointBuckets(_samples);
  final Float32List _xs = Float32List(_samples);
  final Float32List _ys = Float32List(_samples);

  double _phase = 0;
  double _tilt = 0;

  /// Degrees turned with the keyboard (or a screen reader), on top of the drift.
  double _turn = 0;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _phase = widget.valence * math.pi;
    _recomputePoints();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments);
  }

  @override
  void didUpdateWidget(HarmonographView old) {
    super.didUpdateWidget(old);
    if (old.energy != widget.energy ||
        old.valence != widget.valence ||
        old.acousticness != widget.acousticness ||
        old.danceability != widget.danceability ||
        old.tempo != widget.tempo) {
      _recomputePoints();
      _clock.reduced ? _clock.bump() : _clock.wake();
    }
  }

  void _recomputePoints() {
    // Map danceability to clean harmonic ratios (2:1, 3:2, 4:3, 5:4) + fine detune.
    final ratio = switch ((widget.danceability * 4).floor().clamp(0, 3)) {
      0 => 1.5,
      1 => 1.3333,
      2 => 1.25,
      _ => 2.0,
    };
    final detune = (1.0 - widget.danceability) * 0.018;
    const f1 = 2.0;
    final f2 = 2.0 * ratio + detune;
    final f3 = 3.0 - widget.acousticness * 0.5;
    final damp = 0.012 + widget.acousticness * 0.032;
    final amp = 0.62 + widget.energy * 0.32;
    final p1 = _phase + _turn * math.pi / 180;
    final p2 = p1 * 0.7 + widget.valence * math.pi * 0.8 + _tilt;

    for (var i = 0; i < _samples; i++) {
      final t = i * 0.038;
      final e1 = math.exp(-damp * t);
      final e2 = math.exp(-damp * 0.85 * t);
      _xs[i] = amp * (0.65 * math.sin(f1 * t + p1) * e1 + 0.35 * math.sin(f3 * t) * e2);
      _ys[i] = amp * (0.65 * math.sin(f2 * t + p2) * e1 + 0.35 * math.cos((f3 + 0.01) * t + _tilt) * e2);
    }
  }

  void _onTick(double dt) {
    if (!_dragging) {
      final speed = (widget.tempo.clamp(60.0, 180.0) / 110.0) * 0.35;
      _phase += dt * speed;
    }
    _recomputePoints();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    String pct(double v) => '${(v * 100).round()} percent';
    final words = 'energy ${pct(widget.energy)}, mood ${pct(widget.valence)}, acoustic ${pct(widget.acousticness)}, '
        'danceable ${pct(widget.danceability)}, tempo ${widget.tempo.round()} beats per minute';
    // Arrow keys (and a screen reader's adjust) turn the figure in 15° steps;
    // a drag turns and tilts it. The numbers it is drawn from are the value.
    return InstrumentAdjust(
      label: 'Song shape',
      value: _turn,
      min: 0,
      max: 345,
      step: 15,
      valueText: (v) => '$words, turned ${v.round()} degrees',
      onChanged: (v) {
        setState(() => _turn = v);
        _recomputePoints();
        _clock.bump();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) {
          _dragging = true;
          _clock.setHoldAwake(true);
        },
        onPanUpdate: (d) {
          _phase += d.delta.dx * 0.012;
          _tilt = (_tilt + d.delta.dy * 0.01).clamp(-1.4, 1.4);
          _recomputePoints();
          _clock.bump();
        },
        onPanEnd: (_) {
          _dragging = false;
          _clock.setHoldAwake(false);
        },
        child: RepaintBoundary(
          child: SizedBox(
            height: widget.height,
            width: double.infinity,
            child: CustomPaint(
              painter: _HarmonographPainter(
                repaint: _clock,
                xs: _xs,
                ys: _ys,
                dust: _dust,
                ink: t.accent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HarmonographPainter extends CustomPainter {
  final Float32List xs;
  final Float32List ys;
  final PointBuckets dust;
  final Color ink;

  final Path _path = Path();
  final Paint _ringPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.6;
  final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.85;

  _HarmonographPainter({
    required Listenable repaint,
    required this.xs,
    required this.ys,
    required this.dust,
    required this.ink,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    paintEtchedPlate(canvas, size, ink, grainCount: 160);
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final r = math.min(size.width, size.height) * 0.44;

    _ringPaint.color = ink.withValues(alpha: 0.14);
    canvas.drawCircle(Offset(cx, cy), r, _ringPaint);

    // Draw 4 stepped-opacity segments reusing a single Path & Paint.
    final n = xs.length;
    const chunks = 4;
    final perChunk = n ~/ chunks;
    dust.clear();

    for (var c = 0; c < chunks; c++) {
      final start = c == 0 ? 0 : c * perChunk - 1;
      final end = c == chunks - 1 ? n : (c + 1) * perChunk;
      _path.reset();
      for (var i = start; i < end; i++) {
        final px = cx + xs[i] * r;
        final py = cy + ys[i] * r;
        if (i == start) {
          _path.moveTo(px, py);
        } else {
          _path.lineTo(px, py);
        }
        if (i % 2 == 0) {
          dust.add(px, py, (1.0 - i / n) * 0.85);
        }
      }
      _strokePaint.color = ink.withValues(alpha: (0.58 - c * 0.11).clamp(0.14, 0.7));
      canvas.drawPath(_path, _strokePaint);
    }
    dust.paint(canvas, ink, baseStroke: 1.0, peakStroke: 1.6);
  }

  @override
  bool shouldRepaint(_HarmonographPainter old) => old.ink != ink;
}
