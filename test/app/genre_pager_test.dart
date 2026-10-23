// A genre handed out a page at a time, in one shuffled order: never a title twice, none missed.
import 'dart:convert';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/genres.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late List<Map<String, String>> asked;
  late int draws;
  final all = [for (var i = 0; i < 47; i++) 'm$i'];
  setUp(() {
    asked = [];
    draws = 0;
  });

  JellyfinClient client() => JellyfinClient(
    serverUrl: 'http://pi:8096',
    deviceId: 'dev1',
    accessToken: 'tok',
    userId: 'u1',
    httpClient: MockClient((r) async {
      final q = r.url.queryParameters;
      asked.add(q);
      // the order list: a different shuffle every time it is asked for, as the server's would be
      final ids = q['ids'] != null ? q['ids']!.split(',') : (List.of(all)..shuffle());
      if (q['ids'] == null) draws++;
      return http.Response(jsonEncode({'Items': [for (final id in ids.reversed) {'Id': id, 'Name': id, 'Type': 'Movie'}], 'TotalRecordCount': ids.length}), 200, headers: {'content-type': 'application/json'});
    }),
  );

  test('pages cover the whole genre once, in the order drawn, and then stop', () async {
    final pager = GenrePager(client(), const BaseItem(id: 'g1', name: 'Horror', type: 'Genre'), pageSize: 20);
    final seen = [...(await pager.first()).map((t) => t.id)];
    final order = asked.first;
    expect(order['sortBy'], 'Random');
    expect(order['genres'], 'Horror');
    expect(order['enableImages'], 'false', reason: 'the order list is light');
    for (var page = await pager.next(); page.isNotEmpty; page = await pager.next()) {
      seen.addAll(page.map((t) => t.id));
    }
    expect(seen.length, 47);
    expect(seen.toSet().length, 47, reason: 'no title twice, none missed');
    expect(pager.done, isTrue);
    expect(await pager.next(), isEmpty);
    expect(asked.where((q) => q['ids'] != null).every((q) => q['ids']!.split(',').length <= 20), isTrue, reason: 'asked for by id, a page at a time');
  });

  test('the server answering in another order does not change the row\'s order', () async {
    final pager = GenrePager(client(), const BaseItem(id: 'g1', name: 'Horror', type: 'Genre'), pageSize: 5);
    final first = await pager.first();
    expect([for (final t in first) t.id], asked.last['ids']!.split(','));
  });

  test('a second first() (a fresh copy saved for next time) leaves the order being paged alone', () async {
    final pager = GenrePager(client(), const BaseItem(id: 'g1', name: 'Horror', type: 'Genre'), pageSize: 20);
    final seen = [...(await pager.first()).map((t) => t.id)];
    await pager.first(); // a new shuffle, only for next time
    for (var page = await pager.next(); page.isNotEmpty; page = await pager.next()) {
      seen.addAll(page.map((t) => t.id));
    }
    expect(draws, 2);
    expect(seen.toSet().length, 47);
    expect(seen.length, 47);
  });

  test('unwatched only asks the server for unwatched titles; a collection genre lists its own titles', () async {
    await GenrePager(client(), const BaseItem(id: 'g1', name: 'Horror', type: 'Genre'), unwatchedOnly: true).first();
    expect(asked.first['isPlayed'], 'false');
    asked.clear();
    await GenrePager(client(), const BaseItem(id: 'c1', name: 'Horror', type: 'BoxSet')).first();
    expect(asked.first['parentId'], 'c1');
  });
}
