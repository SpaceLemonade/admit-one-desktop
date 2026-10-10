// No network: models, URL builders, request shapes and the session file.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('models', () {
    test('BaseItem reads the fields the app uses', () {
      final item = BaseItem.fromJson(jsonDecode('''
        {"Id":"abc","Name":"Pilot","Type":"Episode","Overview":"It begins.","ProductionYear":2023,
         "OfficialRating":"TV-MA","RunTimeTicks":48600000000,"SeriesName":"The Show","SeriesId":"s1",
         "ParentIndexNumber":1,"IndexNumber":2,"Genres":["Drama"],
         "RemoteTrailers":[{"Url":"https://www.youtube.com/watch?v=abc","Name":"Official Trailer"},{"Name":"no url"}],
         "ImageTags":{"Primary":"p1","Logo":"l1"},"BackdropImageTags":[],
         "ParentBackdropItemId":"s1","ParentBackdropImageTags":["b9"],
         "UserData":{"PlayedPercentage":12.5,"PlaybackPositionTicks":6000000000,"Played":false},
         "MediaStreams":[{"Index":0,"Type":"Video","Codec":"hevc","Width":3840,"Height":2160},
                         {"Index":1,"Type":"Audio","Codec":"aac","Channels":2,"IsDefault":true,"Language":"eng"},
                         {"Index":2,"Type":"Subtitle","Codec":"subrip","IsExternal":true}]}
      ''') as Map<String, dynamic>);
      expect(item.id, 'abc');
      expect(item.isEpisode, isTrue);
      expect(item.episodeCode, 'S01E02');
      expect(item.runTime, const Duration(minutes: 81));
      expect(item.userData!.playedPercentage, 12.5);
      expect(item.userData!.position, const Duration(minutes: 10));
      expect(item.userData!.played, isFalse);
      expect(item.imageTags['Logo'], 'l1');
      expect(item.mediaStreams.where((s) => s.isAudio).single.channels, 2);
      expect(item.mediaStreams.last.isExternal, isTrue);
      expect(item.seriesName, 'The Show');
      expect(item.remoteTrailers.single.url, 'https://www.youtube.com/watch?v=abc');
      expect(item.remoteTrailers.single.name, 'Official Trailer');
    });

    test('missing and odd values do not throw', () {
      final item = BaseItem.fromJson({'Id': 'x', 'RunTimeTicks': 1.0, 'ImageTags': null, 'UserData': 'nope', 'MediaStreams': [1, 'a']});
      expect(item.name, '');
      expect(item.runTimeTicks, 1);
      expect(item.imageTags, isEmpty);
      expect(item.userData, isNull);
      expect(item.mediaStreams, isEmpty);
      expect(ItemsResult.fromJson({}).items, isEmpty);
    });

    test('ticks', () {
      expect(durationToTicks(const Duration(seconds: 3)), 3 * ticksPerSecond);
      expect(ticksToDuration(15000000), const Duration(milliseconds: 1500));
    });
  });

  group('urls', () {
    final c = JellyfinClient(serverUrl: 'http://pi:8096/', deviceId: 'dev1', accessToken: 'tok', userId: 'u1');

    test('trailing slash is dropped', () => expect(c.serverUrl, 'http://pi:8096'));

    test('stream', () {
      final u = c.streamUrl('i1', mediaSourceId: 'm1');
      expect(u.path, '/Videos/i1/stream');
      expect(u.queryParameters, {'static': 'true', 'mediaSourceId': 'm1', 'deviceId': 'dev1', 'api_key': 'tok'});
    });

    test('images', () {
      expect(c.imageUrl('i1', tag: 't', maxWidth: 400).toString(), 'http://pi:8096/Items/i1/Images/Primary?tag=t&maxWidth=400&quality=90');
      expect(c.imageUrl('i1', kind: ImageKind.backdrop, fillWidth: 1920, fillHeight: 1080).path, '/Items/i1/Images/Backdrop/0');
      expect(c.imageUrl('i1', kind: ImageKind.logo).path, '/Items/i1/Images/Logo');
    });

    test('backdrop falls back to the show', () {
      const episode = BaseItem(id: 'e1', name: 'E', type: 'Episode', parentBackdropItemId: 's1', parentBackdropImageTags: ['b']);
      expect(c.backdropUrl(episode)!.path, '/Items/s1/Images/Backdrop/0');
      expect(c.backdropUrl(const BaseItem(id: 'x', name: 'X', type: 'Movie')), isNull);
      expect(c.posterUrl(const BaseItem(id: 'x', name: 'X', type: 'Movie')), isNull);
    });
  });

  group('requests', () {
    late List<http.Request> seen;
    JellyfinClient client(Object? Function(http.Request) reply, {String? token = 'tok', String? user = 'u1'}) {
      seen = [];
      return JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'dev1',
        deviceName: 'laptop',
        accessToken: token,
        userId: user,
        httpClient: MockClient((r) async {
          seen.add(r);
          final body = reply(r);
          if (body is int) return http.Response('nope', body);
          return http.Response(body == null ? '' : jsonEncode(body), body == null ? 204 : 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );
    }

    test('sign-in sends the header and keeps the token', () async {
      final c = client((_) => {'AccessToken': 'newtok', 'ServerId': 'srv', 'User': {'Id': 'u9', 'Name': 'Me'}}, token: null, user: null);
      expect(c.isSignedIn, isFalse);
      final r = await c.authenticateByName('Me', 'pw');
      expect(seen.single.method, 'POST');
      expect(seen.single.url.path, '/Users/AuthenticateByName');
      expect(seen.single.headers['Authorization'], 'MediaBrowser Client="Admit One", Device="laptop", DeviceId="dev1", Version="0.1"');
      expect(jsonDecode(seen.single.body), {'Username': 'Me', 'Pw': 'pw'});
      expect(r.userName, 'Me');
      expect(c.session!.accessToken, 'newtok');
      expect(c.session!.userId, 'u9');
    });

    test('items query', () async {
      final c = client((_) => {'Items': [{'Id': 'a', 'Name': 'A', 'Type': 'Movie'}], 'TotalRecordCount': 40, 'StartIndex': 20});
      final r = await c.items(parentId: 'lib', includeItemTypes: const ['Movie'], sortBy: const [SortBy.sortName], limit: 20, startIndex: 20, recursive: true);
      final q = seen.single.url.queryParameters;
      expect(seen.single.headers['Authorization'], endsWith('Token="tok"'));
      expect(q['userId'], 'u1');
      expect(q['parentId'], 'lib');
      expect(q['includeItemTypes'], 'Movie');
      expect(q['sortBy'], 'SortName');
      expect(q['sortOrder'], 'Ascending');
      expect(q['fields'], 'Overview,Genres,MediaStreams,ProductionYear,OfficialRating,RunTimeTicks,RemoteTrailers');
      expect(q.containsKey('searchTerm'), isFalse);
      expect(r.totalRecordCount, 40);
      expect(r.items.single.name, 'A');
    });

    test('genres query, and titles of one genre', () async {
      final c = client((r) => {'Items': [{'Id': 'g1', 'Name': 'Horror', 'Type': 'Genre', 'ImageTags': {'Primary': 'p'}}], 'TotalRecordCount': 1});
      final g = await c.genres(parentId: 'lib', includeItemTypes: const ['Movie']);
      expect(seen.single.url.path, '/Genres');
      expect(seen.single.url.queryParameters, {'userId': 'u1', 'parentId': 'lib', 'includeItemTypes': 'Movie', 'sortBy': 'SortName', 'sortOrder': 'Ascending'});
      expect(g.single.name, 'Horror');
      expect(g.single.type, 'Genre');
      expect(c.posterUrl(g.single), isNotNull);
      await c.items(genres: const ['Horror', 'Sci-Fi & Fantasy'], recursive: true, includeItemTypes: const ['Movie']);
      expect(seen.last.url.queryParameters['genres'], 'Horror|Sci-Fi & Fantasy');
      expect(seen.last.url.queryParameters['recursive'], 'true');
    });

    test('the device is named after this machine unless told otherwise', () async {
      final named = JellyfinClient(serverUrl: 'http://pi:8096', deviceId: 'd');
      expect(named.deviceName, JellyfinClient.localDeviceName());
      expect(named.deviceName, isNotEmpty);
      expect(named.deviceName, matches(RegExp(r'^[\x20-\x7E]+$')));
      expect(named.deviceName, isNot(contains('"')));
    });

    test('progress report body', () async {
      final c = client((_) => null);
      await c.reportPlaybackProgress(itemId: 'i1', positionTicks: 123, isPaused: true, mediaSourceId: 'm1', playSessionId: 'ps');
      expect(seen.single.url.path, '/Sessions/Playing/Progress');
      expect(jsonDecode(seen.single.body), {'ItemId': 'i1', 'MediaSourceId': 'm1', 'PlaySessionId': 'ps', 'PositionTicks': 123, 'IsPaused': true, 'PlayMethod': 'DirectPlay', 'CanSeek': true});
    });

    test('played and unplayed', () async {
      final c = client((_) => {});
      await c.markPlayed('i1');
      await c.markUnplayed('i1');
      expect([for (final r in seen) '${r.method} ${r.url.path}'], ['POST /UserPlayedItems/i1', 'DELETE /UserPlayedItems/i1']);
    });

    test('errors carry the status', () async {
      final c = client((_) => 401);
      await expectLater(c.userViews(), throwsA(isA<JellyfinException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)));
    });

    test('user calls need a user', () {
      final c = client((_) => {}, token: null, user: null);
      expect(() => c.userViews(), throwsStateError);
    });
  });

  group('session store', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('admit-one-test-'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('save, load, clear', () async {
      final store = SessionStore(directory: Directory('${dir.path}/nested'));
      expect(await store.load(), isNull);
      await store.save(const Session(serverUrl: 'http://pi:8096', userId: 'u1', accessToken: 'tok', userName: 'Me'));
      final file = File('${dir.path}/nested/session.json');
      expect(file.statSync().modeString(), 'rw-------');
      final s = (await store.load())!;
      expect([s.serverUrl, s.userId, s.accessToken, s.userName], ['http://pi:8096', 'u1', 'tok', 'Me']);
      await store.clear();
      expect(await store.load(), isNull);
    });

    test('a damaged file reads as signed out', () async {
      File('${dir.path}/session.json').writeAsStringSync('{"serverUrl": 5');
      expect(await SessionStore(directory: dir).load(), isNull);
      File('${dir.path}/session.json').writeAsStringSync('{"serverUrl":"x","userId":"","accessToken":"t"}');
      expect(await SessionStore(directory: dir).load(), isNull);
    });

    test('device id is stable and not the machine id', () async {
      final a = await SessionStore(directory: dir).deviceId();
      final b = await SessionStore(directory: dir).deviceId();
      expect(a, b);
      expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
      final machine = File('/etc/machine-id');
      if (machine.existsSync()) expect(a, isNot(machine.readAsStringSync().trim()));
    });
  });
}
