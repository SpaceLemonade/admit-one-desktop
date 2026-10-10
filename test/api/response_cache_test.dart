import 'package:admit_one/api/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _MemoryCache implements ResponseCache {
  final Map<String, String> saved = {};
  @override
  String? read(String key) => saved[key];
  @override
  void write(String key, String body) => saved[key] = body;
}

void main() {
  late int calls;
  late String name;
  JellyfinClient client(ResponseCache? cache, {String user = 'u1'}) => JellyfinClient(
        serverUrl: 'http://x',
        deviceId: 'd',
        deviceName: 'test',
        accessToken: 'secret-token',
        userId: user,
        httpClient: MockClient((r) async {
          calls++;
          if (r.method != 'GET') return http.Response('', 204);
          return http.Response('[{"Id":"1","Name":"$name","Type":"CollectionFolder"}]', 200, headers: {'content-type': 'application/json'});
        }),
      )..responseCache = cache;

  setUp(() {
    calls = 0;
    name = 'Movies';
  });

  test('saved replies answer at once, and a normal request refreshes them', () async {
    final cache = _MemoryCache();
    final c = client(cache);

    final (first, firstFromCache) = await c.fromCache(c.userViews);
    expect(first.single.name, 'Movies');
    expect(firstFromCache, isFalse, reason: 'nothing saved yet, so the server answered');
    expect(calls, 1);

    name = 'Films'; // the library is renamed on the server
    final (second, secondFromCache) = await c.fromCache(c.userViews);
    expect(second.single.name, 'Movies', reason: 'the saved copy');
    expect(secondFromCache, isTrue);
    expect(calls, 1, reason: 'no request was made');

    expect((await c.userViews()).single.name, 'Films', reason: 'outside fromCache the server is always asked');
    expect(calls, 2);
    expect((await c.fromCache(c.userViews)).$1.single.name, 'Films', reason: 'and its reply replaced the saved one');
  });

  test('saved replies are kept per user and never contain the token', () async {
    final cache = _MemoryCache();
    await client(cache).userViews();
    final (_, fromCache) = await client(cache, user: 'u2').fromCache(client(cache, user: 'u2').userViews);
    expect(fromCache, isFalse, reason: "another user's saved reply is not used");
    expect(cache.saved.entries.every((e) => !e.key.contains('secret-token') && !e.value.contains('secret-token')), isTrue);
  });

  test('without a cache nothing changes', () async {
    final c = client(null);
    final (views, fromCache) = await c.fromCache(c.userViews);
    expect(views.single.name, 'Movies');
    expect(fromCache, isFalse);
    expect(calls, 1);
  });
}
