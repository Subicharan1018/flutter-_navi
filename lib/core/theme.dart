import 'package:flutter/cupertino.dart'
    show CupertinoThemeData, CupertinoTextThemeData;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'album_palette.dart';
import 'layout/window_size.dart';
import 'focus/navi_focus.dart';
import 'motion.dart';
import '../utils/platform_utils.dart';

export 'album_palette.dart' show AlbumPalette;

// =============================================================================
// NaviVibe's design language is Apple Music on iPhone, built for Android.
//
// Colour: Apple's dark-mode roles (ground, grouped surface, elevated, overlay,
// secondary / tertiary labels, separators) on an AMOLED black ground, in
// monochrome: the one accent is white (black text on it). Every role is
// opaque; only artwork fades into its page. Collection pages take their
// ground from the cover ([AppThemeTokens.tinted]).
//
// Type: Apple's text styles (Large Title 34 … Caption 2 11), set in Inter /
// Inter Display — the closest licensed match to SF Pro, which can't ship on
// Android.
//
// Widgets read everything through `ThemeTokens.of(context)` plus the [Space],
// [Radii] and [Motion] constants below; screens never hardcode a colour, a
// font size or a corner radius.
// =============================================================================

/// Spacing scale (pt). Apple's layout margins are 16 on iPhone, 20 on wide.
abstract final class Space {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double huge = 48;

  /// Leading/trailing page margin.
  static const double gutter = 16;
}

/// Corner radii, matched to the iOS role of each surface.
abstract final class Radii {
  /// Track thumbnails in rows.
  static const double thumb = 5;

  /// Album / playlist covers in grids and shelves.
  static const double cover = 8;

  /// Hero artwork on album and playlist pages.
  static const double hero = 12;

  /// Buttons, search field.
  static const double control = 12;

  /// Fully rounded ends (capsule buttons, tab bar, mini player).
  static const double capsule = 999;

  /// Inset grouped list sections (Settings, Library).
  static const double group = 12;

  /// Sheets and the floating mini player.
  static const double sheet = 16;
}

/// Motion durations and curves. iOS motion is quick and decelerates hard.
abstract final class Motion {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration standard = Duration(milliseconds: 250);
  static const Duration slow = Duration(milliseconds: 400);
  static const Curve ease = Curves.easeOutCubic;
  static const Curve spring = Curves.easeOutBack;

  /// Lists and shelves arriving ([Entrance]): a long, soft landing.
  static const Curve decelerate = Curves.easeOutQuart;

  /// Delay between neighbouring rows of an entrance; press-down dip length.
  static const Duration stagger = Duration(milliseconds: 40);
  static const Duration press = Duration(milliseconds: 90);

  /// Apple's spring, specified as a perceptual [duration] (seconds) and a
  /// [bounce] (0 = critically damped, no overshoot; keep under ~0.4 in UI),
  /// converted exactly as WWDC23 "Animate with springs" defines it:
  /// mass 1, stiffness (2π/duration)², damping 4π(1−bounce)/duration for
  /// bounce ≥ 0, else 4π/(duration·(1+bounce)). Unlike a curve, a spring
  /// starts from the current velocity, so interrupted motion never jerks.
  static SpringDescription appleSpring(double duration, {double bounce = 0}) {
    final stiffness = math.pow(2 * math.pi / duration, 2).toDouble();
    final damping = bounce >= 0
        ? 4 * math.pi * (1 - bounce) / duration
        : 4 * math.pi / (duration * (1 + bounce));
    return SpringDescription(mass: 1, stiffness: stiffness, damping: damping);
  }

  /// The cover growing when music starts and receding on pause: a gentle
  /// landing (Apple's default `.spring` feel with a touch of bounce).
  static final SpringDescription cover = appleSpring(0.5, bounce: 0.15);

  /// Covers moving along the deck (swipe release and skips): quick, settled.
  static final SpringDescription deck = appleSpring(0.38, bounce: 0.06);

  /// The cover-to-header flight when Lyrics or the Queue open: smooth, no
  /// overshoot, so the header never overshoots its slot.
  static final SpringDescription flight = appleSpring(0.5);
}

/// Inter's published "dynamic metrics" tracking curve (rsms.me/inter/dynmetrics):
/// em = a + b·e^(c·size). Small text opens slightly, display text tightens —
/// the same behaviour as SF's size-specific tracking, but correct for Inter's
/// wider letterforms.
double trackingFor(double size) => size * (-0.0223 + 0.185 * math.exp(-0.1745 * size));

/// Inter for text sizes, Inter Display (the optical cut drawn for large
/// sizes) from 20pt up — the same switch SF makes between Text and Display.
TextStyle naviText(
  double size,
  FontWeight weight,
  Color color, {
  double? height,
  bool tabular = false,
}) {
  final display = size >= 20 && weight.value >= 500;
  return TextStyle(
    fontFamily: display ? 'InterDisplay' : 'Inter',
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
    letterSpacing: trackingFor(size),
    fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
  );
}

class AppThemeTokens {
  /// The palette these tokens were derived from.
  final AlbumPalette palette;

  // ── Grounds (darkest → brightest), tinted by the playing album ─────────────
  final Color bgBase; // scaffold / page background
  final Color bgSurface; // cards, sheets, rows on hover
  final Color bgElevated; // popovers, menus, raised rows
  final Color bgOverlay; // chips, scrims, pressed fills

  // ── Accent (monochrome: white, with a grey for secondary marks) ───────────
  final Color accent;
  final Color accentDim;
  final Color onAccent;
  final Color gold; // ratings / stars — warm, independent of the album

  // ── Text ──────────────────────────────────────────────────────────────────
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  // ── Hairlines and fills ───────────────────────────────────────────────────
  final Color outline;

  /// iOS tertiarySystemFill — search fields, secondary buttons, tracks.
  final Color fill;

  /// True inside an artwork-coloured page (see [AppThemeTokens.tinted]).
  final bool tinted;

  const AppThemeTokens._({
    this.fill = const Color(0xFF1C1C1E),
    this.tinted = false,
    required this.palette,
    required this.bgBase,
    required this.bgSurface,
    required this.bgElevated,
    required this.bgOverlay,
    required this.accent,
    required this.accentDim,
    required this.onAccent,
    required this.gold,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.outline,
  });

  /// The app's single accent. Monochrome: white on the black chrome; things
  /// filled with it put [onAccent] (black) on top.
  static const Color brandAccent = Color(0xFFFFFFFF);

  /// Ink and glass over artwork (Now Playing): always white, in every theme,
  /// because the artwork behind it is always darkened.
  static const Color onArtwork = Color(0xFFFFFFFF);
  static Color get onArtworkGlass => onArtwork.withValues(alpha: 0.16);
  static Color get onArtworkDim => onArtwork.withValues(alpha: 0.8);
  // White-at-alpha ladder for glass, tracks and pressed fills over artwork or
  // the glass dock. Alphas are 8/14/18/25/60 % of white.
  static const Color onArtworkFaint = Color(0x14FFFFFF);
  static const Color onArtworkSoft = Color(0x24FFFFFF);
  static const Color onArtworkSelected = Color(0x2EFFFFFF);
  static const Color onArtworkMedium = Color(0x40FFFFFF);
  static const Color onArtworkStrong = Color(0x99FFFFFF);
  /// Dark ink on a white fill over artwork, and the opaque bar behind a row
  /// of choices there.
  static const Color onArtworkInk = Color(0xFF101418);
  static const Color onArtworkBar = Color(0xFF1C1C1E);
  static const Color glassFillHi = Color(0x2BFFFFFF);

  /// Drop shadow under a lifted/dragged tile, and the soft shadow that keeps
  /// text legible over bright artwork.
  static const Color liftShadow = Color(0x59000000);
  static const Color textShadow = Color(0x8C000000);

  /// Secondary marks next to the accent (dim chart bars, the second swipe
  /// action) — systemGray2, so white still leads.
  static const Color brandAccentDim = Color(0xFF636366);

  /// Fill behind Settings-style row glyphs: one neutral tile for every row
  /// (monochrome — no per-row colours).
  static const Color iconTile = Color(0xFF2C2C2E);

  /// App chrome stays AMOLED black whatever is playing. Album
  /// colour belongs to Now Playing, the mini player (they read [palette]
  /// directly) and collection pages ([AppThemeTokens.tinted]); tinting
  /// every page per song made the app a different app with each track.
  factory AppThemeTokens.fromPalette(AlbumPalette p) {
    return AppThemeTokens._(
      palette: p,
      bgBase: const Color(0xFF000000), // AMOLED black
      bgSurface: const Color(0xFF111111), // secondarySystemBackground
      bgElevated: const Color(0xFF1C1C1E), // tertiarySystemBackground
      bgOverlay: const Color(0xFF2C2C2E), // pressed fills, chips
      accent: brandAccent,
      accentDim: brandAccentDim,
      onAccent: const Color(0xFF000000),
      gold: const Color(0xFFFFD60A), // systemYellow
      textPrimary: const Color(0xFFFFFFFF), // label
      textSecondary: const Color(0xFF9E9EA4), // secondaryLabel, ≥ 6:1 on every ground
      textMuted: const Color(0xFF86868C), // tertiaryLabel, ≥ 4.5:1 up to bgElevated
      outline: const Color(0xFF262628), // separator
    );
  }

  static final AppThemeTokens fallback =
      AppThemeTokens.fromPalette(AlbumPalette.fallback);

  /// Tokens for a page painted in an artwork colour ([ground]). As in
  /// Apple Music's iOS 26 album pages, foreground is only ever white: the
  /// accent becomes white, secondary text and hairlines become white at
  /// reduced strength, and raised surfaces are lighter steps of the ground.
  factory AppThemeTokens.tinted(AlbumPalette p, Color ground) {
    // Every role is resolved to a solid colour against the ground.
    Color lift(double amount) => Color.lerp(ground, Colors.white, amount)!;
    return AppThemeTokens._(
      palette: p,
      tinted: true,
      bgBase: ground,
      bgSurface: lift(0.07),
      bgElevated: lift(0.12),
      bgOverlay: lift(0.18),
      accent: Colors.white,
      accentDim: lift(0.55),
      onAccent: Colors.black,
      gold: const Color(0xFFFFD60A),
      textPrimary: Colors.white,
      textSecondary: lift(0.68),
      textMuted: lift(0.55), // ≥ 4.5:1 on every clamped ground lightness
      outline: lift(0.14),
      fill: lift(0.12),
    );
  }

  // ── Typography: Apple's text styles, optically matched ────────────────────
  // Inter draws ~6 % larger and heavier than SF Pro at the same point size,
  // so each role is set one notch down (and Bold only for the Large Title)
  // to *look* like Apple's 34/28/22/20/17/16/15/13/12/11 scale on screen.
  // Use these named styles; `.copyWith(color: …)` for a different colour.
  TextStyle get largeTitle => naviText(32, FontWeight.w700, textPrimary, height: 1.18);
  TextStyle get title1 => naviText(26, FontWeight.w700, textPrimary, height: 1.2);
  TextStyle get title2 => naviText(21, FontWeight.w600, textPrimary, height: 1.25);
  TextStyle get title3 => naviText(19, FontWeight.w600, textPrimary, height: 1.25);
  TextStyle get headline => naviText(16, FontWeight.w600, textPrimary, height: 1.3);
  TextStyle get body => naviText(16, FontWeight.w400, textPrimary, height: 1.3);
  TextStyle get callout => naviText(15, FontWeight.w400, textPrimary, height: 1.3);
  TextStyle get subheadline => naviText(14, FontWeight.w400, textSecondary, height: 1.3);
  TextStyle get footnote => naviText(12.5, FontWeight.w400, textSecondary, height: 1.3);
  // Windows reads at arm's length on a monitor: nothing below 12 there. The phone keeps its sizes.
  TextStyle get caption1 => naviText(PlatformUtils.isDesktop ? 12 : 11.5, FontWeight.w400, textSecondary, height: 1.3);
  TextStyle get caption2 => naviText(PlatformUtils.isDesktop ? 12 : 10.5, FontWeight.w500, textSecondary, height: 1.25);

  /// Escape hatch for one-off display sizes (hero numbers, desktop titles).
  TextStyle textStyle(double size, FontWeight weight, Color color) =>
      naviText(size, weight, color);

  /// Always opaque — safe for menus and dialogs over moving content.
  Color get bgSurfaceOpaque => Color.alphaBlend(bgSurface, bgBase);

  /// Pointer states on Windows: hover is a 9% white wash, selected a stronger 16%
  /// fill. One definition, so a row, a button and a tile agree.
  Color get hover => const Color(0x17FFFFFF);
  Color get selected => const Color(0x29FFFFFF);

  /// The accent as a solid fill (Play discs, white capsules, selected chips). On
  /// Windows it is a calmer ~89% of the accent, so the brightest thing on a dark
  /// page is not a full #FFFFFF; elsewhere it is the accent itself. Text and
  /// glyphs on it use [onAccent] (contrast well over 4.5:1 either way).
  Color get accentFill => PlatformUtils.isDesktop ? Color.lerp(const Color(0xFF000000), accent, 0.89)! : accent;

  /// Opaque hairline for places a translucent separator would double up.
  Color get separatorOpaque => outline;

  // ── Semantic state colours ────────────────────────────────────────────────
  // The app is monochrome; colour appears only where it states a status:
  // online / done is green, slow / idle orange, down / failed red (iOS system hues).
  Color get positive => const Color(0xFF30D158); // systemGreen
  Color get warning => const Color(0xFFFF9F0A); // systemOrange
  Color get danger => const Color(0xFFFF453A); // systemRed

  static const Color systemOrange = Color(0xFFFF9F0A);
  static const Color systemRed = Color(0xFFFF453A);
  static const Color systemYellow = Color(0xFFFFD60A);
  static const Color systemGray = Color(0xFF8E8E93);
  static const Color systemGray2 = Color(0xFF636366);

  @override
  bool operator ==(Object other) =>
      other is AppThemeTokens && other.palette == palette && other.bgBase == bgBase && other.tinted == tinted;

  @override
  int get hashCode => Object.hash(palette, bgBase, tinted);
}

/// Exposes the live [AppThemeTokens] to the tree.
class ThemeTokens extends InheritedWidget {
  final AppThemeTokens tokens;

  const ThemeTokens({super.key, required this.tokens, required super.child});

  static AppThemeTokens of(BuildContext context) {
    final w = context.dependOnInheritedWidgetOfExactType<ThemeTokens>();
    return w?.tokens ?? AppThemeTokens.fallback;
  }

  @override
  bool updateShouldNotify(ThemeTokens old) => old.tokens != tokens;
}

class AppTheme {
  AppTheme._();

  /// Material widgets themed to read as their iOS counterparts.
  static ThemeData build(AppThemeTokens t) {
    final control = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.control));
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: t.bgBase,
      canvasColor: t.bgBase,
      colorScheme: ColorScheme(
        brightness: Brightness.dark,
        primary: t.accent,
        onPrimary: t.onAccent,
        secondary: t.accent,
        onSecondary: t.onAccent,
        surface: t.bgSurface,
        onSurface: t.textPrimary,
        surfaceContainerHighest: t.bgElevated,
        outline: t.outline,
        error: t.danger,
        onError: t.textPrimary,
      ),
      // iOS has no ink ripples: presses dim or scale instead.
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: t.textPrimary.withValues(alpha: 0.05),
      focusColor: t.accent.withValues(alpha: 0.24),
      cupertinoOverrideTheme: cupertino(t),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: t.accent,
        selectionColor: t.accent.withValues(alpha: 0.32),
        selectionHandleColor: t.accent,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: t.bgBase,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        titleTextStyle: t.headline,
        iconTheme: IconThemeData(color: t.accent),
        actionsIconTheme: IconThemeData(color: t.accent),
      ),
      textTheme: TextTheme(
        displayLarge: t.largeTitle,
        headlineLarge: t.title1,
        headlineMedium: t.title2,
        headlineSmall: t.title3,
        titleLarge: t.headline,
        titleMedium: t.headline,
        titleSmall: t.subheadline,
        bodyLarge: t.body,
        bodyMedium: t.callout,
        bodySmall: t.footnote,
        labelLarge: t.headline,
        labelMedium: t.footnote,
        labelSmall: t.caption2,
      ),
      iconTheme: IconThemeData(color: t.textPrimary, size: 24),
      dividerTheme: DividerThemeData(color: t.outline, thickness: 0.5, space: 0.5),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: t.textPrimary,
        inactiveTrackColor: t.fill,
        thumbColor: t.textPrimary,
        overlayColor: Colors.transparent,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(t.textPrimary),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? t.accent : t.bgOverlay,
        ),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: t.accent,
          foregroundColor: t.onAccent,
          minimumSize: const Size(0, 50),
          shape: control,
          textStyle: t.headline,
          padding: const EdgeInsets.symmetric(horizontal: Space.xxl),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: t.accent,
          backgroundColor: t.fill,
          minimumSize: const Size(0, 50),
          side: BorderSide.none,
          shape: control,
          textStyle: t.headline,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: t.accent, textStyle: t.body),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: t.accent, highlightColor: Colors.transparent),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: t.bgElevated,
        contentTextStyle: t.subheadline.copyWith(color: t.textPrimary),
        actionTextColor: t.accent,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.group)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: t.bgSurface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: t.bgSurface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
        ),
        showDragHandle: true,
        dragHandleColor: t.textMuted,
        dragHandleSize: const Size(36, 5),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: t.bgElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        titleTextStyle: t.headline,
        contentTextStyle: t.footnote.copyWith(color: t.textPrimary),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: t.bgElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.group)),
        textStyle: t.body,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: t.accent,
        textColor: t.textPrimary,
        titleTextStyle: t.body,
        subtitleTextStyle: t.subheadline,
        minVerticalPadding: Space.sm,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: t.textSecondary,
        linearTrackColor: t.fill,
      ),
      scrollbarTheme: PlatformUtils.isDesktop
          // A real, grabbable bar: wide enough to hit, brighter on hover or drag.
          ? ScrollbarThemeData(
              thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.dragged) || s.contains(WidgetState.hovered)
                  ? t.textSecondary
                  : t.textMuted.withValues(alpha: 0.7)),
              radius: const Radius.circular(5),
              thickness: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.hovered) ? 10 : 8),
              crossAxisMargin: 2,
              minThumbLength: 48,
              interactive: true,
            )
          : ScrollbarThemeData(
              thumbColor: WidgetStateProperty.all(t.textMuted),
              radius: const Radius.circular(3),
              thickness: WidgetStateProperty.all(3),
            ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 600),
        decoration: BoxDecoration(
          color: t.bgElevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.outline, width: 0.5),
        ),
        textStyle: t.caption1.copyWith(color: t.textPrimary),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      // iOS navigation everywhere: slide in from the right, swipe the left
      // edge to go back — on Android too.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: NaviPageTransitionsBuilder(),
          TargetPlatform.iOS: NaviPageTransitionsBuilder(),
          TargetPlatform.macOS: NaviPageTransitionsBuilder(),
          TargetPlatform.linux: NaviDesktopTransitionsBuilder(),
          TargetPlatform.windows: NaviDesktopTransitionsBuilder(),
        },
      ),
    );
  }

  /// Theme for the Cupertino widgets the app uses (nav bars, switches,
  /// segmented controls, action sheets) so they share the same type and green.
  static CupertinoThemeData cupertino(AppThemeTokens t) => CupertinoThemeData(
        brightness: Brightness.dark,
        primaryColor: t.accent,
        primaryContrastingColor: t.onAccent,
        scaffoldBackgroundColor: t.bgBase,
        barBackgroundColor: t.bgBase,
        textTheme: CupertinoTextThemeData(
          primaryColor: t.accent,
          textStyle: t.body,
          actionTextStyle: t.body.copyWith(color: t.accent),
          navTitleTextStyle: t.headline,
          navLargeTitleTextStyle: t.largeTitle,
          navActionTextStyle: t.body.copyWith(color: t.accent),
          tabLabelTextStyle: t.caption2,
        ),
      );
}

/// iOS scroll feel app-wide: rubber-band overscroll, no Android glow, mouse
/// and trackpad drag enabled on desktop.
class NaviScrollBehavior extends MaterialScrollBehavior {
  const NaviScrollBehavior();

  /// Windows rules: the wheel scrolls, content stops at its ends (no rubber
  /// band), and a mouse never drags a list around (that is for selecting).
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => PlatformUtils.isDesktop
      ? const ClampingScrollPhysics(parent: AlwaysScrollableScrollPhysics())
      : const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) =>
      child;

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        if (!PlatformUtils.isDesktop) PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

// =============================================================================
// PressScale — tactile press feedback. Scales on pointer-DOWN (instant
// response), springs back on release; a press never waits for the tap to
// resolve.
// =============================================================================

class CupertinoClickable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scaleFactor;
  final String? semanticLabel;
  final bool autofocus;

  /// Corner radius of the D-pad focus ring (match the child: capsule buttons pass [Radii.capsule]).
  final double focusRadius;

  const CupertinoClickable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scaleFactor = 0.96,
    this.semanticLabel,
    this.autofocus = false,
    this.focusRadius = Radii.cover,
  });

  @override
  State<CupertinoClickable> createState() => _CupertinoClickableState();
}

class _CupertinoClickableState extends State<CupertinoClickable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 90),
    reverseDuration: const Duration(milliseconds: 260),
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _c,
    curve: Curves.easeOut,
    reverseCurve: Curves.easeOutBack,
  );

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  bool _hover = false;

  /// A short label ("Play", "Next") is worth a tooltip; a sentence read out for
  /// a whole row ("Song, Artist, album") is not.
  String? get _tooltip {
    final l = widget.semanticLabel;
    if (l == null || l.length > 28 || l.contains(',') || l.contains('.')) return null;
    return l;
  }

  @override
  Widget build(BuildContext context) {
    final desktop = PlatformUtils.isDesktop;
    final scale = Tween<double>(begin: 1.0, end: pressedScale(context, widget.scaleFactor)).animate(_curve);
    Widget body = ScaleTransition(scale: scale, child: widget.child);
    if (desktop && _enabled) {
      // Pointer feedback: a faint wash while hovered, drawn over the child.
      body = Stack(
        fit: StackFit.passthrough,
        children: [
          body,
          if (_hover)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: ThemeTokens.of(context).hover,
                    borderRadius: BorderRadius.circular(widget.focusRadius),
                  ),
                ),
              ),
            ),
        ],
      );
    }
    Widget out = Semantics(
      button: _enabled,
      label: widget.semanticLabel,
      // Every tappable in the app is a D-pad / keyboard target through here.
      child: NaviFocusRing(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        autofocus: widget.autofocus,
        radius: widget.focusRadius,
        child: MouseRegion(
          cursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: desktop && _enabled ? (_) => setState(() => _hover = true) : null,
          onExit: desktop && _enabled ? (_) => setState(() => _hover = false) : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: _enabled ? (_) => _c.forward() : null,
            onTapUp: _enabled ? (_) => _c.reverse() : null,
            onTapCancel: _enabled ? () => _c.reverse() : null,
            onTap: widget.onTap,
            onLongPress: PlatformUtils.isDesktop ? null : widget.onLongPress,
            onSecondaryTapUp: widget.onLongPress == null ? null : (_) => widget.onLongPress!(),
            child: body,
          ),
        ),
      ),
    );
    final tip = _tooltip;
    if (desktop && _enabled && tip != null && Overlay.maybeOf(context) != null) out = Tooltip(message: tip, child: out);
    return out;
  }
}

/// One artwork size scale per platform. Rows, shelves, headers, the side panel
/// and the player bar all take their cover size from here, so a cover is the
/// same size wherever it plays the same role (and bigger on a TV, which is read
/// from a sofa, smaller on a phone). Never hard-code a cover size in a screen.
@immutable
class ArtSize {
  /// A cover in a list row (songs, playlist rows, suggestions).
  final double thumb;

  /// The cover in the player bar / mini player.
  final double player;

  /// A cover tile in a shelf or grid.
  final double tile;

  /// The big cover at the top of an album / playlist / artist page.
  final double header;

  /// The cover in the desktop side panel (0 where there is no panel).
  final double panel;

  const ArtSize({required this.thumb, required this.player, required this.tile, required this.header, required this.panel});

  static const phone = ArtSize(thumb: 46, player: 42, tile: 150, header: 240, panel: 0);
  static const desktop = ArtSize(thumb: 48, player: 52, tile: 170, header: 232, panel: 288);
  static const tv = ArtSize(thumb: 56, player: 52, tile: 190, header: 280, panel: 0);

  /// The scale for the platform this context is on.
  static ArtSize of(BuildContext context) => switch (ShellKind.ofContext(context)) {
        ShellKind.phone => phone,
        ShellKind.sidebar => desktop,
        ShellKind.tv => tv,
      };
}

/// How many columns a grid gets: as many tiles of about [target] logical px as
/// fit [width], at least [min]. More columns appear as a window widens; the
/// tiles stay the size of the platform's art scale (see [ArtSize]) instead of
/// growing with the window.
int gridColumns(double width, double target, {int min = 2}) => math.max(min, (width / target).round());

/// Windows: the same rule the Home shelves use, so a grid tile and a shelf tile
/// are the same size on the one art scale. Whole tiles of at least [target] fit
/// the row (never fewer than [min]); they stretch a little to fill it exactly.
/// Returns (columns, tile size).
(int, double) desktopTiles(double width, double target, double gap, {int min = 2}) {
  final cols = math.max(min, ((width + gap) / (target + gap)).floor());
  return (cols, (width - gap * (cols - 1)) / cols);
}

/// The side margin of a page's content: 24 on a desktop window, 16 on a phone.
/// Every desktop page (Home, Songs, Library, Settings, collection pages) uses
/// this one number, so their left edges line up.
double pageGutter(BuildContext context) => PlatformUtils.isDesktop ? Space.xxl : Space.gutter;

/// A card size imposed by the shelf it sits in, so a desktop shelf can fill its
/// width with equal tiles. [MediaCard] reads it in place of its own size.
class ShelfSize extends InheritedWidget {
  final double size;
  const ShelfSize({super.key, required this.size, required super.child});

  static double? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ShelfSize>()?.size;

  @override
  bool updateShouldNotify(ShelfSize old) => old.size != size;
}
