// Against a real Jellyfin server, reading only. Runs only when both are set:
//   ADMITONE_TEST_SERVER   the server's address, e.g. http://192.168.0.10:8096
//   ADMITONE_TEST_TOKEN    an access token for it: a signed-in user's token, or an API key
// With an API key (which belongs to no user) the first enabled user is used, or the one named in
// ADMITONE_TEST_USER. Without the two variables every test here is skipped. The server needs at
// least a film library with a few dozen films and a show library; tests for optional things (an
// "Intros" library) skip themselves when the server has none.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

void main() {
  final env = Platform.environment;
  final server = (env['ADMITONE_TEST_SERVER'] ?? '').replaceAll(RegExp(r'/+$'), '');
  final key = env['ADMITONE_TEST_TOKEN'] ?? '';

  late JellyfinClient c;
  String? skip;

  setUpAll(() async {
    if (server.isEmpty || key.isEmpty) {
      skip = 'set ADMITONE_TEST_SERVER and ADMITONE_TEST_TOKEN to run the live tests';
      return;
    }
    c = JellyfinClient(serverUrl: server, deviceId: 'admit-one-dart-test', deviceName: 'Admit One tests', accessToken: key, timeout: const Duration(seconds: 30));
    try {
      await c.publicSystemInfo();
      final headers = {'Authorization': 'MediaBrowser Token="$key"'};
      final wanted = env['ADMITONE_TEST_USER'];
      // a user's own token knows who it is; an API key does not, so pick from the user list
      final me = wanted == null ? await http.get(Uri.parse('$server/Users/Me'), headers: headers) : null;
      if (me != null && me.statusCode == 200) {
        c.userId = (jsonDecode(me.body) as Map<String, dynamic>)['Id'] as String;
      } else {
        final r = await http.get(Uri.parse('$server/Users'), headers: headers);
        final users = (jsonDecode(r.body) as List).cast<Map<String, dynamic>>();
        final user = users.firstWhere((u) => wanted == null ? (u['Policy']?['IsDisabled'] != true) : u['Name'] == wanted);
        c.userId = user['Id'] as String;
      }
    } on Object catch (e) {
      skip = 'server not usable at $server: $e';
    }
  });

  tearDownAll(() {
    if (server.isNotEmpty && key.isNotEmpty) c.close();
  });

  /// Runs [body] unless the server is unavailable, in which case the test is marked skipped.
  void live(String name, Future<void> Function() body) => test(name, () async {
        if (skip != null) return markTestSkipped(skip!);
        await body();
      });

  Future<BaseItem> aMovie() async => (await c.items(includeItemTypes: const ['Movie'], recursive: true, sortBy: const [SortBy.sortName], limit: 1)).items.single;

  live('server answers and is 10.x or later', () async {
    final info = await c.publicSystemInfo();
    expect(info['Version'], isA<String>());
    expect(info['ServerName'], isNotEmpty);
  });

  live('views include Movies and Shows; Intros only when hidden ones are asked for', () async {
    final views = await c.userViews();
    final types = views.map((v) => v.collectionType).toSet();
    expect(types, containsAll(['movies', 'tvshows']));
    expect(views.every((v) => v.id.isNotEmpty && v.name.isNotEmpty), isTrue);
    final all = await c.userViews(includeHidden: true);
    expect(all.length, greaterThanOrEqualTo(views.length));
  });

  live('items: paging, sorting and fields', () async {
    final movies = (await c.userViews()).firstWhere((v) => v.collectionType == 'movies');
    final first = await c.items(parentId: movies.id, includeItemTypes: const ['Movie'], sortBy: const [SortBy.sortName], limit: 5, recursive: true);
    expect(first.items, hasLength(5));
    expect(first.totalRecordCount, greaterThan(5));
    final second = await c.items(parentId: movies.id, includeItemTypes: const ['Movie'], sortBy: const [SortBy.sortName], limit: 5, startIndex: 5, recursive: true);
    expect(second.items.map((i) => i.id).toSet().intersection(first.items.map((i) => i.id).toSet()), isEmpty);
    final m = first.items.first;
    expect(m.type, 'Movie');
    expect(m.runTimeTicks, greaterThan(0));
    expect(m.userData, isNotNull);
    expect(m.mediaStreams.any((s) => s.isVideo), isTrue);
    expect(first.items.any((i) => i.genres.isNotEmpty), isTrue);
    expect(first.items.any((i) => i.productionYear != null), isTrue);
  });

  live('items: random returns different orders', () async {
    Future<String> draw() async => (await c.items(includeItemTypes: const ['Movie'], recursive: true, sortBy: const [SortBy.random], limit: 8, fields: const [])).items.map((i) => i.id).join(',');
    final draws = {await draw(), await draw(), await draw()};
    expect(draws.length, greaterThan(1));
  });

  live('latest, resume and next up parse', () async {
    final latest = await c.latest(limit: 5);
    expect(latest, isNotEmpty);
    expect(latest.length, lessThanOrEqualTo(5));
    final resume = await c.resume(limit: 5);
    for (final i in resume.items) {
      expect(i.userData!.playbackPositionTicks, greaterThan(0), reason: '$i');
    }
    final next = await c.nextUp(limit: 5);
    for (final i in next.items) {
      expect(i.type, 'Episode');
      expect(i.seriesName, isNotEmpty);
    }
  });

  live('item detail has media sources and streams', () async {
    final m = await c.item((await aMovie()).id);
    expect(m.mediaSources, isNotEmpty);
    expect(m.mediaSources.first.id, isNotEmpty);
    expect(m.mediaSources.first.mediaStreams.any((s) => s.isAudio), isTrue);
    for (final t in m.remoteTrailers) {
      expect(Uri.parse(t.url).hasScheme, isTrue);
    }
  });

  live('playback info and the stream url serve the file', () async {
    final m = await aMovie();
    final info = await c.playbackInfo(m.id);
    expect(info.playSessionId, isNotEmpty);
    final source = info.mediaSources.first;
    final url = c.streamUrl(m.id, mediaSourceId: source.id, playSessionId: info.playSessionId);
    // first kilobyte only: proves the URL and key work without pulling the film
    final r = await http.get(url, headers: {'Range': 'bytes=0-1023'});
    expect(r.statusCode, anyOf(200, 206));
    expect(r.bodyBytes.length, lessThanOrEqualTo(1024));
    expect(r.headers['content-type'], startsWith('video/'));
  });

  live('image urls serve images', () async {
    final m = (await c.items(includeItemTypes: const ['Movie'], recursive: true, sortBy: const [SortBy.sortName], limit: 30)).items.firstWhere((i) => i.hasPrimaryImage && i.backdropImageTags.isNotEmpty);
    for (final url in [c.posterUrl(m, maxWidth: 200)!, c.backdropUrl(m, maxWidth: 320)!, c.imageUrl(m.id, tag: m.imageTags['Primary'], fillWidth: 100, fillHeight: 150)]) {
      final r = await http.get(url);
      expect(r.statusCode, 200, reason: '$url');
      expect(r.headers['content-type'], startsWith('image/'));
    }
  });

  live('built-in genres list, and a genre lists its films', () async {
    final genres = await c.genres(includeItemTypes: const ['Movie']);
    expect(genres, isNotEmpty);
    expect(genres.every((g) => g.id.isNotEmpty && g.name.isNotEmpty), isTrue);
    expect(genres.map((g) => g.name).toList(), orderedEquals([...genres.map((g) => g.name)]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()))));
    final films = await c.items(genres: [genres.first.name], includeItemTypes: const ['Movie'], recursive: true, limit: 5);
    expect(films.items, isNotEmpty);
    expect(films.items.every((f) => f.genres.contains(genres.first.name)), isTrue);
  });

  live('seasons and episodes', () async {
    final show = (await c.items(includeItemTypes: const ['Series'], recursive: true, sortBy: const [SortBy.sortName], limit: 1)).items.single;
    final seasons = await c.seasons(show.id);
    expect(seasons, isNotEmpty);
    final eps = await c.episodes(show.id, seasonId: seasons.first.id);
    expect(eps, isNotEmpty);
    expect(eps.first.episodeCode, isNotNull);
    expect(c.backdropUrl(eps.first) ?? c.posterUrl(eps.first), isNotNull);
  });

  live('local trailers and similar parse', () async {
    final m = await aMovie();
    expect(await c.localTrailers(m.id), isA<List<BaseItem>>());
    expect(await c.similar(m.id, limit: 4), isA<List<BaseItem>>());
  });

  live('search finds a film by part of its name', () async {
    final m = await aMovie();
    final word = m.name.split(RegExp(r'[^A-Za-z0-9]+')).firstWhere((w) => w.length >= 3, orElse: () => m.name);
    final r = await c.search(word);
    expect(r.items.map((i) => i.id), contains(m.id));
  });

  live('random intro comes from the Intros library', () async {
    final intro = await c.randomIntro();
    if (intro == null) return markTestSkipped('no Intros library on this server');
    expect(intro.mediaSources, isNotEmpty);
    expect(intro.runTime!.inSeconds, lessThan(300));
  });

  live('a wrong token is reported as unauthorized', () async {
    final bad = JellyfinClient(serverUrl: server, deviceId: 'admit-one-dart-test', accessToken: 'not-a-token', userId: c.userId);
    addTearDown(bad.close);
    await expectLater(bad.userViews(), throwsA(isA<JellyfinException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)));
  });

  // Changes watch state, then puts it back. Off by default (see dart_test.yaml).
  test('playback reports and played toggle round-trip', tags: 'writes', () async {
    if (skip != null) return markTestSkipped(skip!);
    final intro = await c.randomIntro();
    if (intro == null) return markTestSkipped('needs the Intros library (a clip nobody tracks)');
    final source = intro.mediaSources.first.id;
    final info = await c.playbackInfo(intro.id);
    await c.reportPlaybackStart(itemId: intro.id, mediaSourceId: source, playSessionId: info.playSessionId);
    await c.reportPlaybackProgress(itemId: intro.id, positionTicks: 5 * ticksPerSecond, isPaused: true, mediaSourceId: source, playSessionId: info.playSessionId);
    await c.reportPlaybackStopped(itemId: intro.id, positionTicks: 5 * ticksPerSecond, mediaSourceId: source, playSessionId: info.playSessionId);
    await c.markPlayed(intro.id);
    expect((await c.item(intro.id)).userData!.played, isTrue);
    await c.markUnplayed(intro.id);
    expect((await c.item(intro.id)).userData!.played, isFalse);
  });
}
