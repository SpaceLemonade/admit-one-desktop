// Settings screen and the user menu.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/app/settings.dart';
import 'package:admit_one/screens/settings_screen.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/user_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  final calls = <String>[];
  setUp(() {
    dir = Directory.systemTemp.createTempSync('admit-one-settings-ui-');
    calls.clear();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  JellyfinClient client({String token = 'tok'}) => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: token,
    userId: 'u1',
    userName: 'Sam Carter',
    httpClient: MockClient((r) async {
      calls.add('${r.method} ${r.url.path}');
      return http.Response(jsonEncode({}), 200, headers: {'content-type': 'application/json'});
    }),
  );

  Future<AppScope> show(WidgetTester tester, Widget child, {Settings? settings, JellyfinClient? c}) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final scope = AppScope(store: SessionStore(directory: dir), deviceId: 'dev1', client: c ?? client(), settings: settings, child: MaterialApp(theme: Ember.theme(), home: child));
    await tester.pumpWidget(scope);
    await tester.pumpAndSettle();
    return scope;
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k, [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }
  }

  group('settings screen', () {
    testWidgets('shows the current values', (tester) async {
      final s = Settings()
        ..audioDelayMs = -150
        ..subtitlesOn = true
        ..preferredSubtitleLanguage = 'spa';
      await show(tester, const SettingsScreen(), settings: s);
      expect(find.text('−150 ms'), findsOneWidget);
      expect(find.text('Spanish'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Signed in as Sam Carter'), findsOneWidget);
      expect(find.text('Server: http://pi:8096'), findsOneWidget);
    });

    testWidgets('Left and Right change the audio delay by 10 ms and save it', (tester) async {
      final s = Settings.load(directory: dir);
      await show(tester, const SettingsScreen(), settings: s);
      expect(find.text('None'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.arrowLeft, 3);
      expect(s.audioDelayMs, -30);
      expect(find.text('−30 ms'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.arrowRight, 5);
      expect(find.text('+20 ms'), findsOneWidget);
      expect(Settings.load(directory: dir).audioDelayMs, 20);
    });

    testWidgets('at the end of the range the key does nothing and focus stays put', (tester) async {
      final s = Settings()..audioDelayMs = 1000;
      await show(tester, const SettingsScreen(), settings: s);
      await key(tester, LogicalKeyboardKey.arrowRight, 2);
      expect(s.audioDelayMs, 1000);
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(s.audioDelayMs, 990);
    });

    testWidgets('Down walks the rows; languages cycle; switches flip with Enter, Left and Right', (tester) async {
      final s = Settings();
      await show(tester, const SettingsScreen(), settings: s);
      await key(tester, LogicalKeyboardKey.arrowDown); // audio language
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(s.preferredAudioLanguage, 'spa');
      await key(tester, LogicalKeyboardKey.arrowLeft, 2);
      expect(s.preferredAudioLanguage, 'chi', reason: 'wraps round');
      await key(tester, LogicalKeyboardKey.arrowDown); // show subtitles
      await key(tester, LogicalKeyboardKey.enter);
      expect(s.subtitlesOn, isTrue);
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(s.subtitlesOn, isFalse);
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(s.subtitlesOn, isTrue);
      await key(tester, LogicalKeyboardKey.arrowDown, 2); // subtitle language, then streaming quality
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(s.maxStreamingBitrate, isNull, reason: 'Original is the top of the range');
      await key(tester, LogicalKeyboardKey.arrowRight, 2);
      expect(s.maxStreamingBitrate, 4000000);
      expect(find.text('720p'), findsOneWidget);
      expect(find.textContaining('Mbps'), findsNothing, reason: 'qualities are named by picture size only');
      await key(tester, LogicalKeyboardKey.arrowDown); // bumper
      await key(tester, LogicalKeyboardKey.enter);
      expect(s.playBumper, isFalse);
      await key(tester, LogicalKeyboardKey.arrowDown); // stream trailers online
      await key(tester, LogicalKeyboardKey.enter);
      expect(s.streamTrailersOnline, isFalse);
      await key(tester, LogicalKeyboardKey.arrowDown); // start fullscreen
      await key(tester, LogicalKeyboardKey.space);
      expect(s.startFullscreen, isTrue);
    });

    testWidgets('a language not in the list is shown as it is and steps into the list', (tester) async {
      final s = Settings()..preferredAudioLanguage = 'swe';
      await show(tester, const SettingsScreen(), settings: s);
      expect(find.text('SWE'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(s.preferredAudioLanguage, 'eng');
    });

    testWidgets('Reset puts the defaults back; mouse clicks work too', (tester) async {
      final s = Settings()
        ..audioDelayMs = 80
        ..playBumper = false;
      await show(tester, const SettingsScreen(), settings: s);
      await tester.ensureVisible(find.text('Start fullscreen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start fullscreen'));
      await tester.pumpAndSettle();
      expect(s.startFullscreen, isTrue);
      await tester.ensureVisible(find.text('Reset'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(s.toJson(), Settings().toJson());
      expect(find.text('None'), findsOneWidget);
    });
  });

  group('user menu', () {
    var opened = 0;
    Widget bar() => Scaffold(body: Align(alignment: Alignment.topRight, child: UserMenu(onSettings: () => opened++)));
    setUp(() => opened = 0);

    testWidgets('shows the name and initial; Enter opens the menu; Settings calls back', (tester) async {
      await show(tester, bar());
      expect(find.text('Sam Carter'), findsOneWidget);
      expect(find.text('S'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.enter);
      for (final label in ['Settings', 'Switch user', 'Sign out']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(find.text('Sign out'), findsNothing);
    });

    testWidgets('in a narrow window only the initial shows, and the menu still opens', (tester) async {
      await show(tester, bar());
      tester.view.physicalSize = const Size(710, 800);
      await tester.pumpAndSettle();
      expect(find.text('Sam Carter'), findsNothing);
      expect(find.text('S'), findsOneWidget);
      await tester.tap(find.text('S'));
      await tester.pumpAndSettle();
      expect(find.text('Sign out'), findsOneWidget);
    });

    testWidgets('Esc closes the menu and changes nothing', (tester) async {
      final scope = await show(tester, bar());
      await tester.tap(find.text('Sam Carter'));
      await tester.pumpAndSettle();
      await key(tester, LogicalKeyboardKey.escape);
      expect(find.text('Sign out'), findsNothing);
      expect(scope.client.value, isNotNull);
      expect(opened, 0);
    });

    testWidgets('Switch user signs out here only', (tester) async {
      final scope = await show(tester, bar());
      await tester.runAsync(() => scope.store.save(scope.client.value!.session!));
      await tester.tap(find.text('Sam Carter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Switch user'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      expect(scope.client.value, isNull);
      expect(calls, isEmpty, reason: 'the server session is left alone');
      expect(await tester.runAsync(() => scope.store.load()), isNull);
    });

    testWidgets('Sign out ends the saved session on the server too', (tester) async {
      final scope = await show(tester, bar());
      await tester.runAsync(() => scope.store.save(scope.client.value!.session!));
      await tester.tap(find.text('Sam Carter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      expect(calls, ['POST /Sessions/Logout']);
      expect(scope.client.value, isNull);
    });

    testWidgets('Sign out never ends a session this app did not save (a borrowed key)', (tester) async {
      final scope = await show(tester, bar(), c: client(token: 'borrowed-api-key'));
      await tester.tap(find.text('Sam Carter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      expect(calls, isEmpty);
      expect(scope.client.value, isNull);
    });
  });
}
