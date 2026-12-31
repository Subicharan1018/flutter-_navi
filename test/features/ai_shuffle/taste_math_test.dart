import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/energy_dial.dart';
import 'package:navivibe/features/ai_shuffle/ui/widgets/taste_math.dart';
import 'package:navivibe/models/song.dart';

TastePoint _p(String id, {double score = .5, double energy = .5, double valence = .5, double dance = .5}) =>
    TastePoint(id: id, title: 'T$id', artist: 'A', score: score, energy: energy, valence: valence, dance: dance);

Song _s(String id) => Song(
  id: id,
  title: 'T$id',
  artist: 'A',
  album: 'B',
  genre: 'G',
  composer: 'C',
  coverArt: '',
  duration: 100,
  track: 1,
  year: 2020,
);

Widget _host(Widget child, {bool reduce = false}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reduce),
  child: ThemeTokens(
    tokens: AppThemeTokens.fallback,
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: SizedBox(width: 300, child: child)),
    ),
  ),
);

void main() {
  group('energy', () {
    test('no spread, no dial', () {
      expect(hasMoodSpread([_p('a', energy: 0), _p('b', energy: 0), _p('c', energy: 0)]), isFalse);
      expect(hasMoodSpread([_p('a', energy: .1), _p('b', energy: .5), _p('c', energy: .9)]), isTrue);
    });

    test('untouched dial keeps the server order', () {
      final songs = [_s('a'), _s('b'), _s('c')];
      expect(reshapeByMood(songs, const {}, null), songs);
    });

    test('the dial puts nearest energy first, stable on ties, unknown last', () {
      final songs = [_s('a'), _s('b'), _s('c'), _s('d')];
      final out = reshapeByMood(
        songs,
        {'a': _p('a', energy: .9), 'b': _p('b', energy: .1), 'c': _p('c', energy: .1)},
        (energy: 0, valence: .5),
      );
      expect([for (final s in out) s.id], ['b', 'c', 'a', 'd']);
    });

    test('vertical movement selects between equally energetic songs', () {
      final points = [_p('a', valence: .9), _p('b', valence: .1), _p('c')];
      expect(hasMoodSpread(points), isTrue);
      final songs = [for (final p in points) _s(p.id)];
      final data = {for (final p in points) p.id: p};
      expect(reshapeByMood(songs, data, (energy: .5, valence: .1)).first.id, 'b');
      expect(reshapeByMood(songs, data, (energy: .5, valence: .9)).first.id, 'a');
      expect(reshapeByMood(songs, data, null), same(songs));
    });

    test('a one-sided cluster excludes distant, opposite and unknown picks', () {
      final data = {
        'a': _p('a', energy: .7, valence: .6),
        'b': _p('b', energy: .48, valence: .68),
        'c': _p('c', energy: .68, valence: .69),
        'd': _p('d', energy: .98, valence: .05),
      };
      final songs = [for (final id in [...data.keys, 'unknown']) _s(id)];
      expect(moodMix(songs, data, (energy: .68, valence: .69)).map((s) => s.id), ['c', 'a']);
      expect(moodMix(songs, data, (energy: .05, valence: .05)), isEmpty);
      expect(moodMix(songs, data, (energy: 1, valence: 0)).single.id, 'd');
      expect(songs, hasLength(5));
    });

    test('each edge locks the selected axis while the centre spans both sides', () {
      final data = [_p('a', energy: .48), _p('b', energy: .52)];
      expect(data.where((p) => inMood(p, (energy: .55, valence: .5))).single.id, 'b');
      expect(data.where((p) => inMood(p, (energy: .45, valence: .5))).single.id, 'a');
      expect(data.where((p) => inMood(p, (energy: .5, valence: .5))), hasLength(2));
    });

    test('edge shortcuts pick the largest nearby cluster in that region', () {
      final data = [
        _p('isolated', energy: .98, valence: .98),
        _p('pair1', energy: .6, valence: .59),
        _p('pair2', energy: .62, valence: .58),
        _p('other', energy: .49, valence: .59),
      ];
      final target = clusterTarget(data, (energy: 1.0, valence: 1.0));
      expect(data.where((p) => inMood(p, target)).map((p) => p.id), ['pair1', 'pair2']);
      final empty = clusterTarget(data, (energy: 0.0, valence: 0.0));
      expect(data.where((p) => inMood(p, empty)), isEmpty);
    });

    test('words follow the dial', () {
      expect(energyWord(0), 'Calm');
      expect(energyWord(.5), 'Steady');
      expect(energyWord(1), 'Lively');
    });
  });

  group('widgets', () {
    testWidgets('dial drag reports a value and tap selects a dot', (tester) async {
      Mood? got;
      await tester.pumpWidget(
        _host(
          EnergyDial(
            points: const [],
            value: (energy: .5, valence: .5),
            active: false,
            onChanged: (v) => got = v,
            onReset: () {},
          ),
        ),
      );
      expect(find.text('As picked'), findsOneWidget);
      final field = find.byKey(const ValueKey('mood-field'));
      await tester.tapAt(tester.getTopRight(field) + const Offset(-10, 10));
      expect(got, (energy: 1.0, valence: 1.0));
      await tester.drag(field, const Offset(-180, 110));
      expect(got, (energy: 0.0, valence: 0.0));
    });

    testWidgets('keyboard moves the selected dot and Home resets', (tester) async {
      Mood? selected;
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, update) {
              return EnergyDial(
                points: const [],
                value: selected ?? (energy: .5, valence: .5),
                active: selected != null,
                onChanged: (v) => update(() => selected = v),
                onReset: () => update(() => selected = null),
              );
            },
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('mood-field')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(selected!.valence, closeTo(.55, .001));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(selected!.energy, closeTo(.45, .001));
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(selected, isNull);
    });

    testWidgets('dial exposes slider semantics', (tester) async {
      final h = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          EnergyDial(
            points: const [],
            value: (energy: .7, valence: .4),
            active: true,
            onChanged: (_) {},
            onReset: () {},
          ),
        ),
      );
      expect(find.bySemanticsLabel('Energy'), findsOneWidget);
      expect(find.text('Reset'), findsOneWidget);
      h.dispose();
    });
  });
}
