// Programmes: steps played one after another, topped up from `more`, left with Esc.
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/app/programme.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('admit-one-programme-'));
  tearDown(() => dir.deleteSync(recursive: true));

  PauseStep card(String name, {int seconds = 5}) => PauseStep(
    countdown: Duration(seconds: seconds),
    builder: (context, c) => Center(
      child: ValueListenableBuilder<Duration>(valueListenable: c.remaining, builder: (_, left, _) => Text('$name ${left.inSeconds}')),
    ),
  );

  /// Starts [steps] from a page with a button; returns a getter for the programme's result.
  Future<({BaseItem? Function() result, bool Function() finished})> start(WidgetTester tester, List<ProgrammeStep> steps, {Future<List<ProgrammeStep>> Function()? more}) async {
    BaseItem? result;
    var finished = false;
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      // the server has nothing to play: every title is passed over
      client: JellyfinClient(serverUrl: 'http://pi:8096', deviceId: 'dev1', accessToken: 'tok', userId: 'u1', httpClient: MockClient((_) async => http.Response('', 404))),
      child: MaterialApp(
        theme: Ember.theme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await playProgramme(context, steps, more: more);
                finished = true;
              },
              child: const Text('the page'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('the page'));
    await tester.pumpAndSettle();
    return (result: () => result, finished: () => finished);
  }

  testWidgets('pauses count down and move on by themselves; the programme ends back on the page', (tester) async {
    final p = await start(tester, [card('first', seconds: 3), card('second', seconds: 2)]);
    expect(find.text('first 3'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('first 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('second 2'), findsOneWidget);
    expect(find.text('the page'), findsNothing, reason: 'the page is not shown between steps');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('the page'), findsOneWidget);
    expect(p.finished(), isTrue);
  });

  testWidgets('N moves on at once; Esc leaves the whole programme', (tester) async {
    final p = await start(tester, [card('first'), card('second'), card('third')]);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pumpAndSettle();
    expect(find.text('second 5'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('the page'), findsOneWidget);
    expect(p.finished(), isTrue);
    await tester.pump(const Duration(seconds: 10));
    expect(find.textContaining('third'), findsNothing, reason: 'nothing carries on after leaving');
  });

  testWidgets('an endless programme is topped up from more; none left ends it', (tester) async {
    var asked = 0;
    final p = await start(tester, [card('a')], more: () async {
      asked++;
      return asked <= 2 ? [card('more$asked')] : const [];
    });
    expect(find.text('a 5'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pumpAndSettle();
    expect(find.text('more1 5'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pumpAndSettle();
    expect(find.text('more2 5'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pumpAndSettle();
    expect(find.text('the page'), findsOneWidget);
    expect(p.finished(), isTrue);
  });

  testWidgets('a title the server cannot play is passed over', (tester) async {
    const film = BaseItem(id: 'm1', name: 'Alien', type: 'Movie');
    final p = await start(tester, [const FilmStep(film), card('after')]);
    await tester.pumpAndSettle();
    expect(find.text('after 5'), findsOneWidget);
    expect(p.result(), isNull, reason: 'no title was started');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(p.finished(), isTrue);
  });
}
