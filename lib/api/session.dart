/// Who is signed in, and where that is kept on disk.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../app/form_factor.dart';

/// A signed-in connection to one server.
class Session {
  const Session({required this.serverUrl, required this.userId, required this.accessToken, this.userName});

  /// Without a trailing slash, e.g. `http://192.168.0.10:8096`.
  final String serverUrl;
  final String userId;
  final String accessToken;
  final String? userName;

  Map<String, dynamic> toJson() => {'serverUrl': serverUrl, 'userId': userId, 'accessToken': accessToken, 'userName': ?userName};

  static Session? fromJson(Object? j) {
    if (j is! Map) return null;
    final url = j['serverUrl'], user = j['userId'], token = j['accessToken'];
    if (url is! String || user is! String || token is! String || url.isEmpty || user.isEmpty || token.isEmpty) return null;
    return Session(serverUrl: url, userId: user, accessToken: token, userName: j['userName'] is String ? j['userName'] as String : null);
  }
}

/// Reads and writes `~/.config/admit-one/session.json` and the device id beside it.
class SessionStore {
  SessionStore({Directory? directory}) : directory = directory ?? defaultDirectory();

  final Directory directory;

  /// `$XDG_CONFIG_HOME/admit-one`, or `~/.config/admit-one`; on a phone, the app's own folder.
  static Directory defaultDirectory() {
    if (mobileConfigBase != null) return Directory(mobileConfigBase!);
    final env = Platform.environment;
    final base = (env['XDG_CONFIG_HOME']?.isNotEmpty ?? false) ? env['XDG_CONFIG_HOME']! : '${env['HOME'] ?? '.'}/.config';
    return Directory('$base/admit-one');
  }

  File get _sessionFile => File('${directory.path}/session.json');
  File get _deviceFile => File('${directory.path}/device-id');
  File get _lastServerFile => File('${directory.path}/last-server');

  /// The saved session, or null when nobody is signed in or the file is unreadable.
  Future<Session?> load() async {
    try {
      if (!await _sessionFile.exists()) return null;
      return Session.fromJson(jsonDecode(await _sessionFile.readAsString()));
    } on Object {
      return null;
    }
  }

  /// Saves the session, readable only by the user (it holds the access token).
  Future<void> save(Session session) async {
    await directory.create(recursive: true);
    // the folder too is for this user only
    if (!Platform.isWindows && !isMobile) Process.runSync('chmod', ['700', directory.path]); // (a phone's app folder is private already)
    final tmp = File('${_sessionFile.path}.tmp');
    await tmp.writeAsString('${const JsonEncoder.withIndent('  ').convert(session.toJson())}\n', flush: true);
    if (!Platform.isWindows && !isMobile) Process.runSync('chmod', ['600', tmp.path]);
    await tmp.rename(_sessionFile.path);
    rememberServer(session.serverUrl);
  }

  /// The address of the server last signed in to (it outlives signing out, so the sign-in screen
  /// can offer it again); null when there has never been one.
  String? lastServer() {
    try {
      if (_lastServerFile.existsSync()) {
        final v = _lastServerFile.readAsStringSync().trim();
        if (v.isNotEmpty) return v;
      }
      // installs from before this file existed: the session knows
      if (_sessionFile.existsSync()) return Session.fromJson(jsonDecode(_sessionFile.readAsStringSync()))?.serverUrl;
    } on Object {
      // unreadable: as if there were none
    }
    return null;
  }

  /// Records [serverUrl] as the one to offer next time.
  void rememberServer(String serverUrl) {
    try {
      directory.createSync(recursive: true);
      _lastServerFile.writeAsStringSync('$serverUrl\n');
    } on Object {
      // a convenience only
    }
  }

  /// Signs out locally. The last server's address is kept.
  Future<void> clear() async {
    final server = lastServer();
    if (await _sessionFile.exists()) await _sessionFile.delete();
    if (server != null && !_lastServerFile.existsSync()) rememberServer(server);
  }

  /// An id that stays the same for this machine, so Jellyfin shows one device and not a new one
  /// per launch. Derived from /etc/machine-id by hashing (the raw id never leaves the machine);
  /// when that is missing, a random id is created once and saved.
  Future<String> deviceId() async {
    try {
      final machine = (await File('/etc/machine-id').readAsString()).trim();
      if (machine.isNotEmpty) return _hash('admit-one-desktop:$machine');
    } on Object {
      // fall through to the saved random id
    }
    try {
      if (await _deviceFile.exists()) {
        final saved = (await _deviceFile.readAsString()).trim();
        if (saved.isNotEmpty) return saved;
      }
    } on Object {
      // fall through and make a new one
    }
    final r = Random.secure();
    final id = [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    try {
      await directory.create(recursive: true);
      await _deviceFile.writeAsString('$id\n');
    } on Object {
      // not saved: the id is still usable for this run
    }
    return id;
  }

  /// 128 bits of FNV-1a (two passes with different seeds), as 32 hex digits.
  static String _hash(String input) {
    String pass(int seed) {
      var h = seed;
      for (final b in utf8.encode(input)) {
        h ^= b;
        h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
      }
      // Two 32-bit halves: a 64-bit value with its top bit set would print with a minus sign.
      return ((h >> 32) & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0') + (h & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
    }

    return pass(0xcbf29ce484222325) + pass(0x84222325cbf29ce4);
  }
}
