// A channel's running order, against a pretend server.
import 'dart:convert';
import 'dart:math';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/channels.dart';
import 'package:admit_one/app/programme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const horror = BaseItem(id: 'g1', name: 'Horror', type: 'Genre');
  late List<Map<String, Object?>> titles;
  late List<String> asked;
  String? nextUpFor; // the episode NextUp names for show s1, if any

  setUp(() {
    asked = [];
    nextUpFor = 'e3';
    titles = [
      {'Id': 'm1', 'Name': 'Alien', 'Type': 'Movie', 'UserData': {'Played': true}},
      {'Id': 'm2', 'Name': 'The Thing', 'Type': 'Movie', 'UserData': {'Played': false}},
      {'Id': 's1', 'Name': 'Monarch', 'Type': 'Series', 'UserData': {'Played': false}},
      {'Id': 'm3', 'Name': 'Heat', 'Type': 'Movie', 'UserData': {'Played': true}},
      {'Id': 'x1', 'Name': 'A trailer', 'Type': 'Trailer'},
    ];
  });

  JellyfinClient api() => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: 'tok',
    userId: 'u1',
    httpClient: MockClient((r) async {
      asked.add(r.url.path);
      final body = switch (r.url.path) {
        '/Items' => {'Items': titles, 'TotalRecordCount': titles.length},
        '/Shows/s1/Episodes' => {'Items': [for (var i = 1; i <= 6; i++) {'Id': 'e$i', 'Name': 'Episode $i', 'Type': 'Episode', 'SeriesId': 's1'}]},
        '/Shows/NextUp' => {'Items': [if (nextUpFor != null) {'Id': nextUpFor, 'Name': 'x', 'Type': 'Episode'}]},
        _ => {'Items': <Object>[]},
      };
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    }),
  );

  List<String> ids(List<ProgrammeStep> steps) => [for (final s in steps) (s as FilmStep).item.id];

  test('unwatched titles come first, then watched ones; only films and shows', () async {
    final ch = Channel(api(), horror, random: Random(1), maxEpisodes: 1);
    final firstRound = <String>[];
    for (var i = 0; i < 4; i++) {
      await ch.nextBlock();
      firstRound.add(ch.current!.id);
    }
    expect(firstRound.take(2).toSet(), {'m2', 's1'});
    expect(firstRound.skip(2).toSet(), {'m1', 'm3'});
  });

  test('a film is one step with the bumper; a show plays one to three episodes in order from its next one, without', () async {
    final ch = Channel(api(), horror, random: Random(3));
    final seenShow = <List<String>>[];
    for (var i = 0; i < 4; i++) {
      final block = await ch.nextBlock();
      if (ch.current!.isMovie) {
        expect(block, hasLength(1));
        expect((block.single as FilmStep).bumper, isTrue);
      } else {
        expect(block.every((s) => !(s as FilmStep).bumper), isTrue, reason: 'no bumper between episodes');
        seenShow.add(ids(block));
      }
    }
    final eps = seenShow.single;
    expect(eps.first, 'e3', reason: "starts at the show's next unwatched episode");
    expect(eps.length, inInclusiveRange(1, 3));
    expect(eps, ['e3', 'e4', 'e5'].take(eps.length).toList());
  });

  test('a show with no next episode starts from the first', () async {
    nextUpFor = null;
    titles = [titles[2]];
    final ch = Channel(api(), horror, random: Random(5));
    expect(ids(await ch.nextBlock()).first, 'e1');
  });

  test('once everything has had its turn the order is drawn again, endlessly', () async {
    titles = [titles[1]];
    final ch = Channel(api(), horror);
    for (var i = 0; i < 3; i++) {
      expect(ids(await ch.nextBlock()), ['m2']);
    }
    expect(asked.where((p) => p == '/Items'), hasLength(3), reason: 'drawn again each round, with fresh watched marks');
  });

  test('a genre with nothing to play gives nothing', () async {
    titles = [];
    expect(await Channel(api(), horror).nextBlock(), isEmpty);
  });

  group('LiveGuide', () {
    test('deterministic daily lineup, clock-synced onAir slot, and live steps', () async {
      final movies = [
        {'Id': 'm1', 'Name': 'Alien', 'Type': 'Movie', 'RunTimeTicks': 7200 * ticksPerSecond}, // 120m
        {'Id': 'm2', 'Name': 'The Thing', 'Type': 'Movie', 'RunTimeTicks': 5400 * ticksPerSecond}, // 90m
        {'Id': 'm3', 'Name': 'Halloween', 'Type': 'Movie', 'RunTimeTicks': 5400 * ticksPerSecond}, // 90m
        {'Id': 'short', 'Name': 'Too Short', 'Type': 'Movie', 'RunTimeTicks': 300 * ticksPerSecond}, // 5m -> skipped
      ];
      final guideApi = JellyfinClient(
        serverUrl: 'http://pi:8096',
        deviceId: 'dev1',
        accessToken: 'tok',
        userId: 'u1',
        httpClient: MockClient((r) async {
          return http.Response(jsonEncode({'Items': movies, 'TotalRecordCount': movies.length}), 200, headers: {'content-type': 'application/json'});
        }),
      );
      final day1 = DateTime(2026, 12, 13, 1, 0, 0); // 3600s since midnight
      final day2 = DateTime(2026, 12, 14, 1, 0, 0);

      final guideA = LiveGuide(guideApi);
      final guideB = LiveGuide(guideApi);
      final lineup1a = await guideA.loadLineup(horror, now: day1);
      final lineup1b = await guideB.loadLineup(horror, now: day1);
      final lineup2 = await guideB.loadLineup(horror, now: day2);

      expect(lineup1a.map((m) => m.id).toList(), lineup1b.map((m) => m.id).toList(), reason: 'same day+channel is deterministic');
      expect(lineup1a.any((m) => m.id == 'short'), isFalse, reason: 'skips clips <= 10 min');
      expect(lineup1a, hasLength(3));
      expect(LiveGuide.channelKey(horror, day1), isNot(LiveGuide.channelKey(horror, day2)));
      expect(lineup2, hasLength(3));

      // Check onAir math: at 3600s into the day, slot 0 (which is >= 5400s long) is active at offset 3600s.
      final slot = LiveGuide.onAir(lineup1a, now: day1)!;
      expect(slot.index, 0);
      expect(slot.item.id, lineup1a[0].id);
      expect(slot.offset, const Duration(seconds: 3600));
      expect(slot.offsetTicks, 3600 * ticksPerSecond);
      expect(slot.nextItem.id, lineup1a[1].id);
      expect(slot.pct, closeTo((3600 / slot.duration.inSeconds) * 100, 0.1));

      final steps = LiveGuide.stepsFor(slot);
      expect(steps, hasLength(3));
      final first = steps[0] as FilmStep;
      final second = steps[1] as FilmStep;
      expect(first.item.id, lineup1a[0].id);
      expect(first.startAt, const Duration(seconds: 3600));
      expect(first.bumper, isFalse);
      expect(second.item.id, lineup1a[1].id);
      expect(second.startAt, Duration.zero);
    });
  });
}
