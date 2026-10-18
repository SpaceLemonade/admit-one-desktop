// Names drawn on tiles shrink to fit whole words; a phone-sized preview of the channel grid.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/screens/channels_view.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/poster_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _names = ['Action', 'Adventure', 'Animation', 'Comedy', 'Crime', 'Documentary', 'Drama', 'Family', 'Fantasy', 'History', 'Horror', 'Music', 'Mystery', 'Romance', 'Science Fiction', 'Thriller', 'Action & Adventure', 'Sci-Fi & Fantasy', 'War & Politics', 'Western'];

void main() {
  setUpAll(() async {
    for (final (family, file) in [(Ember.titleFont, 'assets/fonts/BebasNeue-Regular.ttf')]) {
      final loader = FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(file).readAsBytesSync())));
      await loader.load();
    }
  });

  test('every word fits whole at the size chosen, and roomy tiles keep the full 30 px', () {
    expect(FittedLabel.fitSize('HORROR', 400), 30);
    for (final width in [80.0, 95.0, 110.0, 160.0]) {
      for (final name in _names.map((n) => n.toUpperCase())) {
        final size = FittedLabel.fitSize(name, width);
        final style = FittedLabel.styleAt(size);
        for (final word in name.split(' ')) {
          final w = (TextPainter(text: TextSpan(text: word, style: style), textDirection: TextDirection.ltr)..layout()).width;
          expect(w, lessThanOrEqualTo(width), reason: '$word at $size px in $width');
        }
        final lines = (TextPainter(text: TextSpan(text: name, style: style), textDirection: TextDirection.ltr)..layout(maxWidth: width)).computeLineMetrics().length;
        if (size > 11) expect(lines, lessThanOrEqualTo(2), reason: '$name at $size px in $width');
      }
    }
  });

  testWidgets('phone preview of the channel grid (written to ADMITONE_SHOT when set)', (tester) async {
    final out = Platform.environment['ADMITONE_SHOT'];
    tester.view.physicalSize = const Size(412 * 2.625, 915 * 2.625);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('admit-one-fit-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final client = JellyfinClient(
      serverUrl: 'http://pi:8096',
      deviceId: 'dev1',
      accessToken: 'tok',
      userId: 'u1',
      httpClient: MockClient((r) async {
        final body = switch (r.url.path) {
          '/Genres' => {'Items': [for (final (i, n) in _names.indexed) {'Id': 'g$i', 'Name': n, 'Type': 'Genre'}]},
          _ => {'Items': <Object>[], 'TotalRecordCount': 0},
        };
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
      }),
    );
    final key = GlobalKey();
    await tester.pumpWidget(AppScope(
      store: SessionStore(directory: dir),
      deviceId: 'dev1',
      client: client,
      child: MaterialApp(theme: Ember.theme(), home: RepaintBoundary(key: key, child: Scaffold(body: ChannelsView(onOpenItem: (_) {})))),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(FittedLabel), findsWidgets);
    if (out == null) return;
    await tester.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(out).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
