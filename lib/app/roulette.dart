/// What Roulette picks from: the filters (a genre, a length) and, for a double feature, how the
/// second film is matched to the first. Nothing here draws anything.
library;

import 'dart:math' as math;

import '../api/api.dart';
import 'genres.dart';

/// Preset mood chips for quick-filtering the Spin pool.
enum MoodPreset {
  any(null, 'Any mood'),
  quick('quick', 'Quick watch', maxMinutes: 99, filmsOnly: true),
  unwatched('unwatched', 'Unwatched', isPlayed: false),
  eighties('80s', '80s', years: [1980, 1981, 1982, 1983, 1984, 1985, 1986, 1987, 1988, 1989], filmsOnly: true),
  nineties('90s', '90s', years: [1990, 1991, 1992, 1993, 1994, 1995, 1996, 1997, 1998, 1999], filmsOnly: true),
  topRated('top', 'Top rated', minRating: 7.5, filmsOnly: true),
  dateNight('date', 'Date night', genres: ['Comedy', 'Romance'], filmsOnly: true),
  lateNight('thrills', 'Late-night', genres: ['Thriller', 'Horror', 'Science Fiction', 'Sci-Fi'], filmsOnly: true);

  const MoodPreset(
    this.id,
    this.label, {
    this.maxMinutes,
    this.filmsOnly = false,
    this.isPlayed,
    this.years = const [],
    this.minRating,
    this.genres = const [],
  });

  final String? id;
  final String label;
  final int? maxMinutes;
  final bool filmsOnly;
  final bool? isPlayed;
  final List<int> years;
  final double? minRating;
  final List<String> genres;
}

/// How long a pick may run. Shows are not held to it: an episode is short whatever this says.
enum LengthFilter {
  any('Any length'),
  under90('Under 90 min'),
  under2h('Under 2 h'),
  bedtime('Ends by 11 pm');

  const LengthFilter(this.label);
  final String label;
}

/// Bedtime for [LengthFilter.bedtime]: films must be over by then if started now.
const bedtimeHour = 23;

/// Minutes from [now] until tonight's bedtime; zero once it has passed.
int minutesToBedtime(DateTime now) {
  final bedtime = DateTime(now.year, now.month, now.day, bedtimeHour);
  return now.isBefore(bedtime) ? bedtime.difference(now).inMinutes : 0;
}

/// The longest a single film may run under [filter] at [now]; null when there is no limit.
int? maxMinutes(LengthFilter filter, DateTime now) => switch (filter) {
  LengthFilter.any => null,
  LengthFilter.under90 => 89,
  LengthFilter.under2h => 119,
  LengthFilter.bedtime => minutesToBedtime(now),
};

/// Whether [item] fits within [maxMinutes] (null: anything fits). A show always fits; a film whose
/// length is unknown fits only when there is no limit.
bool fitsLength(BaseItem item, int? maxMinutes) {
  if (maxMinutes == null || item.isSeries) return true;
  final runtime = item.runTime;
  return runtime != null && runtime.inMinutes <= maxMinutes;
}

/// A reel of exactly [size] posters with [winner] at index [winnerIndex]: [pool] in its own order,
/// repeated when it is short (a small library or a narrow filter still spins a full reel).
List<BaseItem> fillReel(List<BaseItem> pool, {required BaseItem winner, int size = 30, int winnerIndex = 25}) {
  final others = [for (final p in pool) if (p.id != winner.id) p];
  if (others.isEmpty) others.add(winner);
  return [for (var i = 0; i < size; i++) i == winnerIndex ? winner : others[i % others.length]];
}

bool _fitsMood(BaseItem item, MoodPreset mood, bool hasGenre) {
  if (mood == MoodPreset.any) return true;
  if (mood.isPlayed == false && (item.userData?.played ?? false)) return false;
  if (mood.years.isNotEmpty && item.productionYear != null && !mood.years.contains(item.productionYear)) return false;
  if (mood.minRating != null && item.communityRating != null && item.communityRating! < mood.minRating!) return false;
  if (mood.genres.isNotEmpty && !hasGenre && item.genres.isNotEmpty && !item.genres.any(mood.genres.contains)) return false;
  return true;
}

/// Titles Roulette may pick: random ones from [genre] (a curated collection or a built-in genre)
/// or the whole library, films only when [filmsOnly], within [maxMinutes] and [mood], with a poster.
Future<List<BaseItem>> roulettePool(
  JellyfinClient api, {
  BaseItem? genre,
  int? maxMinutes,
  bool filmsOnly = false,
  MoodPreset mood = MoodPreset.any,
  int want = 30,
}) async {
  int? effMax = maxMinutes;
  if (mood.maxMinutes != null) {
    effMax = effMax == null ? mood.maxMinutes : math.min(effMax, mood.maxMinutes!);
  }
  final effFilms = filmsOnly || mood.filmsOnly;
  final hasMood = mood != MoodPreset.any;
  // ask for more than needed when the length or mood filter will throw some away
  final ask = (effMax != null || hasMood) ? want * 4 : want;
  final types = effFilms ? const ['Movie'] : const ['Movie', 'Series'];
  final unwatchedOnly = mood.isPlayed == false;
  final List<BaseItem> found;
  if (genre == null) {
    found = (await api.items(
      includeItemTypes: types,
      recursive: true,
      sortBy: const [SortBy.random],
      limit: ask,
      isPlayed: unwatchedOnly ? false : null,
      genres: mood.genres,
      years: mood.years,
      minCommunityRating: mood.minRating,
    )).items;
  } else {
    final res = await genreTitles(
      api,
      genre,
      sortBy: const [SortBy.random],
      limit: ask,
      unwatchedOnly: unwatchedOnly,
      includeItemTypes: types,
      years: mood.years,
      minCommunityRating: mood.minRating,
    );
    found = [for (final i in res.items) if (types.contains(i.type)) i];
  }
  return [
    for (final i in found)
      if (i.hasPrimaryImage && fitsLength(i, effMax) && _fitsMood(i, mood, genre != null)) i,
  ].take(want).toList();
}

/// The second film of a double feature, and why it goes with the first.
class Pairing {
  const Pairing(this.film, this.reason, {required this.first});

  /// The first film, with its credits.
  final BaseItem first;
  final BaseItem film;

  /// One line, e.g. "Both directed by John Carpenter".
  final String reason;
}

/// Picks a second film for [first] from [candidates], preferring, in order: one by the same
/// director, then one sharing a genre and made within ten years of it, then one sharing any genre.
/// Directors come from each film's [BaseItem.directors] (fetched with the People field). Within the
/// best level that has any, the choice is random. Null when nothing matches at all.
Pairing? pickPairing(BaseItem first, List<BaseItem> candidates, {math.Random? random}) {
  final rnd = random ?? math.Random();
  final pool = [for (final c in candidates) if (c.id != first.id && c.isMovie) c];
  T? any<T>(List<T> list) => list.isEmpty ? null : list[rnd.nextInt(list.length)];

  final directors = {for (final d in first.directors) d.id};
  final byDirector = [for (final c in pool) if (c.directors.any((d) => directors.contains(d.id))) c];
  if (any(byDirector) case final film?) {
    final shared = film.directors.firstWhere((d) => directors.contains(d.id));
    return Pairing(film, 'Both directed by ${shared.name}', first: first);
  }

  String? sharedGenre(BaseItem c) => first.genres.where(c.genres.contains).firstOrNull;
  final near = [
    for (final c in pool)
      if (sharedGenre(c) != null && first.productionYear != null && c.productionYear != null && (c.productionYear! - first.productionYear!).abs() <= 10) c,
  ];
  if (any(near) case final film?) {
    final apart = (film.productionYear! - first.productionYear!).abs();
    final when = apart == 0 ? 'both from ${film.productionYear}' : (apart == 1 ? 'a year apart' : '$apart years apart');
    return Pairing(film, 'Both ${sharedGenre(film)}, $when', first: first);
  }

  final loose = [for (final c in pool) if (sharedGenre(c) != null) c];
  if (any(loose) case final film?) return Pairing(film, 'Both ${sharedGenre(film)}', first: first);
  return null;
}

/// The fields a double feature needs of each film.
const pairingFields = ['Genres', 'ProductionYear', 'RunTimeTicks', 'People', 'Overview', 'OfficialRating'];

/// A second film for [first]: candidates by its directors and by its genres, kept to those that
/// pass [keep] (the active filters), then matched by [pickPairing].
Future<Pairing?> findPairing(JellyfinClient api, BaseItem first, {bool Function(BaseItem film)? keep}) async {
  // (films from a reel come without their credits)
  final full = first.directors.isEmpty ? await api.item(first.id, fields: pairingFields) : first;
  // Both asked at once. Only the director search needs the credits: asking for them on the genre
  // search as well made it take ten seconds on a Raspberry Pi, and a film by the same director is
  // found by the first search anyway.
  final (byThem, alike) = await (
    full.directors.isEmpty
        ? Future.value(const <BaseItem>[])
        : api.items(personIds: [for (final d in full.directors) d.id], includeItemTypes: const ['Movie'], recursive: true, fields: pairingFields, limit: 200).then((r) => r.items),
    full.genres.isEmpty
        ? Future.value(const <BaseItem>[])
        : api.items(genres: full.genres, includeItemTypes: const ['Movie'], recursive: true, sortBy: const [SortBy.random], fields: [for (final f in pairingFields) if (f != 'People') f], limit: 200).then((r) => r.items),
  ).wait;
  final candidates = <String, BaseItem>{for (final f in byThem) f.id: f};
  for (final f in alike) {
    candidates.putIfAbsent(f.id, () => f);
  }
  final pool = [for (final c in candidates.values) if (c.hasPrimaryImage && (keep?.call(c) ?? true)) c];
  return pickPairing(full, pool);
}

/// A test for whether a film belongs to [genre]: a built-in genre is read off the film itself; a
/// curated collection is asked for its contents once (names and ids only).
Future<bool Function(BaseItem film)> genreMembership(JellyfinClient api, BaseItem genre) async {
  if (genre.type == 'Genre') return (BaseItem film) => film.genres.contains(genre.name);
  final inside = await api.items(parentId: genre.id, includeItemTypes: const ['Movie'], recursive: true, lean: true, fields: const [], limit: 5000);
  final ids = {for (final i in inside.items) i.id};
  return (BaseItem film) => ids.contains(film.id);
}

/// The longest each film of a double feature may run under [filter] at [now], given the first
/// film when it has been chosen: the bedtime limit covers both films and a ten-minute interval.
int? doubleFeatureLimit(LengthFilter filter, DateTime now, {BaseItem? first}) {
  if (filter != LengthFilter.bedtime) return maxMinutes(filter, now);
  final left = minutesToBedtime(now);
  if (first == null) return left - intermissionMinutes - shortestSecondFeature;
  return left - (first.runTime?.inMinutes ?? left) - intermissionMinutes;
}

/// The interval between the two films of a double feature.
const intermissionMinutes = 10;

/// Room kept for the second film when the first is chosen under a bedtime limit.
const shortestSecondFeature = 80;
