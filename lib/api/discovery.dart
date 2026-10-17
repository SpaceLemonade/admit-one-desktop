/// Finding a Jellyfin server: on the local network, or from an address the user typed.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// A server that answered, with the address to reach it.
class ServerInfo {
  const ServerInfo({required this.address, required this.name, this.id, this.version});

  /// Base URL without a trailing slash, e.g. `http://192.168.0.10:8096`.
  final String address;
  final String name;
  final String? id;
  final String? version;

  @override
  String toString() => '$name ($address)';
}

/// Asks the local network who is a Jellyfin server and collects the answers for [wait].
///
/// Jellyfin listens for the UDP broadcast "who is JellyfinServer?" on port 7359 and replies with
/// JSON holding its Address, Id and Name. Many home routers and firewalls drop broadcasts between
/// devices, so the same question is also sent directly to every address of each local /24
/// network (one small packet each). Returns an empty list when nothing answers; never throws.
Future<List<ServerInfo>> discoverServers({Duration wait = const Duration(seconds: 2), int port = 7359, List<InternetAddress>? targets}) async {
  final found = <String, ServerInfo>{};
  final trusted = <String>{}; // servers whose entry came from the server itself
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final done = Completer<void>();
    socket.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        final packet = socket!.receive();
        if (packet == null) return;
        final server = parseDiscoveryReply(packet.data);
        if (server == null) return;
        // Anything on the network can answer, and claim to be any server. An answer giving its
        // own address is believed over one pointing somewhere else, so another device can't
        // replace the real server's entry with an address of its choosing.
        final key = server.id ?? server.address;
        final own = Uri.tryParse(server.address)?.host == packet.address.address;
        if (!found.containsKey(key) || (own && !trusted.contains(key))) found[key] = server;
        if (own) trusted.add(key);
      },
      onError: (Object _) {},
      onDone: () => done.isCompleted ? null : done.complete(),
    );
    final message = utf8.encode('who is JellyfinServer?');
    for (final target in targets ?? await _broadcastAddresses()) {
      try {
        socket.send(message, target, port);
      } on Object {
        // one unreachable network does not stop the others
      }
    }
    await Future.any([done.future, Future<void>.delayed(wait)]);
  } on Object {
    // no network, or broadcasting is not allowed: nothing found
  } finally {
    socket?.close();
  }
  return found.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Where to ask: the general broadcast address, then for each local private IPv4 network
/// (taken as a /24, the usual home network) its broadcast address and every host on it.
Future<List<InternetAddress>> _broadcastAddresses() async {
  final out = <String>{'255.255.255.255'};
  try {
    for (final interface in await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false)) {
      for (final a in interface.addresses) {
        final p = a.address.split('.').map(int.tryParse).toList();
        if (p.length != 4 || p.contains(null)) continue;
        // private ranges only: never sweep a public network
        final private = p[0] == 10 || (p[0] == 172 && p[1]! >= 16 && p[1]! <= 31) || (p[0] == 192 && p[1] == 168);
        if (!private) continue;
        final net = '${p[0]}.${p[1]}.${p[2]}';
        out.add('$net.255');
        for (var host = 1; host < 255; host++) {
          if (host != p[3]) out.add('$net.$host');
        }
      }
    }
  } on Object {
    // the general address alone will do
  }
  return [for (final a in out) InternetAddress(a)];
}

/// Reads one discovery reply; null when it is not a usable Jellyfin answer.
ServerInfo? parseDiscoveryReply(List<int> data) {
  try {
    final j = jsonDecode(utf8.decode(data));
    if (j is! Map) return null;
    final address = j['Address'];
    if (address is! String) return null;
    final scheme = Uri.tryParse(address)?.scheme;
    if (scheme != 'http' && scheme != 'https') return null;
    final name = j['Name'];
    return ServerInfo(address: address.replaceAll(RegExp(r'/+$'), ''), name: name is String && name.isNotEmpty ? name : address, id: j['Id'] is String ? j['Id'] as String : null);
  } on Object {
    return null;
  }
}

/// The addresses worth trying for what the user typed, best first.
///
/// With a scheme it is used as written. Without one: https first, then http; a bare host gets
/// Jellyfin's usual port 8096 for http (and is also tried on plain port 80 last).
List<String> candidateAddresses(String typed) {
  var t = typed.trim().replaceAll(RegExp(r'/+$'), '');
  if (t.isEmpty) return const [];
  if (t.contains('://')) return [t];
  final slash = t.indexOf('/');
  final hostPort = slash < 0 ? t : t.substring(0, slash);
  final path = slash < 0 ? '' : t.substring(slash);
  // an IPv6 literal in brackets, or host:port
  final hasPort = RegExp(r'^(\[[^\]]+\]|[^:]+):\d+$').hasMatch(hostPort);
  if (hasPort) return ['https://$hostPort$path', 'http://$hostPort$path'];
  return ['https://$hostPort$path', 'http://$hostPort:8096$path', 'http://$hostPort$path'];
}

/// Checks [address] is a Jellyfin server; null when it is not or cannot be reached.
Future<ServerInfo?> probeServer(String address, {http.Client? httpClient, Duration timeout = const Duration(seconds: 4)}) async {
  final client = httpClient ?? http.Client();
  try {
    final base = address.replaceAll(RegExp(r'/+$'), '');
    final r = await client.get(Uri.parse('$base/System/Info/Public'), headers: {'Accept': 'application/json'}).timeout(timeout);
    if (r.statusCode != 200) return null;
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map || (j['Id'] is! String && j['ServerName'] is! String && j['Version'] is! String)) return null;
    final name = j['ServerName'];
    return ServerInfo(address: base, name: name is String && name.isNotEmpty ? name : base, id: j['Id'] is String ? j['Id'] as String : null, version: j['Version'] is String ? j['Version'] as String : null);
  } on Object {
    return null;
  } finally {
    if (httpClient == null) client.close();
  }
}

/// Turns what the user typed into a working server address, trying [candidateAddresses] in order.
Future<ServerInfo?> findServer(String typed, {http.Client Function()? httpClientFactory, Duration timeout = const Duration(seconds: 4)}) async {
  for (final address in candidateAddresses(typed)) {
    final client = httpClientFactory?.call();
    try {
      final server = await probeServer(address, httpClient: client, timeout: timeout);
      if (server != null) return server;
    } finally {
      client?.close();
    }
  }
  return null;
}

/// Whether [address] points inside the home or office network: a private or loopback IP, a
/// single-label host name, or a name under one of the suffixes reserved for local networks.
/// Anything else has to be assumed to cross the internet.
bool isLocalAddress(String address) {
  final Uri uri;
  try {
    uri = Uri.parse(address.contains('://') ? address : 'http://$address');
  } on FormatException {
    return false;
  }
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return false;
  final ip = InternetAddress.tryParse(host);
  if (ip != null) {
    if (ip.isLoopback || ip.isLinkLocal) return true;
    final b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4) {
      return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
    }
    return (b[0] & 0xfe) == 0xfc; // IPv6 unique local addresses, fc00::/7
  }
  if (host == 'localhost' || !host.contains('.')) return true;
  return const ['.local', '.lan', '.home', '.internal', '.home.arpa', '.localdomain'].any(host.endsWith);
}

/// True when signing in at [address] would send the password and access token unprotected over
/// the internet: a plain http address that is not on the local network.
bool isUnprotectedRemote(String address) => address.toLowerCase().startsWith('http://') && !isLocalAddress(address);

/// [text] with access keys blanked, safe to print or log. Stream, subtitle and converted-stream
/// addresses carry the user's key in their query; never log one without passing it through here.
String redactSecrets(String text) =>
    text.replaceAllMapped(RegExp(r'''((?:api_key|apikey|access_token|token|secret)=)[^&\s"']+''', caseSensitive: false), (m) => '${m[1]}[hidden]').replaceAllMapped(RegExp(r'(Token=")[^"]*(")'), (m) => '${m[1]}[hidden]${m[2]}');
