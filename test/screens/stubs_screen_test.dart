// The Stubs page against a fake server: the year's recap, the stubs in order, and opening one.
//
// ADMITONE_PREVIEW=/path/to/file.png also saves a picture of the page, drawn with the app's own
// fonts (for looking at the design without opening a window).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/screens/stubs_screen.dart';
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
  setUp(() => dir = Directory.systemTemp.createTempSync('admit-one-stubs-'));
  tearDown(() => dir.deleteSync(recursive: true));

  final year = DateTime.now().year;
  Map<String, dynamic> film(String id, String name, String? watched, {int minutes = 100, List<String> genres = const []}) => {
    'Id': id,
    'Name': name,
    'Type': 'Movie',
    'RunTimeTicks': minutes * 60 * ticksPerSecond,
    'Genres': genres,
    'UserData': {'Played': true, 'LastPlayedDate': ?watched},
  };
  final played = [
    film('k', 'Krampus', '$year-10-14T23:55:00', minutes: 98, genres: ['Horror', 'Comedy']),
    film('t', 'TRON: Ares', '$year-10-13T22:00:00', minutes: 119, genres: ['Science Fiction', 'Action']),
    film('s', 'The Sixth Sense', '$year-10-12T21:00:00', minutes: 107, genres: ['Horror', 'Drama']),
    film('f', 'Frankenstein', '$year-10-10T20:38:00', minutes: 150, genres: ['Horror', 'Drama']),
    film('p', 'Pitch Perfect', '$year-02-09T19:46:00', minutes: 112, genres: ['Comedy', 'Music']),
    film('a', 'Alien', '${year - 1}-08-01T21:00:00', minutes: 117, genres: ['Horror', 'Science Fiction']),
  ];

  JellyfinClient client(List<Map<String, dynamic>> items) => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: 'tok',
    userId: 'u1',
    httpClient: MockClient((r) async {
      if (r.url.path != '/Items' || r.url.queryParameters['isPlayed'] != 'true') return http.Response('', 404);
      return http.Response(jsonEncode({'Items': items, 'TotalRecordCount': items.length}), 200, headers: {'content-type': 'application/json'});
    }),
  );

  Future<List<BaseItem>> show(WidgetTester tester, List<Map<String, dynamic>> items, {Size size = const Size(1440, 900)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <BaseItem>[];
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: client(items),
      child: MaterialApp(
        theme: Ember.theme(),
        // hosted as in the app: the shared bar sits outside the page
        home: RepaintBoundary(child: TopBarHost(child: StubsScreen(active: TopBarItem.home, onTopBar: (_) {}, onOpenItem: opened.add))),
      ),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets("the year's recap and every stub, newest first and numbered oldest first", (tester) async {
    await show(tester, played);
    expect(find.text('STUBS'), findsOneWidget);
    expect(find.text('6 films watched'), findsOneWidget);
    expect(find.text('$year SO FAR'), findsOneWidget);
    expect(find.text('5'), findsOneWidget); // films this year
    expect(find.text('10'), findsOneWidget); // 586 minutes ≈ 10 hours
    expect(find.text('HORROR'), findsOneWidget);
    expect(find.text('3'), findsOneWidget); // 12, 13, 14 October
    expect(find.text('KRAMPUS'), findsOneWidget);
    expect(find.text('No.\n000006'), findsOneWidget); // on the short end, over two lines
    final krampus = tester.getTopLeft(find.text('KRAMPUS'));
    final tron = tester.getTopLeft(find.text('TRON: ARES'));
    expect(tron.dx, greaterThan(krampus.dx), reason: 'the newest comes first');
    expect(find.textContaining('1h 38m'), findsOneWidget);
  });

  testWidgets('Enter on the focused stub opens its film; arrows move along', (tester) async {
    final opened = await show(tester, played);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(opened.single.name, 'TRON: Ares');
    await tester.tap(find.text('KRAMPUS'));
    expect(opened.last.name, 'Krampus');
  });

  testWidgets('nothing watched yet says so', (tester) async {
    await show(tester, const []);
    expect(find.text('NO STUBS YET'), findsOneWidget);
  });

  testWidgets('preview picture (only with ADMITONE_PREVIEW)', (tester) async {
    final out = Platform.environment['ADMITONE_PREVIEW'];
    if (out == null) return;
    await tester.runAsync(() async {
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
    await show(tester, played, size: const Size(1600, 900));
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(out).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
