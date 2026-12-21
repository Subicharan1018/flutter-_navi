import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../utils/format.dart';
import 'instrument_adjust.dart';
import 'instrument_canvas.dart';

/// The crossfade length in words: "Off, songs play gapless", "4 seconds".
String crossfadeWords(int seconds) =>
    seconds <= 0 ? 'Off, songs play gapless' : (seconds == 1 ? '1 second' : '$seconds seconds');

/// Monochrome tension ribbon for:
/// 1) **Trim mode**: an etched ribbon with two cut shears, optional
///    `hotspotRatios` replay peaks, and a 5 s minimum between the cuts. Each
///    shear is its own keyboard stop ("Trim start", "Trim end").
/// 2) **Crossfade mode**: two overlapping equal-power curves
///    (`sin(t * pi / 2)`) whose overlap zone grows with `crossfadeSeconds`,
///    with "Crossfade · N seconds" written above it.
///
/// There is no waveform data for a song, so the filaments are drawn at one
/// even height: the ribbon shows the range, never a made-up loudness shape.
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

  /// Crossfade only: leave out the "Crossfade · N seconds" caption, for a
  /// ribbon that sits in a row which already says the value.
  final bool compact;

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
  }) : compact = false;

  const PhaseBridgeRibbon.crossfade({
    super.key,
    required int seconds,
    required ValueChanged<int> onChanged,
    this.seed = 'crossfade-chamber',
    this.height = 112,
    this.compact = false,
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

const double _minSpan = 5;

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
    // Flat on purpose (see the class doc): no data, no invented shape.
    _envA = Float32List(_bars)..fillRange(0, _bars, 0.5);
    _envB = Float32List(_bars)..fillRange(0, _bars, 0.5);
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
    if (_dragging == _DragTarget.start) {
      final next = sec.clamp(0.0, math.max(0.0, widget.endSeconds - _minSpan)).toDouble();
      widget.onChanged!(next, widget.endSeconds);
    } else if (_dragging == _DragTarget.end) {
      final next = sec.clamp(math.min(dur, widget.startSeconds + _minSpan), dur).toDouble();
      widget.onChanged!(widget.startSeconds, next);
    }
  }

  Widget _canvas(AppThemeTokens t, double width) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _beginDrag(d.localPosition, width),
        onHorizontalDragStart: (d) => _beginDrag(d.localPosition, width),
        onHorizontalDragUpdate: (d) => _updateDrag(d.localPosition, width),
        onHorizontalDragEnd: (_) => setState(() => _dragging = null),
        onHorizontalDragCancel: () => setState(() => _dragging = null),
        child: RepaintBoundary(
          child: SizedBox(
            height: widget.height,
            width: width,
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

  Widget _crossfade(AppThemeTokens t) {
    final sec = widget.crossfadeSeconds!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.compact) ...[
          ExcludeSemantics(
            child: Text(
              'Crossfade · ${crossfadeWords(sec)}',
              style: t.footnote.copyWith(color: t.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
          const SizedBox(height: Space.xs),
        ],
        LayoutBuilder(
          builder: (context, box) => InstrumentAdjust(
            label: 'Crossfade',
            value: sec.toDouble(),
            min: 0,
            max: 12,
            step: 1,
            valueText: (v) => crossfadeWords(v.round()),
            onChanged: (v) => widget.onCrossfadeChanged?.call(v.round()),
            child: _canvas(t, box.maxWidth),
          ),
        ),
      ],
    );
  }

  Widget _trim(AppThemeTokens t) {
    final dur = widget.durationSeconds.toDouble();
    final start = widget.startSeconds;
    final end = widget.endSeconds;
    final onChanged = widget.onChanged;
    String time(double v) => formatTrackDuration(v.round());
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        double x(double sec) => dur > 0 ? (sec / dur).clamp(0.0, 1.0) * width : 0;
        // A 32 px keyboard stop centred on each shear; pointer events fall
        // through to the ribbon underneath.
        Widget handle(String label, double sec, double min, double max, void Function(double) set) => Positioned(
              left: x(sec) - 16,
              top: 0,
              bottom: 0,
              width: 32,
              child: InstrumentAdjust(
                label: label,
                value: sec,
                min: min,
                max: math.max(min, max),
                step: 1,
                valueText: time,
                onChanged: set,
                radius: Radii.thumb,
                child: const SizedBox.expand(),
              ),
            );
        return SizedBox(
          height: widget.height,
          width: width,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              ExcludeSemantics(child: _canvas(t, width)),
              if (onChanged != null && dur > 0) ...[
                handle('Trim start', start, 0, end - _minSpan, (v) => onChanged(v, end)),
                handle('Trim end', end, start + _minSpan, dur, (v) => onChanged(start, v)),
              ],
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    return widget.crossfadeSeconds != null ? _crossfade(t) : _trim(t);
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

  /// Crossfade's own mark: two lengths of tape. The outgoing song is a solid
  /// band that thins out over the overlap, the incoming one a hollow band that
  /// swells in, laid over each other for the crossfade seconds. Off is a butt
  /// splice: the two meet at one seam, gapless.
  void _paintCrossfade(Canvas canvas, Size size, int sec) {
    final cy = size.height * 0.5;
    final half = size.height * 0.30;
    final overlapFrac = (sec / 12.0).clamp(0.0, 0.85);
    final mid = size.width * 0.5;
    final halfOverlap = size.width * overlapFrac * 0.45;
    final zoneLeft = mid - halfOverlap;
    final zoneRight = mid + halfOverlap;
    final span = math.max(1.0, zoneRight - zoneLeft);

    // Gain at x for each song (equal power across the overlap).
    double out(double x) {
      if (sec <= 0) return x <= mid ? 1 : 0;
      final u = ((x - zoneLeft) / span).clamp(0.0, 1.0);
      return math.cos(u * math.pi * 0.5);
    }

    double inn(double x) {
      if (sec <= 0) return x >= mid ? 1 : 0;
      final u = ((x - zoneLeft) / span).clamp(0.0, 1.0);
      return math.sin(u * math.pi * 0.5);
    }

    Path band(double Function(double) gain, double from, double to) {
      const steps = 48;
      final top = <Offset>[];
      final bottom = <Offset>[];
      for (var i = 0; i <= steps; i++) {
        final x = from + (to - from) * i / steps;
        final h = half * gain(x);
        top.add(Offset(x, cy - h));
        bottom.add(Offset(x, cy + h));
      }
      final p = Path()..moveTo(top.first.dx, top.first.dy);
      for (final o in top.skip(1)) {
        p.lineTo(o.dx, o.dy);
      }
      for (final o in bottom.reversed) {
        p.lineTo(o.dx, o.dy);
      }
      return p..close();
    }

    final aEnd = sec <= 0 ? mid : zoneRight;
    final bStart = sec <= 0 ? mid : zoneLeft;
    _fillPaint.color = ink.withValues(alpha: 0.82);
    canvas.drawPath(band(out, 0, aEnd), _fillPaint);
    final incoming = band(inn, bStart, size.width);
    _fillPaint.color = ink.withValues(alpha: 0.10);
    canvas.drawPath(incoming, _fillPaint);
    _strokePaint
      ..strokeWidth = 1.2
      ..color = ink.withValues(alpha: 0.85);
    canvas.drawPath(incoming, _strokePaint);

    if (sec <= 0) {
      // The splice: one seam, a hair wider than the tape.
      _linePaint
        ..color = ink
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(mid, cy - half - 5), Offset(mid, cy + half + 5), _linePaint);
    } else {
      // The overlap's two ends, as fine ticks above and below the tape.
      _linePaint
        ..color = ink.withValues(alpha: 0.45)
        ..strokeWidth = 1;
      for (final x in [zoneLeft, zoneRight]) {
        canvas.drawLine(Offset(x, cy - half - 6), Offset(x, cy - half - 2), _linePaint);
        canvas.drawLine(Offset(x, cy + half + 2), Offset(x, cy + half + 6), _linePaint);
      }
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
