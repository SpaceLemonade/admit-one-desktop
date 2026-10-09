import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'api/api.dart';
import 'app/app_scope.dart';
import 'screens/home_screen.dart';
import 'theme/ember.dart';
import 'widgets/top_bar.dart';

const _defaultServer = 'http://192.0.2.10:8096';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final store = SessionStore();
  final deviceId = await store.deviceId();
  var session = await store.load();
  // Until the sign-in screen lands: BLOCKBUSTER_DEV_KEY=1 signs in with the laptop's API key.
  if (session == null && Platform.environment['BLOCKBUSTER_DEV_KEY'] == '1') {
    final key = File('${Platform.environment['HOME']}/.config/send-to-jellyfin/api-key').readAsStringSync().trim();
    session = Session(serverUrl: _defaultServer, userId: '43bae058534e488e9b94f26d672088c3', accessToken: key, userName: 'SpaceLemonade');
  }
  final client = session == null ? null : JellyfinClient.withSession(session, deviceId: deviceId);
  runApp(AppScope(store: store, deviceId: deviceId, client: client, child: const BlockbusterApp()));
}

class BlockbusterApp extends StatelessWidget {
  const BlockbusterApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return MaterialApp(
      title: 'Blockbuster',
      debugShowCheckedModeBanner: false,
      theme: Ember.theme(),
      home: ValueListenableBuilder<JellyfinClient?>(
        valueListenable: scope.client,
        builder: (context, client, _) => client == null ? const _NoSession() : const _Shell(),
      ),
    );
  }
}

/// Placeholder until the sign-in screen exists.
class _NoSession extends StatelessWidget {
  const _NoSession();

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(child: Text('NOT SIGNED IN', style: TextStyle(fontFamily: Ember.titleFont, fontSize: 48, color: Ember.accent))),
      );
}

/// The signed-in app: top-bar destinations and the title page are wired here.
class _Shell extends StatelessWidget {
  const _Shell();

  @override
  Widget build(BuildContext context) {
    return HomeScreen(
      onOpenItem: (item) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Title page coming: ${item.name}'))),
      onTopBar: (where) {
        if (where == TopBarItem.home) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${where.name} coming')));
      },
    );
  }
}
