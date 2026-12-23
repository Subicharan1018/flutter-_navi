import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../core/theme.dart';
import 'instrument_canvas.dart';

/// The clip as it is being recorded: one loudness per slot, written clockwise
/// as the listening clock runs. Owned by the sheet so the shape survives the
/// switch from listening to identifying.
class SoundTraceRecording {
  SoundTraceRecording({this.slots = 132}) : samples = Float32List(slots);

  final int slots;
  final Float32List samples;
  int _written = 0;

  /// Slots filled so far.
  int get written => _written;

  /// How much of the clip is recorded, 0..1.
  double get progress => _written / slots;

  /// Fills every slot the clock has passed ([progress] 0..1) with [level].
  void record(double progress, double level) {
    final target = (progress.clamp(0.0, 1.0) * slots).floor();
    if (target <= _written) return;
    for (var i = _written; i < target; i++) {
      samples[i] = level;
    }
    _written = target;
  }

  /// Mean loudness over the last [fraction] of a full clip that was written.
  double recentAverage(double fraction) {
    if (_written == 0) return 0;
    final n = math.min(_written, math.max(1, (fraction * slots).round()));
    var sum = 0.0;
    for (var i = _written - n; i < _written; i++) {
      sum += samples[i];
    }
    return sum / n;
  }

  void reset() {
    samples.fillRange(0, slots, 0);
    _written = 0;
  }
}

/// Song recognition's listening instrument: the room's loudness, written
/// around the mic disc as it is recorded. One full turn is the whole clip, so
/// the shape is both what was heard and how much is left. While the server
/// works, a slow light reads the closed shape.
class SoundTrace extends StatefulWidget {
  final SoundTraceRecording recording;

  /// Live loudness 0..1 from the microphone. Null or silent streams draw a
  /// flat line, never an invented wave.
  final Stream<double>? levels;
  final Duration listenFor;
  final bool identifying;
  final double size;
  final Widget? center;

  /// Called when the room turns very quiet for a few seconds, and back.
  final ValueChanged<bool>? onQuietChanged;

  const SoundTrace({
    super.key,
    required this.recording,
    this.levels,
    this.listenFor = const Duration(seconds: 11),
    this.identifying = false,
    this.size = 184,
    this.center,
    this.onQuietChanged,
  });

  @override
  State<SoundTrace> createState() => _SoundTraceState();
}

enum _Heard { nothing, music, quiet }

class _SoundTraceState extends State<SoundTrace>
    with SingleTickerProviderStateMixin {
  static const double _quietLevel = 0.08;
  static const Duration _quietAfter = Duration(seconds: 3);

  late final InstrumentTicker _clock = InstrumentTicker(
    vsync: this,
    awakeFor: null,
    onTick: _onFrame,
  );
  final _SoundTraceFrame _frame = _SoundTraceFrame();

  /// Seconds of listening so far, counted from the instrument's own clock.
  double _listened = 0;
  StreamSubscription<double>? _sub;
  Timer? _stillTimer;
  Duration? _lastStamp;

  double _target = 0;
  bool _gotLevel = false;
  _Heard _heard = _Heard.nothing;
  bool _quiet = false;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.syncDependencies(context, enabled: physicalInstruments);
    _syncStillTimer();
  }

  @override
  void didUpdateWidget(SoundTrace old) {
    super.didUpdateWidget(old);
    if (old.levels != widget.levels) _listen();
    if (old.identifying != widget.identifying) {
      if (widget.identifying) {
        _setQuiet(false);
      } else {
        _listened = 0;
      }
    }
  }

  void _listen() {
    _sub?.cancel();
    _sub = widget.levels?.listen((v) {
      _target = v.clamp(0.0, 1.0);
      _gotLevel = true;
    }, onError: (Object _) {});
  }

  /// Under reduced motion the ticker sleeps; the trace still records, four
  /// times a second, so what is shown stays true.
  void _syncStillTimer() {
    if (_clock.reduced && physicalInstruments) {
      _stillTimer ??= Timer.periodic(const Duration(milliseconds: 250), (_) {
        _step(0.25);
        _frame.bump();
      });
    } else {
      _stillTimer?.cancel();
      _stillTimer = null;
    }
  }

  /// The ticker's dt is capped for smooth motion; the clip's clock uses the
  /// real frame time, so a dropped frame never makes the trace fall behind
  /// the microphone.
  void _onFrame(double dt) {
    final stamp = SchedulerBinding.instance.currentFrameTimeStamp;
    final last = _lastStamp;
    _lastStamp = stamp;
    final real = last == null ? dt : (stamp - last).inMicroseconds / 1e6;
    _step(dt, listened: real.clamp(0.0, 1.0));
  }

  void _step(double dt, {double? listened}) {
    // Fast attack, slower release: a beat shows at once and decays calmly.
    final rate = _target > _frame.level ? 18.0 : 5.0;
    _frame.level += (_target - _frame.level) * math.min(1.0, dt * rate);
    _frame.time += dt;
    if (widget.identifying) return;

    _listened += listened ?? dt;
    final listenS = math.max(0.001, widget.listenFor.inMilliseconds / 1000);
    final progress = _listened / listenS;
    widget.recording.record(progress, _gotLevel ? _frame.level : 0);
    _frame.headProgress = progress.clamp(0.0, 1.0);

    if (_gotLevel) {
      final heard = _frame.level >= _quietLevel ? _Heard.music : _Heard.quiet;
      if (heard != _heard && mounted) setState(() => _heard = heard);
      final quietS = _quietAfter.inMilliseconds / 1000;
      if (_listened >= quietS) {
        final window = quietS / listenS;
        _setQuiet(widget.recording.recentAverage(window) < _quietLevel);
      }
    }
  }

  void _setQuiet(bool quiet) {
    if (quiet == _quiet) return;
    _quiet = quiet;
    widget.onQuietChanged?.call(quiet);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _stillTimer?.cancel();
    _clock.dispose();
    _frame.dispose();
    super.dispose();
  }

  String get _value {
    if (widget.identifying) return 'Identifying the recording';
    return switch (_heard) {
      _Heard.nothing => 'Listening',
      _Heard.music => 'Listening, hearing music',
      _Heard.quiet => 'Listening, very quiet',
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!physicalInstruments) return const SizedBox.shrink();
    final t = ThemeTokens.of(context);
    return instrumentSemantics(
      label: 'Song recognition',
      value: _value,
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(
            painter: _SoundTracePainter(
              repaint: Listenable.merge([_clock, _frame]),
              frame: _frame,
              recording: widget.recording,
              identifying: widget.identifying,
              still: _clock.reduced,
              ink: t.accent,
            ),
            child: Center(child: widget.center),
          ),
        ),
      ),
    );
  }
}

/// What changes every frame, read by the painter.
class _SoundTraceFrame extends ChangeNotifier {
  double level = 0;
  double time = 0;
  double headProgress = 0;

  void bump() => notifyListeners();
}

class _SoundTracePainter extends CustomPainter {
  final _SoundTraceFrame frame;
  final SoundTraceRecording recording;
  final bool identifying;
  final bool still;
  final Color ink;

  _SoundTracePainter({
    required Listenable repaint,
    required this.frame,
    required this.recording,
    required this.identifying,
    required this.still,
    required this.ink,
  }) : super(repaint: repaint);

  static const double _discR = 42;

  final Path _fill = Path();
  final Path _edge = Path();
  final Paint _fillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _edgePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;
  final Paint _dotPaint = Paint()..style = PaintingStyle.fill;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final half = size.shortestSide / 2;
    // The trace grows straight off the disc's edge: one shape, no gap ring.
    final baseR = _discR + 1;
    final span = math.max(8.0, half - 7 - baseR);
    final level = frame.level;
    final slots = recording.slots;
    final n = recording.written;
    final s = recording.samples;
    final full = n >= slots;

    double radiusAt(double v) =>
        baseR + 4 + span * math.pow(v.clamp(0.0, 1.0), 0.8);
    double angleAt(double i) => -math.pi / 2 + i / slots * math.pi * 2;
    // Light smoothing between neighbours so the edge reads as one line.
    double smoothed(int i) {
      final a = s[math.max(0, i - 1)];
      final b = s[i];
      final cNext = s[full ? (i + 1) % slots : math.min(n - 1, i + 1)];
      return a * 0.25 + b * 0.5 + cNext * 0.25;
    }

    _fill.reset();
    _edge.reset();
    if (n > 0) {
      for (var i = 0; i < n; i++) {
        final a = angleAt(i.toDouble());
        final r = radiusAt(smoothed(i));
        final p = Offset(c.dx + math.cos(a) * r, c.dy + math.sin(a) * r);
        if (i == 0) {
          _edge.moveTo(p.dx, p.dy);
        } else {
          _edge.lineTo(p.dx, p.dy);
        }
      }
      if (full) {
        _edge.close();
        _fill
          ..addPath(_edge, Offset.zero)
          ..addOval(Rect.fromCircle(center: c, radius: baseR))
          ..fillType = PathFillType.evenOdd;
      } else {
        // The pen: the live level at the clock's angle.
        final headA = angleAt(frame.headProgress * slots);
        final headR = radiusAt(level);
        _edge.lineTo(
          c.dx + math.cos(headA) * headR,
          c.dy + math.sin(headA) * headR,
        );
        _fill.addPath(_edge, Offset.zero);
        final startA = angleAt(0);
        _fill.lineTo(
          c.dx + math.cos(headA) * baseR,
          c.dy + math.sin(headA) * baseR,
        );
        _fill.arcTo(
          Rect.fromCircle(center: c, radius: baseR),
          headA,
          startA - headA,
          false,
        );
        _fill.close();
      }

      _fillPaint.color = ink.withValues(alpha: identifying ? 0.10 : 0.15);
      canvas.drawPath(_fill, _fillPaint);

      if (identifying && !still) {
        // A slow light going round reads the recording.
        final turn = frame.time * 2.4;
        _edgePaint
          ..color = ink
          ..shader = SweepGradient(
            colors: [
              ink.withValues(alpha: 0.22),
              ink.withValues(alpha: 0.22),
              ink,
              ink.withValues(alpha: 0.22),
            ],
            stops: const [0, 0.62, 0.9, 1],
            transform: GradientRotation(turn),
          ).createShader(Rect.fromCircle(center: c, radius: half));
      } else {
        _edgePaint
          ..shader = null
          ..color = ink.withValues(alpha: 0.92);
      }
      canvas.drawPath(_edge, _edgePaint);
    }

    if (!identifying && !full) {
      final headA = angleAt(frame.headProgress * slots);
      final headR = radiusAt(level);
      _dotPaint.color = ink;
      canvas.drawCircle(
        Offset(c.dx + math.cos(headA) * headR, c.dy + math.sin(headA) * headR),
        2.6,
        _dotPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_SoundTracePainter old) =>
      old.recording != recording ||
      old.identifying != identifying ||
      old.still != still ||
      old.ink != ink;
}
