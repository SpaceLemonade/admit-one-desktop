// Explore tab, DriveGauge, SeerrRequestDialog, TitleScreen Seerr shelf, and PostWatchScreen.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/screens/explore_screen.dart';
import 'package:admit_one/screens/post_watch_screen.dart';
import 'package:admit_one/screens/title_screen.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/drive_gauge.dart';
import 'package:admit_one/widgets/seerr_modal.dart';
import 'package:admit_one/widgets/seerr_shelf.dart';
import 'package:admit_one/widgets/top_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('admit-one-explore-'));
  tearDown(() => dir.deleteSync(recursive: true));

  const tb = 1099511627776;

  JellyfinClient jfClient({bool hasKey = true, int usedTb = 3, List<String>? log}) => JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'dev1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((r) async {
          log?.add('${r.method} ${r.url.path}?${r.url.query}');
          return switch (r.url.path) {
            '/DisplayPreferences/admitone' => http.Response(
                jsonEncode({'CustomPrefs': hasKey ? {'seerrKey': 'k-test'} : {}}),
                200,
              ),
            '/System/Info/Storage' => http.Response(
                jsonEncode({
                  'Libraries': [
                    {
                      'Folders': [
                        {'UsedSpace': usedTb * tb, 'FreeSpace': (5 - usedTb) * tb},
                      ],
                    },
                  ],
                }),
                200,
              ),
            '/Items/m1' => http.Response(
                jsonEncode({
                  'Id': 'm1',
                  'Name': 'Alien',
                  'Type': 'Movie',
                  'ProductionYear': 1979,
                  'ProviderIds': {'Tmdb': '348'},
                }),
                200,
              ),
            '/Items/m1/Similar' => http.Response(
                jsonEncode({
                  'Items': [{'Id': 'm2', 'Name': 'Aliens', 'Type': 'Movie'}],
                }),
                200,
              ),
            _ => http.Response(jsonEncode({'Items': [], 'TotalRecordCount': 0}), 200),
          };
        }),
      );

  SeerrClient seerrMock(JellyfinClient api, {List<Map<String, Object?>>? requested}) => SeerrClient(
        api,
        httpClient: MockClient((r) async {
          if (r.url.path == '/api/v1/request' && r.method == 'POST') {
            requested?.add(jsonDecode(r.body) as Map<String, Object?>);
            return http.Response(jsonEncode({'id': 1}), 201);
          }
          return switch (r.url.path) {
            '/api/v1/discover/movies' => http.Response(
                jsonEncode({
                  'results': [
                    {
                      'id': 550,
                      'title': 'Fight Club',
                      'releaseDate': '1999-10-15',
                      'voteAverage': 8.4,
                      'mediaInfo': {'status': 5, 'jellyfinMediaId': 'jf-550'},
                    },
                  ],
                }),
                200,
              ),
            '/api/v1/discover/tv' => http.Response(
                jsonEncode({
                  'results': [
                    {'id': 1399, 'name': 'Severance', 'firstAirDate': '2022-02-18', 'voteAverage': 8.7},
                  ],
                }),
                200,
              ),
            '/api/v1/discover/trending' => http.Response(
                jsonEncode({
                  'results': [
                    {'id': 603, 'mediaType': 'movie', 'title': 'The Matrix', 'releaseDate': '1999-03-31', 'voteAverage': 8.2},
                  ],
                }),
                200,
              ),
            '/api/v1/search' => http.Response(
                jsonEncode({
                  'results': [
                    {'id': 157336, 'mediaType': 'movie', 'title': 'Interstellar', 'releaseDate': '2014-11-05', 'voteAverage': 8.6},
                  ],
                }),
                200,
              ),
            '/api/v1/tv/1399' => http.Response(
                jsonEncode({
                  'id': 1399,
                  'name': 'Severance',
                  'firstAirDate': '2022-02-18',
                  'numberOfSeasons': 2,
                  'overview': 'Outies and innies.',
                  'seasons': [
                    {'seasonNumber': 1, 'name': 'Season 1', 'episodeCount': 9},
                    {'seasonNumber': 2, 'name': 'Season 2', 'episodeCount': 10},
                  ],
                  'mediaInfo': {
                    'status': 4,
                    'seasons': [{'seasonNumber': 1, 'status': 5}],
                  },
                }),
                200,
              ),
            '/api/v1/movie/550' => http.Response(
                jsonEncode({
                  'id': 550,
                  'title': 'Fight Club',
                  'overview': 'Soap.',
                  'runtime': 139,
                  'mediaInfo': {'status': 5, 'jellyfinMediaId': 'jf-550'},
                }),
                200,
              ),
            '/api/v1/movie/348/recommendations' => http.Response(
                jsonEncode({
                  'results': [
                    {'id': 87101, 'title': 'Terminator Genisys', 'releaseDate': '2015-07-01', 'voteAverage': 5.9},
                    {'id': 1091, 'title': 'The Thing', 'releaseDate': '1982-06-25', 'voteAverage': 8.1},
                  ],
                }),
                200,
              ),
            _ => http.Response(jsonEncode({'results': []}), 200),
          };
        }),
      );

  Future<void> pumpApp(WidgetTester tester, Widget child, JellyfinClient api) async {
    tester.view.physicalSize = const Size(1440, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        store: SessionStore(directory: dir),
        deviceId: 'dev1',
        client: api,
        child: MaterialApp(
          theme: Ember.theme(),
          home: TopBarHost(child: child),
        ),
      ),
    );
  }

  testWidgets('TopBar shows Explore pill between library pills and Search', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TopBarItem? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: Ember.theme(),
        home: Scaffold(
          body: TopBar(
            active: TopBarItem.explore,
            libraries: const [BarLibrary(id: 'l1', name: 'Movies'), BarLibrary(id: 'l2', name: 'Shows')],
            trailing: const SizedBox.shrink(),
            onSelect: (t) => picked = t,
          ),
        ),
      ),
    );
    final showsX = tester.getTopLeft(find.text('Shows')).dx;
    final exploreX = tester.getTopLeft(find.text('Explore')).dx;
    final searchX = tester.getTopLeft(find.text('Search')).dx;
    expect(exploreX, greaterThan(showsX));
    expect(exploreX, lessThan(searchX));
    await tester.tap(find.text('Explore'));
    expect(picked, TopBarItem.explore);
  });

  testWidgets('ExploreScreen handles unconfigured Seerr cleanly', (tester) async {
    final api = jfClient(hasKey: false);
    final seerr = seerrMock(api);
    await pumpApp(
      tester,
      ExploreScreen(onOpenItem: (_) {}, onTopBar: (_) {}, seerrClient: seerr),
      api,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Seerr is not connected yet'), findsOneWidget);
    expect(find.byType(DriveGauge), findsOneWidget);
  });

  testWidgets('ExploreScreen renders shelves, DriveGauge, search + Clear, and TV/Movie modals', (tester) async {
    final api = jfClient(hasKey: true, usedTb: 4);
    final posted = <Map<String, Object?>>[];
    final seerr = seerrMock(api, requested: posted);
    final opened = <BaseItem>[];

    await pumpApp(
      tester,
      ExploreScreen(onOpenItem: opened.add, onTopBar: (_) {}, seerrClient: seerr),
      api,
    );
    await tester.pumpAndSettle();

    expect(find.text('MEDIA DRIVE'), findsOneWidget);
    expect(find.textContaining('1.00 TB free'), findsOneWidget);
    expect(find.text('Popular movies'), findsOneWidget);
    expect(find.text('Popular TV shows'), findsOneWidget);
    expect(find.text('Trending now'), findsOneWidget);
    expect(find.text('Fight Club'), findsOneWidget);
    expect(find.text('IN LIBRARY'), findsOneWidget);
    expect(find.text('Severance'), findsOneWidget);
    expect(find.text('TV'), findsWidgets);
    expect(find.text('FILM'), findsWidgets);

    // Search + Clear button
    await tester.enterText(find.byType(TextField), 'interstellar');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Results for "interstellar"'), findsOneWidget);
    expect(find.text('Interstellar'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Interstellar'), findsNothing);
    expect(find.text('Clear'), findsNothing);

    // Open Fight Club (In Library) -> Open in Library
    await tester.tap(find.text('Fight Club'));
    await tester.pumpAndSettle();
    expect(find.byType(SeerrRequestDialog), findsOneWidget);
    expect(find.text('Open in Library'), findsOneWidget);
    await tester.tap(find.text('Open in Library'));
    await tester.pumpAndSettle();
    expect(opened.single.id, 'jf-550');

    // Open Severance (TV) -> season chips & 1-click Request
    await tester.tap(find.text('Severance'));
    await tester.pumpAndSettle();
    expect(find.text('S1 ✓'), findsOneWidget);
    expect(find.text('S2'), findsOneWidget);
    await tester.tap(find.text('Request Selected Seasons'));
    await tester.pumpAndSettle();
    expect(posted.single, {'mediaType': 'tv', 'mediaId': 1399, 'seasons': [2]});
  });

  testWidgets('TitleScreen requests ProviderIds and shows Seerr recommendations shelf when configured', (tester) async {
    final log = <String>[];
    final api = jfClient(hasKey: true, log: log);
    SeerrClient.attach(api, seerrMock(api));

    await pumpApp(
      tester,
      TitleScreen(
        const BaseItem(id: 'm1', name: 'Alien', type: 'Movie'),
        play: (_, _, {fromStart = false}) async {},
        trailer: (_, _) async {},
      ),
      api,
    );
    await tester.pumpAndSettle();

    expect(log.any((u) => u.startsWith('GET /Items/m1?') && u.contains('ProviderIds')), isTrue);
    expect(find.text('More like this'), findsOneWidget);
    expect(find.text('Discover similar · Request via Seerr'), findsOneWidget);
    expect(find.text('The Thing'), findsOneWidget);
  });

  testWidgets('TitleScreen skips Seerr shelf quietly when unconfigured', (tester) async {
    final api = jfClient(hasKey: false);
    SeerrClient.attach(api, seerrMock(api));

    await pumpApp(
      tester,
      TitleScreen(
        const BaseItem(id: 'm1', name: 'Alien', type: 'Movie'),
        play: (_, _, {fromStart = false}) async {},
        trailer: (_, _) async {},
      ),
      api,
    );
    await tester.pumpAndSettle();

    expect(find.text('More like this'), findsOneWidget);
    expect(find.text('Discover similar · Request via Seerr'), findsNothing);
  });

  testWidgets('DriveGauge renders warn (>82%) and crit (>92%) levels cleanly', (tester) async {
    const warn = DriveStorage(
      usedBytes: 4300,
      freeBytes: 700,
      totalBytes: 5000,
      pct: 86.0,
      usedText: '4.30 TB',
      freeText: '700 GB',
      totalText: '5.00 TB',
      level: DriveLevel.warn,
    );
    const crit = DriveStorage(
      usedBytes: 4700,
      freeBytes: 300,
      totalBytes: 5000,
      pct: 94.0,
      usedText: '4.70 TB',
      freeText: '300 GB',
      totalText: '5.00 TB',
      level: DriveLevel.crit,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: Ember.theme(),
        home: const Scaffold(
          body: Column(
            children: [
              DriveGauge(storage: warn),
              DriveGauge(storage: crit),
            ],
          ),
        ),
      ),
    );
    expect(find.textContaining('700 GB free'), findsOneWidget);
    expect(find.textContaining('300 GB free'), findsOneWidget);
  });

  testWidgets('PostWatchScreen renders recommendations and DriveGauge', (tester) async {
    final api = jfClient(hasKey: true, usedTb: 4);
    final seerr = seerrMock(api);
    await pumpApp(
      tester,
      PostWatchScreen(
        title: 'Alien',
        mediaType: 'movie',
        tmdbId: 348,
        seerr: seerr,
      ),
      api,
    );
    await tester.pumpAndSettle();

    expect(find.text('Because you watched Alien'), findsOneWidget);
    expect(find.text('MEDIA DRIVE'), findsOneWidget);
    expect(find.text('Similar films to watch or request'), findsOneWidget);
    expect(find.text('The Thing'), findsOneWidget);
    expect(find.byType(SeerrShelf), findsOneWidget);
  });
}
