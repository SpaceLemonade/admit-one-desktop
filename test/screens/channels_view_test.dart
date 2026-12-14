// The live broadcast channel picker: wide 16:9 cards with live schedule, and an empty one says there is nothing to play.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/screens/channels_view.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('a broadcast card for each genre; an empty one says there is nothing to play', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('admit-one-channels-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final client = JellyfinClient(
      serverUrl: 'http://pi:8096',
      deviceId: 'dev1',
      accessToken: 'tok',
      userId: 'u1',
      httpClient: MockClient((r) async {
        final body = switch (r.url.path) {
          '/UserViews' => {'Items': <Object>[]},
          '/Genres' => {'Items': [{'Id': 'g1', 'Name': 'Horror', 'Type': 'Genre'}, {'Id': 'g2', 'Name': 'Western', 'Type': 'Genre'}]},
          '/Items' when r.url.queryParameters['genres'] == 'Horror' => {
            'Items': [
              {'Id': 'm1', 'Name': 'Alien', 'Type': 'Movie', 'ProductionYear': 1979, 'RunTimeTicks': 70200000000},
              {'Id': 'm2', 'Name': 'The Thing', 'Type': 'Movie', 'ProductionYear': 1982, 'RunTimeTicks': 65400000000},
            ],
            'TotalRecordCount': 2,
          },
          _ => {'Items': <Object>[], 'TotalRecordCount': 0},
        };
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
      }),
    );
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: client,
      child: MaterialApp(theme: Ember.theme(), home: Scaffold(body: ChannelsView(onOpenItem: (_) {}))),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(BroadcastChannelCard), findsNWidgets(2));
    expect(find.text('CH 01 · HORROR'), findsOneWidget);
    expect(find.text('CH 02 · WESTERN'), findsOneWidget);
    expect(find.text('● LIVE'), findsNWidgets(2));
    expect(find.textContaining('m left'), findsOneWidget);
    expect(find.textContaining('Up next '), findsOneWidget);
    expect(find.text('Series channel · Ready to play'), findsOneWidget);

    await tester.tap(find.byType(BroadcastChannelCard).last);
    await tester.pumpAndSettle();
    expect(find.text('Nothing to play on Western.'), findsOneWidget);
  });
}
