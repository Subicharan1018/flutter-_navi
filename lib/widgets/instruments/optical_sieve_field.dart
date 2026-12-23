import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// Monochrome optical particle sieve for Smart Playlist rules.
///
/// Library songs fall as micro-dots through horizontal aperture gates
/// (`gateCount`). `isOrGroup` opens parallel slits while `AND` narrows in
/// series; `matchRatio` (`0..1`) determines the surviving beam density.
class OpticalSieveField extends StatefulWidget {
  final int gateCount;
  final bool isOrGroup;
  final double matchRatio;
  final double height;

  /// The reading in words for a screen reader; the host shows the count.
  final String? summary;

  /// What a screen reader calls the sieve: "Rule match" for smart playlist
  /// rules, or the batch it sums up.
  final String label;

  const OpticalSieveField({
    super.key,
    required this.gateCount,
    required this.isOrGroup,
    required this.matchRatio,
    this.height = 104,
    this.summary,
    this.label = 'Rule match',
  });

  @override
  State<OpticalSieveField> createState() => _OpticalSieveFieldState();
}

class _OpticalSieveFieldState extends State<OpticalSieveField> with SingleTickerProviderStateMixin {
  static const int _count = 340;

  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 5),
    onTick: _onTick,
  );
  final PointBuckets _buckets = PointBuckets(_count);

  final Float32List _px = Float32List(_count);
  final Float32List _py = Float32List(_count);
  final Float32List _pass = Float32List(_count);
  final Float32List _speed = Float32List(_count);

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _count; i++) {
      _px[i] = hash01(i * 13 + 5);
      _py[i] = hash01(i * 29 + 11);
      _pass[i] = hash01(i * 41 + 17);
      _speed[i] = 0.22 + 0.16 * hash01(i * 7);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments);
  }

  @override
  void didUpdateWidget(OpticalSieveField old) {
    super.didUpdateWidget(old);
    if (old.gateCount != widget.gateCount ||
        old.isOrGroup != widget.isOrGroup ||
        (old.matchRatio - widget.matchRatio).abs() > 0.01) {
      _clock.reduced ? _clock.bump() : _clock.wake();
    }
  }

  void _onTick(double dt) {
    final ratio = widget.matchRatio.clamp(0.04, 1.0);
    final seedBase = (_clock.awakeRemaining * 100).round();
    for (var i = 0; i < _count; i++) {
      var y = _py[i] + dt * _speed[i];
      if (_pass[i] > ratio && y > 0.48) {
        y = hash01(i * 53 + seedBase) * 0.44;
      } else if (y > 1.0) {
        y -= 1.0;
      }
      _py[i] = y;
    }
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
    return instrumentSemantics(
      label: widget.label,
      value: widget.summary ??
          '${widget.gateCount} ${widget.gateCount == 1 ? 'rule' : 'rules'}, ${widget.isOrGroup ? 'any can match' : 'all must match'}, ${(widget.matchRatio * 100).round()} percent of songs',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _clock.wake,
        child: RepaintBoundary(
          child: SizedBox(
            height: widget.height,
            width: double.infinity,
            child: CustomPaint(
              painter: _SievePainter(
                repaint: _clock,
                buckets: _buckets,
                px: _px,
                py: _py,
                pass: _pass,
                gateCount: widget.gateCount.clamp(1, 5),
                isOrGroup: widget.isOrGroup,
                matchRatio: widget.matchRatio.clamp(0.04, 1.0),
                ink: t.accent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SievePainter extends CustomPainter {
  final PointBuckets buckets;
  final Float32List px;
  final Float32List py;
  final Float32List pass;
  final int gateCount;
  final bool isOrGroup;
  final double matchRatio;
  final Color ink;
  final Paint _gatePaint = Paint()..strokeWidth = 1.4;

  _SievePainter({
    required Listenable repaint,
    required this.buckets,
    required this.px,
    required this.py,
    required this.pass,
    required this.gateCount,
    required this.isOrGroup,
    required this.matchRatio,
    required this.ink,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    paintEtchedPlate(canvas, size, ink, grainCount: 110);

    final slitWidth = size.width * (0.18 + 0.52 * matchRatio);
    final slitHalf = slitWidth * 0.5;
    _gatePaint.color = ink.withValues(alpha: 0.26);

    final rows = isOrGroup ? 1 : gateCount;
    final cx = size.width * 0.5;
    for (var g = 0; g < rows; g++) {
      final y = size.height * (0.28 + (g + 0.5) / (rows + 1) * 0.42);
      canvas.drawLine(Offset(0, y), Offset(cx - slitHalf, y), _gatePaint);
      canvas.drawLine(Offset(cx + slitHalf, y), Offset(size.width, y), _gatePaint);
    }

    buckets.clear();
    for (var i = 0; i < px.length; i++) {
      final survives = pass[i] <= matchRatio;
      final y = py[i];
      final funnel = survives ? math.max(0.0, y - 0.25) * 0.55 : 0.0;
      final rawX = px[i] * size.width;
      final x = rawX + (cx - rawX) * funnel;
      buckets.add(x, y * size.height, survives ? 0.85 : 0.22);
    }
    buckets.paint(canvas, ink, baseStroke: 1.1, peakStroke: 1.75);
  }

  @override
  bool shouldRepaint(_SievePainter old) =>
      old.gateCount != gateCount ||
      old.isOrGroup != isOrGroup ||
      old.matchRatio != matchRatio ||
      old.ink != ink;
}

/// "120 of 400 songs found in your library", with thousands grouped.
String matchSieveSummary({required int matched, required int total, required String found}) =>
    '${_group(matched)} of ${_group(total)} ${total == 1 ? 'song' : 'songs'} $found';

String _group(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// How many of [cells] are filled for [matched] of [total]: in proportion,
/// rounded down, but never none when some matched and never all unless all
/// did, so the tally never overstates or hides a remainder.
int tallyFilled({required int matched, required int total, required int cells}) {
  if (total <= 0 || matched <= 0) return 0;
  if (matched >= total) return cells;
  final f = (matched / total * cells).floor();
  return f.clamp(1, cells - 1);
}

/// "337 of 347 songs found": a tally strip, one cell per slice of the list,
/// filled for the songs found and hollow for the rest. Its own mark among the
/// instruments (a count, not a cloud), with the reading for screen readers.
class MatchSieve extends StatelessWidget {
  final int matched;
  final int total;

  /// Finishes the reading: "found in your library", "matched on Spotify".
  final String found;
  final String label;
  final double height;

  const MatchSieve({
    super.key,
    required this.matched,
    required this.total,
    required this.found,
    required this.label,
    this.height = 72,
  });

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments || total <= 0) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    return instrumentSemantics(
      label: label,
      value: matchSieveSummary(matched: matched, total: total, found: found),
      child: SizedBox(
        height: height.clamp(16, 40),
        width: double.infinity,
        child: CustomPaint(painter: _TallyPainter(matched: matched, total: total, ink: t.accent)),
      ),
    );
  }
}

/// How strong a found cell is: quieter than the figures above the strip, so
/// the numbers lead and the tally only backs them up.
const double tallyFillAlpha = 0.42;

class _TallyPainter extends CustomPainter {
  _TallyPainter({required this.matched, required this.total, required this.ink});
  final int matched;
  final int total;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    // Two rows of narrow upright cells, like tally marks on a card.
    const gap = 2.0;
    final cols = (size.width / 9).floor().clamp(8, 80);
    const rows = 2;
    final cells = cols * rows;
    final filled = tallyFilled(matched: matched, total: total, cells: cells);
    final w = (size.width - gap * (cols - 1)) / cols;
    final h = (size.height - gap * (rows - 1)) / rows;
    paintEtchedPlate(canvas, size, ink, grainCount: 60);
    final solid = Paint()..color = ink.withValues(alpha: tallyFillAlpha);
    final hollow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = ink.withValues(alpha: 0.16);
    for (var i = 0; i < cells; i++) {
      // Fill column by column, top then bottom, left to right.
      final c = i ~/ rows;
      final r = i % rows;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(c * (w + gap), r * (h + gap), w, h),
        const Radius.circular(1.5),
      );
      if (i < filled) {
        canvas.drawRRect(rect, solid);
      } else {
        canvas.drawRRect(rect.deflate(0.5), hollow);
      }
    }
  }

  @override
  bool shouldRepaint(_TallyPainter old) => old.matched != matched || old.total != total || old.ink != ink;
}
