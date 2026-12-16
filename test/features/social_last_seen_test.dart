import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/features/social/data/social_api.dart';
import 'package:navivibe/features/social/data/social_models.dart';
import 'package:navivibe/features/social/logic/people_providers.dart';
import 'package:navivibe/features/social/logic/social_providers.dart';
import 'package:navivibe/features/social/logic/social_rules.dart';
import 'package:navivibe/features/social/ui/people.dart';
import 'package:navivibe/providers/settings_provider.dart';

import '../goldens/golden_fonts.dart';

/// "Last seen 2 hr ago" for people who aren't online: where the time comes
/// from, how it is kept on this device, and what the People row says.

class _Api extends Fake implements SocialApi {
  final List<PeopleList> script;
  final FriendFeed feed;
  int polls = 0;
  _Api(this.script, {this.feed = const FriendFeed()});
  @override
  Future<PeopleList> people() async => script[(polls++).clamp(0, script.length - 1)];
  @override
  Future<FriendFeed> activity() async => feed;
}

class _Store implements LastSeenStore {
  Map<String, int> saved;
  int writes = 0;
  _Store([Map<String, int>? saved]) : saved = {...?saved};
  @override
  Map<String, int> read() => saved;
  @override
  void write(Map<String, int> value) {
    writes++;
    saved = {...value};
  }
}

class _Prefs implements AlertPrefsStore {
  @override
  Map<String, Object?> read() => const {};
  @override
  void write(Map<String, Object?> value) {}
}

class _On extends SocialSettingsNotifier {
  @override
  Future<SocialSettings> build() async => const SocialSettings(enabled: true);
}

class _FakeSettings extends StateNotifier<SettingsState> implements SettingsNotifier {
  _FakeSettings() : super(const SettingsState(serverUrl: 'https://music.example', username: 'maya', password: 'p'));
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakePeople extends PeopleNotifier {
  final PeopleState initial;
  _FakePeople(this.initial);
  @override
  PeopleState build() => initial;
  @override
  VoidCallback watching() => () {};
  @override
  Future<void> refresh() async {}
}

int nowS() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

PeopleList listOf(List<Person> p) => PeopleList(enabled: true, people: p);

Future<({ProviderContainer c, _Store store})> rig(
  List<PeopleList> script, {
  Map<String, int>? saved,
  FriendFeed feed = const FriendFeed(),
}) async {
  final store = _Store(saved);
  final c = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith((ref) => _FakeSettings()),
      socialApiProvider.overrideWithValue(_Api(script, feed: feed)),
      socialSettingsProvider.overrideWith(_On.new),
      alertPrefsStoreProvider.overrideWithValue(_Prefs()),
      lastSeenStoreProvider.overrideWithValue(store),
    ],
  );
  addTearDown(c.dispose);
  await c.read(socialSettingsProvider.future);
  c.read(peopleProvider);
  return (c: c, store: store);
}

void main() {
  final now = DateTime.utc(2026, 12, 16, 18);
  final at = now.millisecondsSinceEpoch ~/ 1000;

  group('server times', () {
    test('a person carries a last-seen time only when the server sends one', () {
      expect(Person.fromJson({'username': 'Bob', 'state': 'offline', 'last_seen': 1700000000}).lastSeenAt, 1700000000);
      expect(Person.fromJson({'username': 'Bob', 'state': 'offline'}).lastSeenAt, isNull);
    });

    test('times sent in milliseconds read as seconds', () {
      expect(unixSeconds(1700000000123), 1700000000);
      expect(unixSeconds(1700000000), 1700000000);
      expect(unixSeconds(null), isNull);
      expect(unixSeconds(0), isNull);
    });
  });

  group('the People line', () {
    test('someone offline says when they were last seen', () {
      const p = Person(username: 'Bob', state: PresenceState.offline);
      expect(presenceLine(p, lastSeenAt: at - 2 * 3600, now: now), 'Last seen 2 hr ago');
      expect(presenceLine(p, lastSeenAt: at - 30, now: now), 'Last seen just now');
      expect(presenceLine(p, lastSeenAt: at - 3 * 86400, now: now), 'Last seen 3 d ago');
    });

    test('with no known time it still just says Offline', () {
      expect(
        presenceLine(
          const Person(username: 'Bob', state: PresenceState.offline),
          now: now,
        ),
        'Offline',
      );
    });

    test('a time a little ahead of this clock reads as just now', () {
      const p = Person(username: 'Bob', state: PresenceState.offline);
      expect(presenceLine(p, lastSeenAt: at + 40, now: now), 'Last seen just now');
    });

    test('someone not sharing never shows a time', () {
      const p = Person(username: 'Bob', state: PresenceState.hidden);
      expect(presenceLine(p, lastSeenAt: at - 60, now: now), 'Not sharing what they listen to');
    });

    test('people online keep their usual line', () {
      const p = Person(username: 'Bob', state: PresenceState.idle);
      expect(presenceLine(p, lastSeenAt: at - 7200, now: now), 'Idle');
    });
  });

  group('putting the times together', () {
    test('a poll marks everyone online or idle as seen now and keeps older times', () {
      final next = recordSeen(
        {'cy': at - 500, 'bob': at - 9000},
        [
          const Person(username: 'Bob', state: PresenceState.idle),
          const Person(username: 'Sana', state: PresenceState.active),
          const Person(username: 'Cy', state: PresenceState.offline),
        ],
        at,
      );
      expect(next, {'bob': at, 'sana': at, 'cy': at - 500});
    });

    test('a newer server time wins over an older one kept here, never the other way', () {
      final next = recordSeen(
        {'bob': at - 100, 'cy': at - 50},
        [
          Person(username: 'Bob', state: PresenceState.offline, lastSeenAt: at - 40),
          Person(username: 'Cy', state: PresenceState.offline, lastSeenAt: at - 5000),
        ],
        at,
      );
      expect(next, {'bob': at - 40, 'cy': at - 50});
    });

    test('someone not sharing is not recorded and loses any time kept for them', () {
      final next = recordSeen({'bob': at - 100}, [const Person(username: 'Bob', state: PresenceState.hidden)], at);
      expect(next, isEmpty);
    });

    test('friend plays count as seen at the time of the play', () {
      final feed = FriendFeed(
        enabled: true,
        friends: [
          FriendActivity(
            username: 'Bob',
            recent: [
              FriendSong(songId: 'a', title: 'A', playedAt: (at - 600) * 1000), // sent in ms
              FriendSong(songId: 'b', title: 'B', playedAt: at - 9000),
            ],
          ),
          const FriendActivity(
            username: 'Sana',
            nowPlaying: FriendSong(songId: 'c', title: 'C', minutesAgo: 3),
          ),
        ],
      );
      expect(seenFromFeed({'bob': at - 7000}, feed, at), {'bob': at - 600, 'sana': at - 180});
    });
  });

  group('People poll', () {
    test('remembers when it last saw someone online, on this device', () async {
      final r = await rig([
        listOf([const Person(username: 'Bob', state: PresenceState.idle)]),
        listOf([const Person(username: 'Bob', state: PresenceState.offline)]),
      ]);
      final n = r.c.read(peopleProvider.notifier);
      final before = nowS();
      await n.refresh();
      final seen = r.store.saved['bob']!;
      expect(seen, greaterThanOrEqualTo(before));
      expect(r.c.read(peopleProvider).lastSeen['bob'], seen);

      await n.refresh(); // now offline: the time stays
      expect(r.c.read(peopleProvider).lastSeen['bob'], seen);
      expect(r.store.writes, 1); // nothing changed, nothing written
    });

    test('times kept from an earlier run are there before the first poll', () async {
      final r = await rig([listOf(const [])], saved: {'bob': 1700000000});
      expect(r.c.read(peopleProvider).lastSeen, {'bob': 1700000000});
    });

    test('friend plays move the kept time forward', () async {
      final r = await rig([listOf(const [])], saved: {'bob': 1700000000});
      r.c
          .read(peopleProvider.notifier)
          .notePlays(
            FriendFeed(
              enabled: true,
              friends: [
                FriendActivity(
                  username: 'Bob',
                  recent: [FriendSong(songId: 'a', title: 'A', playedAt: 1700000500)],
                ),
              ],
            ),
          );
      expect(r.c.read(peopleProvider).lastSeen['bob'], 1700000500);
      expect(r.store.saved['bob'], 1700000500);
    });
  });

  group('Friends feed', () {
    test('loading it records each friend\'s latest play as seen', () async {
      final r = await rig(
        [listOf(const [])],
        feed: FriendFeed(
          enabled: true,
          friends: [
            FriendActivity(
              username: 'Bob',
              recent: [FriendSong(songId: 'a', title: 'A', playedAt: 1700000900)],
            ),
          ],
        ),
      );
      await r.c.read(friendFeedProvider.future);
      expect(r.c.read(peopleProvider).lastSeenOf('Bob'), 1700000900);
    });
  });

  group('People row', () {
    setUpAll(loadGoldenFonts);

    Widget app(PeopleState s) => ProviderScope(
      overrides: [
        settingsProvider.overrideWith((ref) => _FakeSettings()),
        socialSettingsProvider.overrideWith(_On.new),
        peopleProvider.overrideWith(() => _FakePeople(s)),
        alertPrefsStoreProvider.overrideWithValue(_Prefs()),
      ],
      child: ThemeTokens(
        tokens: AppThemeTokens.fallback,
        child: MaterialApp(
          theme: AppTheme.build(AppThemeTokens.fallback),
          home: const Scaffold(body: SingleChildScrollView(child: PeopleSection())),
        ),
      ),
    );

    testWidgets('an offline person shows when they were last seen', (tester) async {
      await tester.pumpWidget(
        app(
          PeopleState(
            list: listOf(const [
              Person(username: 'Bob', state: PresenceState.offline),
              Person(username: 'Cy', state: PresenceState.offline),
              Person(username: 'Dev', state: PresenceState.hidden),
            ]),
            lastSeen: {'bob': nowS() - 2 * 3600 - 30, 'dev': nowS() - 60},
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Last seen 2 hr ago'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget); // Cy: no time known
      expect(find.text('Not sharing what they listen to'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Bob, Offline\. Last seen 2 hr ago')), findsOneWidget);
    });
  });

  group('Friends caption', () {
    test('a past play says how long ago it was', () {
      final f = FriendActivity(
        username: 'Bob',
        recent: [FriendSong(songId: 'a', title: 'A', playedAt: at - 7200)],
      );
      expect(friendCaption(f, now: now), 'Played 2 hr ago');
    });

    test('without a time it stays Recently played', () {
      const f = FriendActivity(
        username: 'Bob',
        recent: [FriendSong(songId: 'a', title: 'A')],
      );
      expect(friendCaption(f, now: now), 'Recently played');
    });

    test('now playing keeps its own caption', () {
      const f = FriendActivity(
        username: 'Bob',
        nowPlaying: FriendSong(songId: 'a', title: 'A', minutesAgo: 0),
      );
      expect(friendCaption(f, now: now), 'Listening now');
      const g = FriendActivity(
        username: 'Bob',
        nowPlaying: FriendSong(songId: 'a', title: 'A', minutesAgo: 4),
      );
      expect(friendCaption(g, now: now), '4 min ago');
    });
  });
}
