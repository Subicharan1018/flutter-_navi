import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../../utils/platform_utils.dart';
import 'brain_anatomy.dart';

/// Region of a node in the 3D brain connectome.
enum BrainRegion { cortex, deepHub, cerebellum, brainstem }

/// One neuron node in normalized 3D brain coordinates:
/// +x = frontal (anterior), +y = superior (crown), +z = right hemisphere.
class BrainNode {
  final int index;
  final double x;
  final double y;
  final double z;

  /// Perturbed 3D cortical surface normal (encodes gyri ridges & sulcal slopes).
  final double nx;
  final double ny;
  final double nz;

  /// Cortical fold crest intensity `0..1` (gyri crests = 1, deep sulci = 0).
  final double crest;
  final BrainRegion region;

  /// Connected edge indices and their neighbor node indices.
  final List<(int edgeIndex, int neighbor)> links = [];

  BrainNode({
    required this.index,
    required this.x,
    required this.y,
    required this.z,
    required this.region,
    this.nx = 0,
    this.ny = 1,
    this.nz = 0,
    this.crest = 0.5,
  });
}

/// One synaptic filament connecting [a] and [b].
class BrainEdge {
  final int a;
  final int b;
  final double length;
  final double baseAlpha;
  final bool isFolia;
  final bool curved;
  final double mx;
  final double my;
  final double mz;

  const BrainEdge({
    required this.a,
    required this.b,
    required this.length,
    required this.baseAlpha,
    this.isFolia = false,
    this.curved = false,
    this.mx = 0,
    this.my = 0,
    this.mz = 0,
  });
}

BrainSimulation _buildSimulation(int seed) => BrainSimulation(seed: seed);

/// Traveling white action-potential pulse moving along [edgeIndex].
class SynapticPulse {
  final int edgeIndex;
  final bool forward;
  final int hop;
  final double speed;
  final double intensity;
  double progress;

  SynapticPulse({
    required this.edgeIndex,
    required this.forward,
    required this.hop,
    required this.speed,
    required this.intensity,
    this.progress = 0,
  });
}

/// High-density 3D anatomical connectome mesh + neural firing simulator.
///
/// Generates ~1,800 gyri-sculpted cortical & subcortical neurons connected by
/// ~5,000 multi-scale gossamer filaments, curved white-matter fiber tracts, and
/// finite-difference folded surface normals for rich sculptural texture.
class BrainSimulation {
  final List<BrainNode> nodes;
  final List<BrainEdge> edges;

  final List<double> charge;
  final List<double> halo;
  final List<double> refractory;
  final List<double> edgeGlow;
  final List<SynapticPulse> pulses = [];

  final math.Random _rng;
  double _spontaneousTimer = 0;
  double _clusterPhase = 0;

  double clusterX = -0.34;
  double clusterY = 0.24;
  double clusterZ = 0.34;

  BrainSimulation._(this.nodes, this.edges, this._rng)
      : charge = List<double>.filled(nodes.length, 0),
        halo = List<double>.filled(nodes.length, 0),
        refractory = List<double>.filled(nodes.length, 0),
        edgeGlow = List<double>.filled(edges.length, 0);

  /// A new simulation, wired on a background isolate where there is one.
  static Future<BrainSimulation> load({int seed = 104729}) {
    if (kIsWeb || PlatformUtils.inFlutterTest) return SynchronousFuture(BrainSimulation(seed: seed));
    return compute(_buildSimulation, seed);
  }

  factory BrainSimulation({int seed = 104729}) {
    final rng = math.Random(seed);
    final nodes = <BrainNode>[];
    final edges = <BrainEdge>[];
    final edgeSet = <int>{};

    void addEdge(
      int a,
      int b, {
      double baseAlpha = 0.09,
      bool isFolia = false,
      bool curved = false,
      double pullIn = 0.34,
    }) {
      if (a == b) return;
      final lo = math.min(a, b);
      final hi = math.max(a, b);
      final key = (lo << 15) | hi;
      if (!edgeSet.add(key)) return;
      final na = nodes[lo];
      final nb = nodes[hi];
      final dx = na.x - nb.x;
      final dy = na.y - nb.y;
      final dz = na.z - nb.z;
      final len = math.sqrt(dx * dx + dy * dy + dz * dz);

      var mx = (na.x + nb.x) * 0.5;
      var my = (na.y + nb.y) * 0.5;
      var mz = (na.z + nb.z) * 0.5;
      if (curved) {
        mx = mx * (1.0 - pullIn) + (-0.05) * pullIn;
        my = my * (1.0 - pullIn) + 0.04 * pullIn;
        mz = mz * (1.0 - pullIn);
      }

      final idx = edges.length;
      edges.add(BrainEdge(
        a: lo,
        b: hi,
        length: len,
        baseAlpha: baseAlpha,
        isFolia: isFolia,
        curved: curved,
        mx: mx,
        my: my,
        mz: mz,
      ));
      na.links.add((idx, hi));
      nb.links.add((idx, lo));
    }

    // 1) ~1,450 fine cortical neurons concentrated on folded gyral crests.
    const candidatesPerHemi = 980;
    const goldenAngle = 2.399963229728653;
    for (final side in const [-1.0, 1.0]) {
      for (var i = 0; i < candidatesPerHemi; i++) {
        final u = ((i + 0.5) / candidatesPerHemi) * 2.0 - 1.0;
        final r = math.sqrt(math.max(0.0, 1.0 - u * u));
        final theta = i * goldenAngle + (side > 0 ? 0.41 : 0.0) + (rng.nextDouble() - 0.5) * 0.16;
        final p = BrainAnatomy.cortex(math.cos(theta) * r, u, math.sin(theta) * r, side);
        // Mostly on the folds, a few down in the grooves.
        if (p.gyrus < 0.24 && rng.nextDouble() < 0.72) continue;
        // Lifted a hair off the surface so the solid brain never hides them.
        nodes.add(BrainNode(
          index: nodes.length,
          x: p.x + p.nx * 0.006,
          y: p.y + p.ny * 0.006,
          z: p.z + p.nz * 0.006,
          nx: p.nx,
          ny: p.ny,
          nz: p.nz,
          region: BrainRegion.cortex,
          crest: p.gyrus,
        ));
      }
    }

    // 2) Interior white-matter projection hubs (~140 deep nodes for rich internal volume).
    final cortexEnd = nodes.length;
    for (var i = 0; i < 140; i++) {
      final side = i.isEven ? 1.0 : -1.0;
      final u = ((i + 0.5) / 140.0) * 2.0 - 1.0;
      final r = math.sqrt(math.max(0.0, 1.0 - u * u));
      final theta = i * goldenAngle;
      final p = BrainAnatomy.cortex(math.cos(theta) * r, u, math.sin(theta) * r, side);
      final s = 0.35 + rng.nextDouble() * 0.45;
      nodes.add(BrainNode(
        index: nodes.length,
        x: p.x * s - 0.02,
        y: (p.y - 0.04) * s + 0.04,
        z: p.z * s,
        nx: p.nx,
        ny: p.ny,
        nz: p.nz,
        region: BrainRegion.deepHub,
        crest: 0.42,
      ));
    }
    final brainEnd = nodes.length;

    // 3) Cerebellum: rows of neurons along its folia, under the occipital lobe.
    const cereRibs = 14;
    const cerePtsPerRib = 14;
    final cereAnchors = <int>[];
    for (final side in const [-1.0, 1.0]) {
      final ribRows = <List<int>>[];
      for (var b = 0; b < cereRibs; b++) {
        final v = 0.18 + 0.66 * b / (cereRibs - 1);
        final row = <int>[];
        for (var j = 0; j < cerePtsPerRib; j++) {
          // Round the outer side, front to back.
          final u = 0.04 + 0.42 * j / (cerePtsPerRib - 1);
          final p = BrainAnatomy.cerebellum(u, v, side);
          final idx = nodes.length;
          nodes.add(BrainNode(
            index: idx,
            x: p.x + p.nx * 0.006,
            y: p.y + p.ny * 0.006,
            z: p.z + p.nz * 0.006,
            nx: p.nx,
            ny: p.ny,
            nz: p.nz,
            region: BrainRegion.cerebellum,
            crest: 0.35 + 0.45 * p.gyrus,
          ));
          row.add(idx);
          if (b == 0 && j % 3 == 0) cereAnchors.add(idx);
        }
        ribRows.add(row);
      }
      for (var b = 0; b < cereRibs; b++) {
        for (var j = 0; j < cerePtsPerRib - 1; j++) {
          addEdge(ribRows[b][j], ribRows[b][j + 1], baseAlpha: 0.28, isFolia: true);
        }
      }
    }

    // 4) Brainstem: fibres running down its sides.
    const fiberCount = 9;
    const stepsPerFiber = 6;
    final stemTopNodes = <int>[];
    for (var f = 0; f < fiberCount; f++) {
      var prev = -1;
      for (var st = 0; st < stepsPerFiber; st++) {
        final t = st / (stepsPerFiber - 1);
        final p = BrainAnatomy.brainstem(f / fiberCount, 0.04 + t * 0.9);
        final idx = nodes.length;
        nodes.add(BrainNode(
          index: idx,
          x: p.x + p.nx * 0.005,
          y: p.y,
          z: p.z + p.nz * 0.005,
          nx: p.nx,
          ny: p.ny,
          nz: p.nz,
          region: BrainRegion.brainstem,
          crest: 0.4 - t * 0.2,
        ));
        if (st == 0) stemTopNodes.add(idx);
        if (prev >= 0) addEdge(prev, idx, baseAlpha: 0.24 * (1.0 - t * 0.28), isFolia: true);
        prev = idx;
      }
    }

    // 5) Fast 3D spatial hash bucketing to weave ~5,000 fine cortical web filaments.
    const cellSize = 0.24;
    final grid = <int, List<int>>{};
    int cellKey(int ix, int iy, int iz) => ((ix + 16) << 12) | ((iy + 16) << 6) | (iz + 16);
    for (var i = 0; i < cortexEnd; i++) {
      final n = nodes[i];
      final key = cellKey(
        (n.x / cellSize).floor(),
        (n.y / cellSize).floor(),
        (n.z / cellSize).floor(),
      );
      (grid[key] ??= []).add(i);
    }

    for (var i = 0; i < cortexEnd; i++) {
      final ni = nodes[i];
      final cx = (ni.x / cellSize).floor();
      final cy = (ni.y / cellSize).floor();
      final cz = (ni.z / cellSize).floor();
      final cand = <(double d, int j)>[];
      for (var ox = -1; ox <= 1; ox++) {
        for (var oy = -1; oy <= 1; oy++) {
          for (var oz = -1; oz <= 1; oz++) {
            final bucket = grid[cellKey(cx + ox, cy + oy, cz + oz)];
            if (bucket == null) continue;
            for (final j in bucket) {
              if (i == j) continue;
              final nj = nodes[j];
              if (ni.z * nj.z < -0.005) continue;
              final dx = ni.x - nj.x;
              final dy = ni.y - nj.y;
              final dz = ni.z - nj.z;
              final d2 = dx * dx + dy * dy + dz * dz;
              if (d2 < 0.052 && d2 > 0.0002) cand.add((math.sqrt(d2), j));
            }
          }
        }
      }
      cand.sort((a, b) => a.$1.compareTo(b.$1));
      // Multi-scale fibrous texture: tight web along gyri crests, sparser across sulci.
      final maxLinks = (ni.crest > 0.55) ? 7 : 4;
      for (var k = 0; k < math.min(maxLinks, cand.length); k++) {
        final (d, j) = cand[k];
        final ridgeBoost = (ni.crest + nodes[j].crest) * 0.5;
        final alpha = 0.032 + ridgeBoost * 0.082 * (1.0 - d / 0.24).clamp(0.0, 1.0);
        addEdge(i, j, baseAlpha: alpha);
      }
    }

    // 6) Connect deep white-matter hubs & sweeping internal projection fasciculi.
    for (var i = cortexEnd; i < brainEnd; i++) {
      final ni = nodes[i];
      final cand = <(double d, int j)>[];
      for (var j = 0; j < brainEnd; j++) {
        if (i == j) continue;
        final nj = nodes[j];
        final dx = ni.x - nj.x;
        final dy = ni.y - nj.y;
        final dz = ni.z - nj.z;
        final d2 = dx * dx + dy * dy + dz * dz;
        if (d2 < 0.13) cand.add((math.sqrt(d2), j));
      }
      cand.sort((a, b) => a.$1.compareTo(b.$1));
      for (var k = 0; k < math.min(5, cand.length); k++) {
        addEdge(i, cand[k].$2, baseAlpha: 0.042, curved: true, pullIn: 0.26);
      }
    }

    for (var i = 0; i < cortexEnd; i += 9) {
      final ni = nodes[i];
      if (ni.crest < 0.44) continue;
      var bestJ = -1;
      var bestScore = double.infinity;
      for (var j = 0; j < cortexEnd; j += 5) {
        if (i == j) continue;
        final nj = nodes[j];
        final dx = ni.x - nj.x;
        final dy = ni.y - nj.y;
        final dz = ni.z - nj.z;
        final d = math.sqrt(dx * dx + dy * dy + dz * dz);
        if (d > 0.34 && d < 0.76) {
          final score = (d - 0.52).abs() + rng.nextDouble() * 0.08;
          if (score < bestScore) {
            bestScore = score;
            bestJ = j;
          }
        }
      }
      if (bestJ >= 0) {
        addEdge(i, bestJ, baseAlpha: 0.036, curved: true, pullIn: 0.44);
      }
    }

    for (final cIdx in cereAnchors) {
      final nc = nodes[cIdx];
      var best = -1;
      var bestD = 0.22;
      for (var j = 0; j < brainEnd; j++) {
        final nj = nodes[j];
        final d = math.sqrt(math.pow(nc.x - nj.x, 2) + math.pow(nc.y - nj.y, 2) + math.pow(nc.z - nj.z, 2));
        if (d < bestD) {
          bestD = d;
          best = j;
        }
      }
      if (best >= 0) addEdge(cIdx, best, baseAlpha: 0.075, isFolia: true);
    }
    for (final sIdx in stemTopNodes) {
      final ns = nodes[sIdx];
      var best = -1;
      var bestD = 0.24;
      for (var j = cortexEnd; j < brainEnd; j++) {
        final nj = nodes[j];
        final d = math.sqrt(math.pow(ns.x - nj.x, 2) + math.pow(ns.y - nj.y, 2) + math.pow(ns.z - nj.z, 2));
        if (d < bestD) {
          bestD = d;
          best = j;
        }
      }
      if (best >= 0) addEdge(sIdx, best, baseAlpha: 0.065, isFolia: true);
    }

    final sim = BrainSimulation._(nodes, edges, rng);
    sim.seedInitialActivity();
    return sim;
  }

  (double x, double y, double z) edgePoint(int edgeIndex, double t, bool forward) {
    final e = edges[edgeIndex];
    final na = nodes[forward ? e.a : e.b];
    final nb = nodes[forward ? e.b : e.a];
    if (!e.curved) {
      return (
        na.x + (nb.x - na.x) * t,
        na.y + (nb.y - na.y) * t,
        na.z + (nb.z - na.z) * t,
      );
    }
    final mt = 1.0 - t;
    return (
      mt * mt * na.x + 2 * mt * t * e.mx + t * t * nb.x,
      mt * mt * na.y + 2 * mt * t * e.my + t * t * nb.y,
      mt * mt * na.z + 2 * mt * t * e.mz + t * t * nb.z,
    );
  }

  void seedInitialActivity() {
    pulses.clear();
    for (var i = 0; i < nodes.length; i++) {
      charge[i] = 0;
      halo[i] = 0;
      refractory[i] = 0;
    }
    for (var i = 0; i < edges.length; i++) {
      edgeGlow[i] = 0;
    }
    final focusNodes = nodesNear(clusterX, clusterY, clusterZ, limit: 34);
    for (var i = 0; i < focusNodes.length; i++) {
      final idx = focusNodes[i];
      final strength = (1.0 - i * 0.022).clamp(0.32, 1.0);
      charge[idx] = strength;
      halo[idx] = strength;
      _emitPulses(idx, count: i < 10 ? 3 : 2, intensity: strength, preAdvance: true);
    }
    for (final idx in nodesNear(0.50, 0.15, 0.28, limit: 12)) {
      charge[idx] = 0.62;
      halo[idx] = 0.72;
      _emitPulses(idx, count: 2, intensity: 0.62, preAdvance: true);
    }
    for (final idx in nodesNear(-0.04, -0.04, -0.44, limit: 8)) {
      charge[idx] = 0.48;
      halo[idx] = 0.56;
    }
  }

  List<int> nodesNear(double tx, double ty, double tz, {int limit = 4}) {
    final scored = <(double d2, int idx)>[];
    for (final n in nodes) {
      final dx = n.x - tx;
      final dy = n.y - ty;
      final dz = n.z - tz;
      scored.add((dx * dx + dy * dy + dz * dz, n.index));
    }
    scored.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (var i = 0; i < math.min(limit, scored.length); i++) scored[i].$2];
  }

  void triggerNeuron(int nodeIndex, {double strength = 1.0}) {
    if (nodeIndex < 0 || nodeIndex >= nodes.length) return;
    charge[nodeIndex] = math.max(charge[nodeIndex], strength);
    halo[nodeIndex] = math.max(halo[nodeIndex], strength);
    refractory[nodeIndex] = 0.35;
    _emitPulses(nodeIndex, count: 4, intensity: strength);
  }

  void step(double dt, {double activity = 0.55}) {
    final clampedDt = dt.clamp(0.0, 0.05);
    final pace = 0.6 + activity * 1.1;

    _clusterPhase += clampedDt * (0.20 + activity * 0.24);
    clusterX = -0.30 + 0.50 * math.sin(_clusterPhase * 0.7);
    clusterY = 0.22 + 0.16 * math.cos(_clusterPhase * 1.1);
    clusterZ = 0.34 * math.cos(_clusterPhase * 0.5);

    final cDecay = math.exp(-clampedDt * 2.4);
    final hDecay = math.exp(-clampedDt * 1.1);
    final eDecay = math.exp(-clampedDt * 2.6);
    for (var i = 0; i < nodes.length; i++) {
      charge[i] *= cDecay;
      halo[i] *= hDecay;
      if (refractory[i] > 0) {
        refractory[i] = math.max(0.0, refractory[i] - clampedDt);
      }
    }
    for (var i = 0; i < edges.length; i++) {
      edgeGlow[i] *= eDecay;
    }

    for (var i = pulses.length - 1; i >= 0; i--) {
      final p = pulses[i];
      p.progress += clampedDt * p.speed * pace;
      edgeGlow[p.edgeIndex] = math.max(edgeGlow[p.edgeIndex], p.intensity * 0.85);
      if (p.progress >= 1.0) {
        final e = edges[p.edgeIndex];
        final target = p.forward ? e.b : e.a;
        pulses.removeAt(i);
        _onPulseArrive(target, p.hop, p.intensity);
      }
    }

    _spontaneousTimer -= clampedDt * pace;
    if (_spontaneousTimer <= 0) {
      _spontaneousTimer = 0.08 + _rng.nextDouble() * 0.12;
      if (_rng.nextDouble() < 0.72) {
        final near = nodesNear(clusterX, clusterY, clusterZ, limit: 24);
        final pick = near[_rng.nextInt(near.length)];
        if (refractory[pick] <= 0) {
          triggerNeuron(pick, strength: 0.78 + _rng.nextDouble() * 0.22);
        }
      } else {
        final pick = _rng.nextInt(nodes.length);
        if (refractory[pick] <= 0 && nodes[pick].region != BrainRegion.brainstem) {
          triggerNeuron(pick, strength: 0.58 + _rng.nextDouble() * 0.4);
        }
      }
    }
  }

  void _onPulseArrive(int target, int hop, double intensity) {
    final nextCharge = (intensity * 0.85).clamp(0.0, 1.0);
    charge[target] = math.max(charge[target], nextCharge);
    halo[target] = math.max(halo[target], nextCharge * 0.96);
    if (hop < 2 && refractory[target] <= 0 && pulses.length < 220 && _rng.nextDouble() < 0.64) {
      refractory[target] = 0.42 + _rng.nextDouble() * 0.40;
      _emitPulses(target, count: 2, intensity: nextCharge, hop: hop + 1);
    }
  }

  void _emitPulses(
    int nodeIndex, {
    required int count,
    required double intensity,
    int hop = 0,
    bool preAdvance = false,
  }) {
    final links = nodes[nodeIndex].links;
    if (links.isEmpty) return;
    final startOffset = _rng.nextInt(links.length);
    final emit = math.min(count, links.length);
    for (var k = 0; k < emit; k++) {
      if (pulses.length >= 230) break;
      final (edgeIdx, _) = links[(startOffset + k) % links.length];
      final e = edges[edgeIdx];
      final forward = e.a == nodeIndex;
      edgeGlow[edgeIdx] = math.max(edgeGlow[edgeIdx], intensity * 0.75);
      pulses.add(SynapticPulse(
        edgeIndex: edgeIdx,
        forward: forward,
        hop: hop,
        speed: (1.6 + _rng.nextDouble() * 1.1) / math.max(0.14, e.length * 2.4),
        intensity: intensity,
        progress: preAdvance ? _rng.nextDouble() * 0.75 : 0.0,
      ));
    }
  }
}
