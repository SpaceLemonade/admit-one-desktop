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
