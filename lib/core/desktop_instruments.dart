import '../utils/platform_utils.dart';

/// Physical instruments are shown in desktop layouts, never on phones,
/// Android TV, or touch-sized web layouts.
bool get desktopInstruments => PlatformUtils.isDesktop && !PlatformUtils.isTv;

/// Explicit name for hosts whose desktop-only placement should be visible at
/// the call site. Existing instrument widgets use [desktopInstruments].
bool get desktopOnlyInstruments => desktopInstruments;
