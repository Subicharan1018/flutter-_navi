import 'dart:math' as math;

import '../../core/layout/window_size.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import '../art/navi_icons.dart';
import '../shell/dock_glass.dart';
import 'navi_icon_button.dart';
import 'dock_ground.dart';

/// The frame of every top-level page: Apple's large title that collapses into
/// a compact bar as you scroll, iOS pull-to-refresh, and bottom clearance so
/// the last row isn't hidden under the mini player and tab bar.
class LargeTitlePage extends StatelessWidget {
  final String title;
  final List<Widget> slivers;
  final Widget? leading;
  final Widget? trailing;

  /// Pinned under the title, e.g. the Search field. Fixed [headerHeight].
  final Widget? header;
  final double headerHeight;

  /// Around [header]. A header that scrolls sideways (filter pills) pads
  /// itself, so it passes no horizontal padding and runs edge to edge.
  final EdgeInsets headerPadding;
  final Future<void> Function()? onRefresh;
  final ScrollController? controller;

  /// Desktop: false for a page whose name the rail and top bar already say (Home).
  final bool showTitleOnDesktop;

  /// Desktop: one quiet line under the title that counts what the page holds
  /// ("24 playlists"). Phone and TV never show it.
  final String? desktopCount;

  const LargeTitlePage({
    super.key,
    required this.title,
    required this.slivers,
    this.leading,
    this.trailing,
    this.header,
    this.headerHeight = 52,
    this.headerPadding = const EdgeInsets.symmetric(
      horizontal: Space.gutter,
      vertical: Space.xs,
    ),
    this.onRefresh,
    this.controller,
    this.showTitleOnDesktop = true,
    this.desktopCount,
  });

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    // One back control per platform: the phone draws it here; Windows has the
    // title bar's back (plus Alt+←, the mouse button); a TV has the remote's Back.
    final canPop =
        Navigator.of(context).canPop() &&
        ShellKind.ofContext(context) == ShellKind.phone;
    // A desktop window already has its own title bar: the page title is plain
    // large type in the content, not a second bar.
    final desktop = ShellKind.ofContext(context) == ShellKind.sidebar;
    // Windows has no pull-to-refresh: a Refresh button beside the page's tools, and F5.
    final refresh = onRefresh;
    final deskTrailing = desktop && refresh != null
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              NaviIconButton(glyph: NaviGlyph.repeat, tooltip: 'Refresh (F5)', box: 40, onTap: () => refresh()),
              if (trailing != null) ...[const SizedBox(width: Space.sm), trailing!],
            ],
          )
        : trailing;
    Widget page = DockGroundScope(
      color: null,
      child: Scaffold(
        // Desktop: the window's one ground shows through.
        backgroundColor: desktop ? Colors.transparent : t.bgBase,
        body: CustomScrollView(
          controller: controller,
          // Windows: build ~2 screens of rows ahead, so rows are already there
          // when a wheel glide reaches them instead of being built mid-scroll.
          // ignore: deprecated_member_use
          cacheExtent: desktop ? 900 : null,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            if (desktop)
              SliverToBoxAdapter(
                child: showTitleOnDesktop
                    ? _DesktopTitle(title: title, count: desktopCount, trailing: deskTrailing)
                    : const SizedBox(height: Space.lg),
              )
            else
              CupertinoSliverNavigationBar(
                largeTitle: Text(title),
                leading: leading,
                automaticallyImplyLeading: canPop,
                previousPageTitle: canPop ? 'Back' : null,
                trailing: trailing,
                // Opaque: no blur behind the collapsed bar.
                backgroundColor: t.bgBase,
                // No hairline while the large title shows; iOS adds one only
                // once content scrolls under the bar.
                border: null,
                // Tabs keep their own navigators; cross-route hero flights between
                // their bars would collide, so bars don't animate between routes.
                transitionBetweenRoutes: false,
              ),
            if (header != null)
              SliverPersistentHeader(
                pinned: true,
                delegate: _PinnedHeader(
                  height: headerHeight,
                  color: t.bgBase,
                  child: header!,
                  padding: headerPadding,
                ),
              ),
            if (onRefresh != null && !desktop)
              CupertinoSliverRefreshControl(onRefresh: onRefresh),
            ...slivers,
            SliverToBoxAdapter(
              child: SizedBox(
                // Always clear the dock: a page pushed inside the shell has the
                // mini player and tab bar floating over its end. Without them,
                // dockClearance is just the safe area.
                height: math.max(dockClearance(context), Space.xxxl),
              ),
            ),
          ],
        ),
      ),
    );
    if (desktop && refresh != null) {
      page = CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.f5): () => refresh()},
        child: Focus(autofocus: false, child: page),
      );
    }
    return page;
  }
}

class _PinnedHeader extends SliverPersistentHeaderDelegate {
  final double height;
  final Color color;
  final Widget child;
  final EdgeInsets padding;
  _PinnedHeader({
    required this.height,
    required this.color,
    required this.child,
    required this.padding,
  });

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => ColoredBox(
    color: color,
    child: Padding(
      padding: padding,
      child: Align(alignment: Alignment.topCenter, child: child),
    ),
  );

  @override
  bool shouldRebuild(_PinnedHeader old) =>
      old.height != height ||
      old.color != color ||
      old.child != child ||
      old.padding != padding;
}

/// Page padding for content inside a [LargeTitlePage].
class PageSliver extends StatelessWidget {
  final Widget sliver;
  final double top;
  const PageSliver({super.key, required this.sliver, this.top = 0});

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: EdgeInsets.fromLTRB(pageGutter(context), top, pageGutter(context), 0),
    sliver: sliver,
  );
}

/// The page title on desktop: large, left-aligned, with the page's actions at
/// the right. No bar, no centred collapsed title.
class _DesktopTitle extends StatelessWidget {
  final String title;
  final String? count;
  final Widget? trailing;
  const _DesktopTitle({required this.title, this.count, this.trailing});

  @override
  Widget build(BuildContext context) {
    final t = ThemeTokens.of(context);
    final g = pageGutter(context);
    // One frame for every desktop page: a 24 margin, the title left, the page's
    // tools right, at the same height everywhere.
    final row = SizedBox(
        height: 44,
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.title1.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            ?trailing,
          ],
        ),
      );
    return Padding(
      padding: EdgeInsets.fromLTRB(g, Space.xl, g, Space.sm),
      child: count == null
          ? row
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                row,
                Text(count!, style: t.footnote.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
              ],
            ),
    );
  }
}
