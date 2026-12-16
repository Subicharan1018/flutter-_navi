import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// Monochrome topographic tension ribbon for:
/// 1) **Trim mode**: replaces a plain `RangeSlider` with an etched waveform
///    ribbon, optional `hotspotRatios` replay peaks, and magnetic-tape cut shears.
/// 2) **Crossfade mode**: renders two overlapping equal-power sine waves
///    (`sin(t * pi / 2)`) whose overlap zone expands/contracts with `crossfadeSeconds`.
class PhaseBridgeRibbon extends StatefulWidget {
  final String seed;
  final int durationSeconds;
  final double startSeconds;
  final double endSeconds;
  final List<double> hotspotRatios;
  final void Function(double start, double end)? onChanged;

  /// When non-null, renders the Crossfade Chamber mode (`0..12 s`) instead of Trim.
  final int? crossfadeSeconds;
  final ValueChanged<int>? onCrossfadeChanged;
  final double height;

  const PhaseBridgeRibbon({
    super.key,
    required this.seed,
    required this.durationSeconds,
    required this.startSeconds,
    required this.endSeconds,
    this.hotspotRatios = const [],
    this.onChanged,
    this.crossfadeSeconds,
    this.onCrossfadeChanged,
    this.height = 104,
  });

  const PhaseBridgeRibbon.crossfade({
    super.key,
    required int seconds,
    required ValueChanged<int> onChanged,
    this.seed = 'crossfade-chamber',
    this.height = 112,
  })  : durationSeconds = 12,
        startSeconds = 0,
        endSeconds = 12,
        hotspotRatios = const [],
        onChanged = null,
        crossfadeSeconds = seconds,
        onCrossfadeChanged = onChanged;

  @override
  State<PhaseBridgeRibbon> createState() => _PhaseBridgeRibbonState();
}

enum _DragTarget { start, end, crossfade }

class _PhaseBridgeRibbonState extends State<PhaseBridgeRibbon> {
  static const int _bars = 128;
  late Float32List _envA;
  late Float32List _envB;
  _DragTarget? _dragging;

  @override
  void initState() {
    super.initState();
    _buildEnvelopes();
  }

  @override
  void didUpdateWidget(PhaseBridgeRibbon old) {
    super.didUpdateWidget(old);
    if (old.seed != widget.seed) _buildEnvelopes();
  }

  void _buildEnvelopes() {
    _envA = Float32List(_bars);
    _envB = Float32List(_bars);
    var hA = 17;
    for (final u in widget.seed.codeUnits) {
      hA = (hA * 131 + u) & 0x7fffffff;
    }
    var hB = hA ^ 0x5bd1e995;
    for (var i = 0; i < _bars; i++) {
      final t = i / (_bars - 1);
      final nA = hash01(hA ^ (i * 2654435761));
      final nB = hash01(hB ^ (i * 2246822519));
      final macroA = 0.45 + 0.35 * math.sin(t * math.pi * 3.1 + 0.4) + 0.2 * math.sin(t * math.pi);
      final macroB = 0.45 + 0.35 * math.cos(t * math.pi * 2.7 + 1.1) + 0.2 * math.sin(t * math.pi);
      _envA[i] = (0.20 + 0.80 * nA) * macroA.clamp(0.18, 1.0);
      _envB[i] = (0.20 + 0.80 * nB) * macroB.clamp(0.18, 1.0);
    }
  }

  void _beginDrag(Offset local, double width) {
    if (widget.crossfadeSeconds != null) {
      _dragging = _DragTarget.crossfade;
      _updateDrag(local, width);
      return;
    }
    if (widget.durationSeconds <= 0) return;
    final sx = (widget.startSeconds / widget.durationSeconds) * width;
    final ex = (widget.endSeconds / widget.durationSeconds) * width;
    _dragging = (local.dx - sx).abs() <= (local.dx - ex).abs() ? _DragTarget.start : _DragTarget.end;
    HapticFeedback.selectionClick();
    _updateDrag(local, width);
  }

  void _updateDrag(Offset local, double width) {
    if (_dragging == _DragTarget.crossfade) {
      final ratio = (local.dx / width).clamp(0.0, 1.0);
      final sec = (ratio * 12).round().clamp(0, 12);
      if (sec != widget.crossfadeSeconds) {
        HapticFeedback.selectionClick();
        widget.onCrossfadeChanged?.call(sec);
      }
      return;
    }
    final dur = widget.durationSeconds.toDouble();
    if (dur <= 0 || widget.onChanged == null) return;
    final sec = (local.dx / width).clamp(0.0, 1.0) * dur;
    const minSpan = 5.0;
    if (_dragging == _DragTarget.start) {
      final next = sec.clamp(0.0, math.max(0.0, widget.endSeconds - minSpan)).toDouble();
      widget.onChanged!(next, widget.endSeconds);
    } else if (_dragging == _DragTarget.end) {
      final next = sec.clamp(math.min(dur, widget.startSeconds + minSpan), dur).toDouble();
      widget.onChanged!(widget.startSeconds, next);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!desktopInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final isCrossfade = widget.crossfadeSeconds != null;
    return instrumentSemantics(
      label: isCrossfade ? 'Crossfade transition curve' : 'Song trim range waveform',
      value: isCrossfade
          ? '${widget.crossfadeSeconds} seconds crossfade'
          : 'From ${widget.startSeconds.toStringAsFixed(1)} to ${widget.endSeconds.toStringAsFixed(1)} seconds of ${widget.durationSeconds} seconds',
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _beginDrag(d.localPosition, width),
            onHorizontalDragStart: (d) => _beginDrag(d.localPosition, width),
            onHorizontalDragUpdate: (d) => _updateDrag(d.localPosition, width),
            onHorizontalDragEnd: (_) => setState(() => _dragging = null),
            onHorizontalDragCancel: () => setState(() => _dragging = null),
            child: RepaintBoundary(
              child: SizedBox(
                height: widget.height,
                width: double.infinity,
                child: CustomPaint(
                  painter: _PhaseRibbonPainter(
                    envA: _envA,
                    envB: _envB,
                    duration: widget.durationSeconds.toDouble(),
                    start: widget.startSeconds,
                    end: widget.endSeconds,
                    hotspotRatios: widget.hotspotRatios,
                    crossfadeSeconds: widget.crossfadeSeconds,
                    ink: t.accent,
                    dim: t.textMuted,
                    ground: t.bgBase,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PhaseRibbonPainter extends CustomPainter {
  final Float32List envA;
  final Float32List envB;
  final double duration;
  final double start;
  final double end;
  final List<double> hotspotRatios;
  final int? crossfadeSeconds;
  final Color ink;
  final Color dim;
  final Color ground;

  final Paint _linePaint = Paint()..strokeCap = StrokeCap.round;
  final Paint _strokePaint = Paint()..style = PaintingStyle.stroke;
  final Paint _fillPaint = Paint();
  final Path _curveOut = Path();
  final Path _curveIn = Path();

  _PhaseRibbonPainter({
    required this.envA,
    required this.envB,
    required this.duration,
    required this.start,
    required this.end,
    required this.hotspotRatios,
    required this.crossfadeSeconds,
    required this.ink,
    required this.dim,
    required this.ground,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintEtchedPlate(canvas, size, ink, grainCount: 140);
    if (crossfadeSeconds != null) {
      _paintCrossfade(canvas, size, crossfadeSeconds!);
    } else {
      _paintTrim(canvas, size);
    }
  }

  void _paintTrim(Canvas canvas, Size size) {
    final cy = size.height * 0.52;
    final maxAmp = size.height * 0.36;
    final sRatio = duration > 0 ? (start / duration).clamp(0.0, 1.0) : 0.0;
    final eRatio = duration > 0 ? (end / duration).clamp(0.0, 1.0) : 1.0;

    final activeColor = ink.withValues(alpha: 0.88);
    final trimmedColor = dim.withValues(alpha: 0.24);

    // Fine vertical tension filaments.
    for (var i = 0; i < envA.length; i++) {
      final r = i / (envA.length - 1);
      final x = r * size.width;
      final inside = r >= sRatio && r <= eRatio;
      final amp = envA[i] * maxAmp * (inside ? 1.0 : 0.55);
      _linePaint
        ..color = inside ? activeColor : trimmedColor
        ..strokeWidth = inside ? 1.35 : 1.0;
      canvas.drawLine(Offset(x, cy - amp), Offset(x, cy + amp), _linePaint);
    }

    // Hotspot replay markers along top rail.
    _fillPaint.color = ink.withValues(alpha: 0.85);
    for (final hr in hotspotRatios) {
      final hx = hr.clamp(0.0, 1.0) * size.width;
      canvas.drawCircle(Offset(hx, 10), 2.5, _fillPaint);
    }

    // Magnetic-tape cut shears.
    _linePaint
      ..color = ink
      ..strokeWidth = 2.0;
    final sX = sRatio * size.width;
    final eX = eRatio * size.width;
    for (final rx in [sX, eX]) {
      canvas.drawLine(Offset(rx, 6), Offset(rx, size.height - 6), _linePaint);
      _fillPaint.color = ground;
      canvas.drawCircle(Offset(rx, cy), 6.5, _fillPaint);
      _fillPaint.color = ink;
      canvas.drawCircle(Offset(rx, cy), 4.5, _fillPaint);
    }
  }

  void _paintCrossfade(Canvas canvas, Size size, int sec) {
    final cy = size.height * 0.54;
    final amp = size.height * 0.34;
    final overlapFrac = (sec / 12.0).clamp(0.0, 0.85);
    final mid = size.width * 0.5;
    final halfOverlap = size.width * overlapFrac * 0.45;
    final zoneLeft = mid - halfOverlap;
    final zoneRight = mid + halfOverlap;

    // Equal-power fade curves across the overlap chamber (reusing Path instances).
    _curveOut.reset();
    _curveIn.reset();
    const steps = 64;
    final span = zoneRight - zoneLeft;
    for (var i = 0; i <= steps; i++) {
      final u = i / steps;
      final x = zoneLeft + u * span;
      final gOut = math.cos(u * math.pi * 0.5);
      final gIn = math.sin(u * math.pi * 0.5);
      final yo = cy + amp * (0.85 - gOut * 1.45);
      final yi = cy + amp * (0.85 - gIn * 1.45);
      if (i == 0) {
        _curveOut.moveTo(x, yo);
        _curveIn.moveTo(x, yi);
      } else {
        _curveOut.lineTo(x, yo);
        _curveIn.lineTo(x, yi);
      }
    }

    // Track A filaments fading out, Track B fading in (single reused Paint).
    _linePaint.strokeWidth = 1.2;
    for (var i = 0; i < envA.length; i++) {
      final x = (i / (envA.length - 1)) * size.width;
      final u = halfOverlap > 1 ? ((x - zoneLeft) / span).clamp(0.0, 1.0) : (x < mid ? 0.0 : 1.0);
      final gOut = math.cos(u * math.pi * 0.5);
      final gIn = math.sin(u * math.pi * 0.5);

      if (gOut > 0.04) {
        final h = envA[i] * amp * gOut;
        _linePaint.color = ink.withValues(alpha: 0.25 + 0.65 * gOut);
        canvas.drawLine(Offset(x, cy - h), Offset(x, cy + h), _linePaint);
      }
      if (gIn > 0.04) {
        final h = envB[i] * amp * gIn;
        _linePaint.color = ink.withValues(alpha: 0.20 + 0.65 * gIn);
        canvas.drawLine(Offset(x, cy - h), Offset(x, cy + h), _linePaint);
      }
    }

    if (sec > 0) {
      _strokePaint
        ..strokeWidth = 1.5
        ..color = ink.withValues(alpha: 0.65);
      canvas.drawPath(_curveOut, _strokePaint);
      _strokePaint.color = ink;
      canvas.drawPath(_curveIn, _strokePaint);
      _strokePaint
        ..strokeWidth = 0.75
        ..color = ink.withValues(alpha: 0.22);
      canvas.drawRect(Rect.fromLTRB(zoneLeft, 8, zoneRight, size.height - 8), _strokePaint);
    } else {
      // Gapless splice seam.
      _linePaint
        ..color = ink
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(mid, 10), Offset(mid, size.height - 10), _linePaint);
    }
  }

  @override
  bool shouldRepaint(_PhaseRibbonPainter old) =>
      old.start != start ||
      old.end != end ||
      old.duration != duration ||
      old.crossfadeSeconds != crossfadeSeconds ||
      old.ink != ink;
}
