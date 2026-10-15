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
}) {
  final isPlayed = unwatchedOnly ? false : null;
  if (genre.type == 'Genre') {
    return api.items(
      genres: [genre.name],
      recursive: true,
      includeItemTypes: const ['Movie', 'Series'],
      sortBy: sortBy,
      limit: limit,
      startIndex: startIndex,
      isPlayed: isPlayed,
    );
  }
  return api.items(parentId: genre.id, sortBy: sortBy, limit: limit, startIndex: startIndex, isPlayed: isPlayed);
}
