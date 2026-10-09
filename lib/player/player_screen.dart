import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../api/api.dart';
import '../app/app_scope.dart';
import '../theme/ember.dart';

/// True for links mpv should hand to yt-dlp rather than fetch itself.
bool isYouTubeUrl(String url) => url.contains('youtube.com/') || url.contains('youtu.be/');

/// Best H.264 video up to 1080p plus best audio, so playback stays on the hardware decoder.
const youtubeFormat = 'bv*[height<=1080][vcodec^=avc1]+ba/b[height<=1080]/b';

/// What the server needs to track a playback session.
class PlaybackReport {
  const PlaybackReport({required this.itemId, this.mediaSourceId, this.playSessionId});
  final String itemId;
  final String? mediaSourceId;
  final String? playSessionId;
}

/// Full-window playback through mpv (media_kit). Keyboard: space play/pause, left/right seek 10 s,
/// up/down seek 60 s, A next audio track, S next subtitle track, [ and ] audio delay by 10 ms,
/// I toggle the stats overlay, Esc leave.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.url, required this.title, this.startPosition = Duration.zero, this.audioDelayMs = 0, this.report});

  final String url;
  final String title;
  final Duration startPosition;
  final int audioDelayMs;

  /// When set, playback is reported to the server so Continue Watching and watched state stay right.
  final PlaybackReport? report;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player = Player(
    configuration: const PlayerConfiguration(title: 'Blockbuster', bufferSize: 64 * 1024 * 1024, logLevel: MPVLogLevel.warn),
  );
  late final VideoController _video = VideoController(
    _player,
    configuration: const VideoControllerConfiguration(enableHardwareAcceleration: true),
  );
  final _focus = FocusNode();

  int _audioDelayMs = 0;
  bool _showStats = Platform.environment['BLOCKBUSTER_STATS'] == '1';
  bool _showBar = true;
  Timer? _hideBar;
  String _stats = '';
  Timer? _statsTimer;
  Timer? _progressTimer;
  JellyfinClient? _api;

  @override
  void initState() {
    super.initState();
    _audioDelayMs = widget.audioDelayMs;
    _start();
  }

  Future<void> _start() async {
    final mpv = _player.platform as dynamic; // NativePlayer: direct mpv properties
    await mpv.setProperty('audio-delay', (_audioDelayMs / 1000).toString());
    await mpv.setProperty('hwdec', 'auto-safe');
    await mpv.setProperty('video-sync', 'audio');
    await mpv.setProperty('cache', 'yes');
    await mpv.setProperty('demuxer-max-bytes', '${256 * 1024 * 1024}');
    await mpv.setProperty('demuxer-readahead-secs', '60');
    if (isYouTubeUrl(widget.url)) {
      // Online trailers: mpv fetches YouTube through yt-dlp (installed on the laptop), best ≤1080p H.264.
      await mpv.setProperty('ytdl', 'yes');
      await mpv.setProperty('ytdl-format', youtubeFormat);
    }
    await mpv.setProperty('sub-font', 'Hanken Grotesk');
    await mpv.setProperty('sub-font-size', '46');
    await mpv.setProperty('sub-margin-y', '60');
    await _player.open(Media(widget.url, start: widget.startPosition));
    _poke();
    final r = widget.report;
    if (r != null && mounted) {
      _api = AppScope.of(context).api;
      unawaited(_api!.reportPlaybackStart(itemId: r.itemId, mediaSourceId: r.mediaSourceId, playSessionId: r.playSessionId, positionTicks: durationToTicks(widget.startPosition)).catchError((_) {}));
      _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) => _reportProgress());
    }
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) => _refreshStats());
  }

  void _reportProgress() {
    final r = widget.report;
    if (r == null || _api == null) return;
    unawaited(_api!.reportPlaybackProgress(itemId: r.itemId, positionTicks: durationToTicks(_player.state.position), isPaused: !_player.state.playing, mediaSourceId: r.mediaSourceId, playSessionId: r.playSessionId).catchError((_) {}));
  }

  Future<void> _refreshStats() async {
    if (!_showStats) return;
    final mpv = _player.platform as dynamic;
    Future<String> p(String name) async => (await mpv.getProperty(name)).toString();
    final s =
        'video ${await p('video-codec')} ${await p('video-params/w')}x${await p('video-params/h')} '
        '${await p('container-fps')} fps  hwdec ${await p('hwdec-current')}\n'
        'dropped ${await p('frame-drop-count')}  decoder dropped ${await p('decoder-frame-drop-count')}  '
        'a/v ${await p('avsync')} s  cache ${await p('demuxer-cache-duration')} s\n'
        'audio ${await p('audio-codec-name')} ${await p('audio-params/channel-count')}ch  delay $_audioDelayMs ms';
    if (mounted) setState(() => _stats = s);
  }

  void _poke() {
    setState(() => _showBar = true);
    _hideBar?.cancel();
    _hideBar = Timer(const Duration(seconds: 3), () => mounted ? setState(() => _showBar = false) : null);
  }

  Future<void> _cycle(String kind) async {
    final tracks = _player.state.tracks;
    final list = kind == 'audio' ? tracks.audio : tracks.subtitle;
    final current = kind == 'audio' ? _player.state.track.audio : _player.state.track.subtitle;
    final i = list.indexWhere((t) => t.id == current.id);
    final next = list[(i + 1) % list.length];
    if (kind == 'audio') {
      await _player.setAudioTrack(next as AudioTrack);
    } else {
      await _player.setSubtitleTrack(next as SubtitleTrack);
    }
    _poke();
  }

  Future<void> _nudgeDelay(int ms) async {
    _audioDelayMs += ms;
    await (_player.platform as dynamic).setProperty('audio-delay', (_audioDelayMs / 1000).toString());
    _poke();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.mediaPlayPause) {
      _player.playOrPause();
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _player.seek(_player.state.position + const Duration(seconds: 10));
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _player.seek(_player.state.position - const Duration(seconds: 10));
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _player.seek(_player.state.position + const Duration(seconds: 60));
    } else if (k == LogicalKeyboardKey.arrowDown) {
      _player.seek(_player.state.position - const Duration(seconds: 60));
    } else if (k == LogicalKeyboardKey.keyA) {
      _cycle('audio');
    } else if (k == LogicalKeyboardKey.keyS) {
      _cycle('subtitle');
    } else if (k == LogicalKeyboardKey.bracketLeft) {
      _nudgeDelay(-10);
    } else if (k == LogicalKeyboardKey.bracketRight) {
      _nudgeDelay(10);
    } else if (k == LogicalKeyboardKey.keyI) {
      setState(() => _showStats = !_showStats);
      _refreshStats();
    } else if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.keyQ) {
      Navigator.of(context).maybePop();
    } else {
      return KeyEventResult.ignored;
    }
    _poke();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _hideBar?.cancel();
    _statsTimer?.cancel();
    _progressTimer?.cancel();
    final r = widget.report;
    if (r != null && _api != null) {
      unawaited(_api!.reportPlaybackStopped(itemId: r.itemId, positionTicks: durationToTicks(_player.state.position), mediaSourceId: r.mediaSourceId, playSessionId: r.playSessionId).catchError((_) {}));
    }
    _player.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: MouseRegion(
        onHover: (_) => _poke(),
        child: Material(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(color: Colors.black),
              Video(
                controller: _video,
                controls: NoVideoControls,
                fill: Colors.black,
                subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
              ),
              if (_showStats)
                Positioned(
                  left: 24,
                  top: 24,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Ember.groundDeep.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(6)),
                    child: Text(
                      _stats,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 13, color: Ember.text),
                    ),
                  ),
                ),
              AnimatedOpacity(
                opacity: _showBar ? 1 : 0,
                duration: const Duration(milliseconds: 250),
                child: _ControlBar(player: _player, title: widget.title, audioDelayMs: _audioDelayMs),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ControlBar extends StatelessWidget {
  const _ControlBar({required this.player, required this.title, required this.audioDelayMs});

  final Player player;
  final String title;
  final int audioDelayMs;

  String _t(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}' : '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        padding: const EdgeInsets.fromLTRB(48, 60, 48, 28),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Color(0xDD1C1D17)],
          ),
        ),
        child: StreamBuilder<Duration>(
          stream: player.stream.position,
          builder: (context, snap) {
            final pos = snap.data ?? Duration.zero;
            final dur = player.state.duration;
            final frac = dur.inMilliseconds == 0 ? 0.0 : pos.inMilliseconds / dur.inMilliseconds;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title.toUpperCase(), style: Theme.of(context).textTheme.displayMedium),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(value: frac, minHeight: 5, backgroundColor: Ember.line, color: Ember.accent),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('${_t(pos)}  /  ${_t(dur)}', style: Theme.of(context).textTheme.bodyMedium),
                    const Spacer(),
                    StreamBuilder<bool>(
                      stream: player.stream.playing,
                      builder: (_, s) => Text((s.data ?? false) ? 'Playing' : 'Paused', style: const TextStyle(color: Ember.textMuted)),
                    ),
                    const SizedBox(width: 24),
                    Text(
                      'Audio delay $audioDelayMs ms   ·   A audio  S subtitles  [ ] delay  I stats  Esc back',
                      style: const TextStyle(color: Ember.textMuted, fontSize: 13),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
