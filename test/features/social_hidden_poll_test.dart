// The People list is only asked for while someone can see it: not from a tab
// left behind, and not with the app hidden.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/social/data/social_api.dart';
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/people_providers.dart';
import 'package:navivibe/features/social/logic/social_providers.dart';
import 'package:navivibe/features/social/ui/people.dart';
import 'package:navivibe/services/app_notifier.dart';

class _Api extends Fake implements SocialApi {
  int polls = 0;
  @override
  Future<PeopleList> people() async {
    polls++;
    return const PeopleList(enabled: true, people: []);
  }
}

class _Store implements LastSeenStore {
  @override
  Map<String, int> read() => const {};
  @override
  void write(Map<String, int> value) {}
}

class _Prefs implements AlertPrefsStore {
  @override
  Map<String, Object?> read() => const {};
  @override
  void write(Map<String, Object?> value) {}
}

class _Counting extends PeopleNotifier {
  int watchers = 0;
  @override
  PeopleState build() => const PeopleState();
  @override
  VoidCallback watching() {
    watchers++;
    return () => watchers--;
  }
}

void main() {
  testWidgets('a tab left behind stops watching the list', (tester) async {
    final people = _Counting();
    Widget host(bool shown) => ProviderScope(
          overrides: [
            peopleProvider.overrideWith(() => people),
            socialEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(home: TickerMode(enabled: shown, child: const ListeningNowStrip())),
        );

    await tester.pumpWidget(host(true));
    await tester.pump();
    expect(people.watchers, 1);
    await tester.pumpWidget(host(false));
    await tester.pump();
    expect(people.watchers, 0, reason: 'before: it went on asking every 20 s');
    await tester.pumpWidget(host(true));
    await tester.pump();
    expect(people.watchers, 1);
    await tester.pumpWidget(const SizedBox());
    expect(people.watchers, 0);
  });

  testWidgets('with the app hidden and alerts off, the open view asks nothing', (tester) async {
    final was = AppNotifier.isHidden;
    addTearDown(() => AppNotifier.isHidden = was);
    var hidden = false;
    AppNotifier.isHidden = () => hidden;
    final api = _Api();
    final c = ProviderContainer(overrides: [
      socialApiProvider.overrideWithValue(api),
      socialEnabledProvider.overrideWithValue(true),
      alertPrefsStoreProvider.overrideWithValue(_Prefs()),
      lastSeenStoreProvider.overrideWithValue(_Store()),
    ]);
    addTearDown(c.dispose);
    final sub = c.listen(peopleProvider, (_, _) {});
    final stop = c.read(peopleProvider.notifier).watching();
    await tester.pump();
    final first = api.polls;

    hidden = true;
    await tester.pump(const Duration(minutes: 5));
    expect(api.polls, first, reason: 'before: 15 requests in five hidden minutes');

    hidden = false;
    await tester.pump(PeopleNotifier.viewInterval);
    expect(api.polls, first + 1);
    stop();
    sub.close();
    await tester.pump();
  });
}
