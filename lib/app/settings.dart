import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;

import '../api/api.dart';
import '../theme/palette.dart';

/// The user's preferences, kept in `~/.config/admit-one/settings.json`. Listen to it to follow
/// changes; setting a value saves the file at once (it is a few hundred bytes). A missing or
/// damaged file, or a value of the wrong type, just means the default.
///
/// Some of them belong to the account rather than to this computer, and are also kept on the
/// server so the TV and Jellyfin's own apps follow the same choice: audio language, subtitles on
/// or off, subtitle language and playing the next episode by itself (in Jellyfin's user settings),
/// and the theme (in a display-preferences record of Admit One's own, [themeRecord]) ([serverKeys]).
/// `SettingsSync` carries them to and from the server; the copy in the file is what applies when
/// the server cannot be reached. Everything else stays on this computer.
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

  /// The settings that are also kept on the server, by their names in the settings file.
  static const Set<String> serverKeys = {'preferredAudioLanguage', 'subtitlesOn', 'preferredSubtitleLanguage', 'autoPlayNextEpisode', 'theme'};

  /// The server-kept settings that live in Jellyfin's user settings ([applyServer]); the rest of
  /// [serverKeys] ('theme') lives in the display-preferences record [themeRecord] ([applyServerTheme]).
  static const Set<String> userConfigKeys = {'preferredAudioLanguage', 'subtitlesOn', 'preferredSubtitleLanguage', 'autoPlayNextEpisode'};

  /// The Jellyfin display-preferences record (id and client) that holds the theme, shared with
  /// the TV app: CustomPrefs "theme" (a preset's id, or "custom"), "themeMain" and "themeAccent"
  /// ("#RRGGBB").
  static const String themeRecord = 'admitone';

  /// The id of the custom theme (main and accent chosen one by one).
  static const String customTheme = 'custom';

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
  bool _pictureInPicture = true;
  bool _hideWatchedInRows = false;
  bool _showExplore = true;
  bool _streamTrailersOnline = true;
  int? _maxStreamingBitrate;
  SegmentSkip _skipIntros = SegmentSkip.ask;
  SegmentSkip _skipCredits = SegmentSkip.ask;
  bool _autoPlayNextEpisode = true;
  String _themeId = themePresets.first.id;
  Color _themeMain = themePresets.first.main;
  Color _themeAccent = themePresets.first.accent;

  /// Server-kept settings changed here that the server has not been told yet.
  final Set<String> _unsent = {};

  /// What the server's subtitle setting was when it was not "always": turning subtitles off here
  /// puts that back, rather than flattening a choice made in another app.
  String _subtitleModeWhenOff = 'Default';

  /// How much later (positive) or earlier (negative) the sound plays than the picture, in ms.
  int get audioDelayMs => _audioDelayMs;
  set audioDelayMs(int v) => _set(() => _audioDelayMs, (x) => _audioDelayMs = x, v.clamp(audioDelayMinMs, audioDelayMaxMs));

  /// Three-letter language code (as Jellyfin reports them: eng, spa, jpn) of the audio track to pick.
  String get preferredAudioLanguage => _preferredAudioLanguage;
  set preferredAudioLanguage(String v) => _set(() => _preferredAudioLanguage, (x) => _preferredAudioLanguage = x, v.trim().toLowerCase(), server: 'preferredAudioLanguage');

  /// Whether subtitles show by default.
  bool get subtitlesOn => _subtitlesOn;
  set subtitlesOn(bool v) => _set(() => _subtitlesOn, (x) => _subtitlesOn = x, v, server: 'subtitlesOn');

  /// Three-letter language code of the subtitle track to pick when subtitles are on.
  String get preferredSubtitleLanguage => _preferredSubtitleLanguage;
  set preferredSubtitleLanguage(String v) => _set(() => _preferredSubtitleLanguage, (x) => _preferredSubtitleLanguage = x, v.trim().toLowerCase(), server: 'preferredSubtitleLanguage');

  /// Whether the window opens fullscreen.
  bool get startFullscreen => _startFullscreen;
  set startFullscreen(bool v) => _set(() => _startFullscreen, (x) => _startFullscreen = x, v);

  /// Whether a theatre bumper from the Intros library plays before a film started from the beginning.
  bool get playBumper => _playBumper;
  set playBumper(bool v) => _set(() => _playBumper, (x) => _playBumper = x, v);

  /// On a phone: whether leaving the app while a film plays keeps it going in a small window
  /// (picture in picture) rather than pausing it.
  bool get pictureInPicture => _pictureInPicture;
  set pictureInPicture(bool v) => _set(() => _pictureInPicture, (x) => _pictureInPicture = x, v);

  /// Whether the home page's genre rows and My List leave out what has been watched (Continue
  /// watching and Next up are about unfinished things anyway, and are never filtered).
  bool get hideWatchedInRows => _hideWatchedInRows;
  set hideWatchedInRows(bool v) => _set(() => _hideWatchedInRows, (x) => _hideWatchedInRows = x, v);

  /// Whether the Explore tab (Seerr / Jellyseerr discovery and requests) appears in the top bar.
  bool get showExplore => _showExplore;
  set showExplore(bool v) => _set(() => _showExplore, (x) => _showExplore = x, v);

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

  /// Whether the next episode starts by itself when one ends.
  bool get autoPlayNextEpisode => _autoPlayNextEpisode;
  set autoPlayNextEpisode(bool v) => _set(() => _autoPlayNextEpisode, (x) => _autoPlayNextEpisode = x, v, server: 'autoPlayNextEpisode');

  /// The theme chosen: a preset's id ([themePresets]) or [customTheme].
  String get themeId => _themeId;

  /// The two colours the theme is made from (a preset's own, or those chosen for the custom theme).
  Color get themeMain => _themeMain;
  Color get themeAccent => _themeAccent;

  /// Every colour of the theme in force.
  Palette get palette {
    final preset = themePresets.where((p) => p.id == _themeId).firstOrNull;
    return preset?.palette ?? Palette.from(_themeMain, _themeAccent);
  }

  /// Chooses a built-in theme.
  void choosePreset(ThemePreset preset) => _setTheme(preset.id, preset.main, preset.accent);

  /// Chooses a custom theme; either colour left out stays as it is now.
  void chooseCustom({Color? main, Color? accent}) => _setTheme(customTheme, main ?? _themeMain, accent ?? _themeAccent);

  void _setTheme(String id, Color main, Color accent) {
    if (id == _themeId && main == _themeMain && accent == _themeAccent) return;
    _themeId = id;
    _themeMain = main;
    _themeAccent = accent;
    _unsent.add('theme');
    _save();
    notifyListeners();
  }

  /// Puts every setting back to its default (the server-kept ones on the server too).
  void reset() {
    final before = _serverValues();
    final modeWhenOff = _subtitleModeWhenOff;
    _read(const {});
    _subtitleModeWhenOff = modeWhenOff;
    final after = _serverValues();
    _unsent.addAll(serverKeys.where((k) => before[k] != after[k]));
    _save();
    notifyListeners();
  }

  // -----------------------------------------------------------------------------------------------
  // the settings kept on the server (Jellyfin's per-user configuration)

  Map<String, Object> _serverValues() => {
    'preferredAudioLanguage': _preferredAudioLanguage,
    'subtitlesOn': _subtitlesOn,
    'preferredSubtitleLanguage': _preferredSubtitleLanguage,
    'autoPlayNextEpisode': _autoPlayNextEpisode,
    'theme': themePrefs.values.join(' '),
  };

  /// The theme as the server keeps it ([themeRecord]'s CustomPrefs).
  Map<String, String> get themePrefs => {'theme': _themeId, 'themeMain': colorToHex(_themeMain), 'themeAccent': colorToHex(_themeAccent)};

  /// Takes the theme from the server's record ([prefs] is its CustomPrefs) unless a theme chosen
  /// here is still waiting to be sent. A record without a theme, or with one this version does not
  /// know, changes nothing.
  void applyServerTheme(Object? prefs) {
    if (_unsent.contains('theme') || prefs is! Map) return;
    final id = prefs['theme'];
    final main = colorFromHex(prefs['themeMain']), accent = colorFromHex(prefs['themeAccent']);
    final preset = themePresets.where((p) => p.id == id).firstOrNull;
    if (preset != null) {
      if (preset.id == _themeId) return;
      _themeId = preset.id;
      _themeMain = preset.main;
      _themeAccent = preset.accent;
    } else if (id == customTheme && main != null && accent != null) {
      if (_themeId == customTheme && main == _themeMain && accent == _themeAccent) return;
      _themeId = customTheme;
      _themeMain = main;
      _themeAccent = accent;
    } else {
      return;
    }
    _save();
    notifyListeners();
  }

  /// The server-kept settings changed here and not yet sent, with their values now.
  Map<String, Object> get unsent => {
    for (final e in _serverValues().entries)
      if (_unsent.contains(e.key)) e.key: e.value,
  };

  /// Takes the server's copy ([config] is Jellyfin's UserConfiguration) for every server-kept
  /// setting except those still waiting to be sent, which win: they are the newer choice.
  void applyServer(Map<String, dynamic> config) {
    final before = '${_serverValues()} $_subtitleModeWhenOff';
    final audio = config['AudioLanguagePreference'], subs = config['SubtitleLanguagePreference'];
    final mode = config['SubtitleMode'], auto = config['EnableNextEpisodeAutoPlay'];
    // an empty language on the server means "no preference": the choice made here stays
    if (!_unsent.contains('preferredAudioLanguage') && audio is String && audio.trim().isNotEmpty) _preferredAudioLanguage = audio.trim().toLowerCase();
    if (!_unsent.contains('preferredSubtitleLanguage') && subs is String && subs.trim().isNotEmpty) _preferredSubtitleLanguage = subs.trim().toLowerCase();
    if (mode is String && mode.isNotEmpty) {
      if (mode != 'Always') _subtitleModeWhenOff = mode;
      if (!_unsent.contains('subtitlesOn')) _subtitlesOn = mode == 'Always';
    }
    if (!_unsent.contains('autoPlayNextEpisode') && auto is bool) _autoPlayNextEpisode = auto;
    if ('${_serverValues()} $_subtitleModeWhenOff' == before) return;
    _save();
    notifyListeners();
  }

  /// [config] with the [changed] settings (a snapshot of [unsent]) written over it, ready to send
  /// back. Everything else in it is left exactly as the server gave it.
  static Map<String, dynamic> mergeIntoServer(Map<String, dynamic> config, Map<String, Object> changed, {String subtitleModeWhenOff = 'Default'}) {
    final out = Map<String, dynamic>.of(config);
    if (changed['preferredAudioLanguage'] case final String v) {
      out['AudioLanguagePreference'] = v;
      out['PlayDefaultAudioTrack'] = false; // or Jellyfin's apps ignore the language and play the file's default track
    }
    if (changed['preferredSubtitleLanguage'] case final String v) out['SubtitleLanguagePreference'] = v;
    if (changed['subtitlesOn'] case final bool v) out['SubtitleMode'] = v ? 'Always' : subtitleModeWhenOff;
    if (changed['autoPlayNextEpisode'] case final bool v) out['EnableNextEpisodeAutoPlay'] = v;
    return out;
  }

  /// The subtitle setting the server gets when subtitles are turned off here.
  String get subtitleModeWhenOff => _subtitleModeWhenOff;

  /// The server now has [sent] (a snapshot of [unsent]); a setting changed again since stays waiting.
  void markSent(Map<String, Object> sent) {
    final now = _serverValues();
    final before = _unsent.length;
    _unsent.removeWhere((k) => sent.containsKey(k) && sent[k] == now[k]);
    if (_unsent.length != before) _save();
  }

  /// Forgets changes not yet sent: they were made for an account that has now signed out.
  void forgetUnsent() {
    if (_unsent.isEmpty) return;
    _unsent.clear();
    _save();
  }

  Map<String, dynamic> toJson() => {
    'audioDelayMs': _audioDelayMs,
    'preferredAudioLanguage': _preferredAudioLanguage,
    'subtitlesOn': _subtitlesOn,
    'preferredSubtitleLanguage': _preferredSubtitleLanguage,
    'startFullscreen': _startFullscreen,
    'playBumper': _playBumper,
    'pictureInPicture': _pictureInPicture,
    'hideWatchedInRows': _hideWatchedInRows,
    'showExplore': _showExplore,
    'streamTrailersOnline': _streamTrailersOnline,
    'maxStreamingBitrate': _maxStreamingBitrate,
    'skipIntros': _skipIntros.name,
    'skipCredits': _skipCredits.name,
    'autoPlayNextEpisode': _autoPlayNextEpisode,
    'subtitleModeWhenOff': _subtitleModeWhenOff,
    ...themePrefs,
    if (_unsent.isNotEmpty) 'unsent': _unsent.toList()..sort(),
  };

  void _read(Map<String, dynamic> j) {
    T pick<T>(String key, T fallback) => j[key] is T ? j[key] as T : fallback;
    _audioDelayMs = pick<int>('audioDelayMs', 0).clamp(audioDelayMinMs, audioDelayMaxMs);
    _preferredAudioLanguage = pick<String>('preferredAudioLanguage', 'eng');
    _subtitlesOn = pick<bool>('subtitlesOn', false);
    _preferredSubtitleLanguage = pick<String>('preferredSubtitleLanguage', 'eng');
    _startFullscreen = pick<bool>('startFullscreen', false);
    _playBumper = pick<bool>('playBumper', true);
    _pictureInPicture = pick<bool>('pictureInPicture', true);
    _hideWatchedInRows = pick<bool>('hideWatchedInRows', false);
    _showExplore = pick<bool>('showExplore', true);
    _streamTrailersOnline = pick<bool>('streamTrailersOnline', true);
    final rate = j['maxStreamingBitrate'];
    // always one of the choices: a value saved by an older version snaps to the nearest
    _maxStreamingBitrate = qualityChoices[_qualityIndexFor(rate is int ? rate : null)].$2;
    _skipIntros = SegmentSkip.values.where((v) => v.name == j['skipIntros']).firstOrNull ?? SegmentSkip.ask;
    _skipCredits = SegmentSkip.values.where((v) => v.name == j['skipCredits']).firstOrNull ?? SegmentSkip.ask;
    _autoPlayNextEpisode = pick<bool>('autoPlayNextEpisode', true);
    _subtitleModeWhenOff = const {'Default', 'OnlyForced', 'None', 'Smart'}.contains(j['subtitleModeWhenOff']) ? j['subtitleModeWhenOff'] as String : 'Default';
    final preset = themePresets.where((p) => p.id == j['theme']).firstOrNull;
    final main = colorFromHex(j['themeMain']), accent = colorFromHex(j['themeAccent']);
    if (j['theme'] == customTheme && main != null && accent != null) {
      _themeId = customTheme;
      _themeMain = main;
      _themeAccent = accent;
    } else {
      final p = preset ?? themePresets.first;
      _themeId = p.id;
      _themeMain = p.main;
      _themeAccent = p.accent;
    }
    final unsent = j['unsent'];
    _unsent
      ..clear()
      ..addAll(unsent is List ? unsent.whereType<String>().where(serverKeys.contains) : const []);
  }

  /// [server] names a setting that is also kept on the server, so the change is noted for sending.
  void _set<T>(T Function() current, void Function(T) assign, T value, {String? server}) {
    if (current() == value) return;
    assign(value);
    if (server != null) _unsent.add(server);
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
