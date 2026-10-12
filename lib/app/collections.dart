import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api/api.dart';
import 'disk_cache.dart';

/// Film collections: films of the same series (Die Hard, Harry Potter), gathered by the app itself.
/// The server marks each film with the id of the series it belongs to in its film catalogue (TMDb);
/// every series the library holds two or more films of is a collection. Nothing has to be set up
/// on the server, and its own collections (which the home page's genre rows may be made of) are left alone.
/// The series' name and poster are asked from the catalogue through the server, once, and kept.
///
/// A chosen poster replaces the catalogue's. The server's owner can keep a set on the server for
/// every device (see [JellyfinClient.collectionArt]); a picture named after the series' catalogue
/// id (`8945.jpg` for Mad Max; jpg, png or webp) in [collectionArtFolder] on this computer
/// replaces both.
class FilmCollection {
  FilmCollection({required this.tmdbId, required this.name, required this.films, this.poster, this.serverPoster, this.ownPoster});

  /// The series' id in the film catalogue.
  final String tmdbId;

  /// As the catalogue names it ("Die Hard Collection"), or a guess from the films' titles.
  final String name;

  /// The films of it in the library, oldest first (names and ids only: see [collectionFilms]).
  final List<BaseItem> films;

  /// The catalogue's poster for the series, when it has one.
  final String? poster;

  /// The poster the server's owner chose for it, when the server keeps one.
  final Uri? serverPoster;

  /// The user's own poster for it, when there is one in [collectionArtFolder].
  final File? ownPoster;

  /// The name without the word every one of them ends with: "Die Hard".
  String get shortName {
    final short = name.replaceFirst(RegExp(r'\s+collection$', caseSensitive: false), '').trim();
    return short.isEmpty ? name : short;
  }

  /// The collection as something the poster grids can show and open.
  BaseItem get tile => BaseItem(id: '$_tileId$tmdbId', name: shortName, type: tileType, childCount: films.length);

  /// The poster's address for artwork drawn [pixels] tall: the user's own; else the server
  /// owner's choice; else the catalogue's, in the smallest of its sizes that is large enough; else
  /// the first film's own poster.
  Uri? posterUrl(JellyfinClient api, int pixels) {
    // (the height rides along so the picture is decoded at the size it is shown: see cachedImage)
    if (ownPoster != null) return ownPoster!.uri.replace(queryParameters: {'height': '$pixels'});
    if (serverPoster != null) return serverPoster;
    final match = poster == null ? null : _catalogueImage.firstMatch(poster!);
    if (match != null) {
      final width = const [342, 500, 780].firstWhere((w) => w * 3 / 2 >= pixels, orElse: () => 780);
      return Uri.parse('${match[1]}w$width${match[2]}');
    }
    if (poster != null) return Uri.tryParse(poster!);
    return films.isEmpty ? null : api.imageUrl(films.first.id, maxHeight: pixels);
  }

  /// The [BaseItem.type] of a collection's [tile].
  static const tileType = 'FilmCollection';
  static const _tileId = 'film-collection:';
  static final _catalogueImage = RegExp(r'^(https://image\.tmdb\.org/t/p/)original(/.+)$');
}

/// Where the user's own collection posters are looked for: `collection-art` beside the app's settings.
Directory collectionArtFolder = Directory('${SessionStore.defaultDirectory().path}${Platform.pathSeparator}collection-art');

/// The pictures in [collectionArtFolder], by the catalogue id each is named after.
Map<String, File> _ownPosters() {
  try {
    return {
      for (final f in collectionArtFolder.listSync().whereType<File>())
        if (RegExp(r'^(\d+)\.(jpe?g|png|webp)$', caseSensitive: false).firstMatch(f.uri.pathSegments.last) case final m?) m[1]!: f,
    };
  } catch (_) {
    return const {}; // no such folder: nobody has put a poster there
  }
}

final _shown = <String, FilmCollection>{};

/// The collection a [FilmCollection.tile] stands for (one of those last listed by [loadCollections]).
FilmCollection? collectionOf(BaseItem tile) => tile.type == FilmCollection.tileType ? _shown[tile.id] : null;

/// Every collection in the library, by name. Names not yet known are asked for first, for at most
/// [patience]; a collection still without one is named after its films, and gets its own name the
/// next time.
Future<List<FilmCollection>> loadCollections(JellyfinClient api, {Duration patience = const Duration(seconds: 10)}) async {
  final films = (await api.items(
    includeItemTypes: const ['Movie'],
    recursive: true,
    fields: const ['ProviderIds'],
    sortBy: const [SortBy.premiereDate, SortBy.sortName],
    lean: true, // every film in the library: only its name and ids are wanted
  )).items;
  final series = <String, List<BaseItem>>{};
  for (final film in films) {
    final id = film.providerIds['TmdbCollection'];
    if (id != null && id.isNotEmpty) (series[id] ??= []).add(film);
  }
  // two copies of one film are still one film
  series.removeWhere((_, films) => {for (final f in films) f.providerIds['Tmdb'] ?? f.id}.length < 2);
  await _CatalogueNames.learn(api, series.keys).timeout(patience, onTimeout: () {});
  final own = _ownPosters();
  var chosen = const <String, Uri>{};
  try {
    chosen = await api.collectionArt();
  } catch (_) {
    // the catalogue's posters will do
  }
  final collections = [
    for (final MapEntry(key: id, value: films) in series.entries)
      FilmCollection(
        tmdbId: id,
        name: _CatalogueNames.known[id]?.name ?? guessCollectionName([for (final f in films) f.name]),
        poster: _CatalogueNames.known[id]?.imageUrl,
        serverPoster: chosen[id],
        ownPoster: own[id],
        films: films,
      ),
  ]..sort((a, b) => _sortKey(a.shortName).compareTo(_sortKey(b.shortName)));
  _shown
    ..clear()
    ..addEntries([for (final c in collections) MapEntry(c.tile.id, c)]);
  return collections;
}

/// The films of [collection] with everything the grids and the title page show, oldest first.
Future<ItemsResult> collectionFilms(JellyfinClient api, FilmCollection collection) =>
    api.items(ids: [for (final f in collection.films) f.id], sortBy: const [SortBy.premiereDate, SortBy.sortName]);

String _sortKey(String name) => name.toLowerCase().replaceFirst(RegExp(r'^(the|a|an)\s+'), '');

/// A name for a series from its films' [titles] (oldest first), for when the catalogue cannot be
/// asked: the words most of them begin with ("Die Hard"), else the first film's title.
String guessCollectionName(List<String> titles) {
  if (titles.isEmpty) return '';
  List<String> words(String title) => [for (final w in title.split(RegExp(r'\s+'))) w.replaceFirst(RegExp(r'[:,\-–]+$'), '')].where((w) => w.isNotEmpty).toList();
  final all = [for (final t in titles) words(t)];
  bool startsWith(List<String> title, List<String> start) =>
      title.length >= start.length && [for (var i = 0; i < start.length; i++) title[i].toLowerCase() == start[i].toLowerCase()].every((same) => same);
  var best = const <String>[];
  for (final title in all) {
    for (var n = title.length; n > best.length; n--) {
      final start = title.sublist(0, n);
      if (RegExp(r'^\d+$').hasMatch(start.last)) continue; // "Die Hard 2" is a film, not the series
      if (all.where((t) => startsWith(t, start)).length * 5 >= all.length * 3) {
        best = start;
        break;
      }
    }
  }
  // "The Lord of the Rings: The ..." share one word too many
  const loose = {'the', 'a', 'an', 'of', 'and', 'in', 'to', '&'};
  while (best.isNotEmpty && loose.contains(best.last.toLowerCase())) {
    best = best.sublist(0, best.length - 1);
  }
  return best.isEmpty ? titles.first : best.join(' ');
}

/// What the catalogue calls each series, kept in the cache folder so each is asked for only once.
abstract final class _CatalogueNames {
  static Map<String, RemoteMatch> get known => _known ??= _read();
  static Map<String, RemoteMatch>? _known;
  static File _file = DiskCache.file('collections.json');
  static final _asking = <String, Future<void>>{};
  static bool _refused = false;

  static Map<String, RemoteMatch> _read() {
    try {
      final saved = jsonDecode(_file.readAsStringSync());
      if (saved is! Map<String, dynamic>) return {};
      return {
        for (final MapEntry(:key, :value) in saved.entries)
          if (value is Map<String, dynamic>) key: ?RemoteMatch.fromJson(value),
      };
    } catch (_) {
      return {}; // nothing saved yet
    }
  }

  static void _write() {
    try {
      DiskCache.keepPrivate();
      final tmp = File('${_file.path}.tmp')
        ..writeAsStringSync(jsonEncode({for (final MapEntry(:key, :value) in known.entries) key: {'Name': value.name, 'ImageUrl': value.imageUrl}}));
      tmp.renameSync(_file.path);
    } catch (_) {}
  }

  /// Ask the catalogue about each of [ids] not known yet, a few at a time. Carries on after the
  /// caller stops waiting; gives up for this run if the server won't allow the question.
  static Future<void> learn(JellyfinClient api, Iterable<String> ids) async {
    final todo = [for (final id in ids) if (!known.containsKey(id)) id];
    if (todo.isEmpty || _refused) return;
    var next = 0, learned = false;
    Future<void> worker() async {
      while (next < todo.length && !_refused) {
        final id = todo[next++];
        await (_asking[id] ??= () async {
          try {
            final match = await api.boxSetLookup(tmdbId: id);
            if (match != null) {
              known[id] = match;
              learned = true;
            }
          } on JellyfinException catch (e) {
            if (e.isUnauthorized) _refused = true; // this account may not ask; names come from the films
          } catch (_) {
            // not reachable just now: try again the next time
          } finally {
            _asking.remove(id)?.ignore();
          }
        }());
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    if (learned) _write();
  }
}

/// For tests: forget what was learned and keep the names in [file] from here on.
@visibleForTesting
void keepCollectionNamesIn(File file) {
  _CatalogueNames._file = file;
  _CatalogueNames._known = null;
  _CatalogueNames._refused = false;
}
