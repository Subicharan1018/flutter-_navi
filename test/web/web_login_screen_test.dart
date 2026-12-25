import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navivibe/core/app_exception.dart';
import 'package:navivibe/core/hive_boxes.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/core/web_session.dart';
import 'package:navivibe/screens/login_screen.dart';

final _hosted = Uri.parse('https://music.example:8443/listen/?x=1');
final _local = Uri.parse('http://localhost:5000/');

Widget _host(Widget home) => ProviderScope(
      child: MaterialApp(
        builder: (context, child) => ThemeTokens(tokens: AppThemeTokens.fallback, child: child!),
        home: home,
      ),
    );

String? _focused() => FocusManager.instance.primaryFocus?.debugLabel;

/// Every field, in screen order.
List<CupertinoTextField> _fields(WidgetTester tester) =>
    tester.widgetList<CupertinoTextField>(find.byType(CupertinoTextField)).toList();

void main() {
  // In memory: a file write started on a widget test's fake clock never ends and
  // would block every later write to that box.
  setUp(() async {
    HiveBoxes.prefs = await Hive.openBox('prefs', bytes: Uint8List(0));
    HiveBoxes.auth = await Hive.openBox('auth', bytes: Uint8List(0));
    HiveBoxes.session = await Hive.openBox('session', bytes: Uint8List(0));
    HiveBoxes.audio = await Hive.openBox('audio', bytes: Uint8List(0));
  });

  tearDown(() async {
    WebSession.debugConfigure();
    await Hive.close();
  });

  /// Fills the form and presses Sign In against a server that answers [reply].
  /// Returns the addresses the app called.
  Future<List<Uri>> signIn(WidgetTester tester, Uri page, Future<http.Response> Function() reply) async {
    final calls = <Uri>[];
    WebSession.debugConfigure(
      client: () => MockClient((req) {
        calls.add(req.url);
        return reply();
      }),
    );
    await tester.pumpWidget(_host(LoginScreen(web: true, page: page)));
    await tester.pump();
    final fields = find.byType(EditableText);
    final n = fields.evaluate().length;
    await tester.enterText(fields.at(n - 2), 'listener');
    await tester.enterText(fields.at(n - 1), 'made-up');
    await tester.pump();
    await tester.tap(find.text('Sign In'));
    await tester.pumpAndSettle();
    return calls;
  }

  group('the hosted site', () {
    testWidgets('asks for a username and password only', (tester) async {
      await tester.pumpWidget(_host(LoginScreen(web: true, page: _hosted)));
      await tester.pump();

      expect(find.text('Server'), findsNothing);
      expect(find.text('Paste server'), findsNothing);
      expect(find.textContaining('Use https://'), findsNothing);
      expect(find.text('Username'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.text('Stay signed in'), findsOneWidget);
      expect(find.text('Sign In'), findsOneWidget);
      expect(_fields(tester).map((f) => f.autofillHints?.single), [AutofillHints.username, AutofillHints.password]);
    });

    testWidgets('starts in the username, then Next and Tab go to the password', (tester) async {
      await tester.pumpWidget(_host(LoginScreen(web: true, page: _hosted)));
      await tester.pump();
      expect(_focused(), 'login-user');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(_focused(), 'login-password');
    });

    testWidgets('signs in to its own origin, not to an address saved earlier', (tester) async {
      HiveBoxes.prefs.put(HiveBoxes.kLastServerUrl, 'https://older.example').ignore();
      final calls = await signIn(tester, _hosted, () async => http.Response('{"error":"no"}', 401));
      expect(calls.single.toString(), 'https://music.example:8443/auth/login');
      expect(find.textContaining('username and password didn’t work'), findsOneWidget);
    });

    testWidgets('never says to check an address there is no field for', (tester) async {
      for (final reply in <Future<http.Response> Function()>[
        () async => http.Response('Bad gateway', 502),
        () async => http.Response('<html></html>', 200),
        () async => throw const SocketException('down'),
      ]) {
        await signIn(tester, _hosted, reply);
        expect(find.textContaining(RegExp('server', caseSensitive: false)), findsOneWidget, reason: 'an error shows');
        expect(find.textContaining('address'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('says when the session expired', (tester) async {
      WebSession.wasExpired = true;
      await tester.pumpWidget(_host(LoginScreen(web: true, page: _hosted)));
      await tester.pumpAndSettle(); // focus lands in the username and moves its caret
      const notice = 'Your session expired. Sign in again.';
      expect(find.text(notice), findsOneWidget);
      expect(find.text('Server'), findsNothing);

      await tester.enterText(find.byType(EditableText).first, 'l');
      await tester.pump();
      expect(find.text(notice), findsNothing, reason: 'typing clears it');
    });

    testWidgets('a successful sign-in saves the origin over the older address', (tester) async {
      HiveBoxes.prefs.put(HiveBoxes.kLastServerUrl, 'https://older.example').ignore();
      WebSession.debugConfigure(
        client: () => MockClient(
          (_) async => http.Response(jsonEncode({'token': 'jwt-1', 'username': 'listener'}), 200),
        ),
      );
      late WidgetRef ref;
      await tester.pumpWidget(_host(Consumer(builder: (_, r, _) {
        ref = r;
        return const SizedBox();
      })));
      await tester.runAsync(
        () => verifyAndSaveCredentials(ref, server: 'https://music.example:8443', user: 'listener', pass: 'x', web: true),
      );
      expect(WebSession.current?.serverUrl, 'https://music.example:8443');
      expect(HiveBoxes.auth.get(HiveBoxes.kServerUrl), 'https://music.example:8443');
      expect(HiveBoxes.prefs.get(HiveBoxes.kLastServerUrl), 'https://music.example:8443');
    });
  });

  group('a local development page', () {
    testWidgets('keeps the server field and its chip', (tester) async {
      await tester.pumpWidget(_host(LoginScreen(web: true, page: _local)));
      await tester.pump();
      expect(find.text('Server'), findsOneWidget);
      expect(find.text('Paste server'), findsOneWidget);
      expect(find.text('Stay signed in'), findsOneWidget);
    });

    testWidgets('signs in to the address in the field', (tester) async {
      HiveBoxes.prefs.put(HiveBoxes.kLastServerUrl, 'https://typed.example').ignore();
      final calls = await signIn(tester, _local, () async => http.Response('Bad gateway', 502));
      expect(calls.single.toString(), 'https://typed.example/auth/login');
      expect(find.textContaining('Check the address'), findsOneWidget);
    });
  });

  testWidgets('native apps keep the server field and have no browser switch', (tester) async {
    await tester.pumpWidget(_host(LoginScreen(page: _hosted)));
    await tester.pump();
    expect(find.text('Server'), findsOneWidget);
    expect(find.text('Paste server'), findsOneWidget);
    expect(find.text('Stay signed in'), findsNothing);
  });

  test('error texts: the address is mentioned only where it can be changed', () {
    for (final e in <Object>[const NetworkException('x'), ServerException(502), Exception('odd')]) {
      expect(signInErrorMessage(e), contains('Check the address'));
      expect(signInErrorMessage(e, canEditServer: false), isNot(contains('address')));
    }
    expect(signInErrorMessage(const AuthException('x'), canEditServer: false), signInErrorMessage(const AuthException('x')));
  });
}
