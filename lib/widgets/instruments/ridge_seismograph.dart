import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// Precision monochrome isometric terrain & peak-velocity ridge instrument for
/// Trending charts.
///
/// Renders occluded isometric terrain planes with smooth directional fill
/// gradients, subtle depth ribs, a velocity envelope across `#1..#N`, and an
/// interactive vernier cursor — completely clean vector geometry (zero speckling).
///
/// [summary] is what a screen reader hears, such as "3 up, 2 down".
class RidgeSeismograph extends StatefulWidget {
  final List<double> elevations;
  final String? summary;
  final int? selectedIndex;
  final ValueChanged<int>? onSelect;
  final double height;

  const RidgeSeismograph({
    super.key,
    required this.elevations,
    this.summary,
    this.selectedIndex,
    this.onSelect,
    this.height = 148,
  });

  @override
  State<RidgeSeismograph> createState() => _RidgeSeismographState();
}

class _RidgeSeismographState extends State<RidgeSeismograph> with SingleTickerProviderStateMixin {
  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 4),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context);
  }

  @override
  void didUpdateWidget(RidgeSeismograph old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex || old.elevations.length != widget.elevations.length) {
      _clock.reduced ? _clock.bump() : _clock.wake();
    }
  }

  void _pick(Offset local, double width) {
    if (widget.elevations.isEmpty || widget.onSelect == null) return;
    final idx = ((local.dx / width).clamp(0.0, 0.999) * widget.elevations.length).floor();
    if (idx != widget.selectedIndex) {
      HapticFeedback.selectionClick();
      widget.onSelect!(idx);
      _clock.wake();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Semantics(
      container: true,
      label: 'Chart movement',
      value: widget.summary ?? (widget.elevations.isEmpty ? 'No ranked entries' : '${widget.elevations.length} chart ranks'),
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _pick(d.localPosition, box.maxWidth),
          onHorizontalDragUpdate: (d) => _pick(d.localPosition, box.maxWidth),
          child: RepaintBoundary(
            child: SizedBox(
              height: widget.height,
              width: double.infinity,
              child: CustomPaint(
                painter: _RidgePainter(
                  clock: _clock,
                  elevations: widget.elevations,
                  selectedIndex: widget.selectedIndex,
                  ink: t.accent,
                  ground: t.bgBase,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RidgePainter extends CustomPainter {
  static const int _ridges = 14;
  static const int _cols = 64;

  final InstrumentTicker clock;
  final List<double> elevations;
  final int? selectedIndex;
  final Color ink;
  final Color ground;

  // Preallocated scratch buffers & reusable Paint/Path instances (zero per-frame allocs).
  final Float32List _xs = Float32List(_cols + 1);
  final Float32List _ys = Float32List(_cols + 1);
  final Float32List _env = Float32List(_cols + 1);
  final Float32List _baseEv = Float32List(_cols + 1);
  final Path _line = Path();
  final Path _fill = Path();

  final Paint _rulerPaint = Paint()..strokeWidth = 0.8;
  final Paint _opaqueBg = Paint();
  final Paint _sheenPaint = Paint();
  final Paint _ribPaint = Paint()..strokeWidth = 0.7;
  final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  final Paint _cursorLinePaint = Paint()..strokeWidth = 1.25;
  final Paint _dotFill = Paint();
  final Paint _dotStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.6;

  // Cached per-size/ink shaders and pre-sampled elevation envelope.
  List<ui.Shader>? _sheenShaders;
  ui.Shader? _cursorShader;
  double? _cachedCursorX;
  Size? _cachedSize;
  Color? _cachedInk;
  int _cachedElLen = -1;
  double _cachedWidth = -1;

  _RidgePainter({
    required this.clock,
    required this.elevations,
    required this.selectedIndex,
    required this.ink,
    required this.ground,
  }) : super(repaint: clock);

  @pragma('vm:prefer-inline')
  double _evalHeight(double u, double ev, double env, int r, double phase) {
    final harmonic = 0.72 +
        0.18 * noise2d(u * 4.5 + r * 0.6 + phase * 0.25, r * 1.1) +
        0.10 * math.sin(u * 10.0 - r * 0.7 + phase * 0.4);
    return (8.0 + ev * 32.0) * env * harmonic.clamp(0.4, 1.35);
  }

  void _ensureGeometryCache(Size size) {
    if (_cachedWidth != size.width || _cachedElLen != elevations.length) {
      _cachedWidth = size.width;
      _cachedElLen = elevations.length;
      for (var c = 0; c <= _cols; c++) {
        final u = c / _cols;
        _xs[c] = u * size.width;
        _env[c] = 0.35 + 0.65 * math.sin(u * math.pi);
        final srcIdx = (u * (elevations.length - 1)).round().clamp(0, elevations.length - 1);
        _baseEv[c] = elevations[srcIdx].clamp(0.0, 1.0);
      }
    }
    if (_cachedSize != size || _cachedInk != ink || _sheenShaders == null) {
      _cachedSize = size;
      _cachedInk = ink;
      _cachedCursorX = null;
      _sheenShaders = List<ui.Shader>.generate(_ridges, (r) {
        final depthRatio = r / (_ridges - 1);
        final baseY = size.height * (0.24 + depthRatio * 0.66);
        return ui.Gradient.linear(
          Offset(0, baseY - 36),
          Offset(0, baseY + 10),
          [ink.withValues(alpha: 0.03 + depthRatio * 0.09), ink.withValues(alpha: 0.0)],
        );
      });
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (elevations.isEmpty) return;
    _ensureGeometryCache(size);
    final phase = clock.elapsed * 0.85;

    // Subtle calibrated baseline ticks at bottom.
    _rulerPaint.color = ink.withValues(alpha: 0.14);
    for (var i = 0; i <= 20; i++) {
      final x = (i / 20.0) * size.width;
      final tick = i % 5 == 0 ? 5.0 : 2.5;
      canvas.drawLine(Offset(x, size.height - tick), Offset(x, size.height), _rulerPaint);
    }

    _opaqueBg.color = ground;
    _ribPaint.color = ink.withValues(alpha: 0.14);
    final shaders = _sheenShaders!;

    for (var r = 0; r < _ridges; r++) {
      final depthRatio = r / (_ridges - 1);
      final baseY = size.height * (0.24 + depthRatio * 0.66);

      for (var c = 0; c <= _cols; c++) {
        _ys[c] = baseY - _evalHeight(c / _cols, _baseEv[c], _env[c], r, phase);
      }

      _line.reset();
      _line.moveTo(_xs[0], _ys[0]);
      for (var i = 0; i < _cols; i++) {
        final mx = (_xs[i] + _xs[i + 1]) * 0.5;
        final my = (_ys[i] + _ys[i + 1]) * 0.5;
        _line.quadraticBezierTo(_xs[i], _ys[i], mx, my);
      }
      _line.lineTo(_xs[_cols], _ys[_cols]);

      _fill
        ..reset()
        ..addPath(_line, Offset.zero)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();

      canvas.drawPath(_fill, _opaqueBg);
      _sheenPaint.shader = shaders[r];
      canvas.drawPath(_fill, _sheenPaint);

      if (r == _ridges - 1) {
        for (var i = 2; i < _cols - 1; i += 2) {
          canvas.drawLine(Offset(_xs[i], _ys[i]), Offset(_xs[i], baseY), _ribPaint);
        }
      }

      _strokePaint
        ..strokeWidth = r == _ridges - 1 ? 1.8 : (0.75 + depthRatio * 0.5)
        ..color = ink.withValues(alpha: 0.18 + depthRatio * 0.72);
      canvas.drawPath(_line, _strokePaint);
    }

    // Selected rank vernier hairline & node beacon.
    if (selectedIndex != null) {
      final u = ((selectedIndex! + 0.5) / elevations.length).clamp(0.0, 1.0);
      final sx = u * size.width;
      final srcIdx = (u * (elevations.length - 1)).round().clamp(0, elevations.length - 1);
      final ev = elevations[srcIdx].clamp(0.0, 1.0);
      final env = 0.35 + 0.65 * math.sin(u * math.pi);
      final frontY = size.height * 0.90 - _evalHeight(u, ev, env, _ridges - 1, phase);

      if (_cursorShader == null || _cachedCursorX != sx) {
        _cachedCursorX = sx;
        _cursorShader = ui.Gradient.linear(
          Offset(sx, 8),
          Offset(sx, size.height - 6),
          [ink.withValues(alpha: 0.15), ink.withValues(alpha: 0.85), ink.withValues(alpha: 0.25)],
          const [0.0, 0.55, 1.0],
        );
      }
      _cursorLinePaint.shader = _cursorShader;
      canvas.drawLine(Offset(sx, 8), Offset(sx, size.height - 6), _cursorLinePaint);

      final beacon = Offset(sx, frontY);
      _dotFill.color = ground;
      canvas.drawCircle(beacon, 6.0, _dotFill);
      _dotStroke.color = ink;
      canvas.drawCircle(beacon, 4.0, _dotStroke);
      _dotFill.color = ink;
      canvas.drawCircle(beacon, 1.8, _dotFill);
    }
  }

  @override
  bool shouldRepaint(_RidgePainter old) =>
      old.selectedIndex != selectedIndex || old.ink != ink || old.elevations.length != elevations.length;
}
