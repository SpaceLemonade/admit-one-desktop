// Against a real Cast device and a real Jellyfin server. Runs only when these are set:
//   ADMITONE_TEST_CAST     the device, host[:port] (for the Android TV emulator:
//                          `adb forward tcp:8009 tcp:8009`, then 127.0.0.1)
//   ADMITONE_TEST_SERVER   the server's address, reachable from the device too
//   ADMITONE_TEST_TOKEN    a signed-in user's access token (or an API key plus ADMITONE_TEST_USER_ID)
// It plays an unwatched film for a few seconds near its start and stops, which leaves no resume
// point behind. ADMITONE_TEST_CAST_ITEM picks the film (an item id); ADMITONE_TEST_CAST_HEVC=<id>
// also casts that HEVC film and expects it to end up playing, one way or another.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/cast/cast_channel.dart';
import 'package:admit_one/cast/cast_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  final env = Platform.environment;
  final target = env['ADMITONE_TEST_CAST'] ?? '';
  final server = (env['ADMITONE_TEST_SERVER'] ?? '').replaceAll(RegExp(r'/+$'), '');
  final token = env['ADMITONE_TEST_TOKEN'] ?? '';
  final skip = target.isEmpty || server.isEmpty || token.isEmpty ? 'set ADMITONE_TEST_CAST, ADMITONE_TEST_SERVER and ADMITONE_TEST_TOKEN to run' : null;

  late JellyfinClient api;
  late CastController cast;
  late CastDevice device;

  Future<void> until(bool Function() ok, String what, {Duration within = const Duration(seconds: 45)}) async {
    final end = DateTime.now().add(within);
    while (!ok()) {
      if (DateTime.now().isAfter(end)) fail('timed out waiting until $what (error: ${cast.error}, position ${cast.position}, playing ${cast.playing}, active ${cast.active})');
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  setUpAll(() async {
    if (skip != null) return;
    HttpOverrides.global = null; // the test binding blocks real network calls otherwise
    api = JellyfinClient(serverUrl: server, deviceId: 'admit-one-cast-test', deviceName: 'Admit One cast test', accessToken: token, timeout: const Duration(seconds: 30));
    final me = await http.get(Uri.parse('$server/Users/Me'), headers: {'Authorization': 'MediaBrowser Token="$token"'});
    // a user's own token knows who it is; an API key does not, so the user's id must be given
    api.userId = me.statusCode == 200 ? (jsonDecode(me.body) as Map<String, dynamic>)['Id'] as String : env['ADMITONE_TEST_USER_ID'];
    if (api.userId == null) fail('the token is an API key: also set ADMITONE_TEST_USER_ID');
    final parts = target.split(':');
    device = CastDevice(name: 'Test device', host: parts[0], port: parts.length > 1 ? int.parse(parts[1]) : 8009);
    cast = CastController();
  });

  tearDownAll(() async {
    if (skip != null || api.userId == null) return;
    await cast.disconnect();
  });

  test('connect, play, pause, seek, volume, stop', () async {
    await cast.connect(device);
    expect(cast.error, isNull);
    expect(cast.connected, isTrue);

    BaseItem? item;
    final wanted = env['ADMITONE_TEST_CAST_ITEM'];
    if (wanted != null) {
      item = await api.item(wanted);
    } else {
      final films = await api.items(includeItemTypes: const ['Movie'], recursive: true, sortBy: const [SortBy.sortName], limit: 60);
      item = films.items.where((m) => (m.userData?.position ?? Duration.zero) == Duration.zero && !(m.userData?.played ?? false) && (m.runTime ?? Duration.zero) > const Duration(minutes: 60)).firstOrNull;
    }
    expect(item, isNotNull, reason: 'the server needs an unwatched film');
    final before = await api.item(item!.id);

    await cast.cast(api, item, start: const Duration(seconds: 20));
    expect(cast.error, isNull);
    await until(() => cast.playing, 'the device is playing');
    expect(cast.title, item.isEpisode ? item.seriesName : item.name);
    expect(cast.position, greaterThanOrEqualTo(const Duration(seconds: 19)));
    expect(cast.duration, isNotNull);

    // the server knows this device is playing it (that is what keeps "where you left off")
    await Future<void>.delayed(const Duration(seconds: 11));
    final sessions = jsonDecode((await http.get(Uri.parse('$server/Sessions?deviceId=admit-one-cast-test'), headers: {'Authorization': 'MediaBrowser Token="$token"'})).body) as List;
    final mine = sessions.cast<Map<String, dynamic>>().where((s) => s['NowPlayingItem'] != null).firstOrNull;
    expect(mine, isNotNull, reason: 'a progress report should have reached the server');
    expect((mine!['NowPlayingItem'] as Map)['Id'], item.id);
    expect(((mine['PlayState'] as Map)['PositionTicks'] as int) / 10000000, greaterThan(20));

    await cast.togglePlay();
    await until(() => !cast.playing && !cast.buffering, 'it is paused');
    final paused = cast.position;
    await Future<void>.delayed(const Duration(seconds: 2));
    expect((cast.position - paused).inMilliseconds.abs(), lessThan(600), reason: 'the clock stands still while paused');

    await cast.seekTo(const Duration(seconds: 60));
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(cast.playing, isFalse, reason: 'a paused film stays paused after a seek');
    await cast.togglePlay();
    await until(() => cast.playing && cast.position >= const Duration(seconds: 60) && cast.position < const Duration(seconds: 90), 'it is playing from the new place');

    final volume = cast.volume;
    await cast.setVolume(volume > 0.5 ? volume - 0.1 : volume + 0.1);
    await Future<void>.delayed(const Duration(seconds: 1));
    await cast.setVolume(volume);

    await cast.stop();
    expect(cast.active, isFalse);
    expect(cast.connected, isTrue, reason: 'stopping the video keeps the device connected');
    await Future<void>.delayed(const Duration(seconds: 2));
    final after = await api.item(item.id);
    expect(after.userData?.position ?? Duration.zero, before.userData?.position ?? Duration.zero, reason: 'a minute in is too early to leave a resume point');
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));

  test('subtitles switch on and off, and Next goes to the following episode', () async {
    final id = env['ADMITONE_TEST_CAST_EPISODE']!;
    if (!cast.connected) await cast.connect(device);
    final episode = await api.item(id);
    await cast.cast(api, episode, start: const Duration(seconds: 90), subtitleLanguage: 'eng');
    expect(cast.error, isNull);
    await until(() => cast.playing, 'the episode is playing');
    expect(cast.title, episode.seriesName);
    expect(cast.subtitles, isNotEmpty, reason: 'the episode needs a text subtitle track');
    expect(cast.activeSubtitle, isNotNull, reason: 'an English track should have been switched on');
    await cast.refresh();
    await until(() => cast.shownTrackIds.isNotEmpty, 'the device says a subtitle track is showing', within: const Duration(seconds: 15));
    await Future<void>.delayed(const Duration(seconds: 6)); // time for a line of dialogue (and a screenshot)

    await cast.setSubtitle(null);
    await cast.refresh();
    await until(() => cast.shownTrackIds.isEmpty, 'the device says no subtitles are showing', within: const Duration(seconds: 15));
    await cast.setSubtitle(cast.subtitles.first);
    await cast.refresh();
    await until(() => cast.shownTrackIds.isNotEmpty, 'subtitles are back on', within: const Duration(seconds: 15));

    await until(() => cast.next != null, 'the next episode is known', within: const Duration(seconds: 15));
    final next = cast.next!;
    await cast.playNext();
    await until(() => cast.item?.id == next.id && cast.playing, 'the next episode is playing', within: const Duration(seconds: 60));
    expect(cast.subtitle, contains('Episode ${next.indexNumber}'));
    expect(cast.activeSubtitle, isNotNull, reason: 'the subtitle choice carries over');
    await cast.stop();
  }, skip: skip ?? (env['ADMITONE_TEST_CAST_EPISODE'] == null ? 'set ADMITONE_TEST_CAST_EPISODE to an episode id (unwatched, with English text subtitles)' : null), timeout: const Timeout(Duration(minutes: 4)));

  test('an HEVC film ends up playing, as it is or converted', () async {
    final id = env['ADMITONE_TEST_CAST_HEVC']!;
    if (!cast.connected) await cast.connect(device);
    final item = await api.item(id);
    await cast.cast(api, item, start: const Duration(seconds: 20));
    await until(() => cast.playing || cast.error != null, 'it plays or says why not', within: const Duration(seconds: 90));
    // ignore: avoid_print
    print('HEVC result: playing ${cast.playing}, error ${cast.error}');
    await cast.stop();
    expect(cast.error, isNull);
  }, skip: skip ?? (env['ADMITONE_TEST_CAST_HEVC'] == null ? 'set ADMITONE_TEST_CAST_HEVC to an item id' : null), timeout: const Timeout(Duration(minutes: 4)));
}
