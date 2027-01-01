import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../core/motion.dart';

export '../../core/physical_instruments.dart' show physicalInstruments;

/// Gives a canvas instrument one concise screen-reader description while
/// leaving any real controls in its child tree available to accessibility.
Widget instrumentSemantics({
  required String label,
  String? value,
  required Widget child,
}) =>
    Semantics(
      container: true,
      label: label,
      value: value,
      child: child,
    );

/// Shared ticker controller for monochrome instruments (`#FFFFFF` on `#000000`).
///
/// Unifies frame throttling, [MotionScope] reduced-motion respect,
/// [TickerMode] gating, [AppLifecycleState] background pause, 400 ms off-screen
/// viewport culling, and bounded wake windows so idle or off-screen instruments
/// allocate zero CPU/GPU frames and leave no dangling timers.
class InstrumentTicker extends ChangeNotifier with WidgetsBindingObserver {
  static const Duration _frame = Duration(milliseconds: 33);
  static const Duration _visibilityPoll = Duration(milliseconds: 400);

  // Interactive instruments keep their existing vsync. Long-running ASCII
  // scenes omit it so idle display refreshes do not schedule Flutter frames.
  Ticker? _ticker;
  Timer? _timer;
  int? _pendingFrame;
  final Duration? awakeFor;
  final void Function(double dt)? onTick;

  /// Keeps moving while the app is `inactive`: a desktop window that lost the
  /// focus is still in plain sight.
  final bool runWhenInactive;

  Timer? _visibilityTimer;
  BuildContext? _context;
  Duration _last = Duration.zero;
  double _elapsed = 0;
  double _awakeRemaining = 0;
  double _lastDt = 0;

  bool _disposed = false;
  bool _reduced = false;
  bool _tickerModeEnabled = true;
  bool _enabled = true;
  bool _holdAwake = false;
  bool _onScreen = true;
  bool _resumed = true;

  /// Requested timer cadence. A supplied vsync keeps its existing cadence.
  final int timerFps;

  InstrumentTicker({
    TickerProvider? vsync,
    this.awakeFor = const Duration(seconds: 5),
    this.onTick,
    this.timerFps = 30,
    this.runWhenInactive = false,
  }) : assert(timerFps > 0 && timerFps <= 60) {
    _ticker = vsync?.createTicker(_handleTick);
    WidgetsBinding.instance.addObserver(this);
    final life = WidgetsBinding.instance.lifecycleState;
    _resumed = life != AppLifecycleState.paused &&
        life != AppLifecycleState.hidden &&
        (life != AppLifecycleState.inactive || runWhenInactive);
    if (awakeFor != null) {
      _awakeRemaining = awakeFor!.inMilliseconds / 1000.0;
    }
  }

  /// Accumulated active animation time in seconds (read inside `CustomPainter`).
  double get elapsed => _elapsed;

  /// Latest frame delta in seconds.
  double get lastDt => _lastDt;

  /// Remaining finite wake duration in seconds (always `>= 0`).
  double get awakeRemaining => _awakeRemaining;

  /// Whether decorative motion is disabled.
  bool get reduced => _reduced;

  /// Whether the periodic clock is currently advancing frames.
  @visibleForTesting
  bool get isRunning => _ticker?.isActive ?? (_timer != null);

  bool get _hasAwakeBudget => awakeFor == null || _holdAwake || _awakeRemaining > 0;
  bool get _eligible => !_reduced && _tickerModeEnabled && _resumed && _enabled && _hasAwakeBudget;

  /// Call inside `State.didChangeDependencies` (and when enabled state changes)
  /// to subscribe to [MotionScope] / [TickerMode] and sync ticker + culling.
  void syncDependencies(BuildContext context, {bool enabled = true}) {
    _context = context;
    _reduced = !context.motionFull;
    _tickerModeEnabled = TickerMode.valuesOf(context).enabled;
    _enabled = enabled;
    if (awakeFor != null && !_reduced && _enabled && _awakeRemaining <= 0 && !_holdAwake) {
      // Fresh dependency activation gets the initial settle/wake budget only on wake().
    }
    _syncLifecycle();
  }

  /// Updates enabled state from `didUpdateWidget` without re-subscribing deps.
  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    _syncLifecycle();
  }

  /// Holds the awake timer suspended (e.g. while dragging) when [hold] is true.
  void setHoldAwake(bool hold) {
    if (_holdAwake == hold) return;
    _holdAwake = hold;
    if (hold) {
      wake();
    } else {
      _syncLifecycle();
    }
  }

  /// Restarts the finite wake window (or starts continuous ticking if eligible).
  void wake() {
    if (_disposed) return;
    if (awakeFor != null) {
      _awakeRemaining = awakeFor!.inMilliseconds / 1000.0;
    }
    _syncLifecycle();
  }

  /// Stops ticking early (e.g. when physics grains settle) and emits one final paint.
  void sleep() {
    _awakeRemaining = 0;
    _holdAwake = false;
    _stopTickerAndTimer();
    notifyListeners();
  }

  /// Forces an immediate repaint without waking the ticker.
  void bump() {
    if (!_disposed) notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed || (runWhenInactive && state == AppLifecycleState.inactive);
    _syncLifecycle();
  }

  void _syncLifecycle() {
    if (_disposed) return;
    if (_eligible) {
      _visibilityTimer ??= Timer.periodic(_visibilityPoll, (_) => _checkVisible());
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisible());
      if (_onScreen && !isRunning) {
        _last = Duration.zero;
        _startClock();
      }
    } else {
      _stopTickerAndTimer();
      notifyListeners();
    }
  }

  void _stopTickerAndTimer() {
    _visibilityTimer?.cancel();
    _visibilityTimer = null;
    _stopClock();
  }

  void _checkVisible() {
    if (_disposed) return;
    final ctx = _context;
    if (ctx == null || !ctx.mounted) return;
    final on = motionVisible(ctx);
    if (on == _onScreen && (_onScreen == isRunning || !_eligible)) return;
    _onScreen = on;
    if (_eligible && _onScreen) {
      if (!isRunning) {
        _last = Duration.zero;
        _startClock();
      }
    } else if (isRunning) {
      _stopClock();
    }
  }

  void _startClock() {
    if (_ticker != null) {
      _ticker!.start();
      return;
    }
    // The timer caps frame requests. Integrate at the actual display time
    // so a late frame samples the beat at the same instant as the painter.
    final scheduler = SchedulerBinding.instance;
    Duration? origin = scheduler.schedulerPhase == SchedulerPhase.idle ? null : scheduler.currentFrameTimeStamp;
    _timer = Timer.periodic(Duration(microseconds: 1000000 ~/ timerFps), (_) {
      _pendingFrame ??= scheduler.scheduleFrameCallback((stamp) {
        _pendingFrame = null;
        origin ??= stamp - _frame;
        _handleTick(stamp - origin!);
      });
    });
  }

  void _stopClock() {
    _ticker?.stop();
    _timer?.cancel();
    _timer = null;
    final frame = _pendingFrame;
    if (frame != null) SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
    _pendingFrame = null;
  }

  void _handleTick(Duration elapsed) {
    if (_disposed || elapsed <= _last || (_ticker != null && elapsed - _last < _frame)) return;
    // Allow a delayed 24 Hz frame to catch up without slowing the motion.
    final customRate = _ticker == null && timerFps != 30;
    final maxDelta = customRate && timerFps < 30 ? 2 / timerFps : 0.05;
    final dt = _last == Duration.zero
        ? (customRate ? 1 / timerFps : 0.033)
        : ((elapsed - _last).inMicroseconds / 1e6).clamp(0.008, maxDelta);
    _last = elapsed;
    _lastDt = dt;
    _elapsed += dt;
    if (awakeFor != null && !_holdAwake) {
      _awakeRemaining -= dt;
    }
    onTick?.call(dt);
    notifyListeners();
    if (!_hasAwakeBudget) {
      _stopTickerAndTimer();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _stopTickerAndTimer();
    _ticker?.dispose();
    _context = null;
    super.dispose();
  }
}

/// Shared zero-allocation monochrome rendering primitives for NaviVibe's
/// physical instruments (`#FFFFFF` ink on `#000000` ground).
///
/// Batches thousands of textured sand grains, dust particles, and interference
/// nodes into 4 opacity-bucketed `Float32List` buffers rendered with
/// `Canvas.drawRawPoints(PointMode.points, ...)` so 2,000-4,000+ grains cost
/// only 4 GPU draw calls per frame.
class PointBuckets {
  PointBuckets(this.maxPointsPerBucket)
      : _b0 = Float32List(maxPointsPerBucket * 2),
        _b1 = Float32List(maxPointsPerBucket * 2),
        _b2 = Float32List(maxPointsPerBucket * 2),
        _b3 = Float32List(maxPointsPerBucket * 2);

  final int maxPointsPerBucket;
  final Float32List _b0;
  final Float32List _b1;
  final Float32List _b2;
  final Float32List _b3;
  final Paint _paint = Paint()..strokeCap = StrokeCap.round;

  int _c0 = 0;
  int _c1 = 0;
  int _c2 = 0;
  int _c3 = 0;

  void clear() {
    _c0 = 0;
    _c1 = 0;
    _c2 = 0;
    _c3 = 0;
  }

  /// Adds a point at `(x, y)` into one of 4 intensity buckets (`0..1`).
  @pragma('vm:prefer-inline')
  void add(double x, double y, double intensity) {
    if (intensity <= 0.02) return;
    if (intensity < 0.25) {
      if (_c0 < maxPointsPerBucket) {
        final i = _c0++ * 2;
        _b0[i] = x;
        _b0[i + 1] = y;
      }
    } else if (intensity < 0.50) {
      if (_c1 < maxPointsPerBucket) {
        final i = _c1++ * 2;
        _b1[i] = x;
        _b1[i + 1] = y;
      }
    } else if (intensity < 0.78) {
      if (_c2 < maxPointsPerBucket) {
        final i = _c2++ * 2;
        _b2[i] = x;
        _b2[i + 1] = y;
      }
    } else {
      if (_c3 < maxPointsPerBucket) {
        final i = _c3++ * 2;
        _b3[i] = x;
        _b3[i + 1] = y;
      }
    }
  }

  void paint(
    Canvas canvas,
    Color ink, {
    double baseStroke = 1.25,
    double peakStroke = 1.85,
  }) {
    if (_c0 > 0) {
      _paint
        ..color = ink.withValues(alpha: 0.14)
        ..strokeWidth = baseStroke;
      canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_b0, 0, _c0 * 2), _paint);
    }
    if (_c1 > 0) {
      _paint
        ..color = ink.withValues(alpha: 0.30)
        ..strokeWidth = baseStroke * 1.08;
      canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_b1, 0, _c1 * 2), _paint);
    }
    if (_c2 > 0) {
      _paint
        ..color = ink.withValues(alpha: 0.56)
        ..strokeWidth = (baseStroke + peakStroke) * 0.5;
      canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_b2, 0, _c2 * 2), _paint);
    }
    if (_c3 > 0) {
      _paint
        ..color = ink.withValues(alpha: 0.90)
        ..strokeWidth = peakStroke;
      canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_b3, 0, _c3 * 2), _paint);
    }
  }
}

/// Fast deterministic integer hash in `0..1`.
@pragma('vm:prefer-inline')
double hash01(int seed) {
  var x = seed ^ 0x9E3779B9;
  x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0x7fffffff;
  x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0x7fffffff;
  x = x ^ (x >> 16);
  return x / 0x7fffffff;
}

/// Smooth 2D value noise in `-1..1` for organic acoustic/barometric texture.
double noise2d(double x, double y) {
  final ix = x.floor();
  final iy = y.floor();
  final fx = x - ix;
  final fy = y - iy;
  final ux = fx * fx * (3 - 2 * fx);
  final uy = fy * fy * (3 - 2 * fy);
  final a = hash01(ix * 73856093 ^ iy * 19349663);
  final b = hash01((ix + 1) * 73856093 ^ iy * 19349663);
  final c = hash01(ix * 73856093 ^ (iy + 1) * 19349663);
  final d = hash01((ix + 1) * 73856093 ^ (iy + 1) * 19349663);
  final v = a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy;
  return v * 2.0 - 1.0;
}

const int _maxEtchedGrains = 256;
final Float32List _etchedNorm = Float32List(_maxEtchedGrains * 2);
final Float32List _etchedScaled = Float32List(_maxEtchedGrains * 2);
final Paint _etchedPaint = Paint()
  ..strokeCap = StrokeCap.round
  ..strokeWidth = 1.0;
bool _etchedReady = false;
double _lastEtchedW = -1;
double _lastEtchedH = -1;
int _lastEtchedStep = -1;

/// Paints a subtle deterministic dark-plate micro-stipple vignette using cached
/// normalized coordinates and zero per-frame buffer or `Paint` allocations.
void paintEtchedPlate(
  Canvas canvas,
  Size size,
  Color ink, {
  int grainCount = 220,
}) {
  if (!_etchedReady) {
    for (var i = 0; i < _maxEtchedGrains; i++) {
      _etchedNorm[i * 2] = hash01(i * 13 + 7);
      _etchedNorm[i * 2 + 1] = hash01(i * 29 + 19);
    }
    _etchedReady = true;
  }
  final step = grainCount.clamp(1, _maxEtchedGrains);
  if (size.width != _lastEtchedW || size.height != _lastEtchedH || step != _lastEtchedStep) {
    final w = size.width;
    final h = size.height;
    for (var i = 0; i < step * 2; i += 2) {
      _etchedScaled[i] = _etchedNorm[i] * w;
      _etchedScaled[i + 1] = _etchedNorm[i + 1] * h;
    }
    _lastEtchedW = w;
    _lastEtchedH = h;
    _lastEtchedStep = step;
  }
  _etchedPaint.color = ink.withValues(alpha: 0.06);
  canvas.drawRawPoints(
    ui.PointMode.points,
    Float32List.sublistView(_etchedScaled, 0, step * 2),
    _etchedPaint,
  );
}

final Map<int, Float32List> _ringDirCache = <int, Float32List>{};

/// Returns cached interleaved `[cos(a0), sin(a0), ...]` unit vectors for `count`
/// evenly spaced ring segments starting at `startAngle` (quantized key).
Float32List unitRingDirs(int count, {double startAngle = 0}) {
  final key = count * 100003 ^ (startAngle * 1000).round();
  return _ringDirCache.putIfAbsent(key, () {
    final out = Float32List(count * 2);
    final step = (math.pi * 2) / count;
    for (var i = 0; i < count; i++) {
      final a = startAngle + i * step;
      out[i * 2] = math.cos(a);
      out[i * 2 + 1] = math.sin(a);
    }
    return out;
  });
}
