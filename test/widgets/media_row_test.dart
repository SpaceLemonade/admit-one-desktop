// A row that is a sample of something larger ends in a card that opens the whole of it.
import 'dart:async';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/media_row.dart';
import 'package:admit_one/widgets/poster_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const films = [BaseItem(id: 'm1', name: 'Alien', type: 'Movie'), BaseItem(id: 'm2', name: 'The Thing', type: 'Movie')];

  Future<List<BaseItem>> show(WidgetTester tester, {List<BaseItem> items = films, Future<List<BaseItem>> Function()? load, Future<List<BaseItem>> Function()? more, Stream<Object?>? reloadOn}) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('admit-one-row-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final opened = <BaseItem>[];
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: JellyfinClient(serverUrl: 'http://pi:8096', deviceId: 'dev1', accessToken: 'tok', userId: 'u1', httpClient: MockClient((_) async => http.Response('', 404))),
      child: MaterialApp(
        theme: Ember.theme(),
        home: Scaffold(body: MediaRow(title: 'Horror', load: load ?? () async => items, onOpen: opened.add, more: more, reloadOn: reloadOn)),
      ),
    ));
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('no row ends in a See all card', (tester) async {
    await show(tester);
    expect(find.byType(PosterCard), findsNWidgets(2));
    expect(find.text('See all'), findsNothing);
  });

  testWidgets('a row that goes on loads the next titles as it is scrolled to its end, until there are none', (tester) async {
    List<BaseItem> page(int from, int n) => [for (var i = from; i < from + n; i++) BaseItem(id: 'm$i', name: 'Film $i', type: 'Movie')];
    var asked = 0;
    await show(tester, load: () async => page(0, 12), more: () async {
      asked++;
      return switch (asked) { 1 => page(12, 12), 2 => [...page(20, 4), ...page(24, 6)], _ => const <BaseItem>[] }; // the second page overlaps the first: no title twice
    });
    final row = find.byType(Scrollable).last;
    for (var i = 0; i < 12; i++) {
      await tester.drag(row, const Offset(-1200, 0));
      await tester.pumpAndSettle();
    }
    expect(asked, 3, reason: 'asked again until a page came back empty');
    final shown = tester.state<ScrollableState>(row).position;
    expect(shown.extentAfter, 0);
    expect(find.text('Film 29'), findsWidgets);
    final ids = [for (final c in tester.widgetList<PosterCard>(find.byType(PosterCard))) c.item.id];
    expect(ids.toSet().length, ids.length, reason: 'no title twice');
    for (var i = 0; i < 6; i++) {
      await tester.drag(row, const Offset(-1200, 0));
      await tester.pumpAndSettle();
    }
    expect(asked, 3, reason: 'nothing more is asked once the genre has run out');
  });

  testWidgets('a row told to reload appears when it gains titles, changes, and goes when emptied', (tester) async {
    var now = <BaseItem>[];
    final changes = StreamController<Object?>.broadcast();
    addTearDown(changes.close);
    await show(tester, load: () async => now, reloadOn: changes.stream);
    expect(find.text('Horror'), findsNothing, reason: 'empty: hidden');
    now = [films.first];
    changes.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Horror'), findsOneWidget);
    expect(find.byType(PosterCard), findsOneWidget);
    now = films;
    changes.add(null);
    await tester.pumpAndSettle();
    expect(find.byType(PosterCard), findsNWidgets(2));
    now = [];
    changes.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Horror'), findsNothing);
  });

  testWidgets('a row whose titles arrive while it is scrolled away, so not laid out, asks for more once it is back', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('admit-one-row-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final first = Completer<List<BaseItem>>();
    var asked = 0;
    final page = ScrollController();
    addTearDown(page.dispose);
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: JellyfinClient(serverUrl: 'http://pi:8096', deviceId: 'dev1', accessToken: 'tok', userId: 'u1', httpClient: MockClient((_) async => http.Response('', 404))),
      child: MaterialApp(
        theme: Ember.theme(),
        home: Scaffold(
          // the home page: a long list of rows, each kept alive once it has been built
          body: ListView(controller: page, children: [
            MediaRow(title: 'Horror', load: () => first.future, onOpen: (_) {}, more: () async {
              asked++;
              return asked == 1 ? const [BaseItem(id: 'm3', name: 'The Fog', type: 'Movie')] : const <BaseItem>[];
            }),
            for (var i = 0; i < 10; i++) SizedBox(height: 600, child: Text('row $i')),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    page.jumpTo(4000); // the row is kept alive, but no longer laid out
    await tester.pumpAndSettle();
    first.complete(films);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    page.jumpTo(0);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(asked, greaterThanOrEqualTo(1), reason: 'two titles do not fill the row: once laid out it asks for more');
    expect(find.text('The Fog'), findsWidgets);
  });
}
