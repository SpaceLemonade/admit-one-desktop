// Being one of the user's devices: the server's live connection, and the commands it carries.
import 'dart:async';
import 'dart:convert';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/remote_control.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSocket implements RemoteSocket {
  final incoming = StreamController<dynamic>();
  final sent = <Map<String, dynamic>>[];
  bool closed = false;

  @override
  Stream<dynamic> get messages => incoming.stream;

  @override
  void send(String text) => sent.add(jsonDecode(text) as Map<String, dynamic>);

  @override
  Future<void> close() async {
    closed = true;
    await incoming.close();
  }

  void say(String type, [Object? data]) => incoming.add(jsonEncode({'MessageType': type, 'Data': ?data}));
}

void main() {
  group('reading commands', () {
    RemoteCommand? parse(String type, Object data) => parseRemoteCommand({'MessageType': type, 'Data': data});

    test('Play now, from a position', () {
      final c = parse('Play', {'ItemIds': ['0123456789abcdef0123456789abcdef', 'fedcba9876543210fedcba9876543210'], 'PlayCommand': 'PlayNow', 'StartPositionTicks': 1200000000}) as RemotePlay;
      expect(c.itemIds, ['0123456789abcdef0123456789abcdef', 'fedcba9876543210fedcba9876543210']);
      expect(c.start, const Duration(minutes: 2));
      expect((parse('Play', {'ItemIds': ['0123456789abcdef0123456789abcdef']}) as RemotePlay).start, Duration.zero);
    });

    test('queueing, an empty list and unknown messages are not commands', () {
      expect(parse('Play', {'ItemIds': ['0123456789abcdef0123456789abcdef'], 'PlayCommand': 'PlayNext'}), isNull);
      expect(parse('Play', {'ItemIds': <String>[]}), isNull);
      expect(parse('Sessions', {'x': 1}), isNull);
      expect(parse('GeneralCommand', {'Name': 'GoHome', 'Arguments': <String, String>{}}), isNull);
      expect(parseRemoteCommand({'MessageType': 'ForceKeepAlive', 'Data': 60}), isNull);
    });

    test('ids that are not Jellyfin ids, and impossible numbers, are not taken', () {
      // an "id" that would point a request elsewhere on the server, with this user's key
      expect(parse('Play', {'ItemIds': ['../../Users/u1/Items'], 'PlayCommand': 'PlayNow'}), isNull);
      expect(parse('Play', {'ItemIds': ['0123456789abcdef0123456789abcdef', 'x?y']}), isNull);
      expect(parse('GeneralCommand', {'Name': 'DisplayContent', 'Arguments': {'ItemId': '../Library'}}), isNull);
      // a GUID with dashes is an id too
      expect(parse('Play', {'ItemIds': ['01234567-89ab-cdef-0123-456789abcdef']}), isA<RemotePlay>());
      // a number too big for JSON arrives as infinity: no position rather than a crash
      expect((parse('Play', {'ItemIds': ['0123456789abcdef0123456789abcdef'], 'StartPositionTicks': double.infinity}) as RemotePlay).start, Duration.zero);
      expect((parse('Playstate', {'Command': 'Seek', 'SeekPositionTicks': -5}) as RemotePlaystate).seekTo, Duration.zero);
    });

    test('pause, stop, seek; and showing a title', () {
      expect((parse('Playstate', {'Command': 'Pause'}) as RemotePlaystate).command, 'Pause');
      final seek = parse('Playstate', {'Command': 'Seek', 'SeekPositionTicks': 300000000}) as RemotePlaystate;
      expect(seek.seekTo, const Duration(seconds: 30));
      expect((parse('Playstate', {'Command': 'Stop'}) as RemotePlaystate).seekTo, isNull);
      expect((parse('GeneralCommand', {'Name': 'DisplayContent', 'Arguments': {'ItemId': '0123456789abcdef0123456789abcdef', 'ItemType': 'Movie'}}) as RemoteShow).itemId, '0123456789abcdef0123456789abcdef');
    });
  });

  group('the live connection', () {
    late List<String> calls;
    late List<_FakeSocket> sockets;
    late List<Uri> opened;
    late List<Map<String, String>> signed;
    late bool refuse;
    setUp(() {
      calls = [];
      sockets = [];
      opened = [];
      signed = [];
      refuse = false;
    });

    JellyfinClient client({String token = 'tok'}) => JellyfinClient(
      serverUrl: 'http://pi:8096',
      deviceId: 'dev1',
      accessToken: token,
      userId: 'u1',
      httpClient: MockClient((r) async {
        calls.add('${r.method} ${r.url.path}');
        return http.Response('', 204);
      }),
    );

    RemoteControl remote(ValueNotifier<JellyfinClient?> who) => RemoteControl(
      who,
      retryAfter: const Duration(milliseconds: 20),
      open: (url, headers) async {
        opened.add(url);
        signed.add(headers);
        if (refuse) throw Exception('connection refused');
        final s = _FakeSocket();
        sockets.add(s);
        return s;
      },
    );

    Future<void> settle([int ms = 10]) => Future<void>.delayed(Duration(milliseconds: ms));

    test('signed in: connects, signed as this device, says what it can do, and passes commands on', () async {
      final who = ValueNotifier<JellyfinClient?>(client());
      final got = <RemoteCommand>[];
      final r = remote(who)..start(onCommand: got.add);
      await settle();
      expect(opened.single.toString(), 'ws://pi:8096/socket?deviceId=dev1', reason: 'no key in the address');
      expect(signed.single['Authorization'], allOf(contains('DeviceId="dev1"'), contains('Token="tok"')));
      expect(calls, ['POST /Sessions/Capabilities/Full']);
      sockets.single.say('Play', {'ItemIds': ['0123456789abcdef0123456789abcdef'], 'PlayCommand': 'PlayNow', 'StartPositionTicks': 0});
      sockets.single.say('UserDataChanged', {'UserId': 'u1'});
      sockets.single.incoming.add('not json');
      await settle();
      expect(got.single, isA<RemotePlay>());
      await r.stop();
      expect(sockets.single.closed, isTrue);
    });

    test('keeps the connection alive at half the time the server allows', () async {
      final who = ValueNotifier<JellyfinClient?>(client());
      final r = remote(who)..start(onCommand: (_) {});
      await settle();
      sockets.single.say('ForceKeepAlive', 10);
      await settle();
      expect(sockets.single.sent, [{'MessageType': 'KeepAlive'}], reason: 'one straight away');
      await r.stop();
    });

    test('signed out: no connection; signing in opens one, signing out closes it', () async {
      final who = ValueNotifier<JellyfinClient?>(null);
      final r = remote(who)..start(onCommand: (_) {});
      await settle();
      expect(opened, isEmpty);
      who.value = client();
      await settle();
      expect(sockets, hasLength(1));
      who.value = null;
      await settle();
      expect(sockets.single.closed, isTrue);
      expect(r.connected, isFalse);
      await r.stop();
    });

    test('a dropped connection is opened again, and a server that is away is tried again later', () async {
      final who = ValueNotifier<JellyfinClient?>(client());
      final r = remote(who)..start(onCommand: (_) {});
      await settle();
      refuse = true;
      await sockets.single.incoming.close(); // the server went away
      await settle(30);
      expect(opened.length, greaterThanOrEqualTo(2));
      expect(r.connected, isFalse);
      refuse = false;
      await settle(200);
      expect(r.connected, isTrue);
      expect(calls.where((c) => c == 'POST /Sessions/Capabilities/Full'), hasLength(2), reason: 'told again on the new connection');
      await r.stop();
    });
  });
}
