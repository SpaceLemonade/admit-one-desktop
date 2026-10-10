// The account's settings travelling to and from a (pretend) server.
import 'dart:convert';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/settings.dart';
import 'package:admit_one/app/settings_sync.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Map<String, dynamic> server; // the settings the server holds
  late List<String> calls;
  late bool down;

  setUp(() {
    server = {'AudioLanguagePreference': 'eng', 'SubtitleLanguagePreference': 'eng', 'SubtitleMode': 'Default', 'PlayDefaultAudioTrack': true, 'EnableNextEpisodeAutoPlay': true, 'OrderedViews': ['a', 'b'], 'HidePlayedInLatest': true};
    calls = [];
    down = false;
  });

  JellyfinClient client({String user = 'u1'}) => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: 'tok',
    userId: user,
    httpClient: MockClient((r) async {
      calls.add('${r.method} ${r.url.path}');
      if (down) return http.Response('gone', 503);
      if (r.method == 'GET') return http.Response(jsonEncode({'Id': user, 'Configuration': server}), 200, headers: {'content-type': 'application/json'});
      server = jsonDecode(r.body) as Map<String, dynamic>;
      return http.Response('', 204);
    }),
  );

  test('at start, signed in: the server\'s choices are taken and nothing is sent', () async {
    server['SubtitleMode'] = 'Always';
    server['AudioLanguagePreference'] = 'jpn';
    server['EnableNextEpisodeAutoPlay'] = false;
    final settings = Settings();
    final sync = SettingsSync(settings, ValueNotifier(client()));
    await sync.idle;
    expect([settings.subtitlesOn, settings.preferredAudioLanguage, settings.autoPlayNextEpisode], [true, 'jpn', false]);
    expect(calls, ['GET /Users/u1']);
  });

  test('signing in reads them; signed out nothing is asked', () async {
    final who = ValueNotifier<JellyfinClient?>(null);
    final settings = Settings();
    final sync = SettingsSync(settings, who);
    settings.subtitlesOn = true; // nobody signed in: nowhere to send it
    await sync.idle;
    expect(calls, isEmpty);
    who.value = null;
    settings.forgetUnsent();
    server['SubtitleLanguagePreference'] = 'ger';
    who.value = client();
    await sync.idle;
    expect(settings.preferredSubtitleLanguage, 'ger');
  });

  test('a change here is sent at once, touching only that value', () async {
    final settings = Settings();
    final sync = SettingsSync(settings, ValueNotifier(client()));
    await sync.idle;
    calls.clear();
    settings.audioDelayMs = 50; // this computer only
    await sync.idle;
    expect(calls, isEmpty);
    settings.autoPlayNextEpisode = false;
    await sync.idle;
    expect(calls, ['GET /Users/u1', 'POST /Users/Configuration']);
    expect(server, {'AudioLanguagePreference': 'eng', 'SubtitleLanguagePreference': 'eng', 'SubtitleMode': 'Default', 'PlayDefaultAudioTrack': true, 'EnableNextEpisodeAutoPlay': false, 'OrderedViews': ['a', 'b'], 'HidePlayedInLatest': true});
    expect(settings.unsent, isEmpty);
  });

  test('a choice made in another app meanwhile is not undone by sending ours', () async {
    final settings = Settings();
    final sync = SettingsSync(settings, ValueNotifier(client()));
    await sync.idle;
    server['HidePlayedInLatest'] = false; // changed on the TV since we last read
    server['SubtitleLanguagePreference'] = 'fre';
    settings.subtitlesOn = true;
    await sync.idle;
    expect(server['HidePlayedInLatest'], isFalse);
    expect(server['SubtitleLanguagePreference'], 'fre');
    expect(server['SubtitleMode'], 'Always');
  });

  test('several quick changes all arrive', () async {
    final settings = Settings();
    final sync = SettingsSync(settings, ValueNotifier(client()));
    await sync.idle;
    settings.preferredAudioLanguage = 'spa';
    settings.preferredAudioLanguage = 'fre';
    settings.subtitlesOn = true;
    settings.preferredAudioLanguage = 'ger';
    await sync.idle;
    expect([server['AudioLanguagePreference'], server['SubtitleMode'], server['PlayDefaultAudioTrack']], ['ger', 'Always', false]);
    expect(settings.unsent, isEmpty);
  });

  test('server away: the choice still applies here, waits, and is sent when the server is back', () async {
    final settings = Settings();
    final sync = SettingsSync(settings, ValueNotifier(client()));
    await sync.idle;
    down = true;
    settings.subtitlesOn = true;
    await sync.idle;
    expect(settings.subtitlesOn, isTrue);
    expect(settings.unsent, {'subtitlesOn': true});
    expect(await sync.pull(), isFalse);
    expect(settings.subtitlesOn, isTrue, reason: 'the last known values stay in force');
    down = false;
    expect(await sync.pull(), isTrue);
    expect(server['SubtitleMode'], 'Always');
    expect(settings.unsent, isEmpty);
  });

  test('a change still waiting when someone else signs in is dropped, not given to them', () async {
    final who = ValueNotifier<JellyfinClient?>(client());
    final settings = Settings();
    final sync = SettingsSync(settings, who);
    await sync.idle;
    down = true;
    settings.autoPlayNextEpisode = false;
    await sync.idle;
    who.value = null;
    down = false;
    who.value = client(user: 'u2');
    await sync.idle;
    expect(server['EnableNextEpisodeAutoPlay'], isTrue);
    expect(settings.autoPlayNextEpisode, isTrue, reason: 'the new user\'s own setting');
    expect(calls.where((c) => c.startsWith('POST')), isEmpty);
  });
}
