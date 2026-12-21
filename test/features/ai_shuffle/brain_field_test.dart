import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_field.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_mesh.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/brain_surface.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_math.dart';

TastePoint _p(String id, {double score = .5, double energy = .5, double valence = .5, double dance = .5}) =>
    TastePoint(id: id, title: 'T$id', artist: 'A', score: score, energy: energy, valence: valence, dance: dance);

Widget _host(Widget child, {bool reduce = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduce),
      child: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: Directionality(textDirection: TextDirection.ltr, child: Center(child: SizedBox(width: 380, child: child))),
      ),
    );

void main() {
  testWidgets('brain field respects reduced motion and handles drag/tap cleanly', (tester) async {
    final pts = [for (var i = 0; i < 8; i++) _p('$i', score: i / 8, energy: i / 8, valence: i / 8)];
    await tester.pumpWidget(_host(reduce: true, BrainField(points: pts, dial: null, selectedId: null, onSelect: (_) {})));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.drag(find.byType(BrainField), const Offset(60, -20));
    await tester.tapAt(tester.getCenter(find.byType(BrainField)));
  });

  testWidgets('it rests after a few seconds and wakes when touched', (tester) async {
    final pts = [for (var i = 0; i < 8; i++) _p('$i', score: i / 8, energy: i / 8, valence: i / 8)];
    await tester.pumpWidget(_host(BrainField(points: pts, dial: null, selectedId: null, onSelect: (_) {})));
    Future<void> run(int seconds) async {
      for (var i = 0; i < seconds * 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await run(1);
    expect(tester.hasRunningAnimations, isTrue);
    // Each frame counts for at most 50 ms, so 100 ms test frames take twice as long.
    await run(14);
    expect(tester.hasRunningAnimations, isFalse, reason: 'resting, so it costs no battery');
    await tester.drag(find.byType(BrainField), const Offset(60, 0));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(_host(const SizedBox()));
  });

  testWidgets('brain field animates firing pulses and disposes cleanly', (tester) async {
    final pts = [for (var i = 0; i < 8; i++) _p('$i', score: i / 8, energy: i / 8, valence: i / 8)];
    await tester.pumpWidget(_host(BrainField(points: pts, dial: 0.7, selectedId: '1', onSelect: (_) {})));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpWidget(_host(const SizedBox()));
  });

  testWidgets('the brain is built off the UI thread; until then it shows nothing and takes taps', (tester) async {
    final parts = Completer<BrainParts>();
    BrainField.debugLoader = () => parts.future;
    addTearDown(() => BrainField.debugLoader = null);
    var selected = 'none';
    final pts = [for (var i = 0; i < 8; i++) _p('$i', score: i / 8, energy: i / 8, valence: i / 8)];
    await tester.pumpWidget(_host(BrainField(points: pts, dial: null, selectedId: null, onSelect: (id) => selected = '$id')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.drag(find.byType(BrainField), const Offset(40, 0));
    await tester.tapAt(tester.getCenter(find.byType(BrainField)));
    expect(selected, 'none', reason: 'no neurons to tap yet');

    parts.complete((surface: BrainSurface.shared(constrained: true), simulation: BrainSimulation()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.hasRunningAnimations, isTrue, reason: 'it wakes once the brain is ready');
    await tester.pumpWidget(_host(const SizedBox()));
  });

  test('the shared surface loads once and is the same one painted everywhere', () async {
    final a = await BrainSurface.load(constrained: true);
    expect(identical(a, BrainSurface.shared(constrained: true)), isTrue);
    expect(identical(await BrainSurface.load(constrained: true), a), isTrue);
  });
}
