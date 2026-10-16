// The channel picker: a tile per genre; a channel with nothing in it says so.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/screens/channels_view.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/poster_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('a tile for each genre; an empty one says there is nothing to play', (tester) async {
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
    expect(find.byType(PosterCard), findsNWidgets(2));
    await tester.tap(find.byType(PosterCard).last);
    await tester.pumpAndSettle();
    expect(find.text('Nothing to play on Western.'), findsOneWidget);
  });
}
