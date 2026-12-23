import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_adjust.dart';
import 'instrument_canvas.dart';

/// One service's measured reply times, oldest first. `null` is a check that
/// got no reply. Only real measurements: nothing here is drawn from a guess.
class ServiceTrace {
  final String label;
  final List<int?> samples;

  const ServiceTrace({required this.label, required this.samples});

  /// The newest reply, or null when the newest check failed.
  int? get latest => samples.isEmpty ? null : samples.last;
}

/// "120 ms" / "1.4 s" / "no reply".
String latencyWords(int? ms) => ms == null
    ? 'no reply'
    : ms >= 1000
        ? '${(ms / 1000).toStringAsFixed(1)} s'
        : '$ms ms';

/// Phosphor oscilloscope of the reply times the status page has measured in
/// this run of the app: one trace per service, newest at the right, with
/// 250 / 500 / 1000 / 1500 ms graticule lines and the slow line.
///
/// A check that got no reply is a short mark at the top in the danger colour,
/// and the trace breaks there. Static: it changes only when a check adds a
/// reply, so reduced motion needs nothing different.
///
/// The left and right arrow keys (or a tap or drag) move a cursor through the
/// checks; a screen reader hears every service's reply at the cursor, and the
/// line under the scope says the same in text.
class LatencyOscilloscope extends StatefulWidget {
  final List<ServiceTrace> traces;
  final int slowThresholdMs;
  final double height;

  const LatencyOscilloscope({
    super.key,
    required this.traces,
    this.slowThresholdMs = 1500,
    this.height = 112,
  });

  @override
  State<LatencyOscilloscope> createState() => _LatencyOscilloscopeState();
}

class _LatencyOscilloscopeState extends State<LatencyOscilloscope> {
  /// The check under the cursor, counted from the oldest; null follows the newest.
  int? _at;

  int get _checks => widget.traces.fold(0, (n, t) => math.max(n, t.samples.length));
  int get _cursor => (_at ?? _checks - 1).clamp(0, math.max(0, _checks - 1));

  /// Sample of [t] at check [i] of the shared timeline (traces end together).
  static int? _sampleAt(ServiceTrace t, int i, int checks) {
    final j = i - (checks - t.samples.length);
    return j < 0 ? null : t.samples[j];
  }

  static bool _checkedAt(ServiceTrace t, int i, int checks) => i - (checks - t.samples.length) >= 0;

  String _words(int i) {
    final n = _checks;
    final parts = [
      for (final t in widget.traces)
        if (_checkedAt(t, i, n)) '${t.label}: ${latencyWords(_sampleAt(t, i, n))}',
    ];
    final when = i == n - 1 ? 'Latest check' : 'Check ${i + 1} of $n';
    return '$when. ${parts.join('; ')}';
  }

  void _moveTo(double dx, double width) {
    final n = _checks;
    if (n < 2 || width <= 0) return;
    final i = ((dx / width) * (n - 1)).round().clamp(0, n - 1);
    setState(() => _at = i == n - 1 ? null : i);
  }

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments || widget.traces.isEmpty) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final n = _checks;
    final cursor = _cursor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InstrumentAdjust(
          label: 'Reply times',
          value: cursor.toDouble(),
          min: 0,
          max: math.max(0, n - 1).toDouble(),
          step: 1,
          valueText: (v) => _words(v.round()),
          onChanged: (v) => setState(() => _at = v.round() >= n - 1 ? null : v.round()),
          child: LayoutBuilder(
            builder: (context, c) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _moveTo(d.localPosition.dx, c.maxWidth),
              onHorizontalDragUpdate: (d) => _moveTo(d.localPosition.dx, c.maxWidth),
              child: RepaintBoundary(
                child: SizedBox(
                  height: widget.height,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _ScopePainter(
                      traces: widget.traces,
                      checks: n,
                      cursor: cursor,
                      slowMs: widget.slowThresholdMs,
                      ink: t.accent,
                      danger: t.danger,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: Space.xs),
        // The same reading as text: what the scope shows at the cursor.
        ExcludeSemantics(
          child: Text(_words(cursor), style: t.footnote.copyWith(color: t.textMuted), maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

class _ScopePainter extends CustomPainter {
  final List<ServiceTrace> traces;
  final int checks;
  final int cursor;
  final int slowMs;
  final Color ink;
  final Color danger;

  _ScopePainter({
    required this.traces,
    required this.checks,
    required this.cursor,
    required this.slowMs,
    required this.ink,
    required this.danger,
  });

  /// The top of the scale: the slow line, or the slowest reply if higher.
  double get _top {
    var hi = slowMs.toDouble();
    for (final t in traces) {
      for (final s in t.samples) {
        if (s != null && s > hi) hi = s.toDouble();
      }
    }
    return hi * 1.1;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 6.0;
    final w = size.width - pad * 2;
    final h = size.height - pad * 2;
    final top = _top;
    // One check is one reading: a dot in the middle of the screen with its
    // level drawn across, until a second check gives a line.
    double x(int i) => pad + (checks < 2 ? w / 2 : w * i / (checks - 1));
    double y(int ms) => pad + h - (ms / top).clamp(0.0, 1.0) * h;

    paintEtchedPlate(canvas, size, ink, grainCount: 90);
    // The scope's own face: a screen with a square graticule (ten time
    // divisions, centre line marked), so it reads as a CRT, not a chart.
    final face = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6));
    canvas.drawRRect(
      face,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = ink.withValues(alpha: 0.22),
    );
    final div = Paint()..strokeWidth = 0.5;
    for (var i = 1; i < 10; i++) {
      final gx = pad + w * i / 10;
      div.color = ink.withValues(alpha: i == 5 ? 0.16 : 0.07);
      canvas.drawLine(Offset(gx, pad), Offset(gx, pad + h), div);
      // Minor ticks on the centre line, as on a real graticule.
      canvas.drawLine(Offset(gx, pad + h / 2 - 2), Offset(gx, pad + h / 2 + 2), div..color = ink.withValues(alpha: 0.2));
    }

    // Graticule: the calibrated lines that fit, the slow one stronger.
    final grid = Paint()..strokeWidth = 0.6;
    for (final ms in const [250, 500, 1000, 1500]) {
      if (ms > top) continue;
      grid.color = ink.withValues(alpha: ms == slowMs ? 0.32 : 0.12);
      canvas.drawLine(Offset(pad, y(ms)), Offset(pad + w, y(ms)), grid);
    }

    // Cursor: the check being read out.
    if (checks > 1) {
      canvas.drawLine(
        Offset(x(cursor), pad),
        Offset(x(cursor), pad + h),
        Paint()
          ..color = ink.withValues(alpha: 0.28)
          ..strokeWidth = 1,
      );
    }

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final dot = Paint();
    final fault = Paint()
      ..color = danger
      ..strokeWidth = 1.5;

    for (var k = 0; k < traces.length; k++) {
      final tr = traces[k];
      // Monochrome traces told apart by strength: the first is brightest.
      final alpha = math.max(0.35, 1.0 - k * 0.3);
      stroke.color = ink.withValues(alpha: alpha);
      dot.color = ink.withValues(alpha: alpha);
      final offset = checks - tr.samples.length;
      final path = Path();
      var open = false;
      for (var j = 0; j < tr.samples.length; j++) {
        final s = tr.samples[j];
        final px = x(offset + j);
        if (s == null) {
          canvas.drawLine(Offset(px, pad), Offset(px, pad + 8), fault);
          open = false;
          continue;
        }
        final p = Offset(px, y(s));
        if (open) {
          path.lineTo(p.dx, p.dy);
        } else {
          path.moveTo(p.dx, p.dy);
          open = true;
        }
        final at = offset + j == cursor;
        canvas.drawCircle(p, at ? 3.2 : 1.6, dot);
        if (checks == 1) {
          canvas.drawLine(Offset(pad, p.dy), Offset(pad + w, p.dy), Paint()
            ..strokeWidth = 1
            ..color = ink.withValues(alpha: alpha * 0.35));
        }
      }
      canvas.drawPath(path, stroke);
    }
  }

  @override
  bool shouldRepaint(_ScopePainter old) =>
      old.cursor != cursor ||
      old.checks != checks ||
      old.slowMs != slowMs ||
      old.ink != ink ||
      old.danger != danger ||
      !_sameTraces(old.traces, traces);

  static bool _sameTraces(List<ServiceTrace> a, List<ServiceTrace> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].label != b[i].label || a[i].samples.length != b[i].samples.length) return false;
      for (var j = 0; j < a[i].samples.length; j++) {
        if (a[i].samples[j] != b[i].samples[j]) return false;
      }
    }
    return true;
  }
}
