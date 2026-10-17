/// A small Google Cast sender: enough of the Cast v2 protocol to start a video on a Chromecast
/// (or a TV with Chromecast built in) and control it. Pure Dart, no Flutter.
///
/// The protocol: one TLS connection to the device's port 8009 carrying length-prefixed protobuf
/// messages, each a JSON payload in a namespace, from a sender id to a receiver id. The device
/// itself ("receiver-0") launches apps; a launched app has its own id (the "transport") and
/// speaks the media namespace. We always use Google's Default Media Receiver.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A device that can be cast to.
class CastDevice {
  const CastDevice({required this.name, required this.host, this.port = 8009, this.model, this.id});

  /// The name its owner gave it ("Living Room TV").
  final String name;
  final String host;
  final int port;
  final String? model;

  /// The device's own unique id, when known (from discovery).
  final String? id;

  @override
  bool operator ==(Object other) => other is CastDevice && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  @override
  String toString() => 'CastDevice($name, $host:$port)';
}

enum CastPlayerState { idle, buffering, playing, paused }

/// What the device says about the video it is playing.
class CastMediaStatus {
  const CastMediaStatus({required this.state, this.position = Duration.zero, this.duration, this.idleReason, this.mediaSessionId, this.activeTrackIds});
  final CastPlayerState state;
  final Duration position;
  final Duration? duration;

  /// Why it is idle: FINISHED, CANCELLED, INTERRUPTED or ERROR (null while it is playing).
  final String? idleReason;
  final int? mediaSessionId;

  /// Which tracks the device says are showing (null when it did not say).
  final List<int>? activeTrackIds;

  bool get finished => state == CastPlayerState.idle && idleReason == 'FINISHED';
  bool get failed => state == CastPlayerState.idle && idleReason == 'ERROR';
}

class CastException implements Exception {
  const CastException(this.message);
  final String message;
  @override
  String toString() => 'CastException: $message';
}

/// What to play.
class CastMedia {
  const CastMedia({required this.url, required this.contentType, required this.title, this.subtitle, this.imageUrl, this.hlsSegments, this.textTracks = const []});
  final String url;
  final String contentType;
  final String title;
  final String? subtitle;
  final String? imageUrl;

  /// Subtitle files the device can show over the picture.
  final List<CastTextTrack> textTracks;

  /// For an HLS stream, how it is cut up: 'ts' (MPEG-TS) or 'fmp4'. Null for a plain file.
  final String? hlsSegments;
}

/// A subtitle file (WebVTT) offered alongside the video. [id] is ours to choose (1 and up).
class CastTextTrack {
  const CastTextTrack({required this.id, required this.url, required this.name, this.language});
  final int id;
  final String url;
  final String name;
  final String? language;

  Map<String, Object?> toJson() => {
        'trackId': id,
        'type': 'TEXT',
        'subtype': 'SUBTITLES',
        'trackContentId': url,
        'trackContentType': 'text/vtt',
        'name': name,
        'language': ?language,
      };
}

const _nsConnection = 'urn:x-cast:com.google.cast.tp.connection';
const _nsHeartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
const _nsReceiver = 'urn:x-cast:com.google.cast.receiver';
const _nsMedia = 'urn:x-cast:com.google.cast.media';
const _platform = 'receiver-0';

/// Google's stock player, present on every Cast device.
const defaultMediaReceiver = 'CC1AD845';

/// One connection to one device.
class CastSession {
  CastSession._(this.device, this._socket);

  final CastDevice device;
  final SecureSocket _socket;
  final String _sender = 'sender-${DateTime.now().microsecondsSinceEpoch % 100000}';
  final _buffer = BytesBuilder(copy: false);
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final _media = StreamController<CastMediaStatus>.broadcast();
  final _volume = StreamController<double>.broadcast();
  final _closed = Completer<void>();
  Timer? _heartbeat;
  DateTime _lastHeard = DateTime.now();
  int _requestId = 1;
  String? _transport; // the launched app's id
  String? _appSession;
  int? _mediaSessionId;
  double volume = 1;
  bool muted = false;

  /// Status of the video, as the device reports it (after every command and on its own changes).
  Stream<CastMediaStatus> get mediaStatus => _media.stream;
  Stream<double> get volumeChanges => _volume.stream;

  /// Completes when the connection has ended, for whatever reason.
  Future<void> get closed => _closed.future;
  bool get isClosed => _closed.isCompleted;

  static Future<CastSession> connect(CastDevice device, {Duration timeout = const Duration(seconds: 6)}) async {
    final SecureSocket socket;
    try {
      // Cast devices present a certificate signed by Google's device authority for the device, not
      // for an address, so it can never match the host; every sender accepts it as it comes.
      socket = await SecureSocket.connect(device.host, device.port, timeout: timeout, onBadCertificate: (_) => true);
    } on Object catch (e) {
      throw CastException("Can't reach ${device.name}: $e");
    }
    final session = CastSession._(device, socket);
    socket.listen(session._onBytes, onError: (_) => session._end(), onDone: session._end, cancelOnError: true);
    session._send(_nsConnection, _platform, {'type': 'CONNECT'});
    session._heartbeat = Timer.periodic(const Duration(seconds: 5), (_) {
      if (DateTime.now().difference(session._lastHeard) > const Duration(seconds: 20)) {
        session.close(); // the device went away without saying so
      } else {
        session._send(_nsHeartbeat, _platform, {'type': 'PING'});
      }
    });
    return session;
  }

  /// Start Google's stock player on the device (or join it if it is already up).
  Future<void> launch({String appId = defaultMediaReceiver}) async {
    final status = await _request(_nsReceiver, _platform, {'type': 'LAUNCH', 'appId': appId}, timeout: const Duration(seconds: 20));
    if (status['type'] == 'LAUNCH_ERROR') throw CastException("${device.name} couldn't start its player (${status['reason'] ?? 'no reason given'}).");
    _readReceiverStatus(status);
    // LAUNCH can be answered before the app is listed; ask until it is.
    for (var i = 0; _transport == null && i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      _readReceiverStatus(await _request(_nsReceiver, _platform, {'type': 'GET_STATUS'}));
    }
    if (_transport == null) throw CastException("${device.name} didn't start its player.");
    _send(_nsConnection, _transport!, {'type': 'CONNECT'});
  }

  /// Play [media] from [start].
  /// [activeTextTrack] is the id of the subtitle track to show from the start (none when null).
  Future<CastMediaStatus> load(CastMedia media, {Duration start = Duration.zero, int? activeTextTrack}) async {
    if (_transport == null) await launch();
    final reply = await _request(_nsMedia, _transport!, {
      'type': 'LOAD',
      'autoplay': true,
      'currentTime': start.inMilliseconds / 1000,
      if (activeTextTrack != null) 'activeTrackIds': [activeTextTrack],
      'media': {
        'contentId': media.url,
        'contentUrl': media.url,
        'contentType': media.contentType,
        'streamType': 'BUFFERED',
        if (media.textTracks.isNotEmpty) 'tracks': [for (final t in media.textTracks) t.toJson()],
        if (media.textTracks.isNotEmpty)
          'textTrackStyle': {
            // plain white on a soft shadow, like the desktop player's subtitles
            'backgroundColor': '#00000000',
            'foregroundColor': '#FFFFFFFF',
            'edgeType': 'DROP_SHADOW',
            'edgeColor': '#000000FF',
            'fontScale': 1.0,
            'fontGenericFamily': 'SANS_SERIF', // the player's own default is a typewriter face
          },
        if (media.hlsSegments == 'ts') ...{'hlsSegmentFormat': 'ts', 'hlsVideoSegmentFormat': 'mpeg2_ts'},
        if (media.hlsSegments == 'fmp4') ...{'hlsSegmentFormat': 'fmp4', 'hlsVideoSegmentFormat': 'fmp4'},
        'metadata': {
          'metadataType': 1,
          'title': media.title,
          'subtitle': ?media.subtitle,
          if (media.imageUrl != null)
            'images': [
              {'url': media.imageUrl},
            ],
        },
      },
    }, timeout: const Duration(seconds: 30));
    final type = reply['type'];
    if (type == 'LOAD_FAILED' || type == 'LOAD_CANCELLED' || type == 'INVALID_REQUEST') {
      throw CastException("${device.name} couldn't play that (${reply['reason'] ?? type}).");
    }
    return _readMediaStatus(reply) ?? const CastMediaStatus(state: CastPlayerState.buffering);
  }

  Future<void> play() => _mediaCommand('PLAY');
  Future<void> pause() => _mediaCommand('PAUSE');
  /// Jump to [to]; afterwards it plays, or stays paused when [play] is false.
  Future<void> seek(Duration to, {bool play = true}) =>
      _mediaCommand('SEEK', {'currentTime': to.inMilliseconds / 1000, 'resumeState': play ? 'PLAYBACK_START' : 'PLAYBACK_PAUSE'});

  /// Show the subtitle track with this id, or none.
  Future<void> showTextTrack(int? id) => _mediaCommand('EDIT_TRACKS_INFO', {'activeTrackIds': [?id]});

  /// Stop the video (the device goes back to the player's idle screen).
  Future<void> stopMedia() => _mediaCommand('STOP');

  /// Ask for the current position; the answer also arrives on [mediaStatus].
  Future<CastMediaStatus?> refresh() async {
    if (_transport == null) return null;
    try {
      return _readMediaStatus(await _request(_nsMedia, _transport!, {'type': 'GET_STATUS'}));
    } on CastException {
      return null;
    }
  }

  Future<void> setVolume(double level) async {
    volume = level.clamp(0.0, 1.0);
    _send(_nsReceiver, _platform, {
      'type': 'SET_VOLUME',
      'requestId': _requestId++,
      'volume': {'level': volume},
    });
  }

  /// Close the player on the device and hang up.
  Future<void> stopApp() async {
    if (_appSession != null && !isClosed) _send(_nsReceiver, _platform, {'type': 'STOP', 'sessionId': _appSession, 'requestId': _requestId++});
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await close();
  }

  /// Hang up, leaving whatever is playing on the device as it is.
  Future<void> close() async {
    if (isClosed) return;
    try {
      if (_transport != null) _send(_nsConnection, _transport!, {'type': 'CLOSE'});
      _send(_nsConnection, _platform, {'type': 'CLOSE'});
      await _socket.flush().timeout(const Duration(seconds: 1));
    } on Object {
      // already gone
    }
    _end();
  }

  Future<void> _mediaCommand(String type, [Map<String, Object?> extra = const {}]) async {
    if (_transport == null || _mediaSessionId == null) return;
    await _request(_nsMedia, _transport!, {'type': type, 'mediaSessionId': _mediaSessionId, ...extra});
  }

  void _end() {
    if (_closed.isCompleted) return;
    _closed.complete(); // first: destroying the socket can call back into here
    _heartbeat?.cancel();
    _socket.destroy();
    final waiting = _pending.values.toList();
    _pending.clear();
    for (final p in waiting) {
      if (!p.isCompleted) p.completeError(const CastException('The connection to the device closed.'));
    }
    _media.close();
    _volume.close();
  }

  Future<Map<String, dynamic>> _request(String namespace, String to, Map<String, Object?> body, {Duration timeout = const Duration(seconds: 8)}) {
    if (isClosed) return Future.error(const CastException('Not connected.'));
    final id = _requestId++;
    final done = Completer<Map<String, dynamic>>();
    _pending[id] = done;
    _send(namespace, to, {...body, 'requestId': id});
    return done.future.timeout(timeout, onTimeout: () {
      _pending.remove(id);
      throw CastException("${device.name} didn't answer.");
    });
  }

  void _send(String namespace, String to, Map<String, Object?> body) {
    if (isClosed) return;
    final message = encodeCastMessage(source: _sender, destination: to, namespace: namespace, payload: jsonEncode(body));
    try {
      _socket.add((ByteData(4)..setUint32(0, message.length)).buffer.asUint8List());
      _socket.add(message);
    } on Object {
      _end();
    }
  }

  void _onBytes(Uint8List data) {
    _lastHeard = DateTime.now();
    _buffer.add(data);
    var bytes = _buffer.takeBytes();
    var at = 0;
    while (bytes.length - at >= 4) {
      final length = ByteData.sublistView(bytes, at, at + 4).getUint32(0);
      // Cast messages are small (the protocol caps them at 64 KB); a device claiming more is
      // broken or hostile, and waiting for it would pile its bytes up in memory
      if (length > 64 * 1024) {
        _end();
        return;
      }
      if (bytes.length - at - 4 < length) break;
      _onMessage(decodeCastMessage(Uint8List.sublistView(bytes, at + 4, at + 4 + length)));
      at += 4 + length;
    }
    if (at < bytes.length) _buffer.add(Uint8List.sublistView(bytes, at));
  }

  void _onMessage(DecodedCastMessage m) {
    final Map<String, dynamic> body;
    try {
      final decoded = jsonDecode(m.payload);
      if (decoded is! Map<String, dynamic>) return;
      body = decoded;
    } on FormatException {
      return;
    }
    final type = body['type'];
    if (m.namespace == _nsHeartbeat) {
      if (type == 'PING') _send(_nsHeartbeat, m.source, {'type': 'PONG'});
      return;
    }
    if (m.namespace == _nsConnection) {
      if (type == 'CLOSE') {
        if (m.source == _transport) {
          // the app was closed on the device (someone else cast, or it was stopped there)
          _transport = null;
          _mediaSessionId = null;
          if (!_media.isClosed) _media.add(const CastMediaStatus(state: CastPlayerState.idle, idleReason: 'CANCELLED'));
        } else {
          _end();
        }
      }
      return;
    }
    final id = body['requestId'];
    final waiting = id is int && id != 0 ? _pending.remove(id) : null;
    if (m.namespace == _nsReceiver && type == 'RECEIVER_STATUS') _readReceiverStatus(body);
    if (m.namespace == _nsMedia && type == 'MEDIA_STATUS') {
      final status = _readMediaStatus(body);
      if (status != null && !_media.isClosed) _media.add(status);
    }
    if (waiting != null && !waiting.isCompleted) waiting.complete(body);
  }

  void _readReceiverStatus(Map<String, dynamic> body) {
    final status = body['status'];
    if (status is! Map) return;
    final v = status['volume'];
    if (v is Map) {
      final level = v['level'];
      if (level is num && (level - volume).abs() > 0.001) {
        volume = level.toDouble();
        if (!_volume.isClosed) _volume.add(volume);
      }
      muted = v['muted'] == true;
    }
    final apps = status['applications'];
    if (apps is List) {
      final app = apps.whereType<Map>().where((a) => a['appId'] == defaultMediaReceiver).firstOrNull;
      final transport = app?['transportId'];
      if (transport is String && transport != _transport) {
        _transport = transport;
        _appSession = app?['sessionId'] as String?;
      }
    }
  }

  CastMediaStatus? _readMediaStatus(Map<String, dynamic> body) {
    final list = body['status'];
    if (list is! List || list.isEmpty || list.first is! Map) return null;
    final s = list.first as Map;
    final id = s['mediaSessionId'];
    if (id is int) _mediaSessionId = id;
    final state = switch (s['playerState']) {
      'PLAYING' => CastPlayerState.playing,
      'PAUSED' => CastPlayerState.paused,
      'BUFFERING' => CastPlayerState.buffering,
      _ => CastPlayerState.idle,
    };
    final time = s['currentTime'];
    final media = s['media'];
    final duration = media is Map ? media['duration'] : null;
    return CastMediaStatus(
      state: state,
      position: time is num ? Duration(milliseconds: (time * 1000).round()) : Duration.zero,
      duration: duration is num && duration > 0 ? Duration(milliseconds: (duration * 1000).round()) : null,
      idleReason: s['idleReason'] as String?,
      mediaSessionId: _mediaSessionId,
      activeTrackIds: s['activeTrackIds'] is List ? (s['activeTrackIds'] as List).whereType<int>().toList() : null,
    );
  }
}

// ---- the wire format: a CastMessage protobuf, written and read by hand (six simple fields)

class DecodedCastMessage {
  const DecodedCastMessage({required this.source, required this.destination, required this.namespace, required this.payload});
  final String source;
  final String destination;
  final String namespace;
  final String payload;
}

void _varint(BytesBuilder out, int value) {
  while (value >= 0x80) {
    out.addByte((value & 0x7F) | 0x80);
    value >>= 7;
  }
  out.addByte(value);
}

void _string(BytesBuilder out, int field, String value) {
  final bytes = utf8.encode(value);
  out.addByte((field << 3) | 2);
  _varint(out, bytes.length);
  out.add(bytes);
}

Uint8List encodeCastMessage({required String source, required String destination, required String namespace, required String payload}) {
  final out = BytesBuilder();
  out.addByte(1 << 3); // protocol_version = CASTV2_1_0 (0)
  out.addByte(0);
  _string(out, 2, source);
  _string(out, 3, destination);
  _string(out, 4, namespace);
  out.addByte(5 << 3); // payload_type = STRING (0)
  out.addByte(0);
  _string(out, 6, payload);
  return out.toBytes();
}

DecodedCastMessage decodeCastMessage(Uint8List bytes) {
  var at = 0;
  int varint() {
    var result = 0, shift = 0;
    while (at < bytes.length) {
      final b = bytes[at++];
      result |= (b & 0x7F) << shift;
      if (b & 0x80 == 0) break;
      shift += 7;
    }
    return result;
  }

  final strings = <int, String>{};
  while (at < bytes.length) {
    final key = varint();
    final field = key >> 3;
    switch (key & 7) {
      case 0:
        varint();
      case 2:
        final length = varint();
        final end = (at + length).clamp(0, bytes.length);
        if (field == 2 || field == 3 || field == 4 || field == 6) strings[field] = utf8.decode(Uint8List.sublistView(bytes, at, end), allowMalformed: true);
        at = end;
      case 1:
        at += 8;
      case 5:
        at += 4;
      default:
        at = bytes.length; // a wire type we don't know: stop reading
    }
  }
  return DecodedCastMessage(source: strings[2] ?? '', destination: strings[3] ?? '', namespace: strings[4] ?? '', payload: strings[6] ?? '');
}
