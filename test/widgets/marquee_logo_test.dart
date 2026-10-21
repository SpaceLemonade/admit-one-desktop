// The marquee logo and the splash it opens the app with.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/marquee_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader(Ember.titleFont)
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/BebasNeue-Regular.ttf').readAsBytesSync())));
    await loader.load();
  });

  testWidgets('the splash covers the app, then fades away and leaves it', (tester) async {
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => SplashCurtain(child: child!),
      home: const Text('the app'),
    ));
    expect(find.text('the app'), findsOneWidget); // starting underneath
    expect(find.byType(MarqueeLogo), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byType(MarqueeLogo), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(find.byType(MarqueeLogo), findsNothing);
    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('no splash when the system asks for less motion', (tester) async {
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: MaterialApp(
        builder: (context, child) => SplashCurtain(child: child!),
        home: const Text('the app'),
      ),
    ));
    expect(find.byType(MarqueeLogo), findsNothing);
    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('the logo is as wide as its sign and is read as Admit One', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Center(child: MarqueeLogo(height: 48))));
    expect(tester.getSize(find.byType(MarqueeLogo)), const Size(48 * MarqueeLogo.aspect, 48));
    expect(find.bySemanticsLabel('Admit One'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('preview: top bar sizes and the splash mid-chase (written to ADMITONE_SHOT when set)', (tester) async {
    final out = Platform.environment['ADMITONE_SHOT'];
    if (out == null) return;
    tester.view.physicalSize = const Size(700, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: ColoredBox(
        color: Ember.ground,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final h in [48.0, 40.0, 34.0]) Padding(padding: const EdgeInsets.only(bottom: 14), child: MarqueeLogo(height: h)),
                const MarqueeLogo(height: 168, reveal: 0.7, chase: 4, words: 1),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(out).writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
