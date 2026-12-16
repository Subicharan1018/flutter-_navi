import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/desktop_instruments.dart';
import 'package:navivibe/utils/platform_utils.dart';

void main() {
  tearDown(() {
    PlatformUtils.debugDesktopOverride = null;
    PlatformUtils.debugTvOverride = null;
  });

  test('physical instruments are enabled for desktop layouts', () {
    PlatformUtils.debugDesktopOverride = true;
    expect(desktopInstruments, isTrue);
  });

  test('physical instruments are disabled outside desktop layouts', () {
    PlatformUtils.debugDesktopOverride = false;
    expect(desktopInstruments, isFalse);
    expect(desktopOnlyInstruments, isFalse);
  });

  test('physical instruments are disabled on Android TV', () {
    PlatformUtils.debugDesktopOverride = true;
    PlatformUtils.debugTvOverride = true;
    expect(desktopInstruments, isFalse);
    expect(desktopOnlyInstruments, isFalse);
  });
}
