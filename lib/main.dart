import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'player/player_screen.dart';
import 'theme/ember.dart';

/// Blockbuster for the desktop. Step 1: prove playback. Run with
///   flutter run -d linux --dart-define=ITEM=`jellyfin item id` [--dart-define=TITLE=...]
/// It plays that item straight from the Pi through mpv, using the laptop's Jellyfin API key.
const _server = 'http://192.0.2.10:8096';
const _item = String.fromEnvironment('ITEM', defaultValue: '716f5426e4e4fc33b50a4338770c7ae5');
const _title = String.fromEnvironment('TITLE', defaultValue: '28 Years Later');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const BlockbusterApp());
}

class BlockbusterApp extends StatelessWidget {
  const BlockbusterApp({super.key});

  @override
  Widget build(BuildContext context) {
    final keyFile = File('${Platform.environment['HOME']}/.config/send-to-jellyfin/api-key');
    final key = keyFile.existsSync() ? keyFile.readAsStringSync().trim() : '';
    final url = '$_server/Videos/$_item/stream?static=true&api_key=$key';
    return MaterialApp(
      title: 'Blockbuster',
      debugShowCheckedModeBanner: false,
      theme: Ember.theme(),
      home: PlayerScreen(url: url, title: _title),
    );
  }
}
