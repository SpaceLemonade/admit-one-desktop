import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api/api.dart';

/// The user's preferences, kept in `~/.config/admit-one/settings.json`. Listen to it to follow
/// changes; setting a value saves the file at once (it is a few hundred bytes). A missing or
/// damaged file, or a value of the wrong type, just means the default.
class Settings extends ChangeNotifier {
  /// Settings that live only in memory (tests, or when no file can be used).
  Settings() : _file = null;

  Settings._(this._file);

  /// Reads the saved settings from [directory] (default: beside the session file).
  static Settings load({Directory? directory}) {
    final file = File('${(directory ?? SessionStore.defaultDirectory()).path}/settings.json');
    final s = Settings._(file);
    try {
      if (file.existsSync()) {
        final j = jsonDecode(file.readAsStringSync());
        if (j is Map<String, dynamic>) s._read(j);
      }
    } on Object {
      // unreadable: start from the defaults; the next change writes a good file
    }
    return s;
  }

  /// Streaming qualities to choose from, named by picture size: a label and the most bits per
  /// second the server may send for it. "Original" (null) plays files exactly as they are, which
  /// is right at home; the others have the server convert anything larger or heavier, for slower
  /// connections away from home. [qualityHeights] gives each one's picture height.
  static const List<(String, int?)> qualityChoices = [
    ('Original', null),
    ('1080p', 10000000),
    ('720p', 4000000),
    ('480p', 2000000),
    ('360p', 1000000),
  ];

  /// Picture height in pixels for each entry of [qualityChoices] (null for Original).
  static const List<int?> qualityHeights = [null, 1080, 720, 480, 360];

  /// The label of the choice in force.
  String get qualityLabel => qualityChoices[qualityIndex].$1;

  /// Position of the choice in force within [qualityChoices].
  int get qualityIndex => _qualityIndexFor(_maxStreamingBitrate);

  /// The tallest picture the chosen quality allows, or null for Original. Pass it to
  /// `playbackInfo(maxHeight:)` beside the bitrate, so "720p" really is 720p.
  int? get maxVideoHeight => qualityHeights[qualityIndex];

  /// A bitrate that is not one of the choices counts as the nearest choice at or under it.
  static int _qualityIndexFor(int? limit) {
    if (limit == null || limit <= 0) return 0;
    for (var i = 1; i < qualityChoices.length; i++) {
      if (qualityChoices[i].$2! <= limit) return i;
    }
    return qualityChoices.length - 1;
  }

  static const int audioDelayStepMs = 10;
  static const int audioDelayMinMs = -1000;
  static const int audioDelayMaxMs = 1000;

  final File? _file;

  int _audioDelayMs = 0;
  String _preferredAudioLanguage = 'eng';
  bool _subtitlesOn = false;
  String _preferredSubtitleLanguage = 'eng';
  bool _startFullscreen = false;
  bool _playBumper = true;
  bool _streamTrailersOnline = true;
  int? _maxStreamingBitrate;
  SegmentSkip _skipIntros = SegmentSkip.ask;
  SegmentSkip _skipCredits = SegmentSkip.ask;

  /// How much later (positive) or earlier (negative) the sound plays than the picture, in ms.
  int get audioDelayMs => _audioDelayMs;
  set audioDelayMs(int v) => _set(() => _audioDelayMs, (x) => _audioDelayMs = x, v.clamp(audioDelayMinMs, audioDelayMaxMs));

  /// Three-letter language code (as Jellyfin reports them: eng, spa, jpn) of the audio track to pick.
  String get preferredAudioLanguage => _preferredAudioLanguage;
  set preferredAudioLanguage(String v) => _set(() => _preferredAudioLanguage, (x) => _preferredAudioLanguage = x, v.trim().toLowerCase());

  /// Whether subtitles show by default.
  bool get subtitlesOn => _subtitlesOn;
  set subtitlesOn(bool v) => _set(() => _subtitlesOn, (x) => _subtitlesOn = x, v);

  /// Three-letter language code of the subtitle track to pick when subtitles are on.
  String get preferredSubtitleLanguage => _preferredSubtitleLanguage;
  set preferredSubtitleLanguage(String v) => _set(() => _preferredSubtitleLanguage, (x) => _preferredSubtitleLanguage = x, v.trim().toLowerCase());

  /// Whether the window opens fullscreen.
  bool get startFullscreen => _startFullscreen;
  set startFullscreen(bool v) => _set(() => _startFullscreen, (x) => _startFullscreen = x, v);

  /// Whether a theatre bumper from the Intros library plays before a film started from the beginning.
  bool get playBumper => _playBumper;
  set playBumper(bool v) => _set(() => _playBumper, (x) => _playBumper = x, v);

  /// Whether trailers are streamed from the internet when that is possible (it needs yt-dlp);
  /// when off, or when it is not possible, only trailer files on the server are used.
  bool get streamTrailersOnline => _streamTrailersOnline;
  set streamTrailersOnline(bool v) => _set(() => _streamTrailersOnline, (x) => _streamTrailersOnline = x, v);

  /// The most bits per second the server may send, or null for the original file ("Original").
  /// Always the bitrate of one of [qualityChoices]: any other value becomes the nearest choice.
  int? get maxStreamingBitrate => _maxStreamingBitrate;
  set maxStreamingBitrate(int? v) => _set(() => _maxStreamingBitrate, (x) => _maxStreamingBitrate = x, qualityChoices[_qualityIndexFor(v)].$2);

  /// What to do when playback reaches an intro the server has marked.
  SegmentSkip get skipIntros => _skipIntros;
  set skipIntros(SegmentSkip v) => _set(() => _skipIntros, (x) => _skipIntros = x, v);

  /// What to do when playback reaches the end credits the server has marked.
  SegmentSkip get skipCredits => _skipCredits;
  set skipCredits(SegmentSkip v) => _set(() => _skipCredits, (x) => _skipCredits = x, v);

  /// Puts every setting back to its default.
  void reset() {
    _read(const {});
    _save();
    notifyListeners();
  }

  Map<String, dynamic> toJson() => {
    'audioDelayMs': _audioDelayMs,
    'preferredAudioLanguage': _preferredAudioLanguage,
    'subtitlesOn': _subtitlesOn,
    'preferredSubtitleLanguage': _preferredSubtitleLanguage,
    'startFullscreen': _startFullscreen,
    'playBumper': _playBumper,
    'streamTrailersOnline': _streamTrailersOnline,
    'maxStreamingBitrate': _maxStreamingBitrate,
    'skipIntros': _skipIntros.name,
    'skipCredits': _skipCredits.name,
  };

  void _read(Map<String, dynamic> j) {
    T pick<T>(String key, T fallback) => j[key] is T ? j[key] as T : fallback;
    _audioDelayMs = pick<int>('audioDelayMs', 0).clamp(audioDelayMinMs, audioDelayMaxMs);
    _preferredAudioLanguage = pick<String>('preferredAudioLanguage', 'eng');
    _subtitlesOn = pick<bool>('subtitlesOn', false);
    _preferredSubtitleLanguage = pick<String>('preferredSubtitleLanguage', 'eng');
    _startFullscreen = pick<bool>('startFullscreen', false);
    _playBumper = pick<bool>('playBumper', true);
    _streamTrailersOnline = pick<bool>('streamTrailersOnline', true);
    final rate = j['maxStreamingBitrate'];
    // always one of the choices: a value saved by an older version snaps to the nearest
    _maxStreamingBitrate = qualityChoices[_qualityIndexFor(rate is int ? rate : null)].$2;
    _skipIntros = SegmentSkip.values.where((v) => v.name == j['skipIntros']).firstOrNull ?? SegmentSkip.ask;
    _skipCredits = SegmentSkip.values.where((v) => v.name == j['skipCredits']).firstOrNull ?? SegmentSkip.ask;
  }

  void _set<T>(T Function() current, void Function(T) assign, T value) {
    if (current() == value) return;
    assign(value);
    _save();
    notifyListeners();
  }

  /// Written to a temporary file and renamed, so a crash mid-write cannot leave half a file.
  void _save() {
    final file = _file;
    if (file == null) return;
    try {
      file.parent.createSync(recursive: true);
      final tmp = File('${file.path}.tmp')..writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(toJson())}\n', flush: true);
      tmp.renameSync(file.path);
    } on Object catch (e) {
      debugPrint('Settings not saved: $e'); // the value still applies for this run
    }
  }
}

/// How the player treats a marked intro or credits: do nothing, offer a Skip button, or jump
/// past it by itself.
enum SegmentSkip { off, ask, auto }
