import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/physical_instruments.dart';
import 'package:navivibe/utils/platform_utils.dart';

// Round 2: the instruments are on every platform (desktop, phone, Android TV),
// and off only on a low-memory device, where they would cost the most.
void main() {
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PlatformUtils.debugTvOverride = null;
    PlatformUtils.debugLowRamOverride = null;
  });

  test('on in desktop layouts', () {
    PlatformUtils.debugDesktopOverride = true;
    expect(physicalInstruments, isTrue);
  });

  test('on on a phone', () {
    PlatformUtils.debugDesktopOverride = false;
    PlatformUtils.debugLowRamOverride = false;
    expect(physicalInstruments, isTrue);
  });

  test('on on Android TV', () {
    PlatformUtils.debugDesktopOverride = false;
    PlatformUtils.debugTvOverride = true;
    PlatformUtils.debugLowRamOverride = false;
    expect(physicalInstruments, isTrue);
  });

  test('off on a low-memory device', () {
    PlatformUtils.debugDesktopOverride = false;
    PlatformUtils.debugLowRamOverride = true;
    expect(physicalInstruments, isFalse);
  });
}
