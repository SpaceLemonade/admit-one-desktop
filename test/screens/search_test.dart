// Search screen against a fake server.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/screens/search_screen.dart';
import 'package:admit_one/screens/title_screen.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/top_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final terms = <String>[];
  final opened = <BaseItem>[];
  final bar = <TopBarItem>[];
  var fail = false;

  /// "ali" finds a film, a show and a person; "zzz" finds nothing.
  JellyfinClient client() => JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'dev1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((r) async {
          if (fail) return http.Response('', 500);
          final q = r.url.queryParameters;
          final type = q['includeItemTypes'];
          if (q['searchTerm'] != null && type == 'Movie') terms.add(q['searchTerm']!);
          final hit = q['searchTerm']?.startsWith('ali') ?? false;
          final items = !hit
              ? const <Object>[]
              : switch (type) {
                  'Movie' => [{'Id': 'm1', 'Name': 'Alien', 'Type': 'Movie', 'ProductionYear': 1979}, {'Id': 'm2', 'Name': 'Aliens', 'Type': 'Movie'}],
                  'Series' => [{'Id': 's1', 'Name': 'Alias', 'Type': 'Series'}],
                  'Person' => [{'Id': 'p1', 'Name': 'Alicia Vikander', 'Type': 'Person'}],
                  _ => const <Object>[],
                };
          return http.Response(jsonEncode({'Items': items, 'TotalRecordCount': items.length}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );

  setUp(() {
    terms.clear();
    opened.clear();
    bar.clear();
    fail = false;
  });

  Future<void> show(WidgetTester tester, {bool pushed = false}) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('admit-one-search-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final screen = SearchScreen(onOpenItem: opened.add, onTopBar: bar.add);
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: client(),
      child: MaterialApp(theme: Ember.theme(), home: pushed ? Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => screen)), child: const Text('HOME')))) : screen),
    ));
    if (pushed) await tester.tap(find.text('HOME'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
  }

  testWidgets('opens with the field focused and a hint', (tester) async {
    await show(tester);
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
    expect(find.textContaining('Type to search'), findsOneWidget);
    expect(terms, isEmpty);
  });

  testWidgets('results arrive while typing, grouped, with empty groups left out', (tester) async {
    await show(tester);
    await type(tester, 'ali');
    // (the bar's library pills come from the server's library list, which this screen's own bar
    // is not given, so 'Movies' appears once: as the group heading)
    expect(find.text('Movies'), findsOneWidget);
    expect(find.text('Shows'), findsOneWidget);
    expect(find.text('People'), findsOneWidget);
    expect(find.text('Episodes'), findsNothing);
    expect(find.text('Genres'), findsOneWidget, reason: 'only the top bar entry');
  });

  testWidgets('fast typing asks the server once, for the final text', (tester) async {
    await show(tester);
    for (final partial in ['a', 'al', 'ali', 'alie']) {
      await tester.enterText(find.byType(TextField), partial);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(terms, ['alie']);
  });

  testWidgets('Down goes into the results and Enter opens the result', (tester) async {
    await show(tester);
    await type(tester, 'ali');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened.single.id, 'm1');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened.last.id, 'm2');
  });

  testWidgets('Up from the field goes through the app arrow-key handling (the way to the fixed top bar)', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('admit-one-search-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final asked = <TraversalDirection>[];
    // as the app shell does: its own action for arrow keys, and the one top bar outside the page
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: client(),
      child: MaterialApp(
        theme: Ember.theme(),
        home: Actions(
          actions: {DirectionalFocusIntent: CallbackAction<DirectionalFocusIntent>(onInvoke: (i) => asked.add(i.direction))},
          child: TopBarHost(child: SearchScreen(onOpenItem: opened.add, onTopBar: bar.add)),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('ADMIT ONE'), findsNothing, reason: 'the page leaves the bar to the shell');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(asked, [TraversalDirection.up]);
  });

  testWidgets('nothing found says so', (tester) async {
    await show(tester);
    await type(tester, 'zzz');
    expect(find.text('Nothing found for "zzz".'), findsOneWidget);
  });

  testWidgets('a server error says so', (tester) async {
    await show(tester);
    fail = true;
    await type(tester, 'ali');
    expect(find.textContaining("Couldn't search"), findsOneWidget);
  });

  testWidgets('Esc clears the text first, then goes back', (tester) async {
    await show(tester, pushed: true);
    await type(tester, 'ali');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '');
    expect(find.text('People'), findsNothing);
    expect(find.text('SEARCH'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('SEARCH'), findsNothing);
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('Esc with nowhere to go back to asks for Home', (tester) async {
    await show(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(bar, [TopBarItem.home]);
  });

  testWidgets('a person opens as a page of what they appear in, with no Play button', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('admit-one-search-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final asked = <String>[];
    final c = JellyfinClient(
      serverUrl: 'http://pi:8096',
      deviceId: 'dev1',
      accessToken: 'tok',
      userId: 'u1',
      httpClient: MockClient((r) async {
        asked.add('${r.url.path}?personIds=${r.url.queryParameters['personIds']}');
        final body = r.url.path == '/Items/p1' ? {'Id': 'p1', 'Name': 'Alicia Vikander', 'Type': 'Person', 'Overview': 'Swedish actress.'} : {'Items': [{'Id': 'm9', 'Name': 'Ex Machina', 'Type': 'Movie'}], 'TotalRecordCount': 1};
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );
    await tester.pumpWidget(AppScope(store: SessionStore(directory: dir), deviceId: 'dev1', client: c, child: MaterialApp(theme: Ember.theme(), home: const TitleScreen(BaseItem(id: 'p1', name: 'Alicia Vikander', type: 'Person')))));
    await tester.pumpAndSettle();
    expect(find.text('ALICIA VIKANDER'), findsOneWidget);
    expect(find.text('Swedish actress.'), findsOneWidget);
    expect(find.text('Appears in'), findsOneWidget);
    expect(find.text('Play'), findsNothing);
    expect(asked, contains('/Items?personIds=p1'));
    expect(asked.any((a) => a.contains('LocalTrailers') || a.contains('Similar')), isFalse);
  });
}
