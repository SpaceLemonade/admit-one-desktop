// SeerrClient URL derivation, DisplayPreferences config loading, endpoints, and DriveStorage parsing.
import 'dart:convert';

import 'package:admit_one/api/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('SeerrClient URL derivation', () {
    test('derives :8443 for https without port, :5055 for :8096 or other ports', () {
      SeerrClient clientFor(String url) => SeerrClient(
            JellyfinClient(serverUrl: url, deviceId: 'd1', accessToken: 't', userId: 'u'),
          );

      expect(clientFor('https://jf.tail123.ts.net').deriveUrl(), 'https://jf.tail123.ts.net:8443');
      expect(clientFor('https://jf.tail123.ts.net/').deriveUrl(), 'https://jf.tail123.ts.net:8443');
      expect(clientFor('http://192.168.1.10:8096').deriveUrl(), 'http://192.168.1.10:5055');
      expect(clientFor('http://192.168.1.10:8096/').deriveUrl(), 'http://192.168.1.10:5055');
      expect(clientFor('http://media.local').deriveUrl(), 'http://media.local:5055');
      expect(clientFor('http://media.local:9000').deriveUrl(), 'http://media.local:5055');
    });

    test('uses custom seerrUrl from DisplayPreferences when provided', () async {
      final jf = JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'd1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((r) async {
          expect(r.url.path, '/DisplayPreferences/admitone');
          return http.Response(
            jsonEncode({
              'CustomPrefs': {'seerrKey': 'secret-key', 'seerrUrl': 'https://requests.example.com///'},
            }),
            200,
          );
        }),
      );
      final seerr = SeerrClient(jf);
      expect(await seerr.init(), isTrue);
      expect(seerr.configured, isTrue);
      expect(seerr.deriveUrl(), 'https://requests.example.com');
    });
  });

  group('SeerrClient endpoints & caching', () {
    test('init caches key in memory and sends X-Api-Key across endpoints', () async {
      var prefCalls = 0;
      final seerrLog = <String>[];
      final jf = JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'd1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((r) async {
          if (r.url.path == '/DisplayPreferences/admitone') {
            prefCalls++;
            return http.Response(jsonEncode({'CustomPrefs': {'seerrKey': 'k-123'}}), 200);
          }
          return http.Response('{}', 404);
        }),
      );
      final seerr = SeerrClient(
        jf,
        httpClient: MockClient((r) async {
          expect(r.headers['X-Api-Key'], 'k-123');
          expect('${r.url.scheme}://${r.url.host}:${r.url.port}', 'http://pi:5055');
          seerrLog.add('${r.method} ${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}');
          return switch (r.url.path) {
            '/api/v1/discover/movies' => http.Response(
                jsonEncode({
                  'results': [
                    {
                      'id': 550,
                      'title': 'Fight Club',
                      'releaseDate': '1999-10-15',
                      'voteAverage': 8.43,
                      'posterPath': '/p.jpg',
                      'backdropPath': '/b.jpg',
                      'overview': 'Rule 1.',
                      'mediaInfo': {'status': 5, 'jellyfinMediaId': 'jf-550'},
                    },
                  ],
                }),
                200,
              ),
            '/api/v1/discover/tv' => http.Response(
                jsonEncode({
                  'results': [
                    {'id': 1399, 'name': 'Severance', 'firstAirDate': '2022-02-18', 'voteAverage': 8.7},
                  ],
                }),
                200,
              ),
            '/api/v1/search' => http.Response(
                jsonEncode({
                  'results': [
                    {'id': 603, 'mediaType': 'movie', 'title': 'The Matrix', 'releaseDate': '1999-03-31'},
                    {'id': 99, 'mediaType': 'person', 'name': 'Ignored Person'},
                  ],
                }),
                200,
              ),
            '/api/v1/request' when r.method == 'GET' => http.Response(
                jsonEncode({
                  'results': [
                    {'media': {'tmdbId': 603, 'mediaType': 'movie'}},
                    {'media': {'tmdbId': 603, 'mediaType': 'movie'}},
                    {'media': {'tmdbId': 1399, 'mediaType': 'tv'}},
                  ],
                }),
                200,
              ),
            '/api/v1/movie/603' => http.Response(
                jsonEncode({'id': 603, 'title': 'The Matrix', 'releaseDate': '1999-03-31', 'runtime': 136}),
                200,
              ),
            '/api/v1/tv/1399' => http.Response(
                jsonEncode({
                  'id': 1399,
                  'name': 'Severance',
                  'firstAirDate': '2022-02-18',
                  'numberOfSeasons': 2,
                  'seasons': [
                    {'seasonNumber': 0, 'name': 'Specials'},
                    {'seasonNumber': 1, 'name': 'Season 1', 'episodeCount': 9},
                    {'seasonNumber': 2, 'name': 'Season 2', 'episodeCount': 10},
                  ],
                  'mediaInfo': {
                    'status': 4,
                    'jellyfinMediaId': 'jf-sev',
                    'seasons': [{'seasonNumber': 1, 'status': 5}],
                  },
                }),
                200,
              ),
            '/api/v1/movie/603/recommendations' => http.Response(
                jsonEncode({'results': [{'id': 604, 'title': 'The Matrix Reloaded', 'releaseDate': '2003-05-15'}]}),
                200,
              ),
            '/api/v1/request' when r.method == 'POST' => http.Response(jsonEncode({'id': 1}), 201),
            _ => http.Response(jsonEncode({'results': []}), 200),
          };
        }),
      );

      final movies = await seerr.movies();
      expect(movies, hasLength(1));
      expect(movies.first.title, 'Fight Club');
      expect(movies.first.year, '1999');
      expect(movies.first.rating, 8.4);
      expect(movies.first.status, 5);
      expect(movies.first.jellyfinId, 'jf-550');
      expect(movies.first.posterUrl, 'https://image.tmdb.org/t/p/w342/p.jpg');
      expect(movies.first.backdropUrl, 'https://image.tmdb.org/t/p/w1280/b.jpg');

      final tv = await seerr.tv();
      expect(tv.single.isTv, isTrue);
      expect(tv.single.year, '2022');

      expect(await seerr.search('   '), isEmpty);
      final found = await seerr.search('matrix');
      expect(found, hasLength(1));
      expect(found.single.title, 'The Matrix');

      final reqs = await seerr.requests();
      expect(reqs.map((e) => e.tmdbId), [603, 1399]);

      final det = await seerr.details('tv', 1399);
      expect(det.seasons.map((s) => s.seasonNumber), [1, 2]);
      expect(det.seasonStatus[1], 5);

      final recs = await seerr.recommendations('movie', 603);
      expect(recs.single.title, 'The Matrix Reloaded');

      await seerr.requestMovie(603);
      await seerr.requestTv(1399, [2]);

      await seerr.trending();
      await seerr.movieGenre(28);
      await seerr.tvGenre(18);
      await seerr.upcoming();

      expect(prefCalls, 1, reason: 'key cached in memory after first init');
      expect(seerrLog, contains('POST /api/v1/request'));
    });

    test('unconfigured Seerr returns false from init and throws config SeerrException', () async {
      final jf = JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'd1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((_) async => http.Response(jsonEncode({'CustomPrefs': {}}), 200)),
      );
      final seerr = SeerrClient(jf);
      expect(await seerr.init(), isFalse);
      await expectLater(seerr.movies(), throwsA(isA<SeerrException>().having((e) => e.kind, 'kind', 'config')));
    });
  });

  group('DriveStorage parsing', () {
    test('parses Libraries folder and warning/critical thresholds, caching for 30s', () async {
      const tb = 1099511627776;
      var used = 4 * tb;
      var free = 1 * tb; // 80% -> ok
      var calls = 0;
      final jf = JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'd1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((r) async {
          expect(r.url.path, '/System/Info/Storage');
          calls++;
          return http.Response(
            jsonEncode({
              'Libraries': [
                {
                  'Folders': [
                    {'UsedSpace': used, 'FreeSpace': free},
                  ],
                },
              ],
            }),
            200,
          );
        }),
      );
      final seerr = SeerrClient(jf);
      final s1 = (await seerr.storage(jf))!;
      expect(s1.usedBytes, 4 * tb);
      expect(s1.freeBytes, 1 * tb);
      expect(s1.totalBytes, 5 * tb);
      expect(s1.pct, 80.0);
      expect(s1.usedText, '4.00 TB');
      expect(s1.freeText, '1.00 TB');
      expect(s1.totalText, '5.00 TB');
      expect(s1.level, DriveLevel.ok);

      // cached within 30s
      used = (4.5 * tb).round();
      free = (0.5 * tb).round(); // 90% -> warn
      expect((await seerr.storage(jf))!.level, DriveLevel.ok);
      expect(calls, 1);

      // force refreshes
      final s2 = (await seerr.storage(jf, force: true))!;
      expect(s2.level, DriveLevel.warn);
      expect(calls, 2);

      // >= 92% -> crit
      used = (4.7 * tb).round();
      free = (0.3 * tb).round();
      expect((await seerr.storage(jf, force: true))!.level, DriveLevel.crit);
    });

    test('falls back to TranscodingTempFolder and returns null on failure', () async {
      var fail = false;
      final jf = JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'd1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((_) async {
          if (fail) return http.Response('', 500);
          return http.Response(
            jsonEncode({
              'Libraries': [],
              'TranscodingTempFolder': {'UsedSpace': 500 * 1073741824, 'FreeSpace': 500 * 1073741824},
            }),
            200,
          );
        }),
      );
      final seerr = SeerrClient(jf);
      final s = (await seerr.storage(jf))!;
      expect(s.usedText, '500 GB');
      expect(s.pct, 50.0);

      fail = true;
      expect(await seerr.storage(jf, force: true), isNull);
    });
  });
}
