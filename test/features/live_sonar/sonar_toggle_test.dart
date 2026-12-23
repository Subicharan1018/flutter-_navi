import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/live_sonar/sonar_toggle.dart';

void main() {
  Widget host() => ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Column(children: [
                const SonarToggleButton(),
                Text(ref.watch(nowPlayingSonarProvider) ? 'on' : 'off'),
              ]),
            ),
          ),
        ),
      );

  testWidgets('the sonar starts off', (tester) async {
    await tester.pumpWidget(host());
    expect(find.text('off'), findsOneWidget);
    expect(find.bySemanticsLabel('Live sonar off'), findsOneWidget);
  });

  testWidgets('the button turns the sonar on and off again', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.byType(SonarToggleButton));
    await tester.pump();
    expect(find.text('on'), findsOneWidget);
    expect(find.bySemanticsLabel('Live sonar on'), findsOneWidget);
    await tester.tap(find.byType(SonarToggleButton));
    await tester.pump();
    expect(find.text('off'), findsOneWidget);
  });

  test('the choice is kept on the device', () {
    final store = <String, Object?>{};
    final a = ProviderContainer(overrides: [sonarStoreProvider.overrideWithValue(MapSonarStore(store))]);
    a.read(nowPlayingSonarProvider.notifier).toggle();
    a.dispose();
    final b = ProviderContainer(overrides: [sonarStoreProvider.overrideWithValue(MapSonarStore(store))]);
    expect(b.read(nowPlayingSonarProvider), isTrue);
    b.dispose();
  });
}
