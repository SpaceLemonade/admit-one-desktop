// Ticket stubs: numbering in the order watched, newest first, and the year's recap.
import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/stubs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  BaseItem film(String id, {DateTime? watched, int minutes = 100, List<String> genres = const []}) => BaseItem(
    id: id,
    name: id,
    type: 'Movie',
    runTimeTicks: minutes * 60 * ticksPerSecond,
    genres: genres,
    userData: UserData(played: true, lastPlayedDate: watched),
  );

  test('the date comes from the server reply', () {
    final it = BaseItem.fromJson({'Id': 'x', 'Name': 'X', 'Type': 'Movie', 'UserData': {'Played': true, 'LastPlayedDate': '2026-10-15T01:55:37.8795445Z'}});
    expect(it.userData!.lastPlayedDate, DateTime.utc(2026, 10, 15, 1, 55, 37, 879, 544));
  });

  test('stubs are newest first, numbered oldest first, undated ones last', () {
    final stubs = makeStubs([
      film('b', watched: DateTime(2026, 3, 2)),
      film('z'),
      film('a', watched: DateTime(2025, 12, 31)),
      film('c', watched: DateTime(2026, 10, 1)),
      film('y'),
    ]);
    expect([for (final s in stubs) s.film.id], ['c', 'b', 'a', 'y', 'z']);
    expect([for (final s in stubs) s.serial], [3, 2, 1, 4, 5]);
    expect(stubs.first.serialLabel, 'No. 000003');
    expect(stubs[3].watched, isNull);
  });

  test('the recap counts only the year asked for', () {
    final stubs = makeStubs([
      film('old', watched: DateTime(2025, 6, 1), genres: ['Drama']),
      film('a', watched: DateTime(2026, 1, 10, 21), minutes: 90, genres: ['Horror', 'Comedy']),
      film('b', watched: DateTime(2026, 1, 11, 20), minutes: 120, genres: ['Horror']),
      film('c', watched: DateTime(2026, 1, 12, 23), minutes: 100, genres: ['Comedy', 'Action']),
      film('d', watched: DateTime(2026, 5, 1), minutes: 95, genres: ['Action']),
    ]);
    final recap = recapFor(stubs, 2026);
    expect(recap.films, 4);
    expect(recap.minutes, 405);
    expect(recap.hours, 7);
    expect(recap.topGenre, 'Action'); // Action, Comedy and Horror tie on two: the first by name
    expect(recap.longestStreak, 3);
    expect(recapFor(stubs, 2024).films, 0);
    expect(recapFor(stubs, 2024).topGenre, isNull);
  });

  test('a streak counts days, not films', () {
    expect(longestStreak([]), 0);
    expect(longestStreak([DateTime(2026, 2, 1, 10), DateTime(2026, 2, 1, 22)]), 1);
    expect(longestStreak([DateTime(2026, 2, 28), DateTime(2026, 3, 1), DateTime(2026, 3, 2), DateTime(2026, 3, 9)]), 3);
    expect(longestStreak([DateTime(2026, 3, 9), DateTime(2026, 3, 8), DateTime(2026, 1, 1)]), 2);
  });
}
