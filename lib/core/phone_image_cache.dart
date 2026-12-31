import 'package:flutter/painting.dart';

/// Decoded RGBA images only. A 46 dp row at 3x costs about 74 KiB.
/// The byte ceiling also bounds the much larger album tiles.
void configurePhoneImageCache(ImageCache cache, {required bool constrained, required bool enabled}) {
  cache
    ..maximumSizeBytes = !enabled ? 0 : (constrained ? 12 : 48) * 1024 * 1024
    ..maximumSize = !enabled ? 0 : (constrained ? 30 : 300);
}
