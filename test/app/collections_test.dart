// Film collections worked out by the app from what a (pretend) server says about its films.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  late List<String> lookups; // the series the catalogue was asked about
  late int lookupStatus;
  late Object? serverArt; // what the server answers for its collection-art index (null: it has none)

  Map<String, dynamic> film(String id, String name, int year, {String? series, String? tmdb, bool poster = true}) => {
    'Id': id,
    'Name': name,
    'Type': 'Movie',
    'ProductionYear': year,
    'ImageTags': {if (poster) 'Primary': 'tag-$id'},
    'ProviderIds': {'Tmdb': tmdb ?? 't$id', 'TmdbCollection': ?series},
  };

  // as the server returns them: oldest first
  final library = [
    film('a', 'Die Hard', 1988, series: '1570'),
    film('b', 'Die Hard 2', 1990, series: '1570'),
    film('c', 'Die Hard with a Vengeance', 1995, series: '1570'),
    film('d', 'Alien', 1979, series: '8091'),
    film('e', 'Heat', 1995),
    film('f', 'Batman Begins', 2005, series: '263'),
    film('g', 'The Dark Knight', 2008, series: '263'),
    film('h', 'Blade Runner', 1982, series: '422837', tmdb: '78'),
    film('i', 'Blade Runner', 1982, series: '422837', tmdb: '78'), // the same film twice
  ];

  JellyfinClient client() => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: 'tok',
    userId: 'u1',
    httpClient: MockClient((r) async {
      const json = {'content-type': 'application/json'};
      if (r.method == 'POST' && r.url.path == '/Items/RemoteSearch/BoxSet') {
        final id = ((jsonDecode(r.body) as Map)['SearchInfo'] as Map)['ProviderIds']['Tmdb'] as String;
        lookups.add(id);
        if (lookupStatus != 200) return http.Response('no', lookupStatus);
        final names = {'1570': 'Die Hard Collection', '263': 'The Dark Knight Collection'};
        return http.Response(jsonEncode([if (names[id] != null) {'Name': names[id], 'ImageUrl': 'https://image.tmdb.org/t/p/original/$id.jpg'}]), 200, headers: json);
      }
      if (r.url.path.startsWith('/web/')) {
        return serverArt == null ? http.Response('Not found', 404) : http.Response(serverArt is String ? serverArt as String : jsonEncode(serverArt), 200, headers: json);
      }
      final ids = r.url.queryParameters['ids']?.split(',');
      final items = ids == null ? library : library.where((f) => ids.contains(f['Id'])).toList();
      return http.Response(jsonEncode({'Items': items, 'TotalRecordCount': items.length}), 200, headers: json);
    }),
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('collections_test');
    keepCollectionNamesIn(File('${dir.path}/collections.json'));
    collectionArtFolder = Directory('${dir.path}/collection-art');
    lookups = [];
    lookupStatus = 200;
    serverArt = null;
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('a series with two or more different films is a collection; one film, or one film twice, is not', () async {
    final found = await loadCollections(client());
    expect([for (final c in found) c.tmdbId], ['263', '1570']); // by name: Dark Knight (no "The"), Die Hard
    expect([for (final c in found) c.films.length], [2, 3]);
    expect(found.last.films.first.name, 'Die Hard'); // oldest first
  });

  test('names and posters come from the catalogue, and are asked for only once', () async {
    var found = await loadCollections(client());
    expect([for (final c in found) c.name], ['The Dark Knight Collection', 'Die Hard Collection']);
    expect([for (final c in found) c.shortName], ['The Dark Knight', 'Die Hard']);
    expect(found.last.posterUrl(client(), 600).toString(), 'https://image.tmdb.org/t/p/w500/1570.jpg');
    expect(found.last.posterUrl(client(), 400).toString(), 'https://image.tmdb.org/t/p/w342/1570.jpg');
    expect(lookups.toSet(), {'263', '1570'});

    lookups.clear();
    found = await loadCollections(client());
    expect(lookups, isEmpty);
    expect(found.last.name, 'Die Hard Collection');

    // and they are still known after a restart
    keepCollectionNamesIn(File('${dir.path}/collections.json'));
    found = await loadCollections(client());
    expect(lookups, isEmpty);
    expect(found.first.name, 'The Dark Knight Collection');
  });

  test('when the server will not ask the catalogue, names come from the films and art from the first film', () async {
    lookupStatus = 403;
    final api = client();
    final found = await loadCollections(api);
    expect(lookups.length, lessThanOrEqualTo(4)); // gives up after the first refusals
    expect({for (final c in found) c.name}, {'Batman Begins', 'Die Hard'});
    final dieHard = found.firstWhere((c) => c.tmdbId == '1570');
    expect(dieHard.posterUrl(api, 600).toString(), contains('/Items/a/Images/Primary'));

    lookups.clear();
    await loadCollections(api);
    expect(lookups, isEmpty); // not asked again this run
  });

  test('a tile stands for its collection, whose films come back in full', () async {
    final api = client();
    final found = await loadCollections(api);
    final tile = found.last.tile;
    expect((tile.name, tile.type, tile.childCount), ('Die Hard', FilmCollection.tileType, 3));
    expect(collectionOf(tile), same(found.last));
    expect(collectionOf(const BaseItem(id: 'x', name: 'Heat', type: 'Movie')), isNull);
    final films = await collectionFilms(api, found.last);
    expect([for (final f in films.items) f.name], ['Die Hard', 'Die Hard 2', 'Die Hard with a Vengeance']);
  });

  test('a poster of your own, named after the series id, replaces the catalogue\'s', () async {
    collectionArtFolder.createSync();
    File('${collectionArtFolder.path}/1570.jpg').writeAsBytesSync([0]);
    File('${collectionArtFolder.path}/notes.txt').writeAsStringSync('not a poster');
    final api = client();
    final found = await loadCollections(api);
    final own = found.last.posterUrl(api, 600)!;
    expect((own.scheme, own.pathSegments.last, own.queryParameters['height']), ('file', '1570.jpg', '600'));
    expect(found.first.posterUrl(api, 600).toString(), startsWith('https://image.tmdb.org/')); // no picture of its own
  });

  test('a poster kept on the server replaces the catalogue\'s; one on this computer replaces both', () async {
    serverArt = {
      'version': 1,
      'posters': {
        '1570': {'file': '1570.jpg', 'v': 'abc'},
        '263': {'file': '263.jpg', 'v': 'def'},
      },
    };
    collectionArtFolder.createSync();
    File('${collectionArtFolder.path}/263.png').writeAsBytesSync([0]);
    final api = client();
    final found = await loadCollections(api);
    expect(found.last.posterUrl(api, 600).toString(), 'http://pi:8096/web/admit-one/collection-art/1570.jpg?v=abc');
    expect(found.first.posterUrl(api, 600)!.scheme, 'file');
  });

  test('a server whose web folder answers with something else has no chosen posters', () async {
    serverArt = '<html>not json</html>';
    final api = client();
    final found = await loadCollections(api);
    expect(found.last.posterUrl(api, 600).toString(), startsWith('https://image.tmdb.org/'));
  });

  test('guessing a name from titles', () {
    expect(guessCollectionName(['Die Hard', 'Die Hard 2', 'Die Hard with a Vengeance', 'Live Free or Die Hard', 'A Good Day to Die Hard']), 'Die Hard');
    expect(guessCollectionName(['Blade Runner', 'Blade Runner 2049']), 'Blade Runner');
    expect(guessCollectionName(['Sicario', 'Sicario: Day of the Soldado']), 'Sicario');
    expect(guessCollectionName(['The Lord of the Rings: The Fellowship of the Ring', 'The Lord of the Rings: The Two Towers']), 'The Lord of the Rings');
    expect(guessCollectionName(['Batman Begins', 'The Dark Knight', 'The Dark Knight Rises']), 'The Dark Knight');
    expect(guessCollectionName(['First Blood', 'Rambo']), 'First Blood');
  });
}
