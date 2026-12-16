import '../utils/platform_utils.dart';

/// Physical instruments are shown on every platform: desktop, phone and
/// Android TV. Each one keeps its value in words, its screen-reader value,
/// keyboard or D-pad control, a still frame under reduced motion and a plain
/// control or line of text beside it.
///
/// Off only on a low-memory device, where the plain control stays.
bool get physicalInstruments => !PlatformUtils.isLowRam;
