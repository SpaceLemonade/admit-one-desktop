// Settings screen and the user menu.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/app/settings.dart';
import 'package:admit_one/theme/palette.dart';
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

  // The account's settings as the server holds them, what was sent to change them, and the
  // password the server expects, and the theme's record. Kept apart from [calls], which lists
  // everything else.
  late Map<String, dynamic> serverConfig;
  late Map<String, dynamic> themeRecord; // the theme's display-preferences record
  final configSent = <Map<String, dynamic>>[];
  final passwordSent = <Map<String, dynamic>>[];
  final codesSent = <String>[];
  setUp(() {
    dir = Directory.systemTemp.createTempSync('admit-one-settings-ui-');
    calls.clear();
    configSent.clear();
    passwordSent.clear();
    codesSent.clear();
    themeRecord = {'Id': 'admitone', 'CustomPrefs': {}};
    serverConfig = {'AudioLanguagePreference': 'eng', 'SubtitleLanguagePreference': 'eng', 'SubtitleMode': 'Default', 'PlayDefaultAudioTrack': true, 'EnableNextEpisodeAutoPlay': true, 'OrderedViews': ['a', 'b']};
  });
  tearDown(() => dir.deleteSync(recursive: true));

  JellyfinClient client({String token = 'tok'}) => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: token,
    userId: 'u1',
    userName: 'Sam Carter',
    httpClient: MockClient((r) async {
      const json = {'content-type': 'application/json'};
      if (r.url.path == '/Users/u1') return http.Response(jsonEncode({'Id': 'u1', 'Configuration': serverConfig}), 200, headers: json);
      if (r.url.path == '/Users/Configuration') {
        serverConfig = jsonDecode(r.body) as Map<String, dynamic>;
        configSent.add(serverConfig);
        return http.Response('', 204);
      }
      if (r.url.path == '/DisplayPreferences/admitone') {
        if (r.method == 'POST') themeRecord = jsonDecode(r.body) as Map<String, dynamic>;
        return r.method == 'POST' ? http.Response('', 204) : http.Response(jsonEncode(themeRecord), 200, headers: json);
      }
      if (r.url.path == '/QuickConnect/Authorize') {
        codesSent.add(r.url.queryParameters['code']!);
        return r.url.queryParameters['code'] == '482913' ? http.Response('true', 200, headers: json) : http.Response('', 404);
      }
      if (r.url.path == '/Users/Password') {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        passwordSent.add(body);
        return body['CurrentPw'] == 'old-pw' ? http.Response('', 204) : http.Response('Invalid user or password entered.', 403);
      }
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
    testWidgets('Theme: a preset is chosen with a click and sent to the account; Custom shows its swatches', (tester) async {
      final s = Settings();
      await show(tester, const SettingsScreen(), settings: s);
      expect(find.text('Main colour'), findsNothing);
      await tester.ensureVisible(find.text('Drive-In'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Drive-In'));
      await tester.pumpAndSettle();
      expect(s.themeId, 'drive-in');
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      expect((themeRecord['CustomPrefs'] as Map)['theme'], 'drive-in');
      await tester.ensureVisible(find.text('Custom'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      expect(s.themeId, 'custom');
      expect(find.text('Main colour'), findsOneWidget);
      expect(find.text('Accent colour'), findsOneWidget);
      // starts from the colours in force, then swatches change one at a time
      expect([s.themeMain, s.themeAccent], [themePresets[2].main, themePresets[2].accent]);
      final accent = find.bySemanticsLabel(RegExp(r'^Accent colour 1\b'));
      await tester.ensureVisible(accent);
      await tester.pumpAndSettle();
      await tester.tap(accent);
      await tester.pumpAndSettle();
      expect([s.themeMain, s.themeAccent], [themePresets[2].main, customAccentColors.first]);
    });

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
      await key(tester, LogicalKeyboardKey.arrowDown); // play the next episode
      await key(tester, LogicalKeyboardKey.enter);
      expect(s.autoPlayNextEpisode, isFalse);
      await key(tester, LogicalKeyboardKey.arrowDown); // intros: Off, Ask me, Skip
      expect(s.skipIntros, SegmentSkip.ask);
      await key(tester, LogicalKeyboardKey.arrowRight, 2);
      expect(s.skipIntros, SegmentSkip.auto, reason: 'stops at the end of the range');
      await key(tester, LogicalKeyboardKey.arrowDown); // end credits
      await key(tester, LogicalKeyboardKey.arrowLeft);
      expect(s.skipCredits, SegmentSkip.off);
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

    testWidgets('the account\'s settings come from the server, and a change goes back to it', (tester) async {
      serverConfig['SubtitleMode'] = 'Always';
      serverConfig['SubtitleLanguagePreference'] = 'spa';
      final s = Settings();
      await show(tester, const SettingsScreen(), settings: s);
      expect(s.subtitlesOn, isTrue);
      expect(find.text('Spanish'), findsOneWidget);
      expect(configSent, isEmpty, reason: 'reading sends nothing');
      await key(tester, LogicalKeyboardKey.arrowDown, 2); // show subtitles
      await key(tester, LogicalKeyboardKey.enter);
      expect(s.subtitlesOn, isFalse);
      expect(configSent.single, {'AudioLanguagePreference': 'eng', 'SubtitleLanguagePreference': 'spa', 'SubtitleMode': 'Default', 'PlayDefaultAudioTrack': true, 'EnableNextEpisodeAutoPlay': true, 'OrderedViews': ['a', 'b']});
      await key(tester, LogicalKeyboardKey.arrowUp, 2); // audio delay stays on this computer
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(configSent, hasLength(1));
    });

    testWidgets('change password: mistakes are caught here, a wrong current password by the server', (tester) async {
      await show(tester, const SettingsScreen());
      await tester.ensureVisible(find.text('Password'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Password'));
      await tester.pumpAndSettle();
      expect(find.text('For Sam Carter, on every device.'), findsOneWidget);
      Future<void> fill(String current, String next, String again) async {
        await tester.enterText(find.widgetWithText(TextField, 'Current password'), current);
        await tester.enterText(find.widgetWithText(TextField, 'New password'), next);
        await tester.enterText(find.widgetWithText(TextField, 'New password again'), again);
        await tester.tap(find.text('Change password'));
        await tester.pumpAndSettle();
      }

      await fill('old-pw', 'new-pw', 'new-pW');
      expect(find.text('The two new passwords are not the same.'), findsOneWidget);
      await fill('old-pw', '', '');
      expect(find.text('Type a new password.'), findsOneWidget);
      expect(passwordSent, isEmpty, reason: 'nothing reaches the server until the form makes sense');
      await fill('guess', 'new-pw', 'new-pw');
      expect(find.text('The current password is wrong. Nothing was changed.'), findsOneWidget);
      await fill('old-pw', 'new-pw', 'new-pw');
      expect(passwordSent.last, {'CurrentPw': 'old-pw', 'NewPw': 'new-pw'});
      expect(find.text('PASSWORD CHANGED'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.text('PASSWORD CHANGED'), findsNothing);
      expect(find.text('SETTINGS'), findsOneWidget);
    });

    testWidgets('the Account section also opens the code panel', (tester) async {
      await show(tester, const SettingsScreen());
      await tester.ensureVisible(find.text('Sign in another device'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign in another device'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Code'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.escape);
      expect(find.widgetWithText(TextField, 'Code'), findsNothing);
      expect(codesSent, isEmpty);
    });

    testWidgets('change password by keyboard: Enter moves down the fields, Esc closes without changing', (tester) async {
      await show(tester, const SettingsScreen());
      await tester.ensureVisible(find.text('Password'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Password'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Current password'), 'old-pw');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'New password')).focusNode!.hasFocus, isTrue);
      await key(tester, LogicalKeyboardKey.escape);
      expect(find.text('CHANGE PASSWORD'), findsNothing);
      expect(passwordSent, isEmpty);
    });

    testWidgets('a language not in the list is shown as it is and steps into the list', (tester) async {
      final s = Settings()..preferredAudioLanguage = 'swe';
      await show(tester, const SettingsScreen(), settings: s);
      expect(find.text('SWE'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(s.preferredAudioLanguage, 'eng');
    });

    testWidgets('Integrations: Show Explore tab toggle and Seerr / Jellyseerr connect & disconnect', (tester) async {
      final s = Settings();
      final c = client();
      final mockSeerr = SeerrClient(
        c,
        httpClient: MockClient((r) async {
          if (r.url.path == '/api/v1/status') return http.Response(jsonEncode({'version': '2.2.0'}), 200);
          if (r.url.path == '/api/v1/settings/main') {
            return r.headers['X-Api-Key'] == 'seerr-secret'
                ? http.Response(jsonEncode({'applicationTitle': 'Seerr'}), 200)
                : http.Response('', 403);
          }
          return http.Response('', 404);
        }),
      );
      SeerrClient.attach(c, mockSeerr);
      themeRecord = {
        'Id': 'admitone',
        'CustomPrefs': {'theme': 'ember'},
      };

      await show(tester, const SettingsScreen(), settings: s, c: c);
      expect(find.text('INTEGRATIONS'), findsOneWidget);

      await tester.ensureVisible(find.text('Show Explore tab'));
      await tester.pumpAndSettle();
      expect(s.showExplore, isTrue);
      await tester.tap(find.text('Show Explore tab'));
      await tester.pumpAndSettle();
      expect(s.showExplore, isFalse);

      await tester.ensureVisible(find.text('Seerr / Jellyseerr'));
      await tester.pumpAndSettle();
      expect(find.text('Not configured'), findsOneWidget);

      await tester.tap(find.text('Seerr / Jellyseerr'));
      await tester.pumpAndSettle();
      expect(find.text('Detected Seerr at http://pi:5055'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Seerr API Key'), 'seerr-secret');
      await tester.tap(find.text('Test & Save'));
      await tester.pumpAndSettle();

      expect(find.text('Connected'), findsOneWidget);
      expect(themeRecord['CustomPrefs'], {'theme': 'ember', 'seerrUrl': 'http://pi:5055', 'seerrKey': 'seerr-secret'});

      await tester.tap(find.text('Seerr / Jellyseerr'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();

      expect(find.text('Not configured'), findsOneWidget);
      expect(themeRecord['CustomPrefs'], {'theme': 'ember'});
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

    testWidgets('Sign in another device: a code nobody is showing is refused, the right one approved', (tester) async {
      final scope = await show(tester, bar());
      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.enter);
      await tester.tap(find.text('Sign in another device'));
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextField, 'Code');
      await tester.enterText(field, '48x29');
      expect(tester.widget<TextField>(field).controller!.text, '4829', reason: 'digits only');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('The code has six digits.'), findsOneWidget);
      expect(codesSent, isEmpty);
      await tester.enterText(field, '111111');
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(find.text('No device is waiting with that code. Check it and try again.'), findsOneWidget);
      await tester.enterText(field, '482913');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(codesSent, ['111111', '482913']);
      expect(find.text('APPROVED'), findsOneWidget);
      expect(find.textContaining('signing in as Sam Carter'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.text('APPROVED'), findsNothing);
      expect(scope.client.value, isNotNull, reason: 'this computer stays signed in');
    });

    testWidgets('Switch user signs out here and ends the saved session on the server', (tester) async {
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
      // the key it held is useless afterwards, whoever may have copied it
      expect(calls, ['POST /Sessions/Logout']);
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
