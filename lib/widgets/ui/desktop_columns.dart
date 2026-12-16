import 'package:flutter/widgets.dart';

import '../../utils/platform_utils.dart';
import 'sliver_width_builder.dart';

/// A page's sections side by side on a wide desktop window, so the right half
/// of the window is not left empty; one column everywhere else (phone, TV, a
/// narrow window), with [side] after [main].
///
/// Both halves stay slivers, so a long list in either one is still built
/// lazily. When either half is empty there is nothing to put beside it, and
/// the page stays one column.
class DesktopColumns extends StatelessWidget {
  const DesktopColumns({super.key, required this.main, required this.side, this.from = kDesktopColumnsFrom, this.sideWidth});

  /// The first column: what the page is mostly for.
  final List<Widget> main;

  /// The second column on a wide window; after [main] otherwise.
  final List<Widget> side;

  /// Narrowest page width (logical pixels) that gets two columns.
  final double from;

  /// The side column's width for a page [width] wide. Null: two equal columns.
  final double Function(double width)? sideWidth;

  @override
  Widget build(BuildContext context) {
    final stacked = SliverMainAxisGroup(slivers: [...main, ...side]);
    if (main.isEmpty || side.isEmpty || !PlatformUtils.isDesktop || PlatformUtils.isTv) return stacked;
    return SliverWidthBuilder(builder: (context, width) {
      if (width < from) return stacked;
      final narrow = sideWidth?.call(width);
      final right = SliverMainAxisGroup(slivers: side);
      return SliverCrossAxisGroup(
        slivers: [
          SliverCrossAxisExpanded(flex: 1, sliver: SliverMainAxisGroup(slivers: main)),
          if (narrow == null)
            SliverCrossAxisExpanded(flex: 1, sliver: right)
          else
            SliverConstrainedCrossAxis(maxExtent: narrow, sliver: right),
        ],
      );
    });
  }
}

/// Where a desktop page splits into two columns: below this a column of
/// cards still reads well at full width, above it half the window is empty.
const double kDesktopColumnsFrom = 1000;
