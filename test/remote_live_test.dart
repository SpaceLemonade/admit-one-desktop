// Live: this app as one of the user's devices, against a real server. Two clients stand in for
// two devices: one keeps the live connection open (the "laptop"), the other sends it a title.
// Nothing is played and nothing in the library changes.
//   ADMITONE_TEST_SERVER=http://jellyfin.local:8096 ADMITONE_TEST_TOKEN=... ADMITONE_TEST_USER=<user id> flutter test test/remote_live_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/remote_control.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final env = Platform.environment;
  final server = (env['ADMITONE_TEST_SERVER'] ?? '').replaceAll(RegExp(r'/+$'), '');
  final token = env['ADMITONE_TEST_TOKEN'] ?? '';
  final user = env['ADMITONE_TEST_USER'] ?? '';
  final skip = server.isEmpty || token.isEmpty || user.isEmpty ? 'set ADMITONE_TEST_SERVER, ADMITONE_TEST_TOKEN and ADMITONE_TEST_USER to run' : null;

  Future<void> until(bool Function() ok, String what, {Duration within = const Duration(seconds: 30)}) async {
    final end = DateTime.now().add(within);
    while (!ok()) {
      if (DateTime.now().isAfter(end)) fail('timed out waiting until $what');
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  test('another device sees this one, and what it sends arrives as commands', () async {
    HttpOverrides.global = null; // the test binding blocks real network calls otherwise
    JellyfinClient device(String id, String name) => JellyfinClient(serverUrl: server, deviceId: id, deviceName: name, accessToken: token, userId: user, timeout: const Duration(seconds: 30));
    final laptop = device('admit-one-remote-test', 'Admit One remote test');
    final sender = device('admit-one-remote-sender', 'Admit One remote sender');
    final got = <RemoteCommand>[];
    final remote = RemoteControl(ValueNotifier<JellyfinClient?>(laptop))..start(onCommand: got.add);
    try {
      await until(() => remote.connected, 'the live connection is open');
      // Found by its device id rather than through playTargets(): with an API key for a token the
      // server lists the session under no user, which playTargets() rightly leaves out.
      Map<String, dynamic>? mine;
      final end = DateTime.now().add(const Duration(seconds: 30));
      while (mine == null && DateTime.now().isBefore(end)) {
        final r = await HttpClient().getUrl(Uri.parse('$server/Sessions?controllableByUserId=$user'));
        r.headers.set('Authorization', 'MediaBrowser Token="$token"');
        final all = jsonDecode(await (await r.close()).transform(utf8.decoder).join()) as List;
        mine = all.cast<Map<String, dynamic>>().where((x) {
          final caps = x['Capabilities'];
          return x['DeviceId'] == 'admit-one-remote-test' && x['SupportsRemoteControl'] == true && caps is Map && (caps['SupportedCommands'] as List? ?? const []).contains('DisplayContent');
        }).firstOrNull;
        if (mine == null) await Future<void>.delayed(const Duration(seconds: 1));
      }
      expect(mine, isNotNull, reason: 'the server lists this app as one that takes commands');
      final session = RemoteSession.fromJson(mine!);
      expect(session.canPlayVideo, isTrue);
      final seen = [session];

      final film = (await sender.items(recursive: true, includeItemTypes: const ['Movie'], limit: 1, lean: true)).items.single;
      await sender.playOn(seen.single.id, film.id, start: const Duration(minutes: 2));
      await until(() => got.whereType<RemotePlay>().isNotEmpty, 'the Play command arrives');
      final play = got.whereType<RemotePlay>().single;
      expect(play.itemIds, [film.id]);
      expect(play.start, const Duration(minutes: 2));

      final r = await HttpClient().postUrl(Uri.parse('$server/Sessions/${seen.single.id}/Playing/Pause'));
      r.headers.set('Authorization', 'MediaBrowser Client="Admit One", Device="Admit One remote sender", DeviceId="admit-one-remote-sender", Version="0.1", Token="$token"');
      expect((await r.close()).statusCode, inInclusiveRange(200, 299));
      await until(() => got.whereType<RemotePlaystate>().isNotEmpty, 'the Pause command arrives');
      expect(got.whereType<RemotePlaystate>().single.command, 'Pause');
    } finally {
      await remote.stop();
      laptop.close();
      sender.close();
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
}
