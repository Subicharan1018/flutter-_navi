import 'package:flutter/widgets.dart';

import '../../../core/theme.dart';
import '../../../widgets/art/navi_icons.dart';

/// One quiet line that says the page shows only what is on this device, with
/// the download mark songs carry. Read as one sentence by a screen reader.
class OfflineLine extends StatelessWidget {
  final String text;
  const OfflineLine({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    return Semantics(
      container: true,
      label: text,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.gutter, 0, Space.gutter, Space.sm),
        child: Row(
          children: [
            NaviIcon(NaviGlyph.downloadCircle, size: 15, color: t.textMuted),
            const SizedBox(width: Space.xs),
            Expanded(child: Text(text, style: t.footnote.copyWith(color: t.textMuted))),
          ],
        ),
      ),
    );
  }
}
