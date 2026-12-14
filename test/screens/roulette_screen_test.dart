// The Roulette page against a fake server: a plain spin, filters, and a double feature.
//
// ADMITONE_PREVIEW_DIR=/some/folder also saves pictures of the page (with the app's own fonts).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/app/double_feature.dart';
import 'package:admit_one/screens/roulette_screen.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/top_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('admit-one-roulette-'));
  tearDown(() => dir.deleteSync(recursive: true));

  Map<String, dynamic> film(String id, String name, int year, int minutes, List<String> genres, String director) => {
    'Id': id,
    'Name': name,
    'Type': 'Movie',
    'ProductionYear': year,
    'RunTimeTicks': minutes * 60 * ticksPerSecond,
    'Genres': genres,
    'ImageTags': {'Primary': 'tag-$id'},
    'Overview': 'About $name.',
    'People': [
      {'Id': 'd-$director', 'Name': director, 'Type': 'Director'},
    ],
  };
  final library = [
    film('h', 'Halloween', 1978, 91, ['Horror'], 'John Carpenter'),
    film('t', 'The Thing', 1982, 109, ['Horror', 'Science Fiction'], 'John Carpenter'),
    film('a', 'Alien', 1979, 117, ['Horror', 'Science Fiction'], 'Ridley Scott'),
    film('p', 'Airplane!', 1980, 88, ['Comedy'], 'Jim Abrahams'),
    film('m', 'Moonstruck', 1987, 102, ['Comedy', 'Romance'], 'Norman Jewison'),
  ];
  final asked = <Uri>[];
  final userData = <String, Map<String, dynamic>>{}; // what the server says about each film's watching

  JellyfinClient client() => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: 'tok',
    userId: 'u1',
    httpClient: MockClient((r) async {
      asked.add(r.url);
      const json = {'content-type': 'application/json'};
      final q = r.url.queryParameters;
      switch (r.url.path) {
        case '/UserViews':
          return http.Response(jsonEncode({'Items': []}), 200, headers: json);
        case '/Genres':
          return http.Response(jsonEncode({'Items': [{'Id': 'g1', 'Name': 'Horror', 'Type': 'Genre'}, {'Id': 'g2', 'Name': 'Comedy', 'Type': 'Genre'}]}), 200, headers: json);
        case '/Items':
          var items = library;
          // the first film is always Halloween, so the test knows what pairs with it
          if (q['sortBy'] == 'Random' && q['genres'] == null && q['personIds'] == null) items = [library[0], ...library.skip(1)];
          if (q['personIds'] case final p?) items = [for (final f in library) if (p.split(',').contains((f['People'] as List).first['Id'])) f];
          if (q['genres'] case final g?) items = [for (final f in library) if ((f['Genres'] as List).any(g.split('|').contains)) f];
          if (!(q['fields'] ?? '').contains('People')) items = [for (final f in items) {...f}..remove('People')];
          return http.Response(jsonEncode({'Items': items, 'TotalRecordCount': items.length}), 200, headers: json);
      }
      if (r.url.pathSegments case ['Items', final id]) {
        // one film with its credits (the reel's films come without them)
        return http.Response(jsonEncode({...library.firstWhere((f) => f['Id'] == id), if (userData[id] != null) 'UserData': userData[id]}), 200, headers: json);
      }
      return http.Response('', 404);
    }),
  );

  Future<void> settle(WidgetTester tester, {int rounds = 8, Duration step = const Duration(milliseconds: 250)}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump(step);
    }
  }

  Future<void> show(WidgetTester tester) async {
    // posters can't load in a widget test (every picture request fails there): that's not what is tested
    final report = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.library == 'image resource service') return;
      report?.call(d);
    };
    addTearDown(() => FlutterError.onError = report);
    tester.view.physicalSize = const Size(1500, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: client(),
      child: MaterialApp(
        theme: Ember.theme(),
        home: RepaintBoundary(child: TopBarHost(child: RouletteScreen(onTopBar: (_) {}, onOpenItem: (_) {}))),
      ),
    ));
  }

  Future<void> preview(WidgetTester tester, String name) async {
    final folder = Platform.environment['ADMITONE_PREVIEW_DIR'];
    if (folder == null) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    await tester.runAsync(() async {
      final png = await (await boundary.toImage()).toByteData(format: ui.ImageByteFormat.png);
      File('$folder/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  setUpAll(() async {
    if (Platform.environment['ADMITONE_PREVIEW_DIR'] == null) return;
    for (final (family, files) in [
      (Ember.titleFont, ['BebasNeue-Regular.ttf']),
      (Ember.textFont, ['HankenGrotesk-Regular.ttf', 'HankenGrotesk-Medium.ttf', 'HankenGrotesk-Bold.ttf', 'HankenGrotesk-ExtraBold.ttf']),
    ]) {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync())));
      }
      await loader.load();
    }
  });

  testWidgets('a spin lands on a title; the length filter narrows what is asked for', (tester) async {
    await show(tester);
    await settle(tester, rounds: 30);
    expect(find.text('HALLOWEEN'), findsOneWidget);
    expect(find.text('Spin again'), findsOneWidget);
    await preview(tester, 'roulette-spin');

    asked.clear();
    await tester.tap(find.text('Any length'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Under 90 min').last);
    await settle(tester, rounds: 4);
    expect(asked.any((u) => u.path == '/Items' && u.queryParameters['limit'] == '120'), isTrue, reason: 'asks for extra to filter down');
    await settle(tester, rounds: 30);
    expect(find.text('Under 90 min'), findsOneWidget, reason: 'the chip shows the filter');
    // switch the filter off again for the other tests (filters are kept while the app runs)
    await tester.tap(find.text('Under 90 min'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Any length').last);
    await settle(tester, rounds: 30);
  });

  testWidgets('double feature: two spins, the pairing reason, then Play', (tester) async {
    await show(tester);
    await settle(tester, rounds: 4);
    await tester.tap(find.text('Double feature'));
    await settle(tester, rounds: 50);
    expect(find.text('FEATURE PRESENTATION'), findsOneWidget);
    expect(find.text('HALLOWEEN'), findsOneWidget);
    expect(find.text('THE THING'), findsOneWidget);
    expect(find.text('Both directed by John Carpenter'), findsOneWidget);
    expect(find.text('3 h 30 min with a 10-minute intermission'), findsOneWidget);
    expect(find.text('Play double feature'), findsOneWidget);
    await preview(tester, 'roulette-double');

    // Swap second keeps the first film
    await tester.tap(find.text('Swap second'));
    await settle(tester, rounds: 30);
    expect(find.text('HALLOWEEN'), findsOneWidget);
    expect(find.text('ALIEN'), findsOneWidget);
    expect(find.text('Both Horror, a year apart'), findsOneWidget);

    await tester.tap(find.text('Spin'));
    await settle(tester, rounds: 30);
  });

  testWidgets('mood preset chips appear in Spin mode and spin immediately on tap', (tester) async {
    await show(tester);
    await settle(tester, rounds: 30);
    for (final label in ['Any mood', 'Quick watch', 'Unwatched', '80s', '90s', 'Top rated', 'Date night', 'Late-night']) {
      expect(find.text(label), findsOneWidget);
    }

    asked.clear();
    await tester.tap(find.text('80s'));
    await settle(tester, rounds: 30);
    expect(asked.any((u) => u.path == '/Items' && (u.queryParameters['years'] ?? '').contains('1980')), isTrue);
    expect(find.text('THE THING'), findsOneWidget, reason: '1978 Halloween filtered out; 1982 The Thing wins');

    // Reset back to Any mood so static filter does not affect other tests
    await tester.tap(find.text('Any mood'));
    await settle(tester, rounds: 30);
  });

  group('carrying a double feature on', () {
    SavedEvening evening(EveningStage stage, {DateTime? savedAt, DateTime? stageStartedAt}) => SavedEvening(
      stage: stage,
      firstId: 'h',
      secondId: 't',
      reason: 'Both directed by John Carpenter',
      stageStartedAt: stageStartedAt ?? DateTime.now().subtract(const Duration(minutes: 40)),
      savedAt: savedAt ?? DateTime.now(),
    );
    void save(SavedEvening e) => EveningStore(directory: dir).save(EveningStore.keyFor(client()), e);
    SavedEvening? saved() => EveningStore(directory: dir).load(EveningStore.keyFor(client()));
    Future<void> openDouble(WidgetTester tester) async {
      await show(tester);
      await settle(tester, rounds: 4);
      await tester.tap(find.text('Double feature'));
      await settle(tester, rounds: 20);
    }
    Map<String, dynamic> watching(int minutes, {bool played = false}) => {'PlaybackPositionTicks': minutes * 60 * ticksPerSecond, 'Played': played};

    testWidgets('left part-way through the first film: the card says where, with Carry on and Spin again', (tester) async {
      save(evening(EveningStage.firstFilm));
      userData['h'] = watching(30);
      await openDouble(tester);
      expect(find.text('Stopped during Halloween at 30:00'), findsOneWidget);
      expect(find.text('Carry on'), findsOneWidget);
      expect(find.text('Spin again'), findsOneWidget);
      expect(find.text('Play double feature'), findsNothing);
      expect(find.text('Swap second'), findsNothing);
      expect(find.text('HALLOWEEN'), findsOneWidget);
      expect(find.text('THE THING'), findsOneWidget);
      await preview(tester, 'roulette-carry-on');
      expect(saved(), isNotNull, reason: 'seeing the card forgets nothing');
    });

    testWidgets('Spin again forgets the evening and spins', (tester) async {
      save(evening(EveningStage.firstFilm));
      userData['h'] = watching(30);
      await openDouble(tester);
      await tester.tap(find.text('Spin again'));
      await settle(tester, rounds: 50);
      expect(saved(), isNull);
      expect(find.text('Play double feature'), findsOneWidget);
      expect(find.textContaining('Stopped'), findsNothing);
    });

    testWidgets('the lobby and the intermission both read "Stopped at the intermission"', (tester) async {
      save(evening(EveningStage.intermission));
      await openDouble(tester);
      expect(find.text('Stopped at the intermission'), findsOneWidget);
      expect(find.text('Carry on'), findsOneWidget);
    });

    testWidgets('under the server\'s resume threshold it reads "near the start"', (tester) async {
      save(evening(EveningStage.secondFilm));
      userData['t'] = watching(3); // 3 of 109 minutes: no position would be kept, so none is shown
      await openDouble(tester);
      expect(find.text('Stopped near the start of The Thing'), findsOneWidget);
    });

    testWidgets('the second film watched through: the evening is over and a fresh spin starts', (tester) async {
      save(evening(EveningStage.secondFilm));
      userData['t'] = watching(104); // 95 %
      await openDouble(tester);
      await settle(tester, rounds: 30);
      expect(saved(), isNull);
      expect(find.textContaining('Stopped'), findsNothing);
      expect(find.text('Play double feature'), findsOneWidget);
    });

    testWidgets('an evening more than 12 hours old is forgotten', (tester) async {
      save(evening(EveningStage.firstFilm, savedAt: DateTime.now().subtract(const Duration(hours: 13))));
      userData['h'] = watching(30);
      await openDouble(tester);
      await settle(tester, rounds: 30);
      expect(saved(), isNull);
      expect(find.textContaining('Stopped'), findsNothing);
    });

    testWidgets('an evening saved for another user is not offered', (tester) async {
      EveningStore(directory: dir).save('http://pi:8096|someone-else', evening(EveningStage.firstFilm));
      await openDouble(tester);
      await settle(tester, rounds: 30);
      expect(find.textContaining('Stopped'), findsNothing);
    });
  });
}
