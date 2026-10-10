import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/api.dart';
import 'cast_channel.dart';
import 'cast_discovery.dart';
import 'cast_plan.dart';

/// Before the app exits: stop what it started on the TV. A video left playing there would keep the
/// server converting with nothing left to tell it to stop, and would lose its place.
Future<void> stopCastForExit() async {
  try {
    await _currentController()?.disconnect().timeout(const Duration(seconds: 3));
  } on Object {
    // out of time, or the device is gone: exit anyway
  }
}

CastController? _currentController() => CastController._current;

/// Casting, for the whole app: the devices found, the one connected, and what it is playing.
/// The device fetches the video from the Jellyfin server itself; this app only tells it what to
/// play, relays the controls, and keeps the server's "where you left off" up to date.
class CastController extends ChangeNotifier {
  CastController() {
    _current = this;
  }

  static CastController? _current;

  List<CastDevice> devices = const [];
  bool searching = false;

  /// The device being connected to, then connected.
  CastDevice? device;
  bool connecting = false;
  CastSession? _session;
  bool get connected => _session != null && !_session!.isClosed;

  /// What is on the device now (null when nothing was started from here).
  BaseItem? item;
  String? title;

  /// The line under the title: which episode, or the film's year.
  String? subtitle;
  bool loading = false;
  String? error;
  CastMediaStatus? _status;
  DateTime _statusAt = DateTime.now();
  Duration? _duration;
  double volume = 1;

  JellyfinClient? _api;
  _Played? _played;
  Timer? _tick;
  StreamSubscription<CastMediaStatus>? _statusSub;
  StreamSubscription<double>? _volumeSub;
  int _ticks = 0;
  Future<void> Function()? _again;
  DateTime _startedAt = DateTime.now();

  bool get active => item != null;
  bool get playing => _status?.state == CastPlayerState.playing;
  bool get buffering => loading || _status?.state == CastPlayerState.buffering;
  Duration? get duration => _duration;

  /// Where the video is now: the device's last word, plus the time since if it is playing.
  Duration get position {
    final s = _status;
    if (s == null) return Duration.zero;
    final p = s.state == CastPlayerState.playing ? s.position + DateTime.now().difference(_statusAt) : s.position;
    final d = _duration;
    return d != null && p > d ? d : p;
  }

  Future<void> search() async {
    if (searching) return;
    searching = true;
    notifyListeners();
    final found = <CastDevice>[];
    await CastDiscovery.search(onFound: (d) {
      found.add(d);
      devices = [...found]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      notifyListeners();
    });
    devices = [...found]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    searching = false;
    notifyListeners();
  }

  Future<void> connect(CastDevice to) async {
    await disconnect();
    device = to;
    connecting = true;
    error = null;
    notifyListeners();
    try {
      final session = await CastSession.connect(to);
      await session.launch();
      _session = session;
      volume = session.volume;
      _statusSub = session.mediaStatus.listen(_onStatus);
      _volumeSub = session.volumeChanges.listen((v) {
        volume = v;
        notifyListeners();
      });
      unawaited(session.closed.then((_) => _onClosed(session)));
    } on CastException catch (e) {
      device = null;
      error = e.message;
    } on Object {
      device = null;
      error = "Couldn't connect to ${to.name}.";
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  /// Stop what is playing there and let the device go.
  Future<void> disconnect() async {
    final session = _session;
    _session = null;
    await _finish(stopOnDevice: false);
    await _statusSub?.cancel();
    await _volumeSub?.cancel();
    if (session != null && !session.isClosed) await session.stopApp();
    device = null;
    notifyListeners();
  }

  /// Play [item] on the connected device, from [start].
  Future<void> cast(JellyfinClient api, BaseItem what, {Duration start = Duration.zero, int? maxBitrate, int? maxHeight, String? imageUrl, bool tryHevc = true}) async {
    final session = _session;
    if (session == null || session.isClosed) return;
    await _finish(stopOnDevice: false); // whatever was playing gives way
    _api = api;
    item = what;
    // As the TV shows it while loading and when paused: the name people know it by, and under
    // it which episode (or the year). Never one run-together line, which reads like a file name.
    final (name, detail) = castTitles(what);
    title = name;
    subtitle = detail;
    _duration = what.runTime;
    _status = CastMediaStatus(state: CastPlayerState.buffering, position: start);
    _statusAt = DateTime.now();
    loading = true;
    error = null;
    notifyListeners();
    try {
      // First the way that keeps the file as it is where the device can take it; if the device
      // turns that down (an older Chromecast and an HEVC film, say), the plain way: H.264.
      for (final hevc in [if (tryHevc) true, false]) {
        var plan = await _plan(api, what, hevc: hevc, maxBitrate: maxBitrate, maxHeight: maxHeight);
        if (plan == null) throw const CastException("The server has nothing to play for that.");
        // The HEVC-capable answer packs converted streams as fMP4, which fewer devices take; when
        // the film is not HEVC after all, ask the plain way straight off.
        if (hevc && !plan.usesHevc && plan.transcoding) {
          unawaited(api.stopEncoding(plan.playSessionId).catchError((_) {}));
          continue;
        }
        try {
          await session.load(CastMedia(url: plan.url, contentType: plan.contentType, title: title!, subtitle: subtitle, imageUrl: imageUrl, hlsSegments: plan.hlsSegments), start: start);
          _played = _Played(what.id, plan);
          _again = !plan.usesHevc ? null : () => cast(api, what, start: position, maxBitrate: maxBitrate, maxHeight: maxHeight, imageUrl: imageUrl, tryHevc: false);
          _startedAt = DateTime.now();
          break;
        } on CastException {
          unawaited(api.stopEncoding(plan.playSessionId).catchError((_) {}));
          if (!hevc || !plan.usesHevc) rethrow;
        }
      }
      final p = _played!;
      unawaited(api.reportPlaybackStart(itemId: p.itemId, mediaSourceId: p.plan.mediaSourceId, playSessionId: p.plan.playSessionId, positionTicks: _ticksOf(start), playMethod: p.plan.playMethod).catchError((_) {}));
      _tick?.cancel();
      _ticks = 0;
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => _everySecond());
    } on CastException catch (e) {
      error = e.message;
      item = null;
    } on Object {
      error = "Couldn't start that on ${device?.name ?? 'the device'}.";
      item = null;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> togglePlay() async {
    final s = _session;
    if (s == null || !active) return;
    await _quietly(playing ? s.pause() : s.play());
  }

  Future<void> seekTo(Duration to) async {
    final s = _session;
    if (s == null || !active) return;
    final d = _duration;
    final target = to < Duration.zero ? Duration.zero : (d != null && to > d ? d : to);
    final wasPaused = _status?.state == CastPlayerState.paused; // a paused film stays paused at the new place
    _status = CastMediaStatus(state: wasPaused ? CastPlayerState.paused : CastPlayerState.buffering, position: target, duration: d);
    _statusAt = DateTime.now();
    notifyListeners();
    await _quietly(s.seek(target, play: !wasPaused));
  }

  Future<void> seekBy(Duration by) => seekTo(position + by);

  Future<void> setVolume(double level) async {
    volume = level.clamp(0.0, 1.0);
    notifyListeners();
    await _quietly(_session?.setVolume(volume) ?? Future.value());
  }

  /// Stop the video; the device stays connected.
  Future<void> stop() => _finish(stopOnDevice: true);

  Future<void> _quietly(Future<void> f) async {
    try {
      await f;
    } on CastException {
      // the device will say where it stands on the next status
    }
  }

  void _onStatus(CastMediaStatus s) {
    if (!active) return;
    _status = s;
    _statusAt = DateTime.now();
    if (s.duration != null) _duration = s.duration;
    // Idle with no reason given is the device between two states (just loaded, or about to say why).
    if (s.state == CastPlayerState.idle && s.idleReason == null) return;
    if (s.state == CastPlayerState.idle && !loading) {
      // An HEVC stream the device accepted and then choked on: once more, as H.264.
      final again = _again;
      if (s.failed && again != null && DateTime.now().difference(_startedAt) < const Duration(seconds: 40)) {
        _again = null;
        unawaited(again());
        return;
      }
      if (s.failed) error = "${device?.name ?? 'The device'} couldn't play that.";
      // played to the end, stopped on the device, or replaced by someone else's cast
      unawaited(_finish(stopOnDevice: false, endedAt: s.finished ? _duration : null));
      return;
    }
    notifyListeners();
  }

  void _everySecond() {
    if (!active) return;
    _ticks++;
    if (_ticks % 5 == 0) unawaited(_session?.refresh());
    if (_ticks % 10 == 0) _report();
    notifyListeners(); // the clock on the remote moves
  }

  void _report() {
    final api = _api, p = _played;
    if (api == null || p == null) return;
    unawaited(api
        .reportPlaybackProgress(itemId: p.itemId, positionTicks: _ticksOf(position), isPaused: !playing, mediaSourceId: p.plan.mediaSourceId, playSessionId: p.plan.playSessionId)
        .catchError((_) {}));
  }

  /// End the current video: tell the server where it stopped (so it can be resumed), stop any
  /// conversion it was doing, and clear what this app shows.
  Future<void> _finish({required bool stopOnDevice, Duration? endedAt}) async {
    final api = _api, p = _played, at = endedAt ?? position, s = _session;
    final wasActive = active;
    _tick?.cancel();
    _tick = null;
    _played = null;
    item = null;
    title = null;
    subtitle = null;
    _status = null;
    loading = false;
    if (wasActive) notifyListeners();
    if (stopOnDevice && s != null && !s.isClosed) await _quietly(s.stopMedia());
    if (api != null && p != null) {
      try {
        await api.reportPlaybackStopped(itemId: p.itemId, positionTicks: _ticksOf(at), mediaSourceId: p.plan.mediaSourceId, playSessionId: p.plan.playSessionId, playMethod: p.plan.playMethod);
        if (p.plan.transcoding) await api.stopEncoding(p.plan.playSessionId);
      } on Object {
        // the server is unreachable: nothing more to do
      }
    }
  }

  void _onClosed(CastSession session) {
    if (_session != session) return;
    _session = null;
    unawaited(_finish(stopOnDevice: false));
    device = null;
    notifyListeners();
  }

  static int _ticksOf(Duration d) => d.inMicroseconds * 10;

  /// Ask the server how to play [item] on a Cast device.
  static Future<CastPlan?> _plan(JellyfinClient api, BaseItem item, {required bool hevc, int? maxBitrate, int? maxHeight}) async {
    final info = await api.playbackInfo(item.id, maxStreamingBitrate: maxBitrate, subtitleStreamIndex: -1, profile: castProfile(hevc: hevc, maxStreamingBitrate: maxBitrate, maxHeight: maxHeight));
    if (info.mediaSources.isEmpty) return null;
    return CastPlan.from(api, item.id, info.mediaSources.first, info.playSessionId);
  }
}

class _Played {
  const _Played(this.itemId, this.plan);
  final String itemId;
  final CastPlan plan;
}
