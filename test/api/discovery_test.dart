// Finding servers: reply parsing, address candidates, probing, and a real UDP round trip on loopback.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  test('candidate addresses, best first', () {
    expect(candidateAddresses('  '), isEmpty);
    expect(candidateAddresses('http://media.lan:8096/'), ['http://media.lan:8096']);
    expect(candidateAddresses('https://jf.example.org/jellyfin'), ['https://jf.example.org/jellyfin']);
    expect(candidateAddresses('192.168.0.10'), ['https://192.168.0.10', 'http://192.168.0.10:8096', 'http://192.168.0.10']);
    expect(candidateAddresses('media.lan:8097'), ['https://media.lan:8097', 'http://media.lan:8097']);
    expect(candidateAddresses('jf.example.org/jellyfin/'), ['https://jf.example.org/jellyfin', 'http://jf.example.org:8096/jellyfin', 'http://jf.example.org/jellyfin']);
    expect(candidateAddresses('[fe80::1]:8096'), ['https://[fe80::1]:8096', 'http://[fe80::1]:8096']);
  });

  test('local and remote addresses', () {
    for (final local in ['http://192.168.0.10:8096', 'http://10.1.2.3', 'http://172.20.0.5:8096', '127.0.0.1', 'http://localhost:8096', 'http://[::1]:8096', 'http://[fd12:3456::1]', 'http://den:8096', 'http://den.local', 'https://media.lan', 'http://nas.home.arpa:8096', 'http://100.101.102.103:8096', 'http://169.254.1.1']) {
      expect(isLocalAddress(local), isTrue, reason: local);
      expect(isUnprotectedRemote(local), isFalse, reason: local);
    }
    for (final remote in ['http://jf.example.org:8096', 'http://203.0.113.7:8096', 'http://172.32.0.1', 'http://[2001:db8::1]:8096', 'http://my.dyndns.net']) {
      expect(isLocalAddress(remote), isFalse, reason: remote);
      expect(isUnprotectedRemote(remote), isTrue, reason: remote);
    }
    expect(isUnprotectedRemote('https://jf.example.org'), isFalse, reason: 'encrypted is fine wherever it goes');
  });

  test('secrets are blanked for logging', () {
    expect(redactSecrets('http://pi:8096/Videos/i1/stream?static=true&mediaSourceId=m1&api_key=abc123&x=1'), 'http://pi:8096/Videos/i1/stream?static=true&mediaSourceId=m1&api_key=[hidden]&x=1');
    expect(redactSecrets('/videos/i/master.m3u8?ApiKey=SECRET&PlaySessionId=p'), '/videos/i/master.m3u8?ApiKey=[hidden]&PlaySessionId=p');
    expect(redactSecrets('MediaBrowser Client="Admit One", Token="SECRET"'), 'MediaBrowser Client="Admit One", Token="[hidden]"');
    expect(redactSecrets('Failed to open http://h/v?api_key=SECRET.'), isNot(contains('SECRET')));
    expect(redactSecrets('GET http://h/QuickConnect/Connect?secret=SECRET'), 'GET http://h/QuickConnect/Connect?secret=[hidden]');
    expect(redactSecrets('nothing to hide here'), 'nothing to hide here');
  });

  test('discovery replies', () {
    final s = parseDiscoveryReply(utf8.encode('{"Address":"http://192.168.0.10:8096/","Id":"abc","Name":"Den","EndpointAddress":null}'))!;
    expect([s.address, s.id, s.name], ['http://192.168.0.10:8096', 'abc', 'Den']);
    expect(parseDiscoveryReply(utf8.encode('{"Address":"http://x:1"}'))!.name, 'http://x:1');
    for (final bad in ['hello', '[]', '{"Name":"x"}', '{"Address":"no-scheme"}', '{"Address":5}']) {
      expect(parseDiscoveryReply(utf8.encode(bad)), isNull, reason: bad);
    }
    expect(parseDiscoveryReply([0xff, 0xfe, 0x00]), isNull);
  });

  group('probing', () {
    http.Client only(String good) => MockClient((r) async {
      if (r.url.toString() == '$good/System/Info/Public') return http.Response(jsonEncode({'ServerName': 'Den', 'Id': 'abc', 'Version': '10.10.0'}), 200);
      if (r.url.host == 'web') return http.Response('<html>hello</html>', 200);
      return http.Response('', 404);
    });

    test('a typed host resolves to the first address that is a Jellyfin server', () async {
      final tried = <String>[];
      final s = await findServer(
        'den.lan',
        httpClientFactory: () => MockClient((r) async {
          tried.add(r.url.origin);
          if (r.url.origin == 'http://den.lan:8096') return http.Response(jsonEncode({'ServerName': 'Den', 'Id': 'abc', 'Version': '10.10.0'}), 200);
          return http.Response('', 404);
        }),
      );
      expect(s!.address, 'http://den.lan:8096');
      expect(s.name, 'Den');
      expect(s.version, '10.10.0');
      expect(tried, ['https://den.lan', 'http://den.lan:8096']);
    });

    test('a web server that is not Jellyfin, or nothing at all, is not accepted', () async {
      expect(await findServer('web', httpClientFactory: () => only('http://den.lan:8096')), isNull);
      expect(await findServer('nowhere', httpClientFactory: () => only('http://den.lan:8096')), isNull);
      expect(await probeServer('http://x', httpClient: MockClient((_) async => throw const SocketException('down'))), isNull);
    });
  });

  test('discovery over UDP: asks, collects answers, drops duplicates and junk', () async {
    // a stand-in server on loopback that answers the question the way Jellyfin does
    final responder = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(responder.close);
    final asked = <String>[];
    responder.listen((e) {
      if (e != RawSocketEvent.read) return;
      final p = responder.receive();
      if (p == null) return;
      asked.add(utf8.decode(p.data));
      responder.send(utf8.encode('not json'), p.address, p.port);
      final reply = utf8.encode('{"Address":"http://127.0.0.1:8096","Id":"abc","Name":"Den","EndpointAddress":null}');
      responder.send(reply, p.address, p.port);
      responder.send(reply, p.address, p.port);
    });
    final found = await discoverServers(wait: const Duration(milliseconds: 400), port: responder.port, targets: [InternetAddress.loopbackIPv4]);
    expect(asked, ['who is JellyfinServer?']);
    expect(found, hasLength(1));
    expect(found.single.address, 'http://127.0.0.1:8096');
    expect(found.single.name, 'Den');
  });

  test('discovery with nobody answering returns nothing, promptly', () async {
    final quiet = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(quiet.close);
    final sw = Stopwatch()..start();
    expect(await discoverServers(wait: const Duration(milliseconds: 200), port: quiet.port, targets: [InternetAddress.loopbackIPv4]), isEmpty);
    expect(sw.elapsedMilliseconds, lessThan(1500));
  });
}
