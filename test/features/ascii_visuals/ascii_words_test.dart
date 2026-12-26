import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/ascii_visuals/ascii_words.dart';
import 'package:navivibe/lyrics/models/lyric_line.dart';

LyricBlocks song(List<(double, String)> lines) => LyricBlocks([
      for (final (at, text) in lines) LyricLine(timestamp: Duration(milliseconds: (at * 1000).round()), text: text),
    ]);

void main() {
  test('unhurried lines come one at a time, with the next one ready', () {
    final s = song([(10, ' Hold the night open '), (14, 'Until the morning finds us'), (19, 'தனியே')]);
    expect(s.at(0, title: 'T'), AsciiWords.line('Hold the night open', next: 'Until the morning finds us', seconds: 4));
    expect(s.at(1, title: 'T').next, 'தனியே');
    expect(s.at(2, title: 'T'), AsciiWords.line('தனியே'));
  });

  test('quick lines share a block that stays while the sung one moves down it', () {
    final s = song([(1, 'Run'), (2, 'Run now'), (2.8, 'Run away'), (3.9, 'Fly'), (5, 'Fly now'), (6, 'And rest a while'), (12, 'End')]);
    final seen = [for (var i = 0; i < 7; i++) s.at(i, title: 'T')];
    expect(seen[0].lines, ['Run', 'Run now', 'Run away']);
    expect([for (final w in seen.take(3)) w.sung], ['Run', 'Run now', 'Run away'], reason: 'on their own time');
    expect(seen[0].sameBlock(seen[1]) && seen[1].sameBlock(seen[2]), isTrue);
    expect(seen[0].seconds, closeTo(2.9, 1e-6));
    expect(seen[2].next, 'Fly');
    expect(seen[3].lines, ['Fly', 'Fly now', 'And rest a while']);
    expect(seen[3].sameBlock(seen[2]), isFalse);
    expect(seen[6].lines, ['End']);
  });

  test('quick but long lines are not piled up', () {
    final long = 'a long line of words that fills most of a phone';
    final s = song([(1, long), (2, long), (3, 'Oh')]);
    expect(s.at(0, title: 'T').lines, [long]);
    expect(s.at(0, title: 'T').seconds, lessThan(LyricBlocks.quick));
    expect(s.at(1, title: 'T').lines, [long, 'Oh']);
  });

  test('a line and its translation under one timestamp are sung together', () {
    final s = song([(1, 'தனியே'), (1, 'Alone'), (5, 'x')]);
    final w = s.at(1, title: 'T');
    expect((w.lines.length, w.from, w.to), (2, 0, 1));
    expect(w.sung, 'தனியே Alone');
  });

  test('the title before the first line, in a break and without lyrics', () {
    final s = song([(9, 'First'), (12, '♪'), (20, 'After')]);
    expect(s.at(-1, title: 'Song (From "Film")'), AsciiWords.line('Song', next: 'First'));
    expect(s.at(0, title: 'Song').next, isNull);
    expect(s.at(1, title: 'Song'), AsciiWords.line('Song', next: 'After'));
    expect(LyricBlocks(const []).at(-1, title: '(Intro)'), AsciiWords.line('(Intro)'));
    expect(LyricBlocks(const []).at(3, title: 'Song'), AsciiWords.line('Song'));
  });

  test('a break never shares a block', () {
    final s = song([(1, 'Go'), (2, '♪'), (3, 'Go on')]);
    expect([for (var i = 0; i < 3; i++) s.at(i, title: 'T').lines], [['Go'], ['T'], ['Go on']]);
  });
}
