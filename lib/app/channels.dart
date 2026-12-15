import 'dart:math';

import '../api/api.dart';
import 'genres.dart';
import 'programme.dart';

/// A single slot on a simulated 24/7 live channel, computed from wall-clock time.
class LiveSlot {
  const LiveSlot({
    required this.index,
    required this.item,
    required this.offset,
    required this.duration,
    required this.remaining,
    required this.leftText,
    required this.pct,
    required this.nextItem,
    required this.nextAt,
    required this.nextAtText,
    required this.lineup,
  });

  final int index;
  final BaseItem item;
  final Duration offset;
  final Duration duration;
  final Duration remaining;
  final String leftText;
  final double pct;
  final BaseItem nextItem;
  final DateTime nextAt;
  final String nextAtText;
  final List<BaseItem> lineup;

  int get offsetTicks => durationToTicks(offset);
}

/// Deterministic 24/7 simulated live broadcast guide: each genre channel gets a daily movie
/// lineup seeded by channel id/name + today's date, synced to seconds since midnight.
class LiveGuide {
  LiveGuide(this.api);

  static final Expando<LiveGuide> _byApi = Expando<LiveGuide>('liveGuide');

  static LiveGuide forApi(JellyfinClient api) => _byApi[api] ??= LiveGuide(api);

  final JellyfinClient api;
  final Map<String, List<BaseItem>> _cache = {};

  static String dayKey(DateTime now) => '${now.year}-${now.month}-${now.day}';

  static String channelKey(BaseItem genre, DateTime now) {
    final id = genre.id.isNotEmpty ? genre.id : (genre.name.isNotEmpty ? genre.name : 'ch');
    return '$id|${dayKey(now)}';
  }

  /// FNV-1a 32-bit unsigned hash matching the TV client's schedule seed.
  static int hashStr(String str) {
    var h = 2166136261;
    for (var i = 0; i < str.length; i++) {
      h ^= str.codeUnitAt(i);
      h = _imul32(h, 16777619);
    }
    return h & 0xFFFFFFFF;
  }

  static int _imul32(int a, int b) {
    final ah = (a >> 16) & 0xFFFF;
    final al = a & 0xFFFF;
    final bh = (b >> 16) & 0xFFFF;
    final bl = b & 0xFFFF;
    return ((al * bl) + (((ah * bl + al * bh) & 0xFFFF) << 16)) & 0xFFFFFFFF;
  }

  /// Mulberry32 deterministic Fisher-Yates shuffle matching the TV client.
  static List<T> seededShuffle<T>(List<T> items, int seed) {
    final out = List<T>.of(items);
    var s = seed & 0xFFFFFFFF;
    for (var i = out.length - 1; i > 0; i--) {
      s = (s + 0x6D2B79F5) & 0xFFFFFFFF;
      var t = _imul32(s ^ (s >>> 15), 1 | s);
      final p = _imul32(t ^ (t >>> 7), 61 | t);
      t = ((t + p) & 0xFFFFFFFF) ^ t;
      final r = ((t ^ (t >>> 14)) & 0xFFFFFFFF) / 4294967296.0;
      final j = (r * (i + 1)).floor();
      final tmp = out[i];
      out[i] = out[j];
      out[j] = tmp;
    }
    return out;
  }

  static String formatLeft(int seconds) {
    final m = max(1, (seconds / 60).ceil());
    if (m >= 60) {
      final h = m ~/ 60;
      final rem = m % 60;
      return rem > 0 ? '${h}h ${rem}m left' : '${h}h left';
    }
    return '${m}m left';
  }

  static String formatClock(DateTime d) {
    final h24 = d.hour;
    final ap = h24 >= 12 ? 'PM' : 'AM';
    final h = h24 % 12 == 0 ? 12 : h24 % 12;
    return '$h:${d.minute.toString().padLeft(2, '0')} $ap';
  }

  /// Fetches and caches today's deterministic broadcast lineup for [genre].
  Future<List<BaseItem>> loadLineup(BaseItem genre, {DateTime? now}) async {
    final key = channelKey(genre, now ?? DateTime.now());
    final cached = _cache[key];
    if (cached != null) return cached;
    final res = await genreTitles(
      api,
      genre,
      sortBy: const [SortBy.sortName],
      limit: 120,
      includeItemTypes: const ['Movie'],
      fields: const ['RunTimeTicks', 'ProductionYear', 'OfficialRating'],
    );
    final movies = res.items.where((it) => it.isMovie && (it.runTimeTicks ?? 0) > 600 * ticksPerSecond).toList();
    if (movies.isEmpty) return const [];
    final ordered = seededShuffle(movies, hashStr(key));
    _cache[key] = ordered;
    return ordered;
  }

  /// Computes what is ON AIR right now on [lineup] at [now] (defaults to wall-clock time).
  static LiveSlot? onAir(List<BaseItem> lineup, {DateTime? now}) {
    if (lineup.isEmpty) return null;
    var totalSec = 0;
    final durs = <int>[];
    for (final it in lineup) {
      final s = max(60, ((it.runTimeTicks ?? 0) / ticksPerSecond).round());
      durs.add(s);
      totalSec += s;
    }
    if (totalSec <= 0) return null;
    final t = now ?? DateTime.now();
    final secOfDay = t.hour * 3600 + t.minute * 60 + t.second;
    var cursor = secOfDay % totalSec;
    var idx = 0;
    while (idx < lineup.length - 1 && cursor >= durs[idx]) {
      cursor -= durs[idx];
      idx++;
    }
    final cur = lineup[idx];
    final dur = durs[idx];
    final rem = max(0, dur - cursor);
    final nextIdx = (idx + 1) % lineup.length;
    final nextStart = t.add(Duration(seconds: rem));
    return LiveSlot(
      index: idx,
      item: cur,
      offset: Duration(seconds: cursor),
      duration: Duration(seconds: dur),
      remaining: Duration(seconds: rem),
      leftText: formatLeft(rem),
      pct: ((cursor / dur) * 100.0).clamp(0.0, 100.0),
      nextItem: lineup[nextIdx],
      nextAt: nextStart,
      nextAtText: formatClock(nextStart),
      lineup: lineup,
    );
  }

  /// Builds playback steps starting at [air]'s exact live offset, followed by the rest of the lineup.
  static List<ProgrammeStep> stepsFor(LiveSlot air, {int count = 24}) {
    final n = air.lineup.length;
    if (n == 0) return const [];
    final take = min(n, count);
    return [
      for (var k = 0; k < take; k++)
        FilmStep(
          air.lineup[(air.index + k) % n],
          bumper: false,
          resume: k == 0,
          startAt: k == 0 ? air.offset : Duration.zero,
        ),
    ];
  }
}

/// Endless feeder of subsequent movies in a [LiveSlot]'s lineup once the first batch ends.
class LiveLineupFeed {
  LiveLineupFeed(this._lineup, int startIndex) : _cursor = _lineup.isEmpty ? 0 : startIndex % _lineup.length;

  final List<BaseItem> _lineup;
  int _cursor;

  Future<List<ProgrammeStep>> nextBlock() async {
    if (_lineup.isEmpty) return const [];
    final take = min(_lineup.length, 24);
    final out = <ProgrammeStep>[
      for (var k = 0; k < take; k++) FilmStep(_lineup[(_cursor + k) % _lineup.length], bumper: false, startAt: Duration.zero),
    ];
    _cursor = (_cursor + take) % _lineup.length;
    return out;
  }
}

/// A channel: one genre played as an endless programme. Its films and shows come round in a
/// shuffled order, unwatched ones first; a film gets the theatre bumper, a show plays one to
/// [maxEpisodes] episodes in order from its next unwatched one (the first, when none is next).
/// Once everything has had its turn the order is drawn again, with the latest watched marks.
class Channel {
  Channel(this.api, this.genre, {Random? random, this.maxEpisodes = 3}) : _random = random ?? Random();

  final JellyfinClient api;
  final BaseItem genre;
  final int maxEpisodes;
  final Random _random;

  List<BaseItem> _order = const [];
  int _at = 0;

  /// The film or show whose turn it is now (the last one handed out).
  BaseItem? current;

  /// The steps for the next film or show on the channel; empty when the genre has nothing to play.
  Future<List<ProgrammeStep>> nextBlock() async {
    for (var tries = 0; tries < 10; tries++) {
      if (_at >= _order.length) {
        _order = await _draw();
        _at = 0;
        if (_order.isEmpty) return const [];
      }
      final title = _order[_at++];
      final steps = await _stepsFor(title);
      if (steps.isNotEmpty) {
        current = title;
        return steps;
      }
    }
    return const [];
  }

  /// The genre's films and shows: unwatched ones shuffled, then watched ones shuffled.
  Future<List<BaseItem>> _draw() async {
    final all = (await genreTitles(api, genre, limit: 300)).items.where((t) => t.isMovie || t.type == 'Series').toList();
    final unwatched = all.where((t) => !(t.userData?.played ?? false)).toList()..shuffle(_random);
    final watched = all.where((t) => t.userData?.played ?? false).toList()..shuffle(_random);
    return [...unwatched, ...watched];
  }

  Future<List<ProgrammeStep>> _stepsFor(BaseItem title) async {
    if (title.isMovie) return [FilmStep(title)];
    try {
      final episodes = await api.episodes(title.id, fields: const []);
      if (episodes.isEmpty) return const [];
      final next = (await api.nextUp(seriesId: title.id, limit: 1, fields: const [])).items.firstOrNull;
      final from = next == null ? 0 : episodes.indexWhere((e) => e.id == next.id).clamp(0, episodes.length - 1);
      final count = 1 + _random.nextInt(maxEpisodes);
      return [for (final e in episodes.skip(from).take(count)) FilmStep(e, bumper: false)];
    } on Object {
      return const []; // this show is passed over for now
    }
  }
}
