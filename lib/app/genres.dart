import 'dart:io';

import '../api/api.dart';

/// Where genres come from. A server may have a collections library called "Genres" with hand-made
/// genre collections (their own posters, their own groupings): that is used when present. Any other
/// server gets Jellyfin's built-in genres.

/// The curated library, if this server has one.
BaseItem? curatedGenresLibrary(List<BaseItem> views) => Platform.environment['ADMITONE_BUILTIN_GENRES'] == '1'
    ? null // development aid: behave like a server without the curated library
    : views.where((v) => v.collectionType == 'boxsets' && v.name.trim().toLowerCase() == 'genres').firstOrNull;

/// The genres to offer, in name order: curated collections, else built-in genres of films and shows.
Future<List<BaseItem>> loadGenres(JellyfinClient api, List<BaseItem> views) async {
  final curated = curatedGenresLibrary(views);
  if (curated != null) return (await api.items(parentId: curated.id, sortBy: const [SortBy.sortName], limit: 200)).items;
  return api.genres(includeItemTypes: const ['Movie', 'Series']);
}

/// Titles in [genre], which is either a curated collection or a built-in genre; with
/// [unwatchedOnly], only those not yet watched.
Future<ItemsResult> genreTitles(
  JellyfinClient api,
  BaseItem genre, {
  List<SortBy> sortBy = const [SortBy.sortName],
  int? limit,
  int? startIndex,
  bool unwatchedOnly = false,
  List<String> includeItemTypes = const ['Movie', 'Series'],
  List<int> years = const [],
  double? minCommunityRating,
  List<String> fields = JellyfinClient.defaultFields,
  bool lean = false,
}) {
  final isPlayed = unwatchedOnly ? false : null;
  if (genre.type == 'Genre') {
    return api.items(
      genres: [genre.name],
      recursive: true,
      includeItemTypes: includeItemTypes,
      sortBy: sortBy,
      limit: limit,
      startIndex: startIndex,
      isPlayed: isPlayed,
      years: years,
      minCommunityRating: minCommunityRating,
      fields: fields,
      lean: lean,
    );
  }
  return api.items(
    parentId: genre.id,
    sortBy: sortBy,
    limit: limit,
    startIndex: startIndex,
    isPlayed: isPlayed,
    years: years,
    minCommunityRating: minCommunityRating,
    fields: fields,
    lean: lean,
  );
}

/// A genre's titles in a shuffled order, a page at a time, for a home row that scrolls through the
/// whole genre. The order is drawn once (a light list of ids, so it costs little even for a large
/// genre) and pages are fetched by id, so paging never repeats or skips a title, as asking the
/// server for "random, from the 21st" would.
class GenrePager {
  GenrePager(this.api, this.genre, {this.unwatchedOnly = false, this.pageSize = 20, this.limit = 2000});

  final JellyfinClient api;
  final BaseItem genre;
  final bool unwatchedOnly;
  final int pageSize;

  /// The most titles a row runs to.
  final int limit;

  List<String>? _order;
  int _next = 0;

  /// True once every title has been handed out.
  bool get done => _order != null && _next >= _order!.length;

  /// The first page, in a newly drawn order. The first call fixes the order the row then pages
  /// through; a later call (fetching a fresh copy to save for next time) does not disturb it.
  Future<List<BaseItem>> first() async {
    final order = [for (final t in (await genreTitles(api, genre, sortBy: const [SortBy.random], limit: limit, unwatchedOnly: unwatchedOnly, fields: const [], lean: true)).items) t.id];
    final page = await _fetch(order.take(pageSize).toList());
    if (_order == null) {
      _order = order;
      _next = page.isEmpty ? 0 : pageSize.clamp(0, order.length);
    }
    return page;
  }

  /// The next page; empty once the genre has run out (or before [first]).
  Future<List<BaseItem>> next() async {
    final order = _order;
    if (order == null || _next >= order.length) return const [];
    final ids = order.sublist(_next, (_next + pageSize).clamp(0, order.length));
    final page = await _fetch(ids);
    _next += ids.length;
    return page;
  }

  /// [ids] in that order (the server keeps the order asked for; sorted here too, to be sure).
  Future<List<BaseItem>> _fetch(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final items = (await api.items(ids: ids)).items;
    final at = {for (final (i, id) in ids.indexed) id: i};
    return items..sort((a, b) => (at[a.id] ?? 0).compareTo(at[b.id] ?? 0));
  }
}
