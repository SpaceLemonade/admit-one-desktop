// Live: Roulette's picks and double-feature pairings against a real server, timed (a Raspberry Pi
// is slow to answer heavy lists). Nothing is played and nothing in the library changes.
//   ADMITONE_TEST_SERVER=http://jellyfin.local:8096 ADMITONE_TEST_TOKEN=... ADMITONE_TEST_USER=<user id> flutter test test/roulette_live_test.dart
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/roulette.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final env = Platform.environment;
  final server = (env['ADMITONE_TEST_SERVER'] ?? '').replaceAll(RegExp(r'/+$'), '');
  final token = env['ADMITONE_TEST_TOKEN'] ?? '';
  final user = env['ADMITONE_TEST_USER'] ?? '';
  final skip = server.isEmpty || token.isEmpty || user.isEmpty ? 'set ADMITONE_TEST_SERVER, ADMITONE_TEST_TOKEN and ADMITONE_TEST_USER to run' : null;

  test('five double features, each found within a few seconds', () async {
    final api = JellyfinClient(serverUrl: server, deviceId: 'admit-one-live-test', accessToken: token, userId: user);
    for (var i = 0; i < 5; i++) {
      final watch = Stopwatch()..start();
      final firsts = await roulettePool(api, filmsOnly: true, want: 30);
      expect(firsts, isNotEmpty);
      final pair = await findPairing(api, firsts.first);
      debugPrint('${firsts.first.name} + ${pair?.film.name} — ${pair?.reason} (${watch.elapsedMilliseconds} ms)');
      expect(pair, isNotNull);
      expect(pair!.film.id, isNot(firsts.first.id));
      expect(watch.elapsed, lessThan(const Duration(seconds: 8)));
    }
    api.close();
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));
}
