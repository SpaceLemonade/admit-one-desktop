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
  const genre = BaseItem(id: 'g1', name: 'Horror', type: 'BoxSet');
  const films = [BaseItem(id: 'm1', name: 'Alien', type: 'Movie'), BaseItem(id: 'm2', name: 'The Thing', type: 'Movie')];

  Future<List<BaseItem>> show(WidgetTester tester, {BaseItem? seeAll, List<BaseItem> items = films, Future<List<BaseItem>> Function()? load, Stream<Object?>? reloadOn}) async {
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
        home: Scaffold(body: MediaRow(title: 'Horror', load: load ?? () async => items, onOpen: opened.add, seeAll: seeAll, reloadOn: reloadOn)),
      ),
    ));
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('a genre row ends in See all, which opens the genre', (tester) async {
    final opened = await show(tester, seeAll: genre);
    expect(find.byType(PosterCard), findsNWidgets(3));
    await tester.tap(find.byType(PosterCard).last);
    expect(opened.single.id, 'g1');
  });

  testWidgets('other rows have no such card', (tester) async {
    await show(tester);
    expect(find.byType(PosterCard), findsNWidgets(2));
  });

  testWidgets('nor has a genre with nothing in it', (tester) async {
    await show(tester, seeAll: genre, items: const []);
    expect(find.byType(PosterCard), findsNothing);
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
}
