// What the client refuses from a broken or hostile server (or a bad id from another device):
// addresses that point elsewhere, streams on other hosts or schemes, and endless replies.
import 'dart:async';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/player/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  JellyfinClient client(http.Client h) => JellyfinClient(serverUrl: 'http://pi:8096', deviceId: 'dev1', accessToken: 'tok', userId: 'u1', httpClient: h);

  test('an id that would aim a request elsewhere is refused before anything is sent', () async {
    final asked = <Uri>[];
    final c = client(MockClient((r) async {
      asked.add(r.url);
      return http.Response('{}', 200, headers: {'content-type': 'application/json'});
    }));
    for (final id in ['../../Users/u1', 'a?api_key=x', 'a#b', 'a%2F..', 'a b']) {
      await expectLater(c.item(id), throwsA(anything), reason: id);
    }
    expect(asked, isEmpty);
    expect(JellyfinClient.isSafePath('/Videos/0123/abc/Subtitles/3/0/Stream.srt'), isTrue);
  });

  test("a converted stream is only taken on the server's own address", () {
    final c = client(MockClient((_) async => http.Response('', 200)));
    MediaSource src(String url) => MediaSource(id: 's', transcodingUrl: url);
    expect(c.transcodeUrl(src('/videos/x/master.m3u8?a=1')).toString(), 'http://pi:8096/videos/x/master.m3u8?a=1');
    expect(c.transcodeUrl(src('http://pi:8096/videos/x/master.m3u8')), isNotNull);
    expect(c.transcodeUrl(src('file:///etc/passwd')), isNull);
    expect(c.transcodeUrl(src('http://evil:8096/videos/x/master.m3u8')), isNull);
    expect(c.transcodeUrl(src('edl://%30%file:///x')), isNull);
  });

  test('a reply that never ends is cut off, not read into memory', () async {
    final chunk = List<int>.filled(1 << 20, 0x20);
    final c = client(MockClient.streaming((request, body) async {
      // a stream of spaces, larger than any real reply
      final out = Stream<List<int>>.fromIterable(Iterable.generate((JellyfinClient.maxReplyBytes >> 20) + 2, (_) => chunk));
      return http.StreamedResponse(out, 200, headers: {'content-type': 'application/json'});
    }));
    await expectLater(c.userViews(), throwsA(isA<JellyfinException>()));
  });

  test('only real YouTube links count as YouTube', () {
    expect(isYouTubeUrl('https://www.youtube.com/watch?v=abc'), isTrue);
    expect(isYouTubeUrl('http://youtu.be/abc'), isTrue);
    expect(isYouTubeUrl('https://evil.example/x?youtube.com/'), isFalse);
    expect(isYouTubeUrl('https://youtube.com.evil.example/watch'), isFalse);
    expect(isYouTubeUrl('file:///youtube.com/'), isFalse);
  });
}
