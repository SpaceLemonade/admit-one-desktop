/// Ticket stubs: every film the user has watched, as the stub of an Admit One ticket, numbered in
/// the order they were watched, with a recap of the year so far.
library;

import '../api/api.dart';

/// One watched film and its place in the order of watching.
class Stub {
  const Stub({required this.film, required this.serial, this.watched});

  final BaseItem film;

  /// 1 for the film watched longest ago; undated films come after every dated one.
  final int serial;

  /// When it was watched, in local time; null when the server has no date for it.
  final DateTime? watched;

  /// "No. 000123"
  String get serialLabel => 'No. ${serial.toString().padLeft(6, '0')}';
}

/// What the year's stubs add up to.
class StubRecap {
  const StubRecap({required this.year, required this.films, required this.minutes, this.topGenre, required this.longestStreak});

  final int year;
  final int films;
  final int minutes;

  /// The genre the year's films share most often (ties go to the alphabetically first).
  final String? topGenre;

  /// The most consecutive days with a film watched on each.
  final int longestStreak;

  int get hours => (minutes / 60).round();
}

/// Stubs for [films] (watched films, in any order), newest first, numbered oldest first.
List<Stub> makeStubs(Iterable<BaseItem> films) {
  final dated = <(BaseItem, DateTime)>[];
  final undated = <BaseItem>[];
  for (final f in films) {
    final when = f.userData?.lastPlayedDate;
    if (when == null) {
      undated.add(f);
    } else {
      dated.add((f, when.toLocal()));
    }
  }
  dated.sort((a, b) => a.$2.compareTo(b.$2));
  undated.sort((a, b) => a.name.compareTo(b.name));
  final stubs = [
    for (final (i, (film, at)) in dated.indexed) Stub(film: film, serial: i + 1, watched: at),
  ];
  final undatedStubs = [
    for (final (i, film) in undated.indexed) Stub(film: film, serial: dated.length + i + 1),
  ];
  // newest first; the undated ones at the end
  return [...stubs.reversed, ...undatedStubs];
}

/// The recap of [year] from [stubs].
StubRecap recapFor(List<Stub> stubs, int year) {
  final ofYear = [for (final s in stubs) if (s.watched?.year == year) s];
  final minutes = ofYear.fold<int>(0, (sum, s) => sum + (s.film.runTime?.inMinutes ?? 0));
  final genreCount = <String, int>{};
  for (final s in ofYear) {
    for (final g in s.film.genres) {
      genreCount[g] = (genreCount[g] ?? 0) + 1;
    }
  }
  String? top;
  for (final e in genreCount.entries) {
    if (top == null || e.value > genreCount[top]! || (e.value == genreCount[top]! && e.key.compareTo(top) < 0)) top = e.key;
  }
  return StubRecap(year: year, films: ofYear.length, minutes: minutes, topGenre: top, longestStreak: longestStreak([for (final s in ofYear) s.watched!]));
}

/// The most consecutive calendar days in [times] (local dates; several on one day count once).
int longestStreak(Iterable<DateTime> times) {
  final days = {for (final t in times) DateTime.utc(t.year, t.month, t.day)}.toList()..sort();
  var best = 0, run = 0;
  DateTime? previous;
  for (final d in days) {
    run = previous != null && d.difference(previous).inDays == 1 ? run + 1 : 1;
    if (run > best) best = run;
    previous = d;
  }
  return best;
}

/// Every watched film, for the stubs page.
Future<List<Stub>> loadStubs(JellyfinClient api) async {
  final result = await api.items(
    includeItemTypes: const ['Movie'],
    recursive: true,
    isPlayed: true,
    sortBy: const [SortBy.datePlayed],
    descending: true,
    fields: const ['Genres', 'RunTimeTicks', 'ProductionYear', 'OfficialRating'],
  );
  return makeStubs(result.items);
}
