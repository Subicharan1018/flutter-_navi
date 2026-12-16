import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

class ServiceTrace {
  final String label;
  final int? latencyMs;
  final bool down;
  final bool checking;

  const ServiceTrace({
    required this.label,
    required this.latencyMs,
    this.down = false,
    this.checking = false,
  });
}

/// Laboratory dual-trace phosphor oscilloscope for `StatusScreen`.
///
/// Uses continuous swept `ui.Gradient.linear` persistence glow along each trace,
/// subtle under-curve shading, calibrated `250 / 500 / 1000 / 1500 ms` graticule
/// crosshairs, and an anti-aliased phosphor beam head. Static traces and area
/// shaders are cached per `(Size, traces)` so 30 fps sweep ticks avoid rebuilding
/// geometry or gradients.
class LatencyOscilloscope extends StatefulWidget {
  final List<ServiceTrace> traces;
  final int slowThresholdMs;
  final double height;

  const LatencyOscilloscope({
    super.key,
    required this.traces,
    this.slowThresholdMs = 1500,
    this.height = 128,
  });

  @override
  State<LatencyOscilloscope> createState() => _LatencyOscilloscopeState();
}

class _LatencyOscilloscopeState extends State<LatencyOscilloscope> with SingleTickerProviderStateMixin {
  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 7),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: desktopInstruments);
  }

  @override
  void didUpdateWidget(LatencyOscilloscope old) {
    super.didUpdateWidget(old);
    if (old.traces.length != widget.traces.length) {
      _clock.reduced ? _clock.bump() : _clock.wake();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!desktopInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    return instrumentSemantics(
      label: 'Service latency history',
      value: widget.traces.isEmpty
          ? 'No latency measurements'
          : widget.traces
              .map((trace) =>
                  '${trace.label}: ${trace.checking ? 'checking' : trace.down ? 'unavailable' : trace.latencyMs == null ? 'no measurement' : '${trace.latencyMs} milliseconds'}')
              .join('; '),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _clock.wake,
        child: RepaintBoundary(
          child: SizedBox(
            height: widget.height,
            width: double.infinity,
            child: CustomPaint(
              painter: _ScopePainter(
                clock: _clock,
                traces: widget.traces,
                slowMs: widget.slowThresholdMs,
                ink: t.accent,
                danger: t.danger,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CachedTrace {
  final Path path;
  final Path area;
  final Float32List xs;
  final Float32List ys;
  final ui.Shader areaShader;

  _CachedTrace(this.path, this.area, this.xs, this.ys, this.areaShader);
}

class _ScopePainter extends CustomPainter {
  static const int _steps = 84;

  final InstrumentTicker clock;
  final List<ServiceTrace> traces;
  final int slowMs;
  final Color ink;
  final Color danger;

  final Paint _gridPaint = Paint()..strokeWidth = 0.65;
  final Paint _threshPaint = Paint()..strokeWidth = 0.9;
  final Paint _curtainPaint = Paint();
  final Paint _beamLinePaint = Paint()..strokeWidth = 1.0;
  final Paint _faultPaint = Paint()..strokeWidth = 1.35;
  final Paint _traceStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.45
    ..strokeCap = StrokeCap.round;
  final Paint _areaPaint = Paint();
  final Paint _headPaint = Paint();

  // Dynamic reusable geometry for active checking traces.
  final Path _dynPath = Path();
  final Path _dynArea = Path();
  final Float32List _dynXs = Float32List(_steps + 1);
  final Float32List _dynYs = Float32List(_steps + 1);

  List<_CachedTrace?>? _cache;
  List<ui.Shader?>? _dynAreaShaders;
  Size? _cachedSize;
  int _cachedSlowMs = -1;
  int _cachedLen = -1;
  Color? _cachedInk;
  int _cachedLatSig = 0;

  _ScopePainter({
    required this.clock,
    required this.traces,
    required this.slowMs,
    required this.ink,
    required this.danger,
  }) : super(repaint: clock);

  void _ensureStaticTraces(Size size) {
    var sig = 0;
    for (final tr in traces) {
      sig = sig * 31 ^ (tr.latencyMs ?? -1) ^ (tr.down ? 1 : 0) ^ (tr.checking ? 2 : 0);
    }
    if (_cache != null &&
        _cachedSize == size &&
        _cachedSlowMs == slowMs &&
        _cachedLen == traces.length &&
        _cachedInk == ink &&
        _cachedLatSig == sig) {
      return;
    }
    _cachedSize = size;
    _cachedSlowMs = slowMs;
    _cachedLen = traces.length;
    _cachedInk = ink;
    _cachedLatSig = sig;

    final rowH = size.height / traces.length;
    _cache = List<_CachedTrace?>.filled(traces.length, null);
    _dynAreaShaders = List<ui.Shader?>.filled(traces.length, null);

    for (var i = 0; i < traces.length; i++) {
      final tr = traces[i];
      if (tr.down) continue;
      final baseY = rowH * (i + 0.68);
      final maxAmp = rowH * 0.56;
      final areaShader = ui.Gradient.linear(
        Offset(0, baseY - maxAmp),
        Offset(0, baseY),
        [ink.withValues(alpha: 0.14), ink.withValues(alpha: 0.0)],
      );
      _dynAreaShaders![i] = areaShader;
      if (tr.checking) continue;

      final latNorm = ((tr.latencyMs ?? 80) / slowMs).clamp(0.10, 1.15);
      final pulseX = 0.22 + (i / math.max(1, traces.length)) * 0.44;
      final xs = Float32List(_steps + 1);
      final ys = Float32List(_steps + 1);
      for (var s = 0; s <= _steps; s++) {
        final u = s / _steps;
        final d = (u - pulseX) / 0.042;
        final spike = math.exp(-d * d) * math.cos(d * 2.8) * latNorm;
        xs[s] = u * size.width;
        ys[s] = baseY - spike * maxAmp;
      }

      final path = Path()..moveTo(xs[0], ys[0]);
      for (var s = 0; s < _steps; s++) {
        path.quadraticBezierTo(xs[s], ys[s], (xs[s] + xs[s + 1]) * 0.5, (ys[s] + ys[s + 1]) * 0.5);
      }
      path.lineTo(xs[_steps], ys[_steps]);
      final area = Path.from(path)
        ..lineTo(size.width, baseY)
        ..lineTo(0, baseY)
        ..close();

      _cache![i] = _CachedTrace(path, area, xs, ys, areaShader);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (traces.isEmpty) return;
    _ensureStaticTraces(size);

    final sweep = (0.25 + clock.elapsed * 0.28) % 1.0;

    // Machined phosphor graticule crosshairs & division hairlines.
    _gridPaint.color = ink.withValues(alpha: 0.08);
    for (var i = 1; i < 6; i++) {
      final gx = size.width * (i / 6.0);
      canvas.drawLine(Offset(gx, 4), Offset(gx, size.height - 4), _gridPaint);
    }

    // 1500 ms slow-threshold dashed line + top tick.
    final threshX = size.width * 0.72;
    _threshPaint.color = ink.withValues(alpha: 0.24);
    for (var y = 6.0; y < size.height - 6.0; y += 7.0) {
      canvas.drawLine(
        Offset(threshX, y),
        Offset(threshX, math.min(y + 3.5, size.height - 6.0)),
        _threshPaint,
      );
    }

    // Moving soft-feathered scan beam curtain.
    final beamX = sweep * size.width;
    final curtainLeft = math.max<double>(0.0, beamX - 28.0);
    _curtainPaint.shader = ui.Gradient.linear(
      Offset(curtainLeft, 0),
      Offset(beamX, 0),
      [ink.withValues(alpha: 0.0), ink.withValues(alpha: 0.12)],
    );
    canvas.drawRect(Rect.fromLTRB(curtainLeft, 0, beamX, size.height), _curtainPaint);
    _beamLinePaint.color = ink.withValues(alpha: 0.26);
    canvas.drawLine(Offset(beamX, 4), Offset(beamX, size.height - 4), _beamLinePaint);

    final rowH = size.height / traces.length;
    final leftFade = (beamX - 0.5).clamp(1.0, size.width);
    final sweepStartX = math.max<double>(0.0, leftFade - size.width * 0.45);
    final headIdx = (sweep * _steps).round().clamp(0, _steps);

    for (var i = 0; i < traces.length; i++) {
      final tr = traces[i];
      final baseY = rowH * (i + 0.68);
      final maxAmp = rowH * 0.56;

      if (tr.down) {
        _faultPaint.color = danger.withValues(alpha: 0.72);
        for (var x = 4.0; x < size.width - 4.0; x += 10.0) {
          canvas.drawLine(
            Offset(x, baseY),
            Offset(math.min(x + 5.0, size.width - 4.0), baseY),
            _faultPaint,
          );
        }
        continue;
      }

      late final Path path;
      late final Path area;
      late final Float32List xs;
      late final Float32List ys;
      late final ui.Shader areaShader;

      final cached = _cache![i];
      if (cached != null) {
        path = cached.path;
        area = cached.area;
        xs = cached.xs;
        ys = cached.ys;
        areaShader = cached.areaShader;
      } else {
        for (var s = 0; s <= _steps; s++) {
          final u = s / _steps;
          final spike = math.sin(u * 26 + sweep * math.pi * 2 + i) * 0.20;
          _dynXs[s] = u * size.width;
          _dynYs[s] = baseY - spike * maxAmp;
        }
        _dynPath
          ..reset()
          ..moveTo(_dynXs[0], _dynYs[0]);
        for (var s = 0; s < _steps; s++) {
          _dynPath.quadraticBezierTo(
            _dynXs[s],
            _dynYs[s],
            (_dynXs[s] + _dynXs[s + 1]) * 0.5,
            (_dynYs[s] + _dynYs[s + 1]) * 0.5,
          );
        }
        _dynPath.lineTo(_dynXs[_steps], _dynYs[_steps]);
        _dynArea
          ..reset()
          ..addPath(_dynPath, Offset.zero)
          ..lineTo(size.width, baseY)
          ..lineTo(0, baseY)
          ..close();

        path = _dynPath;
        area = _dynArea;
        xs = _dynXs;
        ys = _dynYs;
        areaShader = _dynAreaShaders![i]!;
      }

      _traceStroke.shader = ui.Gradient.linear(
        Offset(sweepStartX, baseY),
        Offset(beamX + 1.0, baseY),
        [ink.withValues(alpha: 0.22), ink.withValues(alpha: tr.checking ? 0.55 : 0.96)],
      );
      canvas.drawPath(path, _traceStroke);

      _areaPaint.shader = areaShader;
      canvas.drawPath(area, _areaPaint);

      final head = Offset(xs[headIdx], ys[headIdx]);
      _headPaint.color = ink.withValues(alpha: 0.22);
      canvas.drawCircle(head, 4.5, _headPaint);
      _headPaint.color = ink;
      canvas.drawCircle(head, 2.0, _headPaint);
    }
  }

  @override
  bool shouldRepaint(_ScopePainter old) => old.traces.length != traces.length || old.ink != ink;
}
