// The phone layout (phoneLayout = true) at a phone's size, against a fake server: pages fit the
// width with nothing overflowing, Play spans the screen, grids are three across.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/app/form_factor.dart';
import 'package:admit_one/screens/library_screen.dart';
import 'package:admit_one/screens/settings_screen.dart';
import 'package:admit_one/screens/title_screen.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/ember_button.dart';
import 'package:admit_one/widgets/poster_card.dart';
import 'package:admit_one/widgets/top_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('admit-one-phone-');
    phoneLayout = true;
  });
  tearDown(() {
    phoneLayout = false;
    dir.deleteSync(recursive: true);
  });

  const width = 412.0;
  Map<String, dynamic> film(String id, String name) => {
        'Id': id, 'Name': name, 'Type': 'Movie', 'ProductionYear': 1979, 'OfficialRating': 'R', 'RunTimeTicks': 70200000000, 'CommunityRating': 8.5,
        'Overview': 'In space no one can hear you scream. ' * 4, 'Genres': ['Horror', 'Science Fiction'], 'ImageTags': {'Primary': 'p-$id'},
        'UserData': {'PlaybackPositionTicks': 35100000000, 'PlayedPercentage': 50, 'Played': false},
        'MediaStreams': [{'Index': 0, 'Type': 'Video', 'Width': 3840}, {'Index': 1, 'Type': 'Audio', 'Channels': 6}],
        'MediaSources': [{'Id': 'src-$id'}],
      };
  final library = [for (var i = 0; i < 9; i++) film('m$i', 'Film $i')];

  JellyfinClient client() => JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'dev1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((r) async {
          const json = {'content-type': 'application/json'};
          final body = switch (r.url.path) {
            '/Items' => {'Items': library, 'TotalRecordCount': library.length},
            '/Items/m0' => library[0],
            '/Items/m0/Similar' => {'Items': library.skip(1).toList()},
            '/Items/m0/LocalTrailers' => [{'Id': 't1', 'Name': 'Trailer', 'Type': 'Trailer'}],
            _ => <Object>[],
          };
          return http.Response(jsonEncode(body), 200, headers: json);
        }),
      );

  Future<void> show(WidgetTester tester, Widget screen) async {
    // posters can't load in a widget test: that's not what is tested
    final report = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.library == 'image resource service') return;
      report?.call(d);
    };
    addTearDown(() => FlutterError.onError = report);
    tester.view.physicalSize = const Size(width, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: client(),
      child: MaterialApp(theme: Ember.theme(), home: TopBarHost(child: screen)),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('title page: one column, Play across the width, the other buttons under it', (tester) async {
    final played = <String>[];
    await show(
      tester,
      TitleScreen(
        const BaseItem(id: 'm0', name: 'Film 0', type: 'Movie'),
        play: (context, item, {fromStart = false}) async => played.add(item.id),
        trailer: (context, item) async {},
      ),
    );
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
    final play = find.widgetWithText(EmberButton, 'Resume');
    expect(play, findsOneWidget);
    expect(tester.getSize(play).width, closeTo(width - 32, 1), reason: 'Play spans the page, inside the 16 px margins');
    expect(tester.getTopLeft(find.widgetWithText(EmberButton, 'Start over')).dy, greaterThan(tester.getBottomLeft(play).dy), reason: 'the rest sit under it');
    await tester.tap(play);
    await tester.pump();
    expect(played, ['m0']);
  });

  testWidgets('library: three posters across, no captions under them', (tester) async {
    await show(tester, LibraryScreen(parent: const BaseItem(id: 'lib', name: 'Movies', type: 'CollectionFolder', collectionType: 'movies'), active: TopBarItem.library, onOpenItem: (_) {}, onTopBar: (_) {}));
    expect(tester.takeException(), isNull);
    final cards = find.byType(PosterCard);
    final rows = <double>{for (var i = 0; i < 3; i++) tester.getTopLeft(cards.at(i)).dy};
    expect(rows, hasLength(1), reason: 'the first three share a row');
    expect(tester.getTopLeft(cards.at(3)).dy, greaterThan(rows.single), reason: 'the fourth starts the next one');
    expect(find.text('Film 0'), findsNothing, reason: 'a phone shows the posters without captions');
  });

  testWidgets('settings: fits the width, no window setting on a phone', (tester) async {
    await show(tester, const SettingsScreen());
    expect(tester.takeException(), isNull);
    expect(find.text('Start fullscreen'), findsNothing);
    expect(find.text('Audio delay'), findsOneWidget);
  });
}
