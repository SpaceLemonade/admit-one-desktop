import 'dart:math';

import '../api/api.dart';
import 'genres.dart';
import 'programme.dart';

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
