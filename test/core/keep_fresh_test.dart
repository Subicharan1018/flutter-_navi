// A screen opened again shows the last answer instead of asking again.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/keep_fresh.dart';

void main() {
  late int asked;
  late bool fail;
  late ProviderContainer container;

  setUp(() {
    asked = 0;
    fail = false;
    container = ProviderContainer();
    addTearDown(container.dispose);
    addTearDown(clearKeptAnswers);
  });

  FutureProvider<int> counting(Duration maxAge) => FutureProvider.autoDispose<int>((ref) async {
        final n = ++asked;
        await Future<void>.delayed(Duration.zero);
        if (fail) throw StateError('down');
        ref.keepFresh(maxAge);
        return n;
      }, retry: (_, _) => null);

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  /// A screen that opens, reads and closes. Returns what it saw at once.
  Future<int?> visit(FutureProvider<int> p) async {
    final sub = container.listen(p, (_, _) {});
    final atOnce = sub.read().value;
    await settle();
    sub.close();
    await settle();
    return atOnce;
  }

  test('without it, every visit asks', () async {
    final p = FutureProvider.autoDispose<int>((ref) async => ++asked);
    for (var i = 0; i < 3; i++) {
      await visit(p);
    }
    expect(asked, 3);
  });

  test('a fresh answer is shown again without asking', () async {
    final p = counting(const Duration(minutes: 15));
    await visit(p);
    expect(await visit(p), 1);
    expect(await visit(p), 1);
    expect(asked, 1);
  });

  test('an old answer shows at once and is refreshed behind it', () async {
    final p = counting(Duration.zero);
    await visit(p);
    expect(await visit(p), 1);
    expect(asked, 2);
    expect(await visit(p), 2);
  });

  test('invalidate still fetches, watched or not', () async {
    final p = counting(const Duration(minutes: 15));
    await visit(p);
    container.invalidate(p);
    await settle();
    await visit(p);
    expect(asked, 2);
  });

  test('a failure is not kept', () async {
    final p = counting(const Duration(minutes: 15));
    fail = true;
    await visit(p);
    fail = false;
    await visit(p);
    expect(asked, 2);
  });

  test('sign-out forgets the answers', () async {
    final p = counting(const Duration(minutes: 15));
    await visit(p);
    clearKeptAnswers();
    await settle();
    expect(await visit(p), isNull);
    expect(asked, 2);
  });
}
