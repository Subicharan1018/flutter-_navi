import 'package:flutter/material.dart';

import '../core/theme.dart';

/// One word in a row of choices on artwork: a solid white capsule when it is
/// the current one.
class VisualChoice extends StatelessWidget {
  final String label;
  final double height;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;
  const VisualChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.height = 44,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final style = ThemeTokens.of(context).subheadline;
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        child: CupertinoClickable(
          onTap: onTap,
          autofocus: autofocus,
          focusRadius: Radii.capsule,
          semanticLabel: label,
          child: SizedBox(
            height: height,
            child: Center(
              widthFactor: 1,
              child: Container(
                height: height - 10,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: ShapeDecoration(
                  color: selected ? Colors.white : const Color(0x00FFFFFF),
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  label,
                  style: style.copyWith(
                    fontWeight: FontWeight.w600,
                    color: selected ? AppThemeTokens.onArtworkInk : Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
