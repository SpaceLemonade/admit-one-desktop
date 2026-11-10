import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api/api.dart';

/// Something another of the user's devices asked this app to do, through the server.
sealed class RemoteCommand {
  const RemoteCommand();
}

/// Play [itemIds] (the first, when several), from [start].
class RemotePlay extends RemoteCommand {
  const RemotePlay(this.itemIds, {this.start = Duration.zero});
  final List<String> itemIds;
  final Duration start;
}

/// Pause, carry on, stop, seek ([seekTo]) or go to the next episode, in what is playing.
class RemotePlaystate extends RemoteCommand {
  const RemotePlaystate(this.command, {this.seekTo});

  /// As the server names it: Pause, Unpause, PlayPause, Stop, Seek, NextTrack.
  final String command;
  final Duration? seekTo;
}

/// Open the page of [itemId].
class RemoteShow extends RemoteCommand {
  const RemoteShow(this.itemId);
  final String itemId;
}

Duration _ticks(Object? v) => v is num && v.isFinite && v >= 0 ? Duration(microseconds: v ~/ 10) : Duration.zero;

/// Jellyfin's ids: 32 hex digits, or a GUID with dashes. Anything else in a command is not taken.
final _id = RegExp(r'^[0-9a-fA-F]{32}$|^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// The command in one message from the server's live connection, or null for anything else
/// (keep-alives, news about other sessions, commands this app does not take).
RemoteCommand? parseRemoteCommand(Map<String, dynamic> message) {
  final data = message['Data'];
  if (data is! Map<String, dynamic>) return null;
  switch (message['MessageType']) {
    case 'Play':
      final ids = data['ItemIds'];
      final command = data['PlayCommand'];
      if (ids is! List || ids.isEmpty || (command != null && command != 'PlayNow')) return null; // queueing is not offered
      if (!ids.every((id) => id is String && _id.hasMatch(id))) return null;
      return RemotePlay([for (final id in ids) '$id'], start: _ticks(data['StartPositionTicks']));
    case 'Playstate':
      final command = data['Command'];
      if (command is! String) return null;
      return RemotePlaystate(command, seekTo: data['SeekPositionTicks'] == null ? null : _ticks(data['SeekPositionTicks']));
    case 'GeneralCommand':
      final args = data['Arguments'];
      final id = args is Map ? args['ItemId'] : null;
      if (data['Name'] == 'DisplayContent' && id is String && _id.hasMatch(id)) return RemoteShow(id);
      return null;
  }
  return null;
}

/// The live connection to the server, as far as this app needs it.
abstract interface class RemoteSocket {
  Stream<dynamic> get messages;
  void send(String text);
  Future<void> close();
}

class _IoSocket implements RemoteSocket {
  _IoSocket(this._ws);
  final WebSocket _ws;
  @override
  Stream<dynamic> get messages => _ws;
  @override
  void send(String text) => _ws.add(text);
  @override
  Future<void> close() => _ws.close();
}

Future<RemoteSocket> _openIo(Uri url, Map<String, String> headers) async => _IoSocket(await WebSocket.connect(url.toString(), headers: headers).timeout(const Duration(seconds: 20)));

/// Makes this app one of the user's devices that others can play on: tells the server it plays
/// video and takes commands, keeps the server's live connection open while someone is signed in
/// (reconnecting when it drops), and hands each command to [onCommand].
class RemoteControl {
  RemoteControl(this.client, {Future<RemoteSocket> Function(Uri url, Map<String, String> headers)? open, this.retryAfter = const Duration(seconds: 5)}) : _open = open ?? _openIo;

  final ValueListenable<JellyfinClient?> client;
  final Future<RemoteSocket> Function(Uri url, Map<String, String> headers) _open;

  /// The first wait before connecting again; it doubles up to a minute while the server is away.
  final Duration retryAfter;

  void Function(RemoteCommand command)? onCommand;

  RemoteSocket? _socket;
  JellyfinClient? _for; // the client the connection belongs to
  Timer? _keepAlive, _retry;
  Duration _wait = Duration.zero;
  bool _running = false;

  /// True while the live connection is open.
  bool get connected => _socket != null;

  void start({required void Function(RemoteCommand command) onCommand}) {
    this.onCommand = onCommand;
    if (_running) return;
    _running = true;
    client.addListener(_clientChanged);
    _clientChanged();
  }

  Future<void> stop() async {
    _running = false;
    client.removeListener(_clientChanged);
    await _drop();
  }

  void _clientChanged() {
    final api = client.value;
    if (identical(api, _for)) return;
    unawaited(_drop().then((_) {
      _wait = retryAfter;
      if (api != null && api.isSignedIn && _running) unawaited(_connect(api));
    }));
  }

  Future<void> _drop() async {
    _retry?.cancel();
    _keepAlive?.cancel();
    final s = _socket;
    _socket = null;
    _for = null;
    if (s != null) await s.close().catchError((_) {});
  }

  Future<void> _connect(JellyfinClient api) async {
    if (!_running || !identical(client.value, api)) return;
    _for = api;
    RemoteSocket? opened;
    try {
      final socket = await _open(api.socketUrl(), api.socketHeaders);
      if (!_running || !identical(client.value, api)) {
        await socket.close();
        return;
      }
      opened = socket;
      _socket = socket;
      _wait = retryAfter;
      socket.messages.listen((m) => _onMessage(socket, m), onDone: () => _lost(socket, api), onError: (_) => _lost(socket, api), cancelOnError: true);
      // what this app can be asked to do: told again on every connection, as a new one may be a new session
      await api.reportCapabilities();
    } on Object catch (e) {
      debugPrint('Remote control connection failed: ${redactSecrets('$e')}');
      // a connection that opened but could not be set up is closed, or it would stay open beside the next one
      _socket = null;
      _keepAlive?.cancel();
      try {
        await opened?.close();
      } on Object {
        // already gone
      }
      _again(api);
    }
  }

  void _lost(RemoteSocket socket, JellyfinClient api) {
    if (!identical(_socket, socket)) return;
    _socket = null;
    _keepAlive?.cancel();
    _again(api);
  }

  void _again(JellyfinClient api) {
    if (!_running || !identical(client.value, api)) return;
    _retry?.cancel();
    final wait = _wait;
    _wait = wait * 2 > const Duration(minutes: 1) ? const Duration(minutes: 1) : wait * 2;
    _retry = Timer(wait, () => _connect(api));
  }

  void _onMessage(RemoteSocket socket, Object? raw) {
    if (raw is! String) return;
    Map<String, dynamic> m;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      m = decoded;
    } on FormatException {
      return;
    }
    if (m['MessageType'] == 'ForceKeepAlive') {
      // The server drops a connection that stays silent this long (seconds): speak at half of it.
      final seconds = m['Data'] is num ? (m['Data'] as num).toInt() : 60;
      _keepAlive?.cancel();
      _keepAlive = Timer.periodic(Duration(seconds: (seconds ~/ 2).clamp(5, 60)), (_) => socket.send(jsonEncode({'MessageType': 'KeepAlive'})));
      socket.send(jsonEncode({'MessageType': 'KeepAlive'}));
      return;
    }
    final command = parseRemoteCommand(m);
    if (command != null) onCommand?.call(command);
  }
}
