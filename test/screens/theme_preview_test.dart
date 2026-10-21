// Pictures of the themes, drawn off screen with the app's own fonts: only with
// ADMITONE_THEME_PREVIEW=/some/folder, which receives settings-<theme>.png (the Theme section) and
// home-<theme>.png (the home page against a pretend server, without pictures) for every preset,
// plus settings-custom.png. Nothing is checked; the pictures are for looking at.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/app/settings.dart';
import 'package:admit_one/screens/home_screen.dart';
import 'package:admit_one/screens/settings_screen.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/theme/palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final out = Platform.environment['ADMITONE_THEME_PREVIEW'];

  JellyfinClient client() => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: 'tok',
    userId: 'u1',
    userName: 'Sam Carter',
    httpClient: MockClient((r) async {
      Object body = {'Items': <Object>[], 'TotalRecordCount': 0};
      final films = [for (final (i, n) in ['Alien', 'The Thing', 'Heat', 'Jaws', 'Gremlins', 'Arrival', 'Tron'].indexed) {'Id': 'm$i', 'Name': n, 'Type': 'Movie', 'ProductionYear': 1980 + i, 'UserData': {'Played': false}}];
      switch (r.url.path) {
        case '/Items':
          body = {'Items': films, 'TotalRecordCount': films.length};
        case '/UserItems/Resume' || '/Users/u1/Items/Resume':
          body = {'Items': [{...films[1], 'UserData': {'PlaybackPositionTicks': 30000000000, 'PlayedPercentage': 40}}], 'TotalRecordCount': 1};
        case '/Genres':
          body = {'Items': [{'Id': 'g1', 'Name': 'Horror', 'Type': 'Genre'}, {'Id': 'g2', 'Name': 'Sci-Fi', 'Type': 'Genre'}]};
        case '/UserViews' || '/Items/Latest':
          body = const <Object>[];
        case '/Users/u1':
          body = {'Id': 'u1', 'Configuration': <String, Object>{}};
        case '/DisplayPreferences/admitone':
          body = {'Id': 'admitone', 'CustomPrefs': <String, Object>{}};
      }
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    }),
  );

  Future<void> fonts(WidgetTester tester) => tester.runAsync(() async {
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

  Future<void> picture(WidgetTester tester, Settings settings, Widget page, String name, {Finder? scrollTo}) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Ember.palette = settings.palette;
    addTearDown(() => Ember.palette = Palette.ember);
    final dir = Directory.systemTemp.createTempSync('admit-one-theme-');
    addTearDown(() => dir.deleteSync(recursive: true));
    await tester.pumpWidget(RepaintBoundary(
      child: AppScope(store: SessionStore(directory: dir), deviceId: 'dev1', client: client(), settings: settings, child: MaterialApp(debugShowCheckedModeBanner: false, theme: Ember.theme(), home: page)),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 300));
    }
    if (scrollTo != null) {
      await tester.ensureVisible(scrollTo);
      await tester.pumpAndSettle();
    }
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  for (final preset in themePresets) {
    testWidgets('pictures of ${preset.name} (only with ADMITONE_THEME_PREVIEW)', (tester) async {
      if (out == null) return;
      await fonts(tester);
      final s = Settings()..choosePreset(preset);
      await picture(tester, s, const SettingsScreen(), 'settings-${preset.id}', scrollTo: find.text('Rental Night'));
      await picture(tester, Settings()..choosePreset(preset), HomeScreen(onOpenItem: (_) {}, onTopBar: (_) {}), 'home-${preset.id}');
    });
  }

  testWidgets('picture of a custom theme (only with ADMITONE_THEME_PREVIEW)', (tester) async {
    if (out == null) return;
    await fonts(tester);
    final s = Settings()..chooseCustom(main: customMainColors[7], accent: customAccentColors[10]);
    await picture(tester, s, const SettingsScreen(), 'settings-custom', scrollTo: find.text('Accent colour'));
  });
}
