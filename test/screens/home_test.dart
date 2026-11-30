// Home: the My List row and "Hide watched in home rows", against a pretend server.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/app/settings.dart';
import 'package:admit_one/screens/home_screen.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/poster_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  late Set<String> favourites; // ids
  late Set<String> watched;
  late List<Map<String, String>> asked; // query of every /Items request
  setUp(() {
    dir = Directory.systemTemp.createTempSync('admit-one-home-');
    favourites = {};
    watched = {'m2'};
    asked = [];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  const films = {'m1': 'Alien', 'm2': 'The Thing', 'm3': 'Heat'};
  Map<String, Object> film(String id) => {'Id': id, 'Name': films[id]!, 'Type': 'Movie', 'UserData': {'Played': watched.contains(id), 'IsFavorite': favourites.contains(id)}};
  Map<String, Object> page(Iterable<String> ids) => {'Items': [for (final id in ids) film(id)], 'TotalRecordCount': ids.length};

  JellyfinClient client() => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: 'tok',
    userId: 'u1',
    httpClient: MockClient((r) async {
      final q = r.url.queryParameters;
      Object? body;
      switch ((r.method, r.url.path)) {
        case ('GET', '/Items'):
          asked.add(q);
          // asked for by id: those, in the order asked
          var ids = q['ids'] != null ? q['ids']!.split(',') : films.keys.where((id) => q['isFavorite'] != 'true' || favourites.contains(id));
          if (q['isPlayed'] == 'false') ids = ids.where((id) => !watched.contains(id));
          body = page(ids);
        case ('GET', '/Shows/NextUp'):
          body = {'Items': [{'Id': 'e1', 'Name': 'Pilot', 'Type': 'Episode', 'SeriesName': 'Monarch', 'SeriesId': 's1'}], 'TotalRecordCount': 1};
        case ('GET', '/Genres'):
          body = {'Items': [{'Id': 'g1', 'Name': 'Horror', 'Type': 'Genre'}]};
        case ('GET', '/UserViews' || '/Items/Latest'):
          body = const <Object>[];
        case ('POST', final p) when p.startsWith('/UserFavoriteItems/'):
          favourites.add(p.split('/').last);
        case ('POST', final p) when p.startsWith('/UserPlayedItems/'):
          watched.add(p.split('/').last);
        default:
          body = {'Items': <Object>[], 'TotalRecordCount': 0};
      }
      return http.Response(body == null ? '' : jsonEncode(body), body == null ? 204 : 200, headers: {'content-type': 'application/json'});
    }),
  );

  Future<(JellyfinClient, Settings)> show(WidgetTester tester, {Settings? settings}) async {
    tester.view.physicalSize = const Size(1440, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = client();
    final s = settings ?? Settings();
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: c,
      settings: s,
      child: MaterialApp(theme: Ember.theme(), home: HomeScreen(onOpenItem: (_) {}, onTopBar: (_) {})),
    ));
    await tester.pumpAndSettle();
    return (c, s);
  }

  List<String> rowTitles(WidgetTester tester) => {
    for (final t in tester.widgetList<Text>(find.byType(Text)))
      if (const {'Continue watching', 'Next up', 'My List', 'Horror'}.contains(t.data)) t.data!,
  }.toList(); // in page order, each once

  int cards(WidgetTester tester, String name) => tester.widgetList<PosterCard>(find.byType(PosterCard)).where((p) => p.item.name == name).length;

  testWidgets('My List is hidden with no favourites, and appears after Next up once there is one', (tester) async {
    final (c, _) = await show(tester);
    expect(find.text('My List'), findsNothing);
    await tester.runAsync(() => c.setFavorite('m3', true));
    await tester.pumpAndSettle();
    expect(find.text('My List'), findsOneWidget);
    final titles = rowTitles(tester);
    expect(titles, ['Next up', 'My List', 'Horror'], reason: 'nothing to resume, so Continue watching is hidden');
    expect(titles.indexOf('My List'), lessThan(titles.indexOf('Horror')));
    final myList = asked.lastWhere((q) => q['isFavorite'] == 'true');
    expect(myList['includeItemTypes'], 'Movie,Series');
    expect(myList.containsKey('isPlayed'), isFalse);
  });

  testWidgets('hide watched: My List and genre rows ask for unwatched only; switching it fetches them again', (tester) async {
    favourites = {'m1', 'm2'};
    final (c, s) = await show(tester);
    expect(cards(tester, 'The Thing'), 2, reason: 'watched, but shown: the setting is off');
    asked.clear();
    s.hideWatchedInRows = true;
    await tester.pumpAndSettle();
    expect(asked.where((q) => q['isFavorite'] == 'true').single['isPlayed'], 'false');
    expect(asked.where((q) => q['genres'] == 'Horror').single['isPlayed'], 'false');
    expect(cards(tester, 'The Thing'), 0);
    expect(cards(tester, 'Alien'), 2);
    await tester.runAsync(() => c.markPlayed('m1'));
    await tester.pumpAndSettle();
    expect(cards(tester, 'Alien'), 1, reason: 'gone from My List at once; the shuffled genre row keeps its order until next time');
  });

  testWidgets('Continue watching and Next up never ask about watched marks', (tester) async {
    final s = Settings()..hideWatchedInRows = true;
    await show(tester, settings: s);
    expect(asked.where((q) => q['isFavorite'] != 'true' && q['genres'] == null && q['ids'] == null && q['sortBy'] != 'Random'), isEmpty, reason: 'every /Items request on this page is My List, a genre, or the random hero');
  });
}
