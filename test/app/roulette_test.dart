// Roulette's filters, reel and double-feature pairing.
import 'dart:convert';
import 'dart:math' as math;

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/roulette.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  BaseItem film(String id, {int? minutes, int? year, List<String> genres = const [], List<String> directors = const [], String type = 'Movie'}) => BaseItem(
    id: id,
    name: id,
    type: type,
    runTimeTicks: minutes == null ? null : minutes * 60 * ticksPerSecond,
    productionYear: year,
    genres: genres,
    directors: [for (final d in directors) (id: 'p-$d', name: d)],
  );

  group('length', () {
    test('limits per filter', () {
      final now = DateTime(2026, 10, 15, 20, 30);
      expect(maxMinutes(LengthFilter.any, now), isNull);
      expect(maxMinutes(LengthFilter.under90, now), 89);
      expect(maxMinutes(LengthFilter.under2h, now), 119);
      expect(maxMinutes(LengthFilter.bedtime, now), 150);
      expect(minutesToBedtime(DateTime(2026, 10, 15, 23, 5)), 0);
    });

    test('shows always fit; a film of unknown length only without a limit', () {
      expect(fitsLength(film('s', type: 'Series'), 10), isTrue);
      expect(fitsLength(film('f', minutes: 95), 89), isFalse);
      expect(fitsLength(film('f', minutes: 89), 89), isTrue);
      expect(fitsLength(film('f'), 89), isFalse);
      expect(fitsLength(film('f'), null), isTrue);
    });

    test('a double feature by bedtime leaves room for the interval and a second film', () {
      final now = DateTime(2026, 10, 15, 18, 0); // 300 minutes to bedtime
      expect(doubleFeatureLimit(LengthFilter.bedtime, now), 300 - 10 - 80);
      expect(doubleFeatureLimit(LengthFilter.bedtime, now, first: film('a', minutes: 130)), 300 - 130 - 10);
      expect(doubleFeatureLimit(LengthFilter.under2h, now, first: film('a', minutes: 130)), 119);
    });
  });

  group('reel', () {
    test('the winner sits at its place and a short pool repeats to fill the reel', () {
      final pool = [film('a'), film('b'), film('c')];
      final reel = fillReel(pool, winner: pool[1], size: 30, winnerIndex: 25);
      expect(reel, hasLength(30));
      expect(reel[25].id, 'b');
      expect({for (final r in reel) r.id}, {'a', 'b', 'c'});
      expect([for (var i = 0; i < 30; i++) if (i != 25 && reel[i].id == 'b') i], isEmpty, reason: 'the winner only once');
    });

    test('a pool of one still spins', () {
      final reel = fillReel([film('only')], winner: film('only'), size: 30, winnerIndex: 25);
      expect(reel, hasLength(30));
      expect(reel.every((r) => r.id == 'only'), isTrue);
    });
  });

  group('pairing', () {
    final carpenterA = film('Halloween', year: 1978, genres: ['Horror'], directors: ['John Carpenter']);
    final carpenterB = film('The Thing', year: 1982, genres: ['Horror', 'Science Fiction'], directors: ['John Carpenter']);
    final nearHorror = film('Alien', year: 1979, genres: ['Science Fiction', 'Horror'], directors: ['Ridley Scott']);
    final farHorror = film('Smile', year: 2022, genres: ['Horror'], directors: ['Parker Finn']);
    final comedy = film('Airplane!', year: 1980, genres: ['Comedy'], directors: ['Jim Abrahams']);

    test('the same director comes first', () {
      final p = pickPairing(carpenterA, [comedy, farHorror, nearHorror, carpenterB], random: math.Random(1))!;
      expect(p.film.id, 'The Thing');
      expect(p.reason, 'Both directed by John Carpenter');
    });

    test('then a shared genre within ten years', () {
      final p = pickPairing(carpenterA, [comedy, farHorror, nearHorror], random: math.Random(1))!;
      expect(p.film.id, 'Alien');
      expect(p.reason, 'Both Horror, a year apart');
    });

    test('then any shared genre; nothing in common is no pairing', () {
      expect(pickPairing(carpenterA, [comedy, farHorror])!.reason, 'Both Horror');
      expect(pickPairing(carpenterA, [comedy]), isNull);
      expect(pickPairing(carpenterA, [carpenterA]), isNull, reason: 'never the same film twice');
    });

    test('shows are never a second feature', () {
      expect(pickPairing(carpenterA, [film('Show', type: 'Series', genres: ['Horror'])]), isNull);
    });

    test('directors are read from the credits', () {
      final it = BaseItem.fromJson({
        'Id': 'x',
        'Name': 'X',
        'Type': 'Movie',
        'People': [
          {'Id': 'p1', 'Name': 'Kurt Russell', 'Type': 'Actor'},
          {'Id': 'p2', 'Name': 'John Carpenter', 'Type': 'Director'},
        ],
      });
      expect(it.directors, [(id: 'p2', name: 'John Carpenter')]);
    });
  });

  group('mood presets', () {
    test('roulettePool sends mood query filters and enforces limits locally too', () async {
      final queries = <Map<String, String>>[];
      final api = JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'd1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((r) async {
          queries.add(r.url.queryParameters);
          return http.Response(
            jsonEncode({
              'Items': [
                {
                  'Id': 'm80',
                  'Name': 'Back to the Future',
                  'Type': 'Movie',
                  'ProductionYear': 1985,
                  'RunTimeTicks': 116 * 60 * ticksPerSecond,
                  'CommunityRating': 8.5,
                  'Genres': ['Adventure', 'Science Fiction'],
                  'ImageTags': {'Primary': 'p1'},
                  'UserData': {'Played': false},
                },
                {
                  'Id': 'm90',
                  'Name': 'Groundhog Day',
                  'Type': 'Movie',
                  'ProductionYear': 1993,
                  'RunTimeTicks': 98 * 60 * ticksPerSecond,
                  'CommunityRating': 8.0,
                  'Genres': ['Comedy', 'Romance'],
                  'ImageTags': {'Primary': 'p2'},
                  'UserData': {'Played': true},
                },
              ],
            }),
            200,
          );
        }),
      );

      final eighties = await roulettePool(api, mood: MoodPreset.eighties);
      expect(queries.last['years'], contains('1985'));
      expect(queries.last['includeItemTypes'], 'Movie');
      expect(eighties.map((m) => m.id), ['m80']);

      final quick = await roulettePool(api, mood: MoodPreset.quick);
      expect(quick.map((m) => m.id), ['m90']);

      final unwatched = await roulettePool(api, mood: MoodPreset.unwatched);
      expect(queries.last['isPlayed'], 'false');
      expect(unwatched.map((m) => m.id), ['m80']);

      final dateNight = await roulettePool(api, mood: MoodPreset.dateNight);
      expect(queries.last['genres'], 'Comedy|Romance');
      expect(dateNight.map((m) => m.id), ['m90']);

      await roulettePool(api, mood: MoodPreset.topRated);
      expect(queries.last['minCommunityRating'], '7.5');
    });
  });
}
