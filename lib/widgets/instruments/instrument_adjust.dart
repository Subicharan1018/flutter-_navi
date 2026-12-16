import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../utils/platform_utils.dart';

/// The keyboard and screen-reader frame around an adjustable instrument.
///
/// * Arrow keys step by [step]; Shift+arrows step ten times as far.
/// * Home and End jump to [min] and [max].
/// * A screen reader hears [label] and the value in words ([valueText]), and can
///   step it up or down like a slider.
/// * While keys (not the mouse) drive the focus, a 2 px white ring sits 2 px
///   outside the instrument (DESIGN.md).
/// * The target is never smaller than 32 × 32 on desktop, or 48 × 48 on a
///   touch screen.
/// * On Android TV only left and right adjust: up and down are left to the
///   D-pad, so focus moves on instead of getting stuck on an instrument.
class InstrumentAdjust extends StatefulWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final double step;
  final String Function(double value) valueText;
  final ValueChanged<double> onChanged;
  final Widget child;
  final double radius;
  final FocusNode? focusNode;

  const InstrumentAdjust({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.valueText,
    required this.onChanged,
    required this.child,
    this.radius = Radii.cover,
    this.focusNode,
  });

  @override
  State<InstrumentAdjust> createState() => _InstrumentAdjustState();
}

class _InstrumentAdjustState extends State<InstrumentAdjust> {
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_modeChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_modeChanged);
    super.dispose();
  }

  void _modeChanged(FocusHighlightMode _) {
    if (mounted && _focused) setState(() {});
  }

  double _clamp(double v) => v.clamp(widget.min, widget.max).toDouble();

  /// Snaps to the step grid so repeated presses never drift.
  double _snap(double v) {
    final n = ((v - widget.min) / widget.step).round();
    // Round away float noise (0.5 + 11 × 0.05 is 1.0500000000000003).
    return _clamp(double.parse((widget.min + n * widget.step).toStringAsFixed(6)));
  }

  void _set(double v) {
    final next = _snap(v);
    if (next != widget.value) widget.onChanged(next);
  }

  /// A step never moves the wrong way: a value shown below [min] (a running
  /// timer under its settable minimum) does not jump up on "decrease".
  void _step(double delta) {
    final next = _snap(widget.value + delta);
    if ((delta < 0 && next > widget.value) || (delta > 0 && next < widget.value)) return;
    _set(next);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    final big = HardwareKeyboard.instance.isShiftPressed ? 10 : 1;
    final vertical = !PlatformUtils.isTv;
    if (k == LogicalKeyboardKey.arrowRight || (vertical && k == LogicalKeyboardKey.arrowUp)) {
      _step(widget.step * big);
    } else if (k == LogicalKeyboardKey.arrowLeft || (vertical && k == LogicalKeyboardKey.arrowDown)) {
      _step(-widget.step * big);
    } else if (k == LogicalKeyboardKey.home) {
      _set(widget.min);
    } else if (k == LogicalKeyboardKey.end) {
      _set(widget.max);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final up = _snap(widget.value + widget.step);
    final rawDown = _snap(widget.value - widget.step);
    final down = rawDown > widget.value ? widget.value : rawDown;
    final show = _focused && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    const gap = 2.0;
    return Semantics(
      container: true,
      slider: true,
      label: widget.label,
      value: widget.valueText(widget.value),
      increasedValue: widget.valueText(up),
      decreasedValue: widget.valueText(down),
      onIncrease: up <= widget.value ? null : () => _set(up),
      onDecrease: down >= widget.value ? null : () => _set(down),
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (f) => setState(() => _focused = f),
        onKeyEvent: _onKey,
        child: ConstrainedBox(
          constraints: PlatformUtils.isDesktop
              ? const BoxConstraints(minWidth: 32, minHeight: 32)
              : const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.passthrough,
            alignment: Alignment.center,
            children: [
              ExcludeSemantics(child: widget.child),
              if (show)
                Positioned(
                  left: -gap,
                  top: -gap,
                  right: -gap,
                  bottom: -gap,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: const ValueKey('instrument-focus-ring'),
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(widget.radius + gap),
                        border: Border.all(color: t.accent, width: 2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
