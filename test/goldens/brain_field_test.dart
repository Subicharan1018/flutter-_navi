/// The Smart Shuffle brain on its own: a phone tile, a desktop tile and a
/// front view, so a change to its shape is easy to see.
///
///   flutter test test/goldens/brain_field_test.dart --update-goldens
@Tags(['golden'])
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_field.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_math.dart';

TastePoint _p(int i) => TastePoint(
      id: '$i',
      title: 'T$i',
      artist: 'A',
      score: .9 - i * .07,
      energy: .15 + (i * .37) % .8,
      valence: .1 + (i * .53) % .85,
      dance: .5,
    );

void main() {
  final pts = [for (var i = 0; i < 10; i++) _p(i)];

  Future<void> shoot(WidgetTester tester, String file,
      {required double width, required double height, required double dpr, double? yaw}) async {
    tester.view.physicalSize = Size(width * dpr, (height + 40) * dpr);
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final tokens = AppThemeTokens.fallback;
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(),
      child: ThemeTokens(
        tokens: tokens,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ColoredBox(
            color: tokens.bgBase,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Align(
                alignment: Alignment.topCenter,
                child: BrainField(
                  points: pts,
                  dial: null,
                  selectedId: '2',
                  onSelect: (_) {},
                  height: height,
                  debugYaw: yaw,
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    await expectLater(find.byType(ColoredBox).first, matchesGoldenFile('brain/$file.png'));
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('phone', (t) => shoot(t, 'brain_phone', width: 390, height: 280, dpr: 3));
  testWidgets('desktop', (t) => shoot(t, 'brain_desktop', width: 640, height: 320, dpr: 1));
  testWidgets('from the front', (t) => shoot(t, 'brain_front', width: 390, height: 280, dpr: 3, yaw: 1.5708));
  testWidgets('from above and behind', (t) => shoot(t, 'brain_three_quarter', width: 390, height: 280, dpr: 3, yaw: -0.7));
}
