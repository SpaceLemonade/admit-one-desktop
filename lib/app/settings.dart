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

  /// Streaming qualities to choose from: a label and the most bits per second the server may
  /// send. "Original" (null) plays files exactly as they are, which is right at home; the others
  /// have the server convert anything larger, for slower connections away from home.
  static const List<(String, int?)> qualityChoices = [
    ('Original', null),
    ('1080p · 20 Mbps', 20000000),
    ('1080p · 10 Mbps', 10000000),
    ('720p · 6 Mbps', 6000000),
    ('720p · 4 Mbps', 4000000),
    ('480p · 2 Mbps', 2000000),
    ('360p · 1 Mbps', 1000000),
  ];

  /// The label of the choice in force (the nearest one at or under the limit, for a value that
  /// is not one of the choices).
  String get qualityLabel => qualityChoices[qualityIndex].$1;

  /// Position of the choice in force within [qualityChoices].
  int get qualityIndex {
    final limit = _maxStreamingBitrate;
    if (limit == null) return 0;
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
  int? get maxStreamingBitrate => _maxStreamingBitrate;
  set maxStreamingBitrate(int? v) => _set(() => _maxStreamingBitrate, (x) => _maxStreamingBitrate = x, v == null || v <= 0 ? null : v);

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
    _maxStreamingBitrate = rate is int && rate > 0 ? rate : null;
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
