import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// Precision monochrome tension harp & radial chord loom for Film Credits.
///
/// Connects curated film arcs on a left orbital rail to a caliper-framed
/// artist/composer hub on the right. Tapping a film strums a true pinned-end
/// transverse wave (`sin(pi * u)`) and sends smooth gradient light packets along
/// its chord — zero particle noise.
///
/// The film and song totals are written under the plot. Hidden with fewer
/// than two films, where there is nothing to connect.
class CollaborationLoom extends StatefulWidget {
  final List<int> filmSongCounts;
  final int? selectedFilm;
  final ValueChanged<int>? onSelectFilm;
  final double height;

  const CollaborationLoom({
    super.key,
    required this.filmSongCounts,
    this.selectedFilm,
    this.onSelectFilm,
    this.height = 152,
  });

  @override
  State<CollaborationLoom> createState() => _CollaborationLoomState();
}

class _CollaborationLoomState extends State<CollaborationLoom> with SingleTickerProviderStateMixin {
  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: const Duration(seconds: 5),
    onTick: _onTick,
  );
  // [0] = live strum decay amplitude `0..1`.
  final Float32List _strum = Float32List(1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments);
  }

  @override
  void didUpdateWidget(CollaborationLoom old) {
    super.didUpdateWidget(old);
    if (old.selectedFilm != widget.selectedFilm || old.filmSongCounts.length != widget.filmSongCounts.length) {
      _strum[0] = 1.0;
      _clock.reduced ? _clock.bump() : _clock.wake();
    }
  }

  void _onTick(double dt) {
    _strum[0] = (_strum[0] * math.exp(-dt * 1.6)).clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final counts = widget.filmSongCounts;
    if (!physicalInstruments || counts.length < 2) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    final shown = counts.take(18).toList();
    final films = counts.length;
    final songs = counts.fold<int>(0, (sum, count) => sum + count);
    final most = counts.reduce(math.max);
    String n(int v, String one) => '$v ${v == 1 ? one : '${one}s'}';
    return instrumentSemantics(
      label: 'Credits map',
      value: '${n(films, 'film')}, ${n(songs, 'credited song')}, up to $most in one film',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              if (widget.onSelectFilm == null) return;
              final idx = ((d.localPosition.dy / widget.height).clamp(0.0, 0.999) * shown.length).floor();
              HapticFeedback.selectionClick();
              _strum[0] = 1.0;
              widget.onSelectFilm!(idx);
              _clock.wake();
            },
            child: RepaintBoundary(
              child: SizedBox(
                height: widget.height,
                width: double.infinity,
                child: CustomPaint(
                  painter: _LoomPainter(
                    clock: _clock,
                    counts: shown,
                    selected: widget.selectedFilm,
                    strum: _strum,
                    ink: t.accent,
                    ground: t.bgBase,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: Space.xs),
          ExcludeSemantics(
            child: Text(
              '${n(songs, 'song')} across ${n(films, 'film')}',
              style: t.caption1.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoomPainter extends CustomPainter {
  final InstrumentTicker clock;
  final List<int> counts;
  final int? selected;
  final Float32List strum;
  final Color ink;
  final Color ground;

  final Path _chordPath = Path();
  final Paint _ringPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.65;
  final Paint _railPaint = Paint()..strokeWidth = 0.8;
  final Paint _wirePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  final Paint _haloPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 6.0;
  final Paint _fillPaint = Paint();
  final Paint _nodeStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.3;
  final Paint _hubStroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.6;

  // Cached per-(size, counts, selected, ink) chord gradients.
  List<ui.Shader>? _chordShaders;
  Size? _cachedSize;
  int? _cachedSel;
  Color? _cachedInk;
  int _cachedCountLen = -1;

  _LoomPainter({
    required this.clock,
    required this.counts,
    required this.selected,
    required this.strum,
    required this.ink,
    required this.ground,
  }) : super(repaint: clock);

  @pragma('vm:prefer-inline')
  static Offset _cubic(Offset p0, Offset p1, Offset p2, Offset p3, double t) {
    final u = 1.0 - t;
    final tt = t * t;
    final uu = u * u;
    return p0 * (uu * u) + p1 * (3 * uu * t) + p2 * (3 * u * tt) + p3 * (tt * t);
  }

  void _ensureShaders(Size size, Offset hubCenter, int maxC) {
    if (_chordShaders != null &&
        _cachedSize == size &&
        _cachedSel == selected &&
        _cachedInk == ink &&
        _cachedCountLen == counts.length) {
      return;
    }
    _cachedSize = size;
    _cachedSel = selected;
    _cachedInk = ink;
    _cachedCountLen = counts.length;
    const railX = 24.0;
    _chordShaders = List<ui.Shader>.generate(counts.length, (i) {
      final fracY = counts.length == 1 ? 0.5 : i / (counts.length - 1);
      final arch = math.sin(fracY * math.pi) * 14.0;
      final p0 = Offset(railX + arch, 14.0 + fracY * (size.height - 28.0));
      final w = counts[i] / maxC;
      final isSel = selected == i;
      final alpha = selected == null ? (0.20 + w * 0.56) : (isSel ? 0.96 : 0.09);
      return ui.Gradient.linear(p0, hubCenter, [ink.withValues(alpha: alpha * 0.55), ink.withValues(alpha: alpha)]);
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (counts.isEmpty) return;

    final time = clock.elapsed;
    final strumAmp = strum[0];
    final maxC = counts.fold<int>(1, (m, c) => math.max(m, c));
    final hubCenter = Offset(size.width - 28.0, size.height * 0.5);
    _ensureShaders(size, hubCenter, maxC);
    final shaders = _chordShaders!;

    // Subtle concentric caliper guide arcs from the right hub.
    for (var r = 1; r <= 4; r++) {
      _ringPaint.color = ink.withValues(alpha: 0.14 - r * 0.025);
      canvas.drawCircle(hubCenter, 12.0 + r * 14.0, _ringPaint);
    }

    // Left orbital guide rail for film anchor nodes.
    const railX = 24.0;
    _railPaint.color = ink.withValues(alpha: 0.10);
    canvas.drawLine(Offset(railX, 12), Offset(railX, size.height - 12), _railPaint);

    _haloPaint.color = ink.withValues(alpha: 0.14);
    for (var i = 0; i < counts.length; i++) {
      final fracY = counts.length == 1 ? 0.5 : i / (counts.length - 1);
      final arch = math.sin(fracY * math.pi) * 14.0;
      final nodeX = railX + arch;
      final nodeY = 14.0 + fracY * (size.height - 28.0);
      final w = counts[i] / maxC;
      final isSel = selected == i;
      final alpha = selected == null ? (0.20 + w * 0.56) : (isSel ? 0.96 : 0.09);

      final p0 = Offset(nodeX, nodeY);
      final p3 = hubCenter;
      final vib = isSel ? math.sin(time * 22.0) * 5.0 * math.max(0.25, strumAmp) : 0.0;
      final p1 = Offset(size.width * 0.42, nodeY + vib);
      final p2 = Offset(size.width * 0.65, hubCenter.dy - vib * 0.7);

      _chordPath
        ..reset()
        ..moveTo(p0.dx, p0.dy)
        ..cubicTo(p1.dx, p1.dy, p2.dx, p2.dy, p3.dx, p3.dy);

      _wirePaint
        ..strokeWidth = isSel ? 2.2 : (0.75 + w * 1.35)
        ..shader = shaders[i];
      canvas.drawPath(_chordPath, _wirePaint);

      if (isSel) {
        canvas.drawPath(_chordPath, _haloPaint);
      }

      if (isSel || w > 0.45) {
        final u = (time * (0.34 + w * 0.18) + i * 0.17) % 1.0;
        final pos = _cubic(p0, p1, p2, p3, u);
        _fillPaint.color = ink.withValues(alpha: alpha * math.sin(u * math.pi));
        canvas.drawCircle(pos, isSel ? 3.2 : 2.1, _fillPaint);
      }

      _fillPaint.color = ground;
      canvas.drawCircle(p0, isSel ? 5.2 : 3.2, _fillPaint);
      if (isSel) {
        _fillPaint.color = ink.withValues(alpha: alpha);
        canvas.drawCircle(p0, 4.0, _fillPaint);
      } else {
        _nodeStroke.color = ink.withValues(alpha: alpha);
        canvas.drawCircle(p0, 2.2 + w * 1.4, _nodeStroke);
      }
    }

    _fillPaint.color = ground;
    canvas.drawCircle(hubCenter, 7.5, _fillPaint);
    _hubStroke.color = ink;
    canvas.drawCircle(hubCenter, 6.0, _hubStroke);
    _fillPaint.color = ink;
    canvas.drawCircle(hubCenter, 2.5, _fillPaint);
  }

  @override
  bool shouldRepaint(_LoomPainter old) =>
      old.selected != selected || old.ink != ink || old.counts.length != counts.length;
}
