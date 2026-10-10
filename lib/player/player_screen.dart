import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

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

enum _Panel { none, audio, subtitles }

/// Full-window playback through mpv (media_kit), with an on-screen control bar.
///
/// Mouse: move to show the bar; click the seek bar or any button. Keyboard: space play/pause,
/// left/right 10 s, up/down 60 s, A audio menu, S subtitle menu, [ and ] audio delay, N next
/// episode, F fullscreen, I stats, Esc back (or closes an open menu).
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

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player = Player(
    configuration: const PlayerConfiguration(title: 'Blockbuster', bufferSize: 64 * 1024 * 1024, logLevel: MPVLogLevel.warn),
  );
  late final VideoController _video = VideoController(_player, configuration: const VideoControllerConfiguration(enableHardwareAcceleration: true));
  final _focus = FocusNode();
  final _subs = <StreamSubscription<dynamic>>[];

  late int _audioDelayMs = widget.audioDelayMs;
  bool _preRoll = false;
  bool _showStats = Platform.environment['BLOCKBUSTER_STATS'] == '1';
  bool _showBar = true;
  final bool _pinBar = Platform.environment['BLOCKBUSTER_PIN_BAR'] == '1'; // development aid: never hide the bar
  bool _tracksChosen = false;
  bool _leaving = false;
  _Panel _panel = _Panel.none;
  int _panelIndex = 0;
  double? _dragTo; // seek bar position while dragging, 0..1
  Timer? _hideBar;
  String _stats = '';
  Timer? _statsTimer;
  Timer? _progressTimer;
  JellyfinClient? _api;

  dynamic get _mpv => _player.platform; // NativePlayer: direct mpv properties

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    await _mpv.setProperty('audio-delay', (_audioDelayMs / 1000).toString());
    await _mpv.setProperty('hwdec', 'auto-safe');
    await _mpv.setProperty('video-sync', 'audio');
    await _mpv.setProperty('cache', 'yes');
    await _mpv.setProperty('demuxer-max-bytes', '${256 * 1024 * 1024}');
    await _mpv.setProperty('demuxer-readahead-secs', '60');
    await _mpv.setProperty('sub-font', 'Hanken Grotesk');
    await _mpv.setProperty('sub-font-size', '46');
    await _mpv.setProperty('sub-margin-y', '60');
    if (isYouTubeUrl(widget.url)) {
      // Online trailers: mpv fetches YouTube through yt-dlp (installed on the laptop).
      await _mpv.setProperty('ytdl', 'yes');
      await _mpv.setProperty('ytdl-format', youtubeFormat);
    }
    _subs.add(_player.stream.completed.listen((done) {
      if (done) _onCompleted();
    }));
    _subs.add(_player.stream.tracks.listen((_) => _chooseTracks()));
    _subs.add(_player.stream.playing.listen((_) => mounted ? setState(() {}) : null));
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) => _refreshStats());

    if (widget.preRollUrl != null) {
      setState(() => _preRoll = true);
      await _player.open(Media(widget.preRollUrl!));
    } else {
      await _openFeature();
    }
  }

  Future<void> _openFeature() async {
    if (mounted) setState(() => _preRoll = false);
    _tracksChosen = false;
    await _player.open(Media(widget.url, start: widget.startPosition));
    _poke();
    final r = widget.report;
    if (r != null && mounted) {
      _api = AppScope.of(context).api;
      unawaited(_api!
          .reportPlaybackStart(itemId: r.itemId, mediaSourceId: r.mediaSourceId, playSessionId: r.playSessionId, positionTicks: durationToTicks(widget.startPosition))
          .catchError((_) {}));
      _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) => _reportProgress());
    }
  }

  /// Once the feature's tracks are known: prefer the viewer's audio language, and switch subtitles
  /// on in their language when asked. Runs once per feature.
  Future<void> _chooseTracks() async {
    if (_preRoll || _tracksChosen) return;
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
    } else if (widget.onNext != null) {
      await _next();
    } else {
      _leave();
    }
  }

  Future<void> _next() async {
    if (widget.onNext == null || _leaving) return;
    _leaving = true;
    await widget.onNext!();
  }

  void _leave() {
    if (_leaving || !mounted) return;
    _leaving = true;
    Navigator.of(context).maybePop();
  }

  void _reportProgress() {
    final r = widget.report;
    if (r == null || _api == null) return;
    unawaited(_api!
        .reportPlaybackProgress(
            itemId: r.itemId, positionTicks: durationToTicks(_player.state.position), isPaused: !_player.state.playing, mediaSourceId: r.mediaSourceId, playSessionId: r.playSessionId)
        .catchError((_) {}));
  }

  Future<void> _refreshStats() async {
    if (!_showStats) return;
    Future<String> p(String name) async => (await _mpv.getProperty(name)).toString();
    final s = 'video ${await p('video-codec')} ${await p('video-params/w')}x${await p('video-params/h')} '
        '${await p('container-fps')} fps  hwdec ${await p('hwdec-current')}\n'
        'dropped ${await p('frame-drop-count')}  decoder dropped ${await p('decoder-frame-drop-count')}  '
        'a/v ${await p('avsync')} s  cache ${await p('demuxer-cache-duration')} s\n'
        'audio ${await p('audio-codec-name')} ${await p('audio-params/channel-count')}ch  delay $_audioDelayMs ms';
    if (mounted) setState(() => _stats = s);
  }

  void _poke() {
    if (!mounted) return;
    setState(() => _showBar = true);
    _hideBar?.cancel();
    _hideBar = Timer(const Duration(seconds: 3), () {
      if (mounted && _panel == _Panel.none && _dragTo == null && !_pinBar) setState(() => _showBar = false);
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

  String get _audioLabel {
    final t = _player.state.track.audio;
    final match = _audioTracks.where((a) => a.id == t.id).firstOrNull ?? _audioTracks.firstOrNull;
    return match == null ? 'Audio' : _trackName(match.id, match.title, match.language);
  }

  String get _subtitleLabel {
    final t = _player.state.track.subtitle;
    if (t.id == 'no' || t.id == 'auto') return 'Off';
    return _trackName(t.id, t.title, t.language);
  }

  void _openPanel(_Panel p) {
    final current = p == _Panel.audio
        ? _audioTracks.indexWhere((t) => t.id == _player.state.track.audio.id)
        : _subtitleTracks.indexWhere((t) => t.id == _player.state.track.subtitle.id);
    setState(() {
      _panel = _panel == p ? _Panel.none : p;
      _panelIndex = current < 0 ? 0 : current;
      _showBar = true;
    });
  }

  Future<void> _pick(int i) async {
    if (_panel == _Panel.audio) {
      await _player.setAudioTrack(_audioTracks[i]);
    } else if (_panel == _Panel.subtitles) {
      await _player.setSubtitleTrack(_subtitleTracks[i]);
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

  Future<void> _toggleFullscreen() async => windowManager.setFullScreen(!await windowManager.isFullScreen());

  void _seekBy(Duration d) => _player.seek(_player.state.position + d);

  // ---- keys ----------------------------------------------------------------------------------

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (_preRoll) {
      if (k == LogicalKeyboardKey.escape) {
        _leave();
      } else {
        _openFeature(); // any other key skips the bumper
      }
      return KeyEventResult.handled;
    }
    if (_panel != _Panel.none) {
      final count = _panel == _Panel.audio ? _audioTracks.length : _subtitleTracks.length;
      if (k == LogicalKeyboardKey.arrowDown) {
        setState(() => _panelIndex = (_panelIndex + 1) % count);
      } else if (k == LogicalKeyboardKey.arrowUp) {
        setState(() => _panelIndex = (_panelIndex - 1 + count) % count);
      } else if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.space) {
        _pick(_panelIndex);
      } else if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.keyA || k == LogicalKeyboardKey.keyS) {
        setState(() => _panel = _Panel.none);
        _poke();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.mediaPlayPause) {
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
      _refreshStats();
    } else if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.keyQ) {
      _leave();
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
    for (final s in _subs) {
      s.cancel();
    }
    final r = widget.report;
    if (r != null && _api != null) {
      unawaited(_api!
          .reportPlaybackStopped(itemId: r.itemId, positionTicks: durationToTicks(_player.state.position), mediaSourceId: r.mediaSourceId, playSessionId: r.playSessionId)
          .catchError((_) {}));
    }
    _player.dispose();
    _focus.dispose();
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
                  } else {
                    _player.playOrPause();
                  }
                  _poke();
                },
                onDoubleTap: _toggleFullscreen,
                child: Video(controller: _video, controls: NoVideoControls, fill: Colors.black, subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false)),
              ),
              if (_showStats)
                Positioned(
                  left: 24,
                  top: 24,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: Ember.groundDeep.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(6)),
                      child: Text(_stats, style: const TextStyle(fontFamily: 'monospace', fontSize: 13, color: Ember.text)),
                    ),
                  ),
                ),
              if (_preRoll)
                const Positioned(
                  right: 32,
                  bottom: 28,
                  child: IgnorePointer(child: Text('Press any key to skip', style: TextStyle(color: Colors.white54, fontSize: 14))),
                )
              else ...[
                IgnorePointer(
                  ignoring: !_showBar,
                  child: AnimatedOpacity(opacity: _showBar ? 1 : 0, duration: const Duration(milliseconds: 250), child: _controlBar(context)),
                ),
                if (_panel != _Panel.none) _trackPanel(context),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _clock(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}' : '$m:${s.toString().padLeft(2, '0')}';
  }

  Widget _controlBar(BuildContext context) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        padding: const EdgeInsets.fromLTRB(40, 70, 40, 22),
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xE61C1D17)]),
        ),
        child: StreamBuilder<Duration>(
          stream: _player.stream.position,
          builder: (context, snap) {
            final pos = snap.data ?? _player.state.position;
            final dur = _player.state.duration;
            final frac = _dragTo ?? (dur.inMilliseconds == 0 ? 0.0 : (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0));
            final shown = _dragTo == null ? pos : dur * _dragTo!;
            final buffered = dur.inMilliseconds == 0 ? 0.0 : (_player.state.buffer.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
            return LayoutBuilder(builder: (context, box) {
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
                      Text('${_clock(shown)}  /  ${_clock(dur)}', style: const TextStyle(fontFamily: Ember.textFont, fontSize: 15, color: Ember.text)),
                      const Spacer(),
                      _Ctl(icon: Icons.graphic_eq_rounded, label: narrow ? null : _audioLabel, tip: 'Audio track (A)', active: _panel == _Panel.audio, onTap: () => _openPanel(_Panel.audio)),
                      _Ctl(
                          icon: Icons.subtitles_rounded,
                          label: narrow ? null : _subtitleLabel,
                          tip: 'Subtitles (S)',
                          active: _panel == _Panel.subtitles,
                          onTap: () => _openPanel(_Panel.subtitles)),
                      if (!narrow) ...[
                        _Ctl(icon: Icons.remove_rounded, tip: 'Audio earlier ([)', onTap: () => _nudgeDelay(-10)),
                        Text('${_audioDelayMs > 0 ? '+' : ''}$_audioDelayMs ms', style: const TextStyle(fontFamily: Ember.textFont, fontSize: 14, color: Ember.textMuted)),
                        _Ctl(icon: Icons.add_rounded, tip: 'Audio later (])', onTap: () => _nudgeDelay(10)),
                      ],
                      if (widget.onNext != null) _Ctl(icon: Icons.skip_next_rounded, label: narrow ? null : (widget.nextLabel ?? 'Next'), tip: 'Next episode (N)', onTap: _next),
                      _Ctl(icon: Icons.fullscreen_rounded, tip: 'Fullscreen (F)', onTap: _toggleFullscreen),
                    ],
                  ),
                ],
              );
            });
          },
        ),
      ),
    );
  }

  Widget _trackPanel(BuildContext context) {
    final isAudio = _panel == _Panel.audio;
    final names = isAudio
        ? [for (final t in _audioTracks) _trackName(t.id, t.title, t.language)]
        : [for (final t in _subtitleTracks) _trackName(t.id, t.title, t.language)];
    final currentId = isAudio ? _player.state.track.audio.id : _player.state.track.subtitle.id;
    final ids = isAudio ? [for (final t in _audioTracks) t.id] : [for (final t in _subtitleTracks) t.id];
    return Positioned(
      right: 40,
      bottom: 150,
      child: Container(
        width: 380,
        constraints: const BoxConstraints(maxHeight: 420),
        decoration: BoxDecoration(color: const Color(0xF21C1D17), borderRadius: BorderRadius.circular(10), border: Border.all(color: Ember.line)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
              child: Text(isAudio ? 'AUDIO' : 'SUBTITLES', style: const TextStyle(fontFamily: Ember.titleFont, fontSize: 24, color: Ember.accent, letterSpacing: 1)),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: names.length,
                itemBuilder: (context, i) {
                  final highlighted = i == _panelIndex;
                  final current = ids[i] == currentId || (!isAudio && ids[i] == 'no' && currentId == 'auto');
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
                              child: Text(names[i],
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
