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
        deviceName: 'den-pc',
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
      expect(seen.single.headers['Authorization'], 'MediaBrowser Client="Admit One", Device="den-pc", DeviceId="dev1", Version="1.0.0"');
      expect(jsonDecode(seen.single.body), {'Username': 'Me', 'Pw': 'pw'});
      expect(r.userName, 'Me');
      expect(c.session!.accessToken, 'newtok');
      expect(c.session!.userId, 'u9');
    });

    test('the user\'s settings are read from the user and sent back whole', () async {
      final c = client((r) => r.method == 'GET' ? {'Id': 'u1', 'Configuration': {'SubtitleMode': 'Smart', 'OrderedViews': ['a']}} : null);
      final config = await c.userConfiguration();
      expect(seen.single.url.path, '/Users/u1');
      expect(config, {'SubtitleMode': 'Smart', 'OrderedViews': ['a']});
      await c.updateUserConfiguration({...config, 'SubtitleMode': 'Always'});
      expect(seen.last.method, 'POST');
      expect(seen.last.url.path, '/Users/Configuration');
      expect(seen.last.url.queryParameters, {'userId': 'u1'});
      expect(jsonDecode(seen.last.body), {'SubtitleMode': 'Always', 'OrderedViews': ['a']});
    });

    test('a reply with no settings in it is an error, not empty settings', () async {
      final c = client((_) => {'Id': 'u1'});
      await expectLater(c.userConfiguration(), throwsA(isA<JellyfinException>()));
    });

    test('change password sends both passwords; an older server gets the older address', () async {
      final c = client((r) => r.url.path == '/Users/Password' ? 404 : null);
      await c.changePassword(current: 'old', next: 'new');
      expect([for (final r in seen) '${r.method} ${r.url.path}'], ['POST /Users/Password', 'POST /Users/u1/Password']);
      expect(jsonDecode(seen.last.body), {'CurrentPw': 'old', 'NewPw': 'new'});
    });

    test('a wrong current password is reported as refused, with no second try', () async {
      final c = client((_) => 403);
      await expectLater(c.changePassword(current: 'bad', next: 'new'), throwsA(isA<JellyfinException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)));
      expect(seen, hasLength(1));
    });

    test('Quick Connect, new device: ask for a code, watch it, then sign in with the secret', () async {
      var approved = false;
      final c = client(
        (r) => switch (r.url.path) {
          '/QuickConnect/Enabled' => true,
          '/QuickConnect/Initiate' => {'Secret': 's3cret', 'Code': '482913', 'Authenticated': false},
          '/QuickConnect/Connect' => {'Secret': 's3cret', 'Code': '482913', 'Authenticated': approved},
          '/Users/AuthenticateWithQuickConnect' => {'AccessToken': 'newtok', 'User': {'Id': 'u9', 'Name': 'Me'}},
          _ => 404,
        },
        token: null,
        user: null,
      );
      expect(await c.quickConnectEnabled(), isTrue);
      final q = await c.quickConnectInitiate();
      expect(seen.last.method, 'POST');
      expect(seen.last.headers['Authorization'], 'MediaBrowser Client="Admit One", Device="den-pc", DeviceId="dev1", Version="1.0.0"', reason: 'the device says who it is; there is no token yet');
      expect([q.code, q.secret, q.authenticated], ['482913', 's3cret', false]);
      expect((await c.quickConnectState(q.secret)).authenticated, isFalse);
      expect(seen.last.url.queryParameters, {'secret': 's3cret'});
      approved = true;
      expect((await c.quickConnectState(q.secret)).authenticated, isTrue);
      await c.authenticateWithQuickConnect(q.secret);
      expect(jsonDecode(seen.last.body), {'Secret': 's3cret'});
      expect([c.isSignedIn, c.session!.accessToken, c.session!.userId, c.userName], [true, 'newtok', 'u9', 'Me']);
    });

    test('Quick Connect: a reply with no code is an error; the secret never reaches the saved replies', () async {
      final c = client((r) => r.url.path == '/QuickConnect/Initiate' ? {} : {'Authenticated': false});
      await expectLater(c.quickConnectInitiate(), throwsA(isA<JellyfinException>()));
      final kept = <String>[];
      c.responseCache = _Recording(kept);
      await c.quickConnectState('s3cret');
      expect(kept, isEmpty);
    });

    test('Quick Connect, signed-in device: approving a code names the code and the user', () async {
      final c = client((r) => r.url.queryParameters['code'] == '482913' ? true : 404);
      await c.quickConnectAuthorize('482913');
      expect(seen.single.method, 'POST');
      expect(seen.single.url.path, '/QuickConnect/Authorize');
      expect(seen.single.url.queryParameters, {'code': '482913', 'userId': 'u1'});
      await expectLater(c.quickConnectAuthorize('000000'), throwsA(isA<JellyfinException>().having((e) => e.statusCode, 'statusCode', 404)));
    });

    test('My List asks for favourite films and shows; unwatched only when asked', () async {
      final c = client((_) => {'Items': [{'Id': 'a', 'Name': 'Alien', 'Type': 'Movie'}], 'TotalRecordCount': 1});
      final list = await c.myList();
      var q = seen.single.url.queryParameters;
      expect(list.single.name, 'Alien');
      expect([q['isFavorite'], q['recursive'], q['includeItemTypes'], q['sortBy']], ['true', 'true', 'Movie,Series', 'SortName']);
      expect(q.containsKey('isPlayed'), isFalse);
      await c.myList(unwatchedOnly: true);
      q = seen.last.url.queryParameters;
      expect(q['isPlayed'], 'false');
    });

    test('favourite and watched changes are announced once they are saved', () async {
      var fail = false;
      final c = client((_) => fail ? 500 : null);
      final heard = <UserDataChange>[];
      c.userDataChanges.listen(heard.add);
      await c.setFavorite('a', true);
      await c.markPlayed('a');
      await c.markUnplayed('a');
      fail = true;
      await expectLater(c.setFavorite('a', false), throwsA(isA<JellyfinException>()));
      await Future<void>.delayed(Duration.zero);
      expect(heard, [UserDataChange.favorite, UserDataChange.played, UserDataChange.played], reason: 'a change the server refused is not announced');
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

    test('the device is listed as "Admit One (<this computer\'s name>)" unless told otherwise', () async {
      expect(JellyfinClient(serverUrl: 'http://pi:8096', deviceId: 'd').deviceName, 'Admit One (${JellyfinClient.localDeviceName()})');
      expect(JellyfinClient(serverUrl: 'http://pi:8096', deviceId: 'd', deviceName: 'den-pc').deviceName, 'den-pc');
      final host = JellyfinClient.localDeviceName();
      expect(host, isNotEmpty);
      expect(host, matches(RegExp(r'^[\x20-\x7E]+$')));
      expect(host, isNot(contains('"')));
    });

    test('Play on: capabilities, the list of other devices, and the command', () async {
      final c = client((r) => r.url.path == '/Sessions'
          ? [
              {'Id': 's-tv', 'DeviceName': 'Admit One (TV)', 'DeviceId': 'tv1', 'Client': 'Admit One TV', 'UserId': 'u1', 'SupportsRemoteControl': true, 'PlayableMediaTypes': ['Video']},
              {'Id': 's-me', 'DeviceName': 'Admit One (Laptop)', 'DeviceId': 'dev1', 'UserId': 'u1', 'SupportsRemoteControl': true, 'PlayableMediaTypes': ['Video']},
              {'Id': 's-phone', 'DeviceName': 'iPhone', 'DeviceId': 'p1', 'UserId': 'u1', 'SupportsRemoteControl': false, 'PlayableMediaTypes': ['Video']},
              {'Id': 's-music', 'DeviceName': 'Speaker', 'DeviceId': 'm1', 'UserId': 'u1', 'SupportsRemoteControl': true, 'Capabilities': {'PlayableMediaTypes': ['Audio']}},
              {'Id': 's-other', 'DeviceName': 'Guest TV', 'DeviceId': 'g1', 'UserId': 'u2', 'SupportsRemoteControl': true, 'PlayableMediaTypes': ['Video']},
            ]
          : null);
      await c.reportCapabilities();
      expect(seen.last.url.path, '/Sessions/Capabilities/Full');
      final caps = jsonDecode(seen.last.body) as Map;
      expect(caps['PlayableMediaTypes'], ['Video']);
      expect(caps['SupportsMediaControl'], isTrue);
      expect(caps['SupportedCommands'], containsAll(['Play', 'DisplayContent']));
      final targets = await c.playTargets();
      expect(seen.last.url.queryParameters['controllableByUserId'], 'u1');
      expect([for (final t in targets) t.deviceName], ['Admit One (TV)'], reason: 'not this device, not one that cannot be controlled or play video, not another user\'s');
      await c.playOn('s-tv', 'm1', start: const Duration(minutes: 2));
      expect(seen.last.method, 'POST');
      expect(seen.last.url.path, '/Sessions/s-tv/Playing');
      expect(seen.last.url.queryParameters, {'playCommand': 'PlayNow', 'itemIds': 'm1', 'startPositionTicks': '1200000000'});
    });

    test('the live connection goes to /socket, over wss when the server is https, signed by header', () {
      final c = client((_) => null);
      expect(c.socketUrl().toString(), 'ws://pi:8096/socket?deviceId=dev1');
      expect(c.socketHeaders['Authorization'], endsWith('Token="tok"'));
      expect(JellyfinClient(serverUrl: 'https://media.example.org/jf/', deviceId: 'd', accessToken: 't').socketUrl().toString(), 'wss://media.example.org/jf/socket?deviceId=d');
    });

    test('playback info: the original file when nothing limits it', () async {
      final c = client((_) => {
            'PlaySessionId': 'ps1',
            'MediaSources': [
              {'Id': 'src1', 'Container': 'mkv', 'Bitrate': 24000000, 'SupportsDirectPlay': true, 'SupportsDirectStream': true, 'SupportsTranscoding': true, 'MediaStreams': [{'Index': 0, 'Type': 'Video', 'Codec': 'hevc'}]}
            ]
          });
      final info = await c.playbackInfo('i1');
      final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
      expect(seen.single.method, 'POST');
      expect(seen.single.url.toString(), 'http://pi:8096/Items/i1/PlaybackInfo');
      expect(body['UserId'], 'u1');
      expect(body.containsKey('MaxStreamingBitrate'), isFalse, reason: 'no limit is sent as no field at all');
      expect([body['EnableDirectPlay'], body['EnableDirectStream'], body['EnableTranscoding'], body['AutoOpenLiveStream']], [true, true, true, false]);
      final profile = body['DeviceProfile'] as Map<String, dynamic>;
      expect(profile['DirectPlayProfiles'], [{'Type': 'Video'}, {'Type': 'Audio'}]);
      expect(profile.containsKey('MaxStreamingBitrate'), isFalse);
      expect(profile.containsKey('CodecProfiles'), isFalse, reason: 'no picture-size limit unless asked');
      final video = (profile['TranscodingProfiles'] as List).first as Map<String, dynamic>;
      expect([video['Type'], video['Container'], video['Protocol'], video['Context'], video['VideoCodec'], video['AudioCodec'], video['MaxAudioChannels'], video['BreakOnNonKeyFrames']], ['Video', 'ts', 'hls', 'Streaming', 'h264', 'aac', '2', true]);
      final subs = (profile['SubtitleProfiles'] as List).cast<Map<String, dynamic>>();
      expect(subs, containsAll([{'Format': 'srt', 'Method': 'External'}, {'Format': 'ass', 'Method': 'External'}, {'Format': 'pgs', 'Method': 'Embed'}, {'Format': 'srt', 'Method': 'Embed'}]));
      final source = info.mediaSources.single;
      expect(info.playSessionId, 'ps1');
      expect([source.supportsDirectPlay, source.supportsDirectStream, source.supportsTranscoding, source.needsTranscoding], [true, true, true, false]);
      expect(source.bitrate, 24000000);
      expect(source.transcodingUrl, isNull);
      expect(c.transcodeUrl(source), isNull);
    });

    test('playback info: a bitrate limit is sent, and a converted stream comes back', () async {
      const path = '/videos/i1/master.m3u8?DeviceId=dev1&MediaSourceId=src1&VideoCodec=h264&AudioCodec=aac&VideoBitrate=5616000&AudioBitrate=384000&PlaySessionId=ps2&api_key=tok&TranscodeReasons=ContainerBitrateExceedsLimit';
      final c = client((_) => {
            'PlaySessionId': 'ps2',
            'MediaSources': [
              {'Id': 'src1', 'Container': 'mkv', 'Bitrate': 24000000, 'SupportsDirectPlay': false, 'SupportsDirectStream': false, 'SupportsTranscoding': true, 'TranscodingUrl': path, 'TranscodingSubProtocol': 'hls', 'TranscodingContainer': 'ts'}
            ]
          });
      final info = await c.playbackInfo('i1', mediaSourceId: 'src1', audioStreamIndex: 1, subtitleStreamIndex: 3, startTimeTicks: 600000000, maxStreamingBitrate: 6000000, maxHeight: 720);
      final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
      expect([body['MaxStreamingBitrate'], body['MediaSourceId'], body['AudioStreamIndex'], body['SubtitleStreamIndex'], body['StartTimeTicks']], [6000000, 'src1', 1, 3, 600000000]);
      expect((body['DeviceProfile'] as Map)['MaxStreamingBitrate'], 6000000);
      expect((body['DeviceProfile'] as Map)['CodecProfiles'], [
        {
          'Type': 'Video',
          'Conditions': [
            {'Condition': 'LessThanEqual', 'Property': 'Height', 'Value': '720', 'IsRequired': false},
            {'Condition': 'LessThanEqual', 'Property': 'Width', 'Value': '1280', 'IsRequired': false},
          ],
        }
      ]);
      final source = info.mediaSources.single;
      expect(source.needsTranscoding, isTrue);
      expect(source.supportsDirectPlay, isFalse);
      expect(c.transcodeUrl(source).toString(), 'http://pi:8096$path', reason: 'the server\'s path and query are kept exactly');
    });

    test('playback info: conversion can be forced; an absolute transcoding address on the server is used as it is (one on another host is refused)', () async {
      final c = client((_) => {'MediaSources': [{'Id': 's', 'SupportsDirectPlay': false, 'TranscodingUrl': 'http://pi:8096/v/master.m3u8?x=1'}]});
      final info = await c.playbackInfo('i1', enableDirectPlay: false, enableDirectStream: false, maxStreamingBitrate: 1000000);
      final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
      expect([body['EnableDirectPlay'], body['EnableDirectStream'], body['EnableTranscoding']], [false, false, true]);
      expect(c.transcodeUrl(info.mediaSources.single).toString(), 'http://pi:8096/v/master.m3u8?x=1');
      expect(c.transcodeUrl(const MediaSource(id: 's', transcodingUrl: 'https://cdn.example/v/master.m3u8?x=1')), isNull);
    });

    test('stop encoding, and the play method on reports', () async {
      final c = client((_) => null);
      await c.stopEncoding('');
      await c.stopEncoding(null);
      expect(seen, isEmpty, reason: 'no play session: nothing to stop, nothing sent');
      await c.stopEncoding('ps2');
      expect(seen.single.method, 'DELETE');
      expect(seen.single.url.path, '/Videos/ActiveEncodings');
      expect(seen.single.url.queryParameters, {'deviceId': 'dev1', 'playSessionId': 'ps2'});
      await c.reportPlaybackStart(itemId: 'i1', playSessionId: 'ps2', playMethod: 'Transcode');
      expect((jsonDecode(seen.last.body) as Map)['PlayMethod'], 'Transcode');
      await c.reportPlaybackProgress(itemId: 'i1', positionTicks: 5, playMethod: 'DirectStream');
      expect((jsonDecode(seen.last.body) as Map)['PlayMethod'], 'DirectStream');
      await c.reportPlaybackProgress(itemId: 'i1', positionTicks: 5);
      expect((jsonDecode(seen.last.body) as Map)['PlayMethod'], 'DirectPlay');
      await c.reportPlaybackStopped(itemId: 'i1', positionTicks: 9, playSessionId: 'ps2', playMethod: 'Transcode');
      expect(jsonDecode(seen.last.body), {'ItemId': 'i1', 'PlaySessionId': 'ps2', 'PositionTicks': 9});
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

class _Recording implements ResponseCache {
  _Recording(this.kept);
  final List<String> kept;

  @override
  String? read(String key) => null;

  @override
  void write(String key, String body) => kept.add(key);
}
