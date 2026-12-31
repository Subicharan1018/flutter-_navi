// How long a remote keeps the other device's song on screen without a link.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/player/outage_hold.dart';

void main() {
  void scenario(String name, void Function(FakeAsync async, OutageHold hold, List<int> over, void Function(bool) away) body) =>
      test(name, () => fakeAsync((async) {
            final over = <int>[];
            var away = false;
            final hold = OutageHold(
              onOver: () => over.add(async.elapsed.inSeconds),
              isAway: () => away,
              now: () => async.getClock(DateTime(2026)).now(),
            );
            body(async, hold, over, (v) => away = v);
            hold.end();
          }));

  scenario('it ends after the limit, counted from the first drop', (async, hold, over, _) {
    hold.begin();
    async.elapse(const Duration(seconds: 15));
    hold.begin(); // the link came up without a state and dropped again
    async.elapse(const Duration(seconds: 6));
    expect(over, [20]);
  });

  scenario('a link that is back in time ends it quietly', (async, hold, over, _) {
    hold.begin();
    async.elapse(const Duration(seconds: 19));
    hold.end();
    async.elapse(const Duration(minutes: 1));
    expect(over, isEmpty);
  });

  scenario('it never runs out behind the person’s back: they get the whole limit on return', (async, hold, over, away) {
    away(true);
    hold.begin();
    async.elapse(const Duration(minutes: 5));
    expect(over, isEmpty);
    away(false);
    async.elapse(const Duration(seconds: 20));
    expect(over, hasLength(1));
  });

  scenario('a phone that was frozen starts over instead of giving up as it wakes', (async, hold, over, _) {
    hold.begin();
    async.elapseBlocking(const Duration(minutes: 10)); // no timer runs in a frozen app
    async.elapse(const Duration(seconds: 1));
    expect(over, isEmpty);
    async.elapse(const Duration(seconds: 20));
    expect(over, hasLength(1));
  });
}
