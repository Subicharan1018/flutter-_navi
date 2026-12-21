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
/// What a [BrainField] draws: the solid surface and the firing neurons.
typedef BrainParts = ({BrainSurface surface, BrainSimulation simulation});

Future<BrainParts> _loadParts() async {
  final constrained = PlatformUtils.isConstrained;
  final surface = BrainSurface.load(constrained: constrained);
  final simulation = BrainSimulation.load();
  return (surface: await surface, simulation: await simulation);
}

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

  /// Test seam: where the surface and neurons come from.
  @visibleForTesting
  static Future<BrainParts> Function()? debugLoader;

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
  /// The neurons and the solid brain (shared across the app, coarser on TV
  /// and low memory). Both are built off the UI thread; until they arrive the
  /// field is empty.
  BrainSimulation? _simulation;
  BrainSurface? _surface;
  _NeuronFrame? _neurons;
  BrainSimulation get _sim => _simulation!;
  bool get _ready => _simulation != null && _surface != null;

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
    final loading = (BrainField.debugLoader ?? _loadParts)();
    if (loading is SynchronousFuture<BrainParts>) {
      loading.then(_adopt);
    } else {
      loading.then((parts) {
        if (!mounted) return;
        _adopt(parts);
        _wake();
        _repaint.value++;
      });
    }
  }

  void _adopt(BrainParts parts) {
    _surface = parts.surface;
    _simulation = parts.simulation;
    _neurons = _NeuronFrame(parts.simulation.nodes.length, parts.simulation.edges.length);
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
    if (_ready && widget.selectedId != old.selectedId && widget.selectedId != null) {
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
    if (!_ready) return;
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
    if (_ready) _sim.step(dt, activity: _activityLevel);
    _repaint.value++;
    if (_awake <= 0) _ticker.stop();
  }

  void _onPanStart(DragStartDetails d) {
    _dragging = true;
    _yawVelocity = 0;
    _wake();
  }

  void _onPanUpdate(DragUpdateDetails d) {
    // Only the picture changes, so no rebuild: the repaint below is enough.
    _yaw += d.delta.dx * 0.011;
    _pitch = (_pitch + d.delta.dy * 0.008).clamp(-0.75, 0.75);
    _yawVelocity = d.delta.dx * 0.6;
    // Also turns when Motion is reduced and nothing is ticking.
    _repaint.value++;
  }

  void _onPanEnd(DragEndDetails d) {
    _dragging = false;
    _wake();
  }

  void _onTapUp(TapUpDetails d, Size size) {
    _wake();
    if (!_ready) return;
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

/// The neurons projected for one frame, in buffers kept between frames.
class _NeuronFrame {
  final Float32List x, y, z, shade;

  /// 1 where the neuron is on the outside, on the side facing you.
  final Uint8List shown;
  final Uint8List songMark;

  /// Filament segments per shade, and how many floats of each are in use.
  final List<Float32List> buckets;
  final Int32List bucketCount = Int32List(6);

  /// Dot centres per (size, shade) group.
  final List<Float32List> dots;
  final Int32List dotCount = Int32List(_radii * _alphas);

  static const int _radii = 10;
  static const int _alphas = 16;
  static const double _radiusStep = 0.25;

  _NeuronFrame(int nodes, int edges)
    : x = Float32List(nodes),
      y = Float32List(nodes),
      z = Float32List(nodes),
      shade = Float32List(nodes),
      shown = Uint8List(nodes),
      songMark = Uint8List(nodes),
      buckets = List.generate(6, (_) => Float32List(256)),
      dots = List.generate(_radii * _alphas, (_) => Float32List(64));

  /// The buffer at [i] of [lists], grown to hold [need] floats, keeping what
  /// it holds.
  static Float32List roomFor(List<Float32List> lists, int i, int need) {
    final have = lists[i];
    if (need <= have.length) return have;
    var size = have.length * 2;
    while (size < need) {
      size *= 2;
    }
    return lists[i] = Float32List(size)..setAll(0, have);
  }

  /// Which batch a dot of radius [r] and opacity [alpha] joins.
  static int dotGroup(double r, double alpha) {
    final ri = (r / _radiusStep).round().clamp(1, _radii) - 1;
    final ai = (alpha * (_alphas - 1)).round().clamp(0, _alphas - 1);
    return ri * _alphas + ai;
  }

  /// The radius and opacity a batch is drawn with.
  static (double r, double alpha) dotLook(int group) =>
      (((group ~/ _alphas) + 1) * _radiusStep, (group % _alphas) / (_alphas - 1));

  _NeuronFrame project(BrainSimulation sim, _Projection pr) {
    final cY = pr.cosY, sY = pr.sinY, cP = pr.cosP, sP = pr.sinP;
    for (var i = 0; i < sim.nodes.length; i++) {
      final n = sim.nodes[i];
      final rx = n.x * cY - n.z * sY;
      final rz0 = n.x * sY + n.z * cY;
      final ry = n.y * cP - rz0 * sP;
      final rz = n.y * sP + rz0 * cP;
      final rnx = n.nx * cY - n.nz * sY;
      final rnz0 = n.nx * sY + n.nz * cY;
      final rny = n.ny * cP - rnz0 * sP;
      final rnz = n.ny * sP + rnz0 * cP;
      final k = pr.scale * _Projection.fov / (_Projection.fov - rz);
      x[i] = pr.cx + rx * k;
      y[i] = pr.cy - ry * k;
      z[i] = rz;
      shade[i] = (rnx * -0.45 + rny * 0.65 + rnz * 0.61).clamp(-0.5, 1.0);
      shown[i] = n.region != BrainRegion.deepHub && rnz > 0.2 ? 1 : 0;
    }
    return this;
  }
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
    if (!state._ready) return;
    final sim = state._sim;
    final pr = state._projector(size);
    final f = state._neurons!.project(sim, pr);
    final cWhite = neuronColor;

    state._songScreenPos.clear();
    for (final entry in state._songNode.entries) {
      final i = entry.value;
      if (f.shown[i] == 1) state._songScreenPos[entry.key] = Offset(f.x[i], f.y[i]);
    }

    // 1) The solid, folded brain.
    state._surface!.paint(
      canvas,
      BrainView(yaw: state._yaw, pitch: state._pitch, scale: pr.scale, cx: pr.cx, cy: pr.cy),
      tissue: cWhite,
      background: background,
    );

    // Filaments, sparks and neurons only show on the outside facing you
    // ([_NeuronFrame.shown]). Thin lines and dots go out in a few batches of
    // raw points: one call per shade instead of one path or circle each.

    // 2) Resting filaments in 6 shades + excited glow edges.
    final excitedEdges = <(int idx, double alpha, double width)>[];
    final counts = f.bucketCount..fillRange(0, 6, 0);
    for (var i = 0; i < sim.edges.length; i++) {
      final e = sim.edges[i];
      final a = e.a, b = e.b;
      if (e.curved || f.shown[a] == 0 || f.shown[b] == 0) continue;
      final avgZ = (f.z[a] + f.z[b]) * 0.5;
      final depth = ((avgZ + 0.92) / 1.84).clamp(0.0, 1.0);
      final rawLit = (0.55 + 0.45 * ((f.shade[a] + f.shade[b]) * 0.5)).clamp(0.2, 1.0);
      final lit = e.isFolia ? math.max(rawLit, 0.78) : rawLit;
      final boost = math.max(sim.edgeGlow[i], math.max(sim.halo[a], sim.halo[b]) * 0.65);
      // Resting filaments stay faint so the folds read; firing ones light up.
      final alpha = (e.baseAlpha * 0.5 * (0.18 + 0.82 * depth) * lit + boost * 0.48).clamp(0.0, 0.88);
      if (boost > 0.14) {
        excitedEdges.add((i, alpha, 0.45 + boost * 0.65));
      } else {
        final bucket = (alpha * 22).floor().clamp(0, 5);
        var m = counts[bucket];
        final out = _NeuronFrame.roomFor(f.buckets, bucket, m + 4);
        out[m++] = f.x[a];
        out[m++] = f.y[a];
        out[m++] = f.x[b];
        out[m++] = f.y[b];
        counts[bucket] = m;
      }
    }

    final batchPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt
      ..strokeWidth = 0.38;
    for (var b = 0; b < 6; b++) {
      if (counts[b] == 0) continue;
      final a = ((b + 0.65) / 22).clamp(0.015, 0.30);
      batchPaint.color = cWhite.withValues(alpha: a);
      canvas.drawRawPoints(ui.PointMode.lines, Float32List.sublistView(f.buckets[b], 0, counts[b]), batchPaint);
    }

    final hotPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final (idx, alpha, width) in excitedEdges) {
      final e = sim.edges[idx];
      hotPaint
        ..color = cWhite.withValues(alpha: alpha)
        ..strokeWidth = width;
      canvas.drawLine(Offset(f.x[e.a], f.y[e.a]), Offset(f.x[e.b], f.y[e.b]), hotPaint);
    }

    // 3) Traveling white synaptic sparks along filaments.
    final pulseLinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    final sparkPaint = Paint()..blendMode = BlendMode.plus;

    for (final pulse in sim.pulses) {
      final pe = sim.edges[pulse.edgeIndex];
      if (pe.curved || f.shown[pe.a] == 0 || f.shown[pe.b] == 0) continue;
      final t = pulse.progress.clamp(0.0, 1.0);
      final tailT = math.max(0.0, t - 0.28);
      final head3 = sim.edgePoint(pulse.edgeIndex, t, pulse.forward);
      final tail3 = sim.edgePoint(pulse.edgeIndex, tailT, pulse.forward);
      final pHead = pr.projectRaw(head3.$1, head3.$2, head3.$3);
      final pTail = pr.projectRaw(tail3.$1, tail3.$2, tail3.$3);
      final depth = ((f.z[pe.a] + 0.92) / 1.84).clamp(0.2, 1.0);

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

    // 4) Soft firing cluster clouds (added light, so their order does not
    //    matter) and pinpoint neuron somas, batched by size and shade.
    final haloPaint = Paint()..blendMode = BlendMode.plus;
    final dotCounts = f.dotCount..fillRange(0, f.dotCount.length, 0);
    final selectedNode = selectedId == null ? null : state._songNode[selectedId];
    final songNodes = f.songMark..fillRange(0, f.songMark.length, 0);
    for (final n in state._songNode.values) {
      songNodes[n] = 1;
    }

    for (var idx = 0; idx < sim.nodes.length; idx++) {
      if (f.shown[idx] == 0) continue;
      final n = sim.nodes[idx];
      final pos = Offset(f.x[idx], f.y[idx]);
      final depth = ((f.z[idx] + 0.92) / 1.84).clamp(0.0, 1.0);
      final lit = (0.50 + 0.50 * f.shade[idx]).clamp(0.2, 1.0);
      final h = sim.halo[idx];
      final c = sim.charge[idx];
      final isSong = songNodes[idx] == 1;
      final isSel = idx == selectedNode;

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
      final alpha = ((0.12 + 0.68 * depth * lit * (0.40 + 0.60 * n.crest)) * rest + c * 0.46 + (isSong ? 0.16 : 0.0))
          .clamp(0.0, 1.0);
      final group = _NeuronFrame.dotGroup(r, alpha);
      var m = dotCounts[group];
      final out = _NeuronFrame.roomFor(f.dots, group, m + 2);
      out[m++] = pos.dx;
      out[m++] = pos.dy;
      dotCounts[group] = m;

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

    final dotPaint = Paint()..strokeCap = StrokeCap.round;
    for (var g = 0; g < dotCounts.length; g++) {
      if (dotCounts[g] == 0) continue;
      final (r, alpha) = _NeuronFrame.dotLook(g);
      dotPaint
        ..strokeWidth = r * 2
        ..color = cWhite.withValues(alpha: alpha);
      canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(f.dots[g], 0, dotCounts[g]), dotPaint);
    }
  }

  @override
  bool shouldRepaint(_BrainPainter old) =>
      old.neuronColor != neuronColor || old.background != background || old.selectedId != selectedId;
}
