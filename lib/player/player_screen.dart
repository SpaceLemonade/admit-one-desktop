import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../app/double_feature.dart';
import '../app/form_factor.dart';
import '../app/settings.dart';
import '../screens/post_watch_screen.dart';
import '../theme/ember.dart';
import '../utils/stream_quality.dart';
import 'live_players.dart';
import 'picture_in_picture.dart';
import 'sleep_timer.dart';

/// Full-screen playback route with a crisp fade-in and minimal exit lag.
class PlayerPageRoute extends MaterialPageRoute<void> {
  PlayerPageRoute({required super.builder})
      : super(settings: const RouteSettings(name: 'player'));

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 75);
}

/// True for links mpv should hand to yt-dlp rather than fetch itself: web links on YouTube's own
/// hosts only (older metadata still has http ones). Trailer links come from the server's metadata;
/// anything else is never given to yt-dlp or to another app.
bool isYouTubeUrl(String url) {
  final u = Uri.tryParse(url);
  return u != null && (u.scheme == 'https' || u.scheme == 'http') && const {'youtube.com', 'www.youtube.com', 'm.youtube.com', 'youtu.be'}.contains(u.host.toLowerCase());
}

/// Best H.264 video up to 1080p plus best audio, so playback stays on the hardware decoder.
const youtubeFormat = 'bv*[height<=1080][vcodec^=avc1]+ba/b[height<=1080]/b';

/// What the server needs to track a playback session.
class PlaybackReport {
  const PlaybackReport({required this.itemId, this.mediaSourceId, this.playSessionId, this.playMethod, this.onStopped});
  final String itemId;
  final String? mediaSourceId;
  final String? playSessionId;
  final String? playMethod;

  /// Called after playback of this stream ends (to stop the server's conversion, for one).
  final Future<void> Function()? onStopped;
}

/// A track the server knows about, offered while it is converting the stream (the converted stream
/// itself carries a single audio track and no subtitles).
class ServerTrack {
  const ServerTrack({required this.index, required this.label, this.url});
  final int index;
  final String label;

  /// For subtitles: where the text file can be fetched.
  final String? url;
}

/// One way of playing the item: the address to open and how to report it.
class PlayerStream {
  const PlayerStream({required this.url, this.report, this.transcoding = false, this.qualityInfo, this.audio = const [], this.subtitles = const [], this.audioIndex});
  final String url;
  final PlaybackReport? report;

  /// True when the server is converting the video (lower quality or an unsupported format).
  final bool transcoding;
  final StreamQualityInfo? qualityInfo;
  final List<ServerTrack> audio;
  final List<ServerTrack> subtitles;
  final int? audioIndex;
}

/// The quality choices offered in the player and how to switch between them.
class PlayerQuality {
  const PlayerQuality({required this.choices, required this.current, required this.open, this.onChanged});

  /// Label and bit-rate cap in bits per second; null means the original file.
  final List<(String, int?)> choices;
  final int? current;

  /// Ask the server for a stream at [maxBitrate] (and audio track), to resume from [position].
  final Future<PlayerStream?> Function(int? maxBitrate, Duration position, int? audioStreamIndex) open;
  final void Function(int? maxBitrate)? onChanged;
}

enum _Panel { none, audio, subtitles, quality, chapters, sleep, playOn }

/// Full-window playback through mpv (media_kit), with an on-screen control bar.
///
/// Mouse: move to show the bar; click the seek bar or any button. Keyboard: space play/pause,
/// left/right 10 s, up/down 60 s, A audio menu, S subtitle menu, V quality menu, C chapters, T sleep timer,
/// P play on another device, [ and ] audio delay, N next episode, F fullscreen, I stats, Esc back (or closes an open menu).
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.url,
    required this.title,
    this.startPosition = Duration.zero,
    this.audioDelayMs = 0,
    this.report,
    this.preRollUrl,
    this.onNext,
    this.nextLabel,
    this.preferredAudioLanguage,
    this.subtitleLanguage,
    this.onAudioDelayChanged,
    this.quality,
    this.transcoding = false,
    this.qualityInfo,
    this.serverAudio = const [],
    this.serverSubtitles = const [],
    this.serverAudioIndex,
    this.segments = const [],
    this.chapters = const [],
    this.skipIntros = SegmentSkip.ask,
    this.skipCredits = SegmentSkip.ask,
    this.autoPlayNext = true,
    this.isEpisode = false,
    this.seriesId,
    this.seriesName,
    this.backdropUrl,
  });

  final String url;
  final String title;
  final Duration startPosition;
  final int audioDelayMs;

  /// When set, playback is reported to the server so Continue Watching and watched state stay right.
  final PlaybackReport? report;

  /// A short clip played before the main feature (the theatre bumper). Any key or click skips it.
  final String? preRollUrl;

  /// Starts the next episode, when there is one. Also called when this one finishes.
  final Future<void> Function()? onNext;
  final String? nextLabel;

  /// Three-letter language codes: the audio track to prefer, and the subtitle track to switch on
  /// (null leaves subtitles off).
  final String? preferredAudioLanguage;
  final String? subtitleLanguage;

  /// Called when the viewer nudges the audio delay, so it can be remembered.
  final void Function(int ms)? onAudioDelayChanged;

  /// Quality choices; null hides the Quality button (trailers, the bumper).
  final PlayerQuality? quality;

  /// How the first stream is being played; see [PlayerStream].
  final bool transcoding;
  final StreamQualityInfo? qualityInfo;
  final List<ServerTrack> serverAudio;
  final List<ServerTrack> serverSubtitles;
  final int? serverAudioIndex;

  /// Stretches the server has marked (intro, credits, ...) and the file's chapter markers.
  final List<MediaSegment> segments;
  final List<Chapter> chapters;

  /// What to do on reaching a marked intro or the credits.
  final SegmentSkip skipIntros;
  final SegmentSkip skipCredits;

  /// Whether the next episode starts by itself when this one ends (it can always be started by hand).
  final bool autoPlayNext;

  /// An episode rather than a film (the sleep timer then offers "End of this episode").
  final bool isEpisode;

  /// Optional metadata used for Post-Watch recommendations when a movie or last episode finishes.
  final String? seriesId;
  final String? seriesName;
  final String? backdropUrl;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

/// Called when the app is closing: tell the server playback has stopped (so it stops converting).
/// Does nothing when no film is playing.
Future<void> stopPlaybackForExit() async => _PlayerScreenState._current?._stopForExit();

/// Closes the player, if one is open (another device asked this one to play something else).
/// Completes once it has gone.
Future<void> closePlayer() async {
  final p = _PlayerScreenState._current;
  if (p == null) return;
  p._leave();
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (_PlayerScreenState._current == p && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// Carries out a command from another device (Pause, Unpause, PlayPause, Stop, Seek, NextTrack)
/// in the open player. False when no player is open or the command is not one it takes.
bool remotePlaystate(String command, {Duration? seekTo}) {
  final p = _PlayerScreenState._current;
  if (p == null || !p.mounted) return false;
  switch (command) {
    case 'Pause':
      unawaited(p._player.pause());
    case 'Unpause':
      unawaited(p._player.play());
    case 'PlayPause':
      unawaited(p._player.playOrPause());
    case 'Stop':
      p._leave();
    case 'Seek' when seekTo != null:
      unawaited(p._player.seek(seekTo));
    case 'NextTrack':
      unawaited(p._next());
    default:
      return false;
  }
  p._poke();
  return true;
}

class _PlayerScreenState extends State<PlayerScreen> {
  static _PlayerScreenState? _current;

  /// A timed sleep timer handed from one episode to the next, so it keeps counting down through
  /// a run of episodes; with the time it was handed over (a stale one is not taken).
  static (SleepTimer, DateTime)? _carriedSleep;

  late final Player _player = trackPlayer(Player(
    // (a phone keeps less in memory: home Wi-Fi refills it quickly)
    configuration: PlayerConfiguration(title: 'Admit One', bufferSize: (isMobile ? 32 : 64) * 1024 * 1024, logLevel: MPVLogLevel.warn),
  ));
  late final VideoController _video = VideoController(_player, configuration: const VideoControllerConfiguration(enableHardwareAcceleration: true));
  final _focus = FocusNode();
  final _subs = <StreamSubscription<dynamic>>[];

  late int _audioDelayMs = widget.audioDelayMs;
  late PlayerStream _stream = PlayerStream(
      url: widget.url, report: widget.report, transcoding: widget.transcoding, qualityInfo: widget.qualityInfo, audio: widget.serverAudio, subtitles: widget.serverSubtitles, audioIndex: widget.serverAudioIndex);
  late int? _quality = widget.quality?.current;
  int? _serverSubtitle; // index of the server subtitle shown while converting
  bool _switching = false;
  bool _buffering = true; // until the first picture arrives
  String? _problem; // shown when the stream could not be played
  bool _preRoll = false;

  /// The marked intro or credits playback is inside right now, when a Skip button is offered.
  MediaSegment? _inSegment;
  final Set<MediaSegment> _skipped = {};
  bool _showStats = Platform.environment['ADMITONE_STATS'] == '1';
  bool _showBar = true;
  bool _barMounted = true;
  final bool _pinBar = Platform.environment['ADMITONE_PIN_BAR'] == '1'; // development aid: never hide the bar
  bool _tracksChosen = false;
  bool _leaving = false;
  bool _reportedStop = false;
  bool _completing = false;
  _Panel _panel = _Panel.none;
  int _panelIndex = 0;
  double? _dragTo; // seek bar position while dragging, 0..1
  Timer? _hideBar;
  String _stats = '';
  Timer? _statsTimer;
  Timer? _progressTimer;
  JellyfinClient? _api;

  /// The user's other devices that can take what is playing; null while they are being looked up.
  List<RemoteSession>? _targets;
  String? _targetsProblem;
  bool _sending = false;

  SleepTimer? _sleep;
  Timer? _sleepTick;
  double _volumeBefore = 100; // the volume to fade down from (and to put back if the timer is cancelled)
  String _sleepLabel = '';

  dynamic get _mpv => _player.platform; // NativePlayer: direct mpv properties

  @override
  void initState() {
    super.initState();
    _current = this;
    final carried = _carriedSleep;
    _carriedSleep = null;
    if (carried != null && DateTime.now().difference(carried.$2) < const Duration(minutes: 1)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startSleep(carried.$1);
      });
    }
    _start();
    if (_showStats) {
      _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) => _refreshStats());
    }
    if (isMobile) {
      unawaited(enterPlayerMode());
      // a phone put away (or another app on top) pauses the film; it waits where it was. With
      // picture in picture on, going home shrinks it into a small window instead (the app is then
      // not hidden, so this doesn't fire); closing that window ends the film.
      _lifecycle = AppLifecycleListener(onHide: () => unawaited(_player.pause()));
      PictureInPicture.active.addListener(_onPipChanged);
      PictureInPicture.onAction = _onPipAction;
      PictureInPicture.onClosed = _onPipClosed;
    }
  }

  AppLifecycleListener? _lifecycle;

  // ---- picture in picture (a phone) -----------------------------------------------------------

  bool _inPip = false;

  /// Tell Android whether going home may shrink the film, the picture's shape, and whether it is
  /// playing. Called whenever one of those changes.
  void _updatePip() {
    if (!isMobile || !mounted) return;
    final v = _player.state.videoParams;
    final allowed = AppScope.of(context).settings.pictureInPicture && _problem == null && !_leaving;
    unawaited(PictureInPicture.update(allowed: allowed, width: v.dw ?? v.w, height: v.dh ?? v.h, playing: _player.state.playing));
  }

  void _onPipChanged() {
    if (!mounted) return;
    setState(() {
      _inPip = PictureInPicture.active.value;
      if (_inPip) _panel = _Panel.none; // a menu left open would be in the way when it comes back
    });
    if (!_inPip) _poke();
  }

  void _onPipAction(String action) {
    if (kDebugMode) debugPrint('picture in picture: $action');
    if (!mounted) return;
    switch (action) {
      case 'play':
        unawaited(_player.play());
      case 'pause':
        unawaited(_player.pause());
      case 'back':
        _seekBy(const Duration(seconds: -10));
      case 'forward':
        _seekBy(const Duration(seconds: 10));
    }
  }

  /// The small window was closed: stop as if Back had been pressed (the server is told where).
  void _onPipClosed() {
    if (!mounted) return;
    unawaited(_player.pause());
    _leave();
  }

  /// The player's own button for it.
  Future<void> _enterPip() async {
    setState(() => _panel = _Panel.none);
    if (!await PictureInPicture.enter() && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text("This phone can't show a film in a small window.")));
    }
  }

  // ---- sleep timer ---------------------------------------------------------------------------

  void _setSleep(SleepChoice choice) {
    if (choice == SleepChoice.off) {
      _sleepTick?.cancel();
      _sleepTick = null;
      if (_sleep != null) unawaited(_player.setVolume(_volumeBefore));
      setState(() => _sleep = null);
      return;
    }
    if (_sleep == null) _volumeBefore = _player.state.volume;
    _startSleep(SleepTimer(choice, now: DateTime.now()));
  }

  void _startSleep(SleepTimer timer) {
    _sleep = timer;
    _sleepTick ??= Timer.periodic(const Duration(milliseconds: 250), (_) => _onSleepTick());
    _onSleepTick();
  }

  void _onSleepTick() {
    final timer = _sleep;
    if (timer == null || !mounted || _leaving) return;
    final now = DateTime.now(), pos = _player.state.position, dur = _player.state.duration;
    if (timer.isDue(now: now, position: pos, duration: dur)) {
      unawaited(_sleepNow());
      return;
    }
    final want = _volumeBefore * timer.volumeFactor(now: now, position: pos, duration: dur);
    if ((want - _player.state.volume).abs() >= 0.5 || (want == _volumeBefore && _player.state.volume != _volumeBefore)) unawaited(_player.setVolume(want));
    final label = timer.shortLabel(now: now, position: pos, duration: dur, episode: widget.isEpisode);
    if (label != _sleepLabel) setState(() => _sleepLabel = label);
  }

  /// The timer ran out: pause, tell the server where we got to, and leave the player.
  Future<void> _sleepNow() async {
    _sleepTick?.cancel();
    _sleepTick = null;
    _sleep = null;
    await _player.pause();
    _reportProgress();
    _leave();
  }


  Future<void> _start() async {
    await secureMpv(_mpv);
    await Future.wait<void>([
      _mpv.setProperty('audio-delay', (_audioDelayMs / 1000).toString()),
      _mpv.setProperty('hwdec', 'auto-safe'),
      _mpv.setProperty('video-sync', 'audio'),
      _mpv.setProperty('cache', 'yes'),
      _mpv.setProperty('cache-on-disk', 'no'),
      _mpv.setProperty('demuxer-max-bytes', '${(isMobile ? 48 : 128) * 1024 * 1024}'),
      _mpv.setProperty('demuxer-readahead-secs', '60'),
      _mpv.setProperty('sub-font', 'Hanken Grotesk'),
      _mpv.setProperty('sub-font-size', '46'),
      _mpv.setProperty('sub-margin-y', '60'),
      if (isYouTubeUrl(_stream.url)) ...[
        // Online trailers: mpv fetches YouTube through yt-dlp (when it is installed).
        _mpv.setProperty('ytdl', 'yes'),
        _mpv.setProperty('ytdl-format', youtubeFormat),
      ],
    ]);
    // a test build on a phone has no terminal: mpv's warnings go to the device log
    if (kDebugMode && isMobile) _subs.add(_player.stream.log.listen((l) => debugPrint('mpv ${l.prefix}: ${l.text.trim()}')));
    _subs.add(_player.stream.completed.listen((done) {
      if (done) _onCompleted();
    }));
    _subs.add(_player.stream.tracks.listen((_) => _chooseTracks()));
    _subs.add(_player.stream.position.listen(_onPosition));
    _subs.add(_player.stream.playing.listen((_) {
      if (!mounted) return;
      setState(() {});
      _updatePip(); // the small window's play/pause button
    }));
    _subs.add(_player.stream.buffering.listen((b) => mounted ? setState(() => _buffering = b) : null));
    _subs.add(_player.stream.videoParams.listen((v) {
      if (mounted && (v.w ?? 0) > 0) setState(() => _problem = null);
      _updatePip(); // the small window takes the picture's shape
    }));
    _subs.add(_player.stream.error.listen((e) {
      // mpv reports many harmless warnings here; only a stream that never opened is a real problem.
      final fatal = e.contains('Failed to open') || e.contains('Failed to recognize') || e.contains('loading failed');
      if (!mounted || !fatal || _preRoll) return;
      setState(() {
        _buffering = false;
        _problem = _stream.transcoding
            ? "The server couldn't convert this title at $_qualityLabel.\n${phoneLayout ? 'Tap HD to choose another quality.' : 'Press V to choose another quality.'}"
            : "This title couldn't be played.";
        _showBar = true;
      });
    }));
    if (!mounted) return;
    try {
      if (widget.preRollUrl != null) {
        setState(() => _preRoll = true);
        await _player.open(Media(widget.preRollUrl!));
      } else {
        await _openFeature();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _buffering = false;
          _problem = "This title couldn't be played.";
          _showBar = true;
        });
      }
    }
  }

  Future<void> _openFeature({Duration? at}) async {
    if (mounted) setState(() => _preRoll = false);
    _tracksChosen = false;
    _reportedStop = false;
    _problem = null;
    _buffering = true;
    // Development aid: ADMITONE_START_AT=<seconds> starts the feature there.
    final devStart = int.tryParse(Platform.environment['ADMITONE_START_AT'] ?? '');
    final start = at ?? (devStart != null ? Duration(seconds: devStart) : widget.startPosition);
    await _player.open(Media(_stream.url, start: start));
    _poke();
    final r = _stream.report;
    _progressTimer?.cancel();
    if (r != null && mounted) {
      _api = AppScope.of(context).api;
      unawaited(_api!
          .reportPlaybackStart(itemId: r.itemId, mediaSourceId: r.mediaSourceId, playSessionId: r.playSessionId, positionTicks: durationToTicks(start), playMethod: r.playMethod ?? 'DirectPlay')
          .catchError((_) {}));
      _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) => _reportProgress());
    }
  }

  /// Tell the server this stream is over (and let it stop converting).
  Future<void> _reportStopped({Duration? position}) async {
    if (_reportedStop) return;
    final r = _stream.report;
    if (r == null || _api == null) return;
    _reportedStop = true;
    final pos = position ?? _player.state.position;
    // a double feature reads where its film was left from here (the server clears a finished film's position)
    FilmStops.note(r.itemId, pos);
    try {
      await _api!.reportPlaybackStopped(itemId: r.itemId, positionTicks: durationToTicks(pos), mediaSourceId: r.mediaSourceId, playSessionId: r.playSessionId);
    } catch (_) {}
    try {
      await r.onStopped?.call();
    } catch (_) {}
  }

  bool _stoppedForExit = false;

  Future<void> _stopForExit() async {
    if (_stoppedForExit) return;
    _stoppedForExit = true;
    await _player.pause();
    await _reportStopped().timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  /// Switch to another quality or server audio track, carrying on from where we are.
  Future<void> _switchStream({required int? maxBitrate, int? audioStreamIndex}) async {
    final q = widget.quality;
    if (q == null || _switching) return;
    _progressTimer?.cancel();
    setState(() {
      _switching = true;
      _panel = _Panel.none;
    });
    try {
      final position = _player.state.position;
      final next = await q.open(maxBitrate, position, audioStreamIndex);
      if (!mounted) return;
      if (next != null) {
        await _reportStopped().timeout(const Duration(seconds: 2), onTimeout: () {});
        if (!mounted) return;
        setState(() {
          _stream = next;
          _quality = maxBitrate;
          _serverSubtitle = null;
        });
        q.onChanged?.call(maxBitrate);
        await _openFeature(at: position);
      } else if (_stream.report != null) {
        _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) => _reportProgress());
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _buffering = false;
          _problem = "Couldn't switch stream.";
          _showBar = true;
        });
      }
    } finally {
      if (mounted) setState(() => _switching = false);
      _poke();
    }
  }

  /// Once the feature's tracks are known: prefer the viewer's audio language, and switch subtitles
  /// on in their language when asked. Runs once per feature.
  Future<void> _chooseTracks() async {
    if (_preRoll || _tracksChosen || _stream.transcoding) return;
    final tracks = _player.state.tracks;
    final audio = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
    if (audio.isEmpty) return;
    _tracksChosen = true;
    final wantAudio = widget.preferredAudioLanguage;
    if (wantAudio != null) {
      final match = audio.where((t) => _sameLanguage(t.language, wantAudio)).firstOrNull;
      if (match != null && match.id != _player.state.track.audio.id) await _player.setAudioTrack(match);
    }
    final wantSubs = widget.subtitleLanguage;
    if (wantSubs != null) {
      final match = tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no' && _sameLanguage(t.language, wantSubs)).firstOrNull;
      if (match != null) await _player.setSubtitleTrack(match);
    } else if (_player.state.track.subtitle.id != 'no') {
      await _player.setSubtitleTrack(SubtitleTrack.no());
    }
  }

  static bool _sameLanguage(String? a, String b) {
    if (a == null) return false;
    // Files carry either form of the three-letter code (fre/fra, ger/deu, chi/zho ...) or two letters.
    const same = {'fra': 'fre', 'fr': 'fre', 'deu': 'ger', 'de': 'ger', 'zho': 'chi', 'zh': 'chi', 'en': 'eng', 'es': 'spa', 'it': 'ita', 'pt': 'por', 'ja': 'jpn', 'ko': 'kor'};
    final x = a.toLowerCase(), y = b.toLowerCase();
    return (same[x] ?? x) == (same[y] ?? y);
  }

  Future<void> _onCompleted() async {
    if (_preRoll) {
      await _openFeature();
    } else if (_sleep?.choice == SleepChoice.endOfItem) {
      await _sleepNow(); // asked to stop at the end of this one: no next episode
    } else if (widget.onNext != null && widget.autoPlayNext) {
      await _next();
    } else if (widget.onNext == null && widget.report != null) {
      await _leaveWithPostWatch();
    } else {
      _leave();
    }
  }

  Future<void> _leaveWithPostWatch() async {
    if (_completing || _leaving || !mounted) return;
    _completing = true;
    final navigator = Navigator.of(context);
    final api = _api ?? AppScope.maybeOf(context)?.api;
    final report = _stream.report;
    if (api == null || report == null) {
      _leave();
      return;
    }
    final lookupId = (widget.isEpisode && widget.seriesId != null) ? widget.seriesId! : report.itemId;
    final mediaType = widget.isEpisode ? 'tv' : 'movie';
    final postTitle = (widget.isEpisode && widget.seriesName != null && widget.seriesName!.isNotEmpty) ? widget.seriesName! : widget.title;
    try {
      final seerr = SeerrClient.forApi(api);
      final results = await Future.wait<Object?>([
        api.item(lookupId, fields: const ['ProviderIds']).then<BaseItem?>((v) => v, onError: (_) => null),
        seerr.init().catchError((_) => false),
      ]).timeout(const Duration(seconds: 3));
      if (!mounted || _leaving) return;
      final full = results[0] as BaseItem?;
      final ok = results[1] == true;
      final tmdbStr = full?.providerIds['Tmdb'] ?? full?.providerIds['tmdb'];
      final tmdbId = tmdbStr == null ? null : int.tryParse(tmdbStr);
      if (ok && tmdbId != null && full != null) {
        _leaving = true;
        final backdrop = widget.backdropUrl ?? api.backdropUrl(full, maxWidth: 1920)?.toString();
        unawaited(navigator.pushReplacement(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: 'postwatch'),
            builder: (_) => PostWatchScreen(
              title: postTitle,
              mediaType: mediaType,
              tmdbId: tmdbId,
              backdropUrl: backdrop,
              seerr: seerr,
            ),
          ),
        ));
        return;
      }
    } on Object {
      // Seerr unconfigured, unreachable, or timed out: leave cleanly without crashing.
    }
    _leave();
  }

  // ---- marked intros and credits -----------------------------------------------------------------

  void _onPosition(Duration pos) {
    if (_preRoll || _switching || _leaving || !mounted) return;
    final seg = widget.segments.where((s) => (s.isIntro || s.isCredits) && s.contains(pos)).firstOrNull;
    final mode = seg == null ? SegmentSkip.off : (seg.isIntro ? widget.skipIntros : widget.skipCredits);
    if (seg == null || mode == SegmentSkip.off) {
      if (_inSegment != null) setState(() => _inSegment = null);
      return;
    }
    if (mode == SegmentSkip.auto && !_skipped.contains(seg)) {
      _skipSegment(seg);
      return;
    }
    if (mode == SegmentSkip.ask && _inSegment != seg && !_skipped.contains(seg)) setState(() => _inSegment = seg);
  }

  /// Jump past [seg]. Credits that run to the end of the file count as the end of the film.
  Future<void> _skipSegment(MediaSegment seg) async {
    _skipped.add(seg);
    if (mounted) setState(() => _inSegment = null);
    final duration = _player.state.duration;
    if (seg.isCredits && duration > Duration.zero && seg.end >= duration - const Duration(seconds: 3)) {
      await _onCompleted();
      return;
    }
    await _player.seek(seg.end);
    _poke();
  }

  /// The chapter playback is in: the last one that starts at or before the position.
  int _currentChapter() {
    final pos = _player.state.position;
    var at = -1;
    for (final (i, c) in widget.chapters.indexed) {
      if (c.start <= pos) at = i;
    }
    return at;
  }

  Future<void> _next() async {
    if (widget.onNext == null || _leaving) return;
    _leaving = true;
    final sleep = _sleep;
    if (sleep != null && sleep.deadline != null) _carriedSleep = (sleep, DateTime.now()); // keeps running in the next episode
    await widget.onNext!();
  }

  void _leave() {
    if (_leaving || !mounted) return;
    _leaving = true;
    _hideBar?.cancel();
    _sleepTick?.cancel();
    _statsTimer?.cancel();
    _progressTimer?.cancel();
    _seekFlashTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final pos = _player.state.position;
    if (!_stoppedForExit) unawaited(_reportStopped(position: pos));
    unawaited(_player.pause().catchError((_) {}));
    setState(() {
      _showBar = false;
      _barMounted = false;
      _panel = _Panel.none;
      _inSegment = null;
    });
    Navigator.of(context).maybePop();
  }

  void _reportProgress() {
    final r = _stream.report;
    if (r == null || _api == null) return;
    unawaited(_api!
        .reportPlaybackProgress(
            itemId: r.itemId, positionTicks: durationToTicks(_player.state.position), isPaused: !_player.state.playing, mediaSourceId: r.mediaSourceId, playSessionId: r.playSessionId, playMethod: r.playMethod ?? 'DirectPlay')
        .catchError((_) {}));
  }

  Future<void> _refreshStats() async {
    if (!_showStats) return;
    Future<String> p(String name) async => (await _mpv.getProperty(name)).toString();
    final s = 'video ${await p('video-codec')} ${await p('video-params/w')}x${await p('video-params/h')} '
        '${await p('container-fps')} fps  hwdec ${await p('hwdec-current')}\n'
        'dropped ${await p('frame-drop-count')}  decoder dropped ${await p('decoder-frame-drop-count')}  '
        'a/v ${await p('avsync')} s  cache ${await p('demuxer-cache-duration')} s\n'
        'audio ${await p('audio-codec-name')} ${await p('audio-params/channel-count')}ch  delay $_audioDelayMs ms\n'
        '${_stream.transcoding ? 'converted by the server' : 'original file'}  quality $_qualityLabel';
    if (mounted) setState(() => _stats = s);
  }

  void _poke() {
    if (!mounted || _leaving) return;
    if (!_showBar || !_barMounted) {
      setState(() {
        _barMounted = true;
        _showBar = true;
      });
    }
    _hideBar?.cancel();
    _hideBar = Timer(const Duration(seconds: 3), () {
      if (mounted && !_leaving && _panel == _Panel.none && _dragTo == null && !_pinBar) {
        setState(() => _showBar = false);
      }
    });
  }

  // ---- tracks --------------------------------------------------------------------------------

  List<AudioTrack> get _audioTracks => _player.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
  List<SubtitleTrack> get _subtitleTracks => [SubtitleTrack.no(), ..._player.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no')];

  static String _trackName(String id, String? title, String? language) {
    if (id == 'no') return 'Off';
    final parts = [if (title != null && title.isNotEmpty) title, if (language != null && language.isNotEmpty) language.toUpperCase()];
    return parts.isEmpty ? 'Track $id' : parts.join('  ·  ');
  }

  String get _qualityLabel => widget.quality?.choices.where((c) => c.$2 == _quality).firstOrNull?.$1 ?? 'Original';

  String get _audioLabel {
    if (_stream.transcoding && _stream.audio.isNotEmpty) {
      return (_stream.audio.where((a) => a.index == _stream.audioIndex).firstOrNull ?? _stream.audio.first).label;
    }
    final t = _player.state.track.audio;
    final match = _audioTracks.where((a) => a.id == t.id).firstOrNull ?? _audioTracks.firstOrNull;
    return match == null ? 'Audio' : _trackName(match.id, match.title, match.language);
  }

  String get _subtitleLabel {
    if (_stream.transcoding) return _stream.subtitles.where((t) => t.index == _serverSubtitle).firstOrNull?.label ?? 'Off';
    final t = _player.state.track.subtitle;
    if (t.id == 'no' || t.id == 'auto') return 'Off';
    return _trackName(t.id, t.title, t.language);
  }

  /// The rows of the open menu: (label, is the current one).
  List<(String, bool)> _panelRows(_Panel p) {
    switch (p) {
      case _Panel.quality:
        return [for (final c in widget.quality?.choices ?? const <(String, int?)>[]) (c.$1, c.$2 == _quality)];
      case _Panel.audio:
        if (_stream.transcoding) return [for (final a in _stream.audio) (a.label, a.index == (_stream.audioIndex ?? _stream.audio.first.index))];
        final current = _player.state.track.audio.id;
        return [for (final t in _audioTracks) (_trackName(t.id, t.title, t.language), t.id == current)];
      case _Panel.subtitles:
        if (_stream.transcoding) return [('Off', _serverSubtitle == null), for (final t in _stream.subtitles) (t.label, t.index == _serverSubtitle)];
        final current = _player.state.track.subtitle.id;
        return [for (final t in _subtitleTracks) (_trackName(t.id, t.title, t.language), t.id == current || (t.id == 'no' && current == 'auto'))];
      case _Panel.chapters:
        final current = _currentChapter();
        return [for (final (i, c) in widget.chapters.indexed) ('${_clock(c.start)}   ${c.name.isEmpty ? 'Chapter ${i + 1}' : c.name}', i == current)];
      case _Panel.playOn:
        final t = _targets;
        if (_targetsProblem != null) return [(_targetsProblem!, false)];
        if (t == null) return [('Looking for your other devices…', false)];
        if (t.isEmpty) return [('No other device is ready to play', false)];
        return [for (final d in t) (d.client == null || d.deviceName.contains(d.client!) ? d.deviceName : '${d.deviceName}  ·  ${d.client}', false)];
      case _Panel.sleep:
        final current = _sleep?.choice ?? SleepChoice.off;
        return [for (final c in SleepChoice.values) (c.label(episode: widget.isEpisode), c == current)];
      case _Panel.none:
        return const [];
    }
  }

  void _openPanel(_Panel p) {
    if (p == _Panel.playOn && _panel != _Panel.playOn) unawaited(_findTargets());
    final current = _panelRows(p).indexWhere((r) => r.$2);
    setState(() {
      _panel = _panel == p ? _Panel.none : p;
      _panelIndex = current < 0 ? 0 : current;
      _showBar = true;
    });
  }

  Future<void> _findTargets() async {
    final api = _api ?? AppScope.of(context).api;
    setState(() {
      _targets = null;
      _targetsProblem = null;
    });
    try {
      final found = await api.playTargets();
      if (mounted) setState(() => _targets = found);
    } on Object {
      if (mounted) setState(() => _targetsProblem = "Couldn't ask the server for your devices");
    }
  }

  /// Hand what is playing to [target] at the current position, then stop here.
  Future<void> _playOn(RemoteSession target) async {
    final r = _stream.report;
    final api = _api ?? AppScope.of(context).api;
    if (r == null || _sending) return;
    setState(() => _sending = true);
    try {
      await api.playOn(target.id, r.itemId, start: _player.state.position);
      await _player.pause();
      _leave(); // closing reports where it stopped, as usual
    } on Object {
      if (mounted) setState(() => _targetsProblem = "${target.deviceName} didn't take it");
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pick(int i) async {
    final panel = _panel;
    if (panel == _Panel.playOn) {
      final t = _targets;
      if (_targetsProblem == null && t != null && i < t.length) await _playOn(t[i]);
      return;
    }
    if (panel == _Panel.sleep) {
      _setSleep(SleepChoice.values[i]);
      setState(() => _panel = _Panel.none);
      _poke();
      return;
    }
    if (panel == _Panel.chapters) {
      await _player.seek(widget.chapters[i].start);
      if (mounted) setState(() => _panel = _Panel.none);
      _poke();
      return;
    }
    if (panel == _Panel.quality) {
      final choice = widget.quality!.choices[i];
      if (choice.$2 == _quality) {
        setState(() => _panel = _Panel.none);
      } else {
        await _switchStream(maxBitrate: choice.$2, audioStreamIndex: _stream.transcoding ? _stream.audioIndex : null);
      }
      return;
    }
    if (panel == _Panel.audio) {
      if (_stream.transcoding) {
        await _switchStream(maxBitrate: _quality, audioStreamIndex: _stream.audio[i].index);
        return;
      }
      await _player.setAudioTrack(_audioTracks[i]);
    } else if (panel == _Panel.subtitles) {
      if (_stream.transcoding) {
        final t = i == 0 ? null : _stream.subtitles[i - 1];
        await _player.setSubtitleTrack(t?.url == null ? SubtitleTrack.no() : SubtitleTrack.uri(t!.url!, title: t.label));
        _serverSubtitle = t?.index;
      } else {
        await _player.setSubtitleTrack(_subtitleTracks[i]);
      }
    }
    if (mounted) setState(() => _panel = _Panel.none);
    _poke();
  }

  Future<void> _nudgeDelay(int ms) async {
    setState(() => _audioDelayMs += ms);
    await _mpv.setProperty('audio-delay', (_audioDelayMs / 1000).toString());
    widget.onAudioDelayChanged?.call(_audioDelayMs);
    _poke();
  }

  Future<void> _toggleFullscreen() async {
    if (!isMobile) await windowManager.setFullScreen(!await windowManager.isFullScreen());
  }

  void _seekBy(Duration d) => _player.seek(_player.state.position + d);

  // Two-finger sideways swipe on a trackpad scrubs: every 40 pixels of travel is five seconds,
  // forwards for the motion that scrolls a page forwards.
  double _scrub = 0;

  // (Linux and macOS deliver a trackpad swipe as a pan gesture with a running total.)
  double _panSeen = 0;

  void _onPanZoom(PointerPanZoomUpdateEvent event) {
    if (_preRoll || _panel != _Panel.none) return;
    if (event.pan.dx.abs() < event.pan.dy.abs() * 1.5) return;
    final moved = event.pan.dx - _panSeen;
    _panSeen = event.pan.dx;
    _scrubBy(-moved); // fingers moving left is forwards, as when scrolling a page
  }

  void _scrubBy(double dx) {
    _scrub += dx;
    final steps = (_scrub / 40).truncate();
    if (steps == 0) return;
    _scrub -= steps * 40;
    _seekBy(Duration(seconds: 5 * steps));
    _poke();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _preRoll || _panel != _Panel.none) return;
    final d = event.scrollDelta;
    if (d.dx.abs() < d.dy.abs() * 1.5 || d.dx == 0) return;
    _scrubBy(d.dx);
  }

  // ---- keys ----------------------------------------------------------------------------------

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (_preRoll) {
      if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.keyQ) {
        _leave();
      } else {
        _openFeature(); // any other key skips the bumper
        _poke();
      }
      return KeyEventResult.handled;
    }
    if (_panel != _Panel.none) {
      final count = _panelRows(_panel).length;
      if (count == 0) {
        setState(() => _panel = _Panel.none);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowDown) {
        setState(() => _panelIndex = (_panelIndex + 1) % count);
      } else if (k == LogicalKeyboardKey.arrowUp) {
        setState(() => _panelIndex = (_panelIndex - 1 + count) % count);
      } else if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.space) {
        _pick(_panelIndex);
      } else if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.keyA || k == LogicalKeyboardKey.keyS || k == LogicalKeyboardKey.keyV || k == LogicalKeyboardKey.keyC || k == LogicalKeyboardKey.keyT || k == LogicalKeyboardKey.keyP) {
        setState(() => _panel = _Panel.none);
        _poke();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter && _inSegment != null) {
      _skipSegment(_inSegment!); // the Skip button is up: Enter takes it
    } else if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.mediaPlayPause) {
      _player.playOrPause();
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _seekBy(const Duration(seconds: 10));
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _seekBy(const Duration(seconds: -10));
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _seekBy(const Duration(seconds: 60));
    } else if (k == LogicalKeyboardKey.arrowDown) {
      _seekBy(const Duration(seconds: -60));
    } else if (k == LogicalKeyboardKey.keyA) {
      _openPanel(_Panel.audio);
    } else if (k == LogicalKeyboardKey.keyS) {
      _openPanel(_Panel.subtitles);
    } else if (k == LogicalKeyboardKey.keyV && widget.quality != null) {
      _openPanel(_Panel.quality);
    } else if (k == LogicalKeyboardKey.keyC && widget.chapters.isNotEmpty) {
      _openPanel(_Panel.chapters);
    } else if (k == LogicalKeyboardKey.keyT) {
      _openPanel(_Panel.sleep);
    } else if (k == LogicalKeyboardKey.keyP && _stream.report != null) {
      _openPanel(_Panel.playOn);
    } else if (k == LogicalKeyboardKey.bracketLeft) {
      _nudgeDelay(-10);
    } else if (k == LogicalKeyboardKey.bracketRight) {
      _nudgeDelay(10);
    } else if (k == LogicalKeyboardKey.keyN) {
      _next();
    } else if (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.f11) {
      _toggleFullscreen();
    } else if (k == LogicalKeyboardKey.keyI) {
      setState(() => _showStats = !_showStats);
      _statsTimer?.cancel();
      if (_showStats) {
        _refreshStats();
        _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) => _refreshStats());
      }
    } else if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.keyQ) {
      _leave();
      return KeyEventResult.handled;
    } else {
      return KeyEventResult.ignored;
    }
    _poke();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _hideBar?.cancel();
    _sleepTick?.cancel();
    _statsTimer?.cancel();
    _progressTimer?.cancel();
    _seekFlashTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    if (_current == this) _current = null;
    if (!_stoppedForExit) unawaited(_reportStopped());
    unawaited(disposePlayer(_player));
    _focus.dispose();
    _lifecycle?.dispose();
    if (isMobile) {
      PictureInPicture.active.removeListener(_onPipChanged);
      // (the next player may already have taken these over)
      if (PictureInPicture.onAction == _onPipAction) {
        PictureInPicture.onAction = null;
        PictureInPicture.onClosed = null;
        unawaited(PictureInPicture.update(allowed: false));
      }
    }
    unawaited(leavePlayerMode());
    super.dispose();
  }

  // ---- build ---------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: MouseRegion(
        cursor: _showBar || _preRoll ? SystemMouseCursors.basic : SystemMouseCursors.none,
        onHover: (_) => _poke(),
        child: Listener(
          onPointerSignal: _onPointerSignal,
          onPointerPanZoomStart: (_) {
            _panSeen = 0;
            _scrub = 0;
          },
          onPointerPanZoomUpdate: _onPanZoom,
          child: Material(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _focus.requestFocus();
                  if (_preRoll) {
                    _openFeature();
                  } else if (_panel != _Panel.none) {
                    setState(() => _panel = _Panel.none);
                  } else if (phoneLayout) {
                    // a phone: a tap shows the controls, or hides them when they are up
                    if (_showBar) {
                      _hideBar?.cancel();
                      setState(() => _showBar = false);
                      return;
                    }
                  } else {
                    _player.playOrPause();
                  }
                  _poke();
                },
                // a phone: a double tap on the left or right of the picture goes back or forward 10 s
                onDoubleTapDown: phoneLayout ? (d) => _doubleTapAt = d.localPosition.dx : null,
                onDoubleTap: phoneLayout ? _doubleTapSeek : _toggleFullscreen,
                child: _leaving
                    ? const ColoredBox(color: Colors.black)
                    : Video(controller: _video, controls: NoVideoControls, fill: Colors.black, subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false)),
              ),
              // in the small picture-in-picture window there is only the film
              if (!_inPip && !_leaving) ...[
              if (_showStats)
                Positioned(
                  left: 24,
                  top: 24,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: Ember.groundDeep.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(6)),
                      child: Text(_stats, style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: Ember.text)),
                    ),
                  ),
                ),
              if (_preRoll)
                Positioned(
                  right: 32,
                  bottom: 28,
                  child: IgnorePointer(child: Text(phoneLayout ? 'Tap to skip' : 'Press any key to skip', style: const TextStyle(color: Colors.white54, fontSize: 14))),
                )
              else ...[
                if (_barMounted)
                  IgnorePointer(
                    ignoring: !_showBar,
                    child: AnimatedOpacity(
                      opacity: _showBar ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      onEnd: () {
                        if (mounted && !_showBar && _barMounted) setState(() => _barMounted = false);
                      },
                      child: RepaintBoundary(child: phoneLayout ? _phoneControls(context) : _controlBar(context)),
                    ),
                  ),
                if (_seekFlash != null) _seekFlashBadge(),
                if (_panel != _Panel.none) _trackPanel(context),
                if (_inSegment != null)
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 250),
                    right: phoneLayout ? 24 : 40,
                    bottom: phoneLayout ? (_showBar ? 104 : 24) : (_showBar ? 150 : 44),
                    child: ExcludeFocus(
                      child: _SkipButton(label: _inSegment!.isIntro ? 'Skip intro' : 'Skip credits', onTap: () => _skipSegment(_inSegment!)),
                    ),
                  ),
                if (_problem != null)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
                      decoration: BoxDecoration(color: Ember.groundDeep.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(10), border: Border.all(color: Ember.line)),
                      child: Text(_problem!, textAlign: TextAlign.center, style: const TextStyle(fontFamily: Ember.textFont, fontSize: 17, height: 1.4, color: Ember.white)),
                    ),
                  )
                else if (_buffering && !_switching)
                  IgnorePointer(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(width: 44, height: 44, child: CircularProgressIndicator(color: Ember.accent, strokeWidth: 3)),
                          if (_stream.transcoding) ...[
                            const SizedBox(height: 14),
                            Text('The server is converting this to $_qualityLabel…', style: TextStyle(fontFamily: Ember.textFont, fontSize: 15, color: Ember.text)),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (_switching) Center(child: SizedBox(width: 44, height: 44, child: CircularProgressIndicator(color: Ember.accent, strokeWidth: 3))),
              ],
              ],
            ],
          ),
          ),
        ),
      ),
    );
  }

  static String _clock(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}' : '$m:${s.toString().padLeft(2, '0')}';
  }

  // ---- phone ---------------------------------------------------------------------------------

  double _doubleTapAt = 0;

  /// Which way the last double tap went (-1 back, 1 forward) and how far, shown briefly on that side.
  (int, int)? _seekFlash;
  Timer? _seekFlashTimer;

  void _doubleTapSeek() {
    if (_preRoll || _panel != _Panel.none) return;
    final width = MediaQuery.sizeOf(context).width;
    final dir = _doubleTapAt < width / 2 ? -1 : 1;
    _seekBy(Duration(seconds: 10 * dir));
    // taps in quick succession on the same side add up: "20 s", "30 s" ...
    final before = _seekFlash;
    _seekFlashTimer?.cancel();
    setState(() => _seekFlash = (dir, before != null && before.$1 == dir ? before.$2 + 10 : 10));
    _seekFlashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekFlash = null);
    });
  }

  Widget _seekFlashBadge() {
    final (dir, secs) = _seekFlash!;
    return Align(
      alignment: Alignment(dir * 0.6, 0),
      child: IgnorePointer(
        child: Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(color: Ember.groundDeep.withValues(alpha: 0.6), shape: BoxShape.circle),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(dir < 0 ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded, size: 32, color: Ember.white),
              Text('$secs s', style: const TextStyle(fontFamily: Ember.textFont, fontSize: 14, fontWeight: FontWeight.w700, color: Ember.white)),
            ],
          ),
        ),
      ),
    );
  }

  /// The phone's controls, over the whole picture: back and the title along the top, back 10 /
  /// play / forward 10 in the middle, and the seek bar with the track and timer buttons at the bottom.
  Widget _phoneControls(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final side = 20.0 + (pad.left > pad.right ? pad.left : pad.right); // clear of a camera cut-out
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Ember.groundDeep.withValues(alpha: 0.7), Ember.groundDeep.withValues(alpha: 0.2), Ember.groundDeep.withValues(alpha: 0.2), Ember.groundDeep.withValues(alpha: 0.9)],
          stops: [0, 0.25, 0.6, 1],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            left: side - 12,
            right: side,
            top: 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    IconButton(onPressed: _leave, tooltip: 'Back', icon: const Icon(Icons.arrow_back_rounded, size: 26, color: Ember.white)),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(widget.title.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.displayMedium?.copyWith(fontSize: 28)),
                    ),
                    if (_sleep != null) ...[
                      Icon(Icons.bedtime_rounded, size: 18, color: Ember.textMuted),
                      const SizedBox(width: 6),
                      Text(_sleepLabel, style: TextStyle(fontFamily: Ember.textFont, fontSize: 13, color: Ember.textMuted)),
                      const SizedBox(width: 8),
                    ],
                    if (AppScope.of(context).settings.pictureInPicture)
                      IconButton(onPressed: _enterPip, tooltip: 'Small window', icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 24, color: Ember.white)),
                  ],
                ),
                if (_stream.qualityInfo != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 12, top: 4),
                    child: IgnorePointer(child: StreamQualityPill(info: _stream.qualityInfo!)),
                  ),
              ],
            ),
          ),
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RoundCtl(icon: Icons.replay_10_rounded, size: 34, onTap: () {
                  _seekBy(const Duration(seconds: -10));
                  _poke();
                }),
                const SizedBox(width: 44),
                _RoundCtl(icon: _player.state.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 52, filled: true, onTap: () => _player.playOrPause().then((_) => _poke())),
                const SizedBox(width: 44),
                _RoundCtl(icon: Icons.forward_10_rounded, size: 34, onTap: () {
                  _seekBy(const Duration(seconds: 10));
                  _poke();
                }),
              ],
            ),
          ),
          Positioned(
            left: side,
            right: side,
            bottom: 8,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                StreamBuilder<Duration>(
                  stream: _player.stream.position,
                  builder: (context, snap) {
                    final pos = snap.data ?? _player.state.position;
                    final dur = _player.state.duration;
                    final frac = _dragTo ?? (dur.inMilliseconds == 0 ? 0.0 : (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0));
                    final shown = _dragTo == null ? pos : dur * _dragTo!;
                    final buffered = dur.inMilliseconds == 0 ? 0.0 : (_player.state.buffer.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
                    return Row(
                      children: [
                        Text(_clock(shown), style: TextStyle(fontFamily: Ember.textFont, fontSize: 13, color: Ember.text)),
                        Expanded(
                          child: SliderTheme(
                            data: SliderThemeData(
                              trackHeight: 4,
                              activeTrackColor: Ember.accent,
                              inactiveTrackColor: Colors.white24,
                              secondaryActiveTrackColor: Colors.white38,
                              thumbColor: Ember.white,
                              overlayColor: Ember.accent.withValues(alpha: 0.2),
                              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                              overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
                            ),
                            child: Slider(
                              value: frac,
                              secondaryTrackValue: buffered < frac ? frac : buffered,
                              onChangeStart: (v) => setState(() => _dragTo = v),
                              onChanged: (v) => setState(() => _dragTo = v),
                              onChangeEnd: (v) {
                                _player.seek(dur * v);
                                setState(() => _dragTo = null);
                                _poke();
                              },
                            ),
                          ),
                        ),
                        Text(_clock(dur), style: TextStyle(fontFamily: Ember.textFont, fontSize: 13, color: Ember.text)),
                      ],
                    );
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (widget.chapters.isNotEmpty) _Ctl(icon: Icons.bookmarks_rounded, active: _panel == _Panel.chapters, onTap: () => _openPanel(_Panel.chapters)),
                    if (widget.quality != null) _Ctl(icon: Icons.hd_rounded, active: _panel == _Panel.quality, onTap: () => _openPanel(_Panel.quality)),
                    _Ctl(icon: Icons.graphic_eq_rounded, active: _panel == _Panel.audio, onTap: () => _openPanel(_Panel.audio)),
                    _Ctl(icon: Icons.subtitles_rounded, active: _panel == _Panel.subtitles, onTap: () => _openPanel(_Panel.subtitles)),
                    if (_stream.report != null) _Ctl(icon: Icons.connected_tv_rounded, active: _panel == _Panel.playOn, onTap: () => _openPanel(_Panel.playOn)),
                    _Ctl(icon: _sleep == null ? Icons.bedtime_outlined : Icons.bedtime_rounded, active: _panel == _Panel.sleep, onTap: () => _openPanel(_Panel.sleep)),
                    if (widget.onNext != null) _Ctl(icon: Icons.skip_next_rounded, label: widget.nextLabel ?? 'Next', onTap: _next),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _controlBar(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_stream.qualityInfo != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.fromLTRB(40, 24, 40, 32),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Ember.groundDeep.withValues(alpha: 0.55), Colors.transparent],
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    StreamQualityPill(info: _stream.qualityInfo!),
                  ],
                ),
              ),
            ),
          ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            padding: const EdgeInsets.fromLTRB(40, 70, 40, 22),
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Ember.groundDeep.withValues(alpha: 0.9)]),
            ),
            child: LayoutBuilder(builder: (context, box) {
              final narrow = box.maxWidth < 900;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(widget.title.toUpperCase(),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.displayMedium?.copyWith(fontSize: narrow ? 30 : 40)),
                  ),
                  StreamBuilder<Duration>(
                    stream: _player.stream.position,
                    builder: (context, snap) {
                      final pos = snap.data ?? _player.state.position;
                      final dur = _player.state.duration;
                      final frac = _dragTo ?? (dur.inMilliseconds == 0 ? 0.0 : (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0));
                      final shown = _dragTo == null ? pos : dur * _dragTo!;
                      final buffered = dur.inMilliseconds == 0 ? 0.0 : (_player.state.buffer.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SliderTheme(
                            data: SliderThemeData(
                              trackHeight: 5,
                              activeTrackColor: Ember.accent,
                              inactiveTrackColor: Colors.white24,
                              secondaryActiveTrackColor: Colors.white38,
                              thumbColor: Ember.white,
                              overlayColor: Ember.accent.withValues(alpha: 0.2),
                              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                              trackShape: const RoundedRectSliderTrackShape(),
                            ),
                            child: ExcludeFocus(
                              child: Slider(
                                value: frac,
                                secondaryTrackValue: buffered < frac ? frac : buffered,
                                onChangeStart: (v) => setState(() => _dragTo = v),
                                onChanged: (v) => setState(() => _dragTo = v),
                                onChangeEnd: (v) {
                                  _player.seek(dur * v);
                                  setState(() => _dragTo = null);
                                  _poke();
                                },
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              _Ctl(icon: _player.state.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, tip: 'Play / pause', big: true, onTap: _player.playOrPause),
                              _Ctl(icon: Icons.replay_10_rounded, tip: 'Back 10 s', onTap: () => _seekBy(const Duration(seconds: -10))),
                              _Ctl(icon: Icons.forward_10_rounded, tip: 'Forward 10 s', onTap: () => _seekBy(const Duration(seconds: 10))),
                              const SizedBox(width: 10),
                              Text('${_clock(shown)}  /  ${_clock(dur)}', style: TextStyle(fontFamily: Ember.textFont, fontSize: 15, color: Ember.text)),
                              const Spacer(),
                              if (widget.chapters.isNotEmpty)
                                _Ctl(icon: Icons.bookmarks_rounded, label: narrow ? null : 'Chapters', tip: 'Chapters (C)', active: _panel == _Panel.chapters, onTap: () => _openPanel(_Panel.chapters)),
                              if (widget.quality != null)
                                _Ctl(icon: Icons.hd_rounded, label: narrow ? null : _qualityLabel, tip: 'Quality (V)', active: _panel == _Panel.quality, onTap: () => _openPanel(_Panel.quality)),
                              _Ctl(icon: Icons.graphic_eq_rounded, label: narrow ? null : _audioLabel, tip: 'Audio track (A)', active: _panel == _Panel.audio, onTap: () => _openPanel(_Panel.audio)),
                              _Ctl(
                                  icon: Icons.subtitles_rounded,
                                  label: narrow ? null : _subtitleLabel,
                                  tip: 'Subtitles (S)',
                                  active: _panel == _Panel.subtitles,
                                  onTap: () => _openPanel(_Panel.subtitles)),
                              if (!narrow) ...[
                                _Ctl(icon: Icons.remove_rounded, tip: 'Audio earlier ([)', onTap: () => _nudgeDelay(-10)),
                                Text('${_audioDelayMs > 0 ? '+' : ''}$_audioDelayMs ms', style: TextStyle(fontFamily: Ember.textFont, fontSize: 14, color: Ember.textMuted)),
                                _Ctl(icon: Icons.add_rounded, tip: 'Audio later (])', onTap: () => _nudgeDelay(10)),
                              ],
                              if (_stream.report != null)
                                _Ctl(icon: Icons.connected_tv_rounded, label: narrow ? null : 'Play on…', tip: 'Play on another device (P)', active: _panel == _Panel.playOn, onTap: () => _openPanel(_Panel.playOn)),
                              _Ctl(
                                  icon: _sleep == null ? Icons.bedtime_outlined : Icons.bedtime_rounded,
                                  label: _sleep == null || narrow ? null : _sleepLabel,
                                  tip: 'Sleep timer (T)',
                                  active: _panel == _Panel.sleep,
                                  onTap: () => _openPanel(_Panel.sleep)),
                              if (widget.onNext != null) _Ctl(icon: Icons.skip_next_rounded, label: narrow ? null : (widget.nextLabel ?? 'Next'), tip: 'Next episode (N)', onTap: _next),
                              _Ctl(icon: Icons.fullscreen_rounded, tip: 'Fullscreen (F)', onTap: _toggleFullscreen),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ],
              );
            }),
          ),
        ),
      ],
    );
  }

  Widget _trackPanel(BuildContext context) {
    final rows = _panelRows(_panel);
    final heading = switch (_panel) { _Panel.audio => 'AUDIO', _Panel.subtitles => 'SUBTITLES', _Panel.chapters => 'CHAPTERS', _Panel.sleep => 'SLEEP TIMER', _Panel.playOn => 'PLAY ON', _ => 'QUALITY' };
    return Positioned(
      right: phoneLayout ? 16 : 40,
      bottom: phoneLayout ? 96 : 150,
      child: Container(
        width: phoneLayout ? 340 : 380,
        // a phone held sideways is short: the list may reach up to just under the top
        constraints: BoxConstraints(maxHeight: phoneLayout ? MediaQuery.sizeOf(context).height - 112 : 420),
        decoration: BoxDecoration(color: Ember.groundDeep.withValues(alpha: 0.95), borderRadius: BorderRadius.circular(10), border: Border.all(color: Ember.line)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
              child: Text(heading, style: TextStyle(fontFamily: Ember.titleFont, fontSize: 24, color: Ember.accent, letterSpacing: 1)),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final highlighted = i == _panelIndex;
                  final current = rows[i].$2;
                  return MouseRegion(
                    onEnter: (_) => setState(() => _panelIndex = i),
                    child: GestureDetector(
                      onTap: () => _pick(i),
                      child: Container(
                        color: highlighted ? Ember.white : Colors.transparent,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        child: Row(
                          children: [
                            Icon(current ? Icons.check_rounded : null, size: 18, color: highlighted ? Ember.groundDeep : Ember.accent),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(rows[i].$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontFamily: Ember.textFont, fontSize: 15, fontWeight: FontWeight.w600, color: highlighted ? Ember.groundDeep : Ember.white)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The "Skip intro" / "Skip credits" button: white, bottom right, while playback is inside a
/// marked stretch. Enter takes it too.
class _SkipButton extends StatefulWidget {
  const _SkipButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  State<_SkipButton> createState() => _SkipButtonState();
}

class _SkipButtonState extends State<_SkipButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.fromLTRB(18, 10, 14, 10),
          decoration: BoxDecoration(
            color: _hover ? Ember.accent : Ember.white,
            borderRadius: BorderRadius.circular(22),
            boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 14, offset: Offset(0, 4))],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.label, style: TextStyle(fontFamily: Ember.textFont, fontSize: 15, fontWeight: FontWeight.w700, color: Ember.groundDeep)),
              const SizedBox(width: 6),
              Icon(Icons.skip_next_rounded, size: 20, color: Ember.groundDeep),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round control in the middle of the phone's player: play/pause (filled) and the 10 s jumps.
class _RoundCtl extends StatefulWidget {
  const _RoundCtl({required this.icon, required this.onTap, this.size = 34, this.filled = false});
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final bool filled;

  @override
  State<_RoundCtl> createState() => _RoundCtlState();
}

class _RoundCtlState extends State<_RoundCtl> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final box = widget.size + (widget.filled ? 28 : 20);
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      child: AnimatedScale(
        scale: _down ? 0.9 : 1,
        duration: const Duration(milliseconds: 100),
        child: Container(
          width: box,
          height: box,
          decoration: BoxDecoration(color: widget.filled ? Ember.accent : Ember.groundDeep.withValues(alpha: 0.4), shape: BoxShape.circle),
          child: Icon(widget.icon, size: widget.size, color: widget.filled ? Ember.onAccent : Ember.white),
        ),
      ),
    );
  }
}

/// One control in the bar: an icon, optionally with a short label. Lights up white under the mouse.
class _Ctl extends StatefulWidget {
  const _Ctl({required this.icon, required this.onTap, this.label, this.tip, this.big = false, this.active = false});

  final IconData icon;
  final VoidCallback onTap;
  final String? label;
  final String? tip;
  final bool big;
  final bool active;

  @override
  State<_Ctl> createState() => _CtlState();
}

class _CtlState extends State<_Ctl> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final lit = _hover || widget.active;
    final fg = lit ? Ember.groundDeep : Ember.white;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            padding: EdgeInsets.symmetric(horizontal: widget.label == null ? 9 : 14, vertical: 8),
            decoration: BoxDecoration(color: lit ? Ember.white : Colors.transparent, borderRadius: BorderRadius.circular(22)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: widget.big ? 32 : 24, color: fg),
                if (widget.label != null) ...[
                  const SizedBox(width: 7),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 190),
                    child: Text(widget.label!,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: Ember.textFont, fontSize: 14, fontWeight: FontWeight.w600, color: fg)),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Translucent dark-glass pill badge showing live stream quality and playback mode in the player OSD.
class StreamQualityPill extends StatelessWidget {
  const StreamQualityPill({super.key, required this.info});

  final StreamQualityInfo info;

  static const Color directPlayDotColor = Color(0xFF22C55E);
  static const Color transcodeDotColor = Color(0xFFF59E0B);

  @override
  Widget build(BuildContext context) {
    final dotColor = info.isTranscode ? transcodeDotColor : directPlayDotColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Ember.groundDeep.withValues(alpha: 0.80),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dotColor,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              info.osdLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: Ember.textFont,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Ember.white,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
