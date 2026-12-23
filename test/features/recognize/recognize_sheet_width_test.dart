import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/recognize/data/recognize_models.dart';
import 'package:navivibe/features/recognize/logic/recognize_controller.dart';
import 'package:navivibe/features/online_fetch/logic/online_fetch_providers.dart';
import 'package:navivibe/features/recognize/ui/recognize_sheet.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/widgets/desktop_dialogs.dart';

import '../../goldens/golden_fonts.dart';
import 'package:navivibe/utils/platform_utils.dart';

class _Fixed extends RecognizeController {
  _Fixed(this.phase);
  final RecognizePhase phase;
  @override
  RecognizeState build() => RecognizeState(
    phase,
    result: phase == RecognizePhase.found
        ? RecognizeResult.fromJson({
            'recognized': true,
            'title': 'Kanmani Anbodu',
            'artist': 'Ilaiyaraaja',
            'album': 'Gunaa',
            'library': <Object>[],
          })
        : null,
  );
  @override
  Future<void> start() async {}
  @override
  Future<void> cancel() async {}
  @override
  Stream<double> levels() => const Stream.empty();
}

class _Subsonic extends Fake implements SubsonicService {
  @override
  String getCoverArtUrl(String? id, {int? size}) => '';
}

void main() {
  // Real fonts: with the test font every line is wide enough to fill the
  // sheet by accident, which hid the narrow card the phone showed.
  setUpAll(loadGoldenFonts);
  setUp(() => PlatformUtils.debugDesktopOverride = false);
  tearDown(() => PlatformUtils.debugDesktopOverride = null);

  // A bottom sheet hands its content a loose width: the content decides how
  // wide the sheet is. Every state must take the whole width it is given.
  for (final phase in [
    RecognizePhase.listening,
    RecognizePhase.identifying,
    RecognizePhase.notFound,
    RecognizePhase.needsPermission,
    RecognizePhase.found,
  ]) {
    testWidgets('$phase fills the sheet width on a phone, at the shared height', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recognizeProvider.overrideWith(() => _Fixed(phase)),
            subsonicServiceProvider.overrideWithValue(_Subsonic()),
            onlineFetchEnabledProvider.overrideWith((ref) async => false),
          ],
          child: ThemeTokens(
            tokens: AppThemeTokens.fallback,
            child: MaterialApp(
              theme: AppTheme.build(AppThemeTokens.fallback),
              home: const Scaffold(body: SizedBox.expand()),
            ),
          ),
        ),
      );
      final host = tester.element(find.byType(Scaffold));
      showPlatformSheet<void>(
        context: host,
        maxHeight: 640,
        builder: (_) => RecognizeSheet(hostContext: host),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final size = tester.getSize(find.byType(RecognizeSheet));
      expect(size.width, 390);
      // One height for listening, identifying, the notices and a short result.
      expect(size.height, 364);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
