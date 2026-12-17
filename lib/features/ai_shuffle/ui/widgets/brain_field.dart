import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../../../core/motion.dart';
import '../../../../core/theme.dart';
import '../../../../utils/platform_utils.dart';
import 'brain_mesh.dart';
import 'brain_surface.dart';
import 'taste_math.dart';

/// "Why these songs": an interactive 3D brain in monochrome: a solid, lit,
/// folded brain (two hemispheres, cerebellum, brainstem) with white neurons
/// firing across the side that faces you. Each song is a neuron; tap one to
/// see it.
///
/// To spare the battery it moves for [awakeFor] after it comes into view or is
/// touched, then holds still; it also stops when scrolled off screen.
class BrainField extends StatefulWidget {
  final List<TastePoint> points;
  final double? dial;
  final String? selectedId;
  final ValueChanged<String?> onSelect;
  final double height;

  /// Starting turn, for goldens that look from another side.
  @visibleForTesting
  final double? debugYaw;

  static const Duration awakeFor = Duration(seconds: 6);

  const BrainField({
    super.key,
    required this.points,
    required this.dial,
    required this.selectedId,
    required this.onSelect,
    this.height = 290,
    this.debugYaw,
  });

  @override
  State<BrainField> createState() => _BrainFieldState();
}

class _BrainFieldState extends State<BrainField> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _repaint = ValueNotifier<int>(0);
  final BrainSimulation _sim = BrainSimulation();

  /// The solid brain, shared across the app (coarser on TV and low memory).
  final BrainSurface _surface = BrainSurface.shared(constrained: PlatformUtils.isConstrained);

  final Map<String, int> _songNode = {};
  final Map<String, Offset> _songScreenPos = {};

  double _yaw = 0.16;
  double _pitch = 0.08;
  double _yawVelocity = 0;
  bool _dragging = false;
  Duration _last = Duration.zero;
  bool _reduce = false;

  /// Seconds of movement left before it rests.
  double _awake = 0;

  /// Whether it has moved since it last came into view.
  bool _seen = false;
  ScrollPosition? _scroll;

  /// About 30 frames a second is plenty for this motion, at half the cost.
  static const Duration _frame = Duration(milliseconds: 33);

  @override
  void initState() {
    super.initState();
    if (widget.debugYaw != null) _yaw = widget.debugYaw!;
    _assignSongNodes();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.isScrollingNotifier.removeListener(_onScroll);
      _scroll = scroll;
      _scroll?.isScrollingNotifier.addListener(_onScroll);
    }
    // The app's Motion setting, which includes "reduce motion".
    _reduce = !context.motionFull;
    if (_reduce) {
      _ticker.stop();
      _repaint.value++;
    } else {
      _wake();
    }
  }

  @override
  void didUpdateWidget(BrainField old) {
    super.didUpdateWidget(old);
    _assignSongNodes();
    if (widget.selectedId != old.selectedId && widget.selectedId != null) {
      final n = _songNode[widget.selectedId!];
      if (n != null) _sim.triggerNeuron(n, strength: 1.0);
    }
    if (_reduce) {
      _repaint.value++;
    } else if (widget.selectedId != old.selectedId ||
        widget.dial != old.dial ||
        !listEquals([for (final p in widget.points) p.id], [for (final p in old.points) p.id])) {
      _wake();
    }
  }

  /// Moves for another [BrainField.awakeFor].
  void _wake() {
    if (_reduce) return;
    _awake = BrainField.awakeFor.inMilliseconds / 1000;
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  bool get _onScreen {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return true;
    final view = View.maybeOf(context);
    if (view == null) return true;
    final screen = view.physicalSize / view.devicePixelRatio;
    final top = box.localToGlobal(Offset.zero).dy;
    return top < screen.height && top + box.size.height > 0;
  }

  /// Wakes when a scroll brings it into view.
  void _onScroll() {
    if (!mounted || (_scroll?.isScrollingNotifier.value ?? true)) return;
    if (!_onScreen) {
      _seen = false;
    } else if (!_seen) {
      _wake();
    }
  }

  @override
  void dispose() {
    _scroll?.isScrollingNotifier.removeListener(_onScroll);
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  void _assignSongNodes() {
    _songNode.clear();
    final cortical = [
      for (final n in _sim.nodes)
        if (n.region == BrainRegion.cortex) n,
    ];
    if (cortical.isEmpty) return;
    for (var i = 0; i < widget.points.length; i++) {
      final p = widget.points[i];
      // Sadder towards the back, happier to the front, livelier higher up,
      // all on the side that faces you when it rests.
      final tx = (p.valence - 0.5) * 1.2;
      final ty = (p.energy - 0.45) * 0.6;
      final tz = 0.42 + ((i * 0.6180339887) % 1.0) * 0.12;
      var best = cortical.first.index;
      var bestD = double.infinity;
      for (final n in cortical) {
        if (_songNode.containsValue(n.index)) continue;
        final dx = n.x - tx;
        final dy = n.y - ty;
        final dz = n.z - tz;
        final d = dx * dx + dy * dy + dz * dz;
        if (d < bestD) {
          bestD = d;
          best = n.index;
        }
      }
      _songNode[p.id] = best;
    }
  }

  double get _activityLevel {
    if (widget.dial != null) return widget.dial!.clamp(0.15, 1.0);
    if (widget.points.isEmpty) return 0.55;
    return meanEnergy(widget.points).clamp(0.2, 0.9);
  }

  void _tick(Duration elapsed) {
    if (elapsed - _last < _frame) return;
    final dt = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = elapsed;
    if (!_onScreen) {
      _seen = false;
      _ticker.stop();
      return;
    }
    _seen = true;
    if (!_dragging) {
      _yaw += dt * 0.13 + _yawVelocity * dt;
      _yawVelocity *= math.exp(-dt * 4.5);
      _awake -= dt;
    }
    _sim.step(dt, activity: _activityLevel);
    _repaint.value++;
    if (_awake <= 0) _ticker.stop();
  }

  void _onPanStart(DragStartDetails d) {
    _dragging = true;
    _yawVelocity = 0;
    _wake();
  }

  void _onPanUpdate(DragUpdateDetails d) {
    setState(() {
      _yaw += d.delta.dx * 0.011;
      _pitch = (_pitch + d.delta.dy * 0.008).clamp(-0.75, 0.75);
      _yawVelocity = d.delta.dx * 0.6;
    });
    // Also turns when Motion is reduced and nothing is ticking.
    _repaint.value++;
  }

  void _onPanEnd(DragEndDetails d) {
    _dragging = false;
    _wake();
  }

  void _onTapUp(TapUpDetails d, Size size) {
    _wake();
    String? bestSong;
    var bestDist = 30.0;
    for (final entry in _songScreenPos.entries) {
      final dist = (entry.value - d.localPosition).distance;
      if (dist < bestDist) {
        bestDist = dist;
        bestSong = entry.key;
      }
    }
    if (bestSong != null) {
      if (bestSong != widget.selectedId) HapticFeedback.selectionClick();
      final nodeIdx = _songNode[bestSong];
      if (nodeIdx != null) _sim.triggerNeuron(nodeIdx, strength: 1.0);
      widget.onSelect(bestSong == widget.selectedId ? null : bestSong);
      return;
    }

    final projected = _projectAll(size);
    var bestNode = -1;
    var bestNodeDist = 36.0;
    for (var i = 0; i < projected.length; i++) {
      final p = projected[i];
      if (!_visible(i, p)) continue;
      final dist = (Offset(p.x, p.y) - d.localPosition).distance;
      if (dist < bestNodeDist) {
        bestNodeDist = dist;
        bestNode = i;
      }
    }
    if (bestNode >= 0) {
      HapticFeedback.selectionClick();
      _sim.triggerNeuron(bestNode, strength: 1.0);
      _repaint.value++;
    } else if (widget.selectedId != null) {
      widget.onSelect(null);
    }
  }

  /// A neuron you can see: on the outside, on the side facing you.
  bool _visible(int i, _Projected p) => _sim.nodes[i].region != BrainRegion.deepHub && p.facing > 0.2;

  _Projection _projector(Size size) {
    final cosY = math.cos(_yaw);
    final sinY = math.sin(_yaw);
    final cosP = math.cos(_pitch);
    final sinP = math.sin(_pitch);
    final scale = math.min(size.width * 0.62, size.height * 0.80);
    return _Projection(
      cosY: cosY,
      sinY: sinY,
      cosP: cosP,
      sinP: sinP,
      scale: scale,
      cx: size.width * 0.5,
      // The brainstem hangs low, so the middle of the picture sits a bit below
      // the middle of the cerebrum.
      cy: size.height * 0.5 - 0.1 * scale,
    );
  }

  List<_Projected> _projectAll(Size size) {
    final pr = _projector(size);
    return [for (final n in _sim.nodes) pr.project(n)];
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Semantics(
      label: '3D neural brain map. Drag to rotate; tap a firing neuron to inspect a song.',
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final size = Size(box.maxWidth, widget.height);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: _onPanStart,
            onPanUpdate: _onPanUpdate,
            onPanEnd: _onPanEnd,
            onTapUp: (d) => _onTapUp(d, size),
            child: RepaintBoundary(
              child: CustomPaint(
                size: size,
                painter: _BrainPainter(
                  repaint: _repaint,
                  state: this,
                  neuronColor: t.textPrimary,
                  background: t.bgBase,
                  selectedId: widget.selectedId,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Projection {
  final double cosY, sinY, cosP, sinP, scale, cx, cy;
  static const double fov = 3.2;

  const _Projection({
    required this.cosY,
    required this.sinY,
    required this.cosP,
    required this.sinP,
    required this.scale,
    required this.cx,
    required this.cy,
  });

  _Projected project(BrainNode n) {
    final rx = n.x * cosY - n.z * sinY;
    final rz0 = n.x * sinY + n.z * cosY;
    final ry = n.y * cosP - rz0 * sinP;
    final rz = n.y * sinP + rz0 * cosP;

    // Rotate surface normal into view space for gyral fold shading.
    final rnx = n.nx * cosY - n.nz * sinY;
    final rnz0 = n.nx * sinY + n.nz * cosY;
    final rny = n.ny * cosP - rnz0 * sinP;
    final rnz = n.ny * sinP + rnz0 * cosP;
    // Key light from upper-left-front (-0.45, 0.65, 0.61).
    final shade = (rnx * -0.45 + rny * 0.65 + rnz * 0.61).clamp(-0.5, 1.0);

    final persp = fov / (fov - rz);
    return _Projected(cx + rx * scale * persp, cy - ry * scale * persp, rz, persp, shade, rnz);
  }

  Offset projectRaw(double x, double y, double z) {
    final rx = x * cosY - z * sinY;
    final rz0 = x * sinY + z * cosY;
    final ry = y * cosP - rz0 * sinP;
    final rz = y * sinP + rz0 * cosP;
    final persp = fov / (fov - rz);
    return Offset(cx + rx * scale * persp, cy - ry * scale * persp);
  }
}

class _Projected {
  final double x;
  final double y;
  final double z;
  final double scale;
  final double shade;

  /// How much the neuron's patch of surface faces you (1 straight on, < 0 away).
  final double facing;
  const _Projected(this.x, this.y, this.z, this.scale, this.shade, this.facing);
}

class _BrainPainter extends CustomPainter {
  final _BrainFieldState state;
  final Color neuronColor;
  final Color background;
  final String? selectedId;

  _BrainPainter({
    required Listenable repaint,
    required this.state,
    required this.neuronColor,
    required this.background,
    required this.selectedId,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final sim = state._sim;
    final pr = state._projector(size);
    final pts = [for (final n in sim.nodes) pr.project(n)];
    final cWhite = neuronColor;

    state._songScreenPos.clear();
    for (final entry in state._songNode.entries) {
      final p = pts[entry.value];
      if (state._visible(entry.value, p)) state._songScreenPos[entry.key] = Offset(p.x, p.y);
    }

    // 1) The solid, folded brain.
    state._surface.paint(
      canvas,
      BrainView(yaw: state._yaw, pitch: state._pitch, scale: pr.scale, cx: pr.cx, cy: pr.cy),
      tissue: cWhite,
      background: background,
    );

    // Filaments, sparks and neurons only show on the outside facing you.
    bool shown(int a) => sim.nodes[a].region != BrainRegion.deepHub && pts[a].facing > 0.2;

    // 2) Batched ~5,000 gossamer filaments across 6 alpha buckets + excited glow edges.
    final buckets = List<Path>.generate(6, (_) => Path());
    final excitedEdges = <(int idx, double alpha, double width)>[];

    for (var i = 0; i < sim.edges.length; i++) {
      final e = sim.edges[i];
      if (e.curved || !shown(e.a) || !shown(e.b)) continue;
      final pa = pts[e.a];
      final pb = pts[e.b];
      final avgZ = (pa.z + pb.z) * 0.5;
      final depth = ((avgZ + 0.92) / 1.84).clamp(0.0, 1.0);
      final rawLit = (0.55 + 0.45 * ((pa.shade + pb.shade) * 0.5)).clamp(0.2, 1.0);
      final lit = e.isFolia ? math.max(rawLit, 0.78) : rawLit;
      final boost = math.max(
        sim.edgeGlow[i],
        math.max(sim.halo[e.a], sim.halo[e.b]) * 0.65,
      );
      // Resting filaments stay faint so the folds read; firing ones light up.
      final alpha = (e.baseAlpha * 0.5 * (0.18 + 0.82 * depth) * lit + boost * 0.48).clamp(0.0, 0.88);
      if (boost > 0.14) {
        excitedEdges.add((i, alpha, 0.45 + boost * 0.65));
      } else {
        final b = (alpha * 22).floor().clamp(0, 5);
        final path = buckets[b];
        path.moveTo(pa.x, pa.y);
        if (e.curved) {
          final pm = pr.projectRaw(e.mx, e.my, e.mz);
          path.quadraticBezierTo(pm.dx, pm.dy, pb.x, pb.y);
        } else {
          path.lineTo(pb.x, pb.y);
        }
      }
    }

    final batchPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 0.38;
    for (var b = 0; b < 6; b++) {
      final a = ((b + 0.65) / 22).clamp(0.015, 0.30);
      batchPaint.color = cWhite.withValues(alpha: a);
      canvas.drawPath(buckets[b], batchPaint);
    }

    final hotPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final (idx, alpha, width) in excitedEdges) {
      final e = sim.edges[idx];
      final pa = pts[e.a];
      final pb = pts[e.b];
      hotPaint
        ..color = cWhite.withValues(alpha: alpha)
        ..strokeWidth = width;
      if (e.curved) {
        final pm = pr.projectRaw(e.mx, e.my, e.mz);
        canvas.drawPath(
          Path()
            ..moveTo(pa.x, pa.y)
            ..quadraticBezierTo(pm.dx, pm.dy, pb.x, pb.y),
          hotPaint,
        );
      } else {
        canvas.drawLine(Offset(pa.x, pa.y), Offset(pb.x, pb.y), hotPaint);
      }
    }

    // 3) Traveling white synaptic sparks along filaments & curved tracts.
    final pulseLinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    final sparkPaint = Paint()..blendMode = BlendMode.plus;

    for (final pulse in sim.pulses) {
      final pe = sim.edges[pulse.edgeIndex];
      if (pe.curved || !shown(pe.a) || !shown(pe.b)) continue;
      final t = pulse.progress.clamp(0.0, 1.0);
      final tailT = math.max(0.0, t - 0.28);
      final head3 = sim.edgePoint(pulse.edgeIndex, t, pulse.forward);
      final tail3 = sim.edgePoint(pulse.edgeIndex, tailT, pulse.forward);
      final pHead = pr.projectRaw(head3.$1, head3.$2, head3.$3);
      final pTail = pr.projectRaw(tail3.$1, tail3.$2, tail3.$3);
      final pa = pts[sim.edges[pulse.edgeIndex].a];
      final depth = ((pa.z + 0.92) / 1.84).clamp(0.2, 1.0);

      pulseLinePaint
        ..color = cWhite.withValues(alpha: (0.48 * pulse.intensity * depth).clamp(0.0, 0.85))
        ..strokeWidth = 1.2 * depth;
      canvas.drawLine(pTail, pHead, pulseLinePaint);

      final sparkR = 1.9 * depth + 0.7;
      sparkPaint.shader = ui.Gradient.radial(
        pHead,
        sparkR * 2.8,
        [
          cWhite.withValues(alpha: (0.92 * pulse.intensity).clamp(0.0, 1.0)),
          cWhite.withValues(alpha: (0.25 * pulse.intensity).clamp(0.0, 1.0)),
          cWhite.withValues(alpha: 0.0),
        ],
        const [0.0, 0.35, 1.0],
      );
      canvas.drawCircle(pHead, sparkR * 2.8, sparkPaint);
    }

    // 4) Soft overlapping firing cluster clouds + pinpoint white neuron somas.
    final order = List<int>.generate(pts.length, (i) => i)
      ..sort((a, b) => pts[a].z.compareTo(pts[b].z));

    final haloPaint = Paint()..blendMode = BlendMode.plus;
    final dotPaint = Paint()..style = PaintingStyle.fill;
    final songLookup = <int, String>{
      for (final e in state._songNode.entries) e.value: e.key,
    };

    for (final idx in order) {
      final p = pts[idx];
      final n = sim.nodes[idx];
      final pos = Offset(p.x, p.y);
      final depth = ((p.z + 0.92) / 1.84).clamp(0.0, 1.0);
      final lit = (0.50 + 0.50 * p.shade).clamp(0.2, 1.0);
      final h = sim.halo[idx];
      final c = sim.charge[idx];
      final songId = songLookup[idx];
      final isSong = songId != null;
      final isSel = songId != null && songId == selectedId;
      if (!shown(idx)) continue;

      if (h > 0.04 || isSel) {
        final glowStrength = isSel ? math.max(h, 0.9) : h;
        final haloR = (13.0 + 21.0 * glowStrength) * (0.65 + 0.45 * depth);
        haloPaint.shader = ui.Gradient.radial(
          pos,
          haloR,
          [
            cWhite.withValues(alpha: (0.16 * glowStrength * (0.42 + 0.58 * depth)).clamp(0.0, 0.38)),
            cWhite.withValues(alpha: (0.055 * glowStrength * (0.42 + 0.58 * depth)).clamp(0.0, 0.18)),
            cWhite.withValues(alpha: 0.0),
          ],
          const [0.0, 0.48, 1.0],
        );
        canvas.drawCircle(pos, haloR, haloPaint);
      }

      if ((n.region == BrainRegion.cerebellum || n.region == BrainRegion.brainstem) && c < 0.08 && !isSel) {
        continue;
      }
      final baseR = switch (n.region) {
        BrainRegion.cortex => 0.46 + n.crest * 0.44,
        BrainRegion.deepHub => 0.55,
        BrainRegion.cerebellum => 0.45,
        BrainRegion.brainstem => 0.40,
      };
      final r = (baseR + (isSong ? 0.50 : 0.0) + c * 0.68) * (0.60 + 0.48 * depth);
      final rest = isSong ? 1.0 : 0.5;
      final alpha =
          ((0.12 + 0.68 * depth * lit * (0.40 + 0.60 * n.crest)) * rest + c * 0.46 + (isSong ? 0.16 : 0.0))
              .clamp(0.0, 1.0);
      dotPaint.color = cWhite.withValues(alpha: alpha);
      canvas.drawCircle(pos, r, dotPaint);

      if (isSel) {
        canvas.drawCircle(
          pos,
          r + 5.0,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = cWhite.withValues(alpha: 0.9),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BrainPainter old) =>
      old.neuronColor != neuronColor || old.background != background || old.selectedId != selectedId;
}
