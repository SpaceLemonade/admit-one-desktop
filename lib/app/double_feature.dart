import 'dart:convert';
import 'dart:io';

import '../api/api.dart';

/// Carrying a double feature on (docs/admit-one-rules.md, Double feature): an evening is saved on
/// this computer, per server and user, at every stage, so leaving it (Esc, or the app being closed)
/// doesn't lose it: Roulette then offers to carry it on. It is forgotten when the second film is
/// done, when Spin again or End the evening is chosen, when a new evening starts, when the account
/// changes, or once it is more than [eveningExpiry] old.
enum EveningStage { firstFilm, lobby, intermission, secondFilm }

const eveningExpiry = Duration(hours: 12);

/// A share of a film that counts as watched through when there are no marked credits.
const _doneShare = 0.9;

/// A film counted as finished from the clock alone must have had most of its length to play.
const _elapsedShare = 0.85;

/// The server's "minimum resume percentage": below it no position is kept.
const _resumeShare = 0.05;

class SavedEvening {
  const SavedEvening({required this.stage, required this.firstId, required this.secondId, required this.reason, required this.stageStartedAt, required this.savedAt});

  final EveningStage stage;
  final String firstId, secondId, reason;

  /// When the current stage began: a film can only be finished once most of its length has passed.
  final DateTime stageStartedAt;
  final DateTime savedAt;

  SavedEvening at(EveningStage stage, {Duration watched = Duration.zero, DateTime? now}) {
    final t = now ?? DateTime.now();
    return SavedEvening(stage: stage, firstId: firstId, secondId: secondId, reason: reason, stageStartedAt: t.subtract(watched), savedAt: t);
  }

  Map<String, Object?> toJson() => {
        'stage': stage.name,
        'first': firstId,
        'second': secondId,
        'reason': reason,
        'stageStartedAt': stageStartedAt.millisecondsSinceEpoch,
        'savedAt': savedAt.millisecondsSinceEpoch,
      };

  static SavedEvening? fromJson(Object? j) {
    if (j is! Map<String, dynamic>) return null;
    final stage = EveningStage.values.where((s) => s.name == j['stage']).firstOrNull;
    final first = j['first'], second = j['second'], started = j['stageStartedAt'], saved = j['savedAt'];
    if (stage == null || first is! String || second is! String || started is! int || saved is! int) return null;
    return SavedEvening(
      stage: stage,
      firstId: first,
      secondId: second,
      reason: j['reason'] is String ? j['reason'] as String : '',
      stageStartedAt: DateTime.fromMillisecondsSinceEpoch(started),
      savedAt: DateTime.fromMillisecondsSinceEpoch(saved),
    );
  }
}

/// Whether a film counts as watched through when its player was left: inside its marked end
/// credits ([outroStart]), at 90 % or more, or (with no position kept) played once most of its
/// length has passed since the stage began.
bool filmDone({required Duration position, required Duration? runtime, required bool played, required Duration? outroStart, required DateTime stageStartedAt, required DateTime now}) {
  // a film with marked credits is done once they begin, not at 90 %; without them, at 90 %
  if (outroStart != null) {
    if (position > Duration.zero && position >= outroStart) return true;
  } else if (runtime != null && runtime > Duration.zero && position >= runtime * _doneShare) {
    return true;
  }
  if (position == Duration.zero && played) {
    if (runtime == null) return true;
    return now.difference(stageStartedAt) >= runtime * _elapsedShare;
  }
  return false;
}

/// Whether the server keeps a position for a film left at [position] (at or above its resume threshold).
bool resumable(Duration position, Duration? runtime) => runtime != null && position >= runtime * _resumeShare;

/// Where a film carried on starts, and what the card says: where the app saw it stopped, when it
/// did (the server drops the position of anything past 90 %, even a film not yet at its credits),
/// else the server's position; zero (the start) when under the resume threshold.
Duration resumeAt({required Duration? noted, required Duration server, required Duration? runtime}) {
  final position = noted ?? server;
  return resumable(position, runtime) ? position : Duration.zero;
}

/// The line on the carry-on card. [position] zero means the server kept no position.
String stoppedLine(EveningStage stage, String? film, Duration position) => switch (stage) {
      EveningStage.lobby || EveningStage.intermission => 'Stopped at the intermission',
      _ => position > Duration.zero ? 'Stopped during ${film ?? ''} at ${clock(position)}' : 'Stopped near the start of ${film ?? ''}',
    };

/// "42:10", or "1:05:30" from an hour on.
String clock(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// Where films were stopped in this app, as the player reported it: the server forgets the
/// position of a finished film, so it is kept here (until the app closes).
class FilmStops {
  static final _stops = <String, (Duration, DateTime)>{};

  static void note(String itemId, Duration position, {DateTime? now}) => _stops[itemId] = (position, now ?? DateTime.now());

  /// Where [itemId] was last stopped since [since], or null.
  static Duration? since(String itemId, DateTime since) {
    final stop = _stops[itemId];
    return stop != null && !stop.$2.isBefore(since) ? stop.$1 : null;
  }
}

/// The saved evenings, in `~/.config/admit-one/double-feature.json`, one per server and user.
class EveningStore {
  EveningStore({Directory? directory}) : _file = File('${(directory ?? SessionStore.defaultDirectory()).path}/double-feature.json');

  final File _file;

  static String keyFor(JellyfinClient api) => '${api.serverUrl}|${api.userId ?? ''}';

  Map<String, dynamic> _read() {
    try {
      final j = jsonDecode(_file.readAsStringSync());
      return j is Map<String, dynamic> ? j : {};
    } on Object {
      return {};
    }
  }

  void _write(Map<String, dynamic> all) {
    try {
      _file.parent.createSync(recursive: true);
      final tmp = File('${_file.path}.tmp')..writeAsStringSync(jsonEncode(all), flush: true);
      tmp.renameSync(_file.path);
    } on Object {
      // nothing saved: the evening simply can't be carried on after a restart
    }
  }

  /// The account's saved evening, or null (none, unreadable, or older than [eveningExpiry]).
  SavedEvening? load(String key, {DateTime? now}) {
    final saved = SavedEvening.fromJson(_read()[key]);
    if (saved == null) return null;
    if ((now ?? DateTime.now()).difference(saved.savedAt) > eveningExpiry) {
      forget(key);
      return null;
    }
    return saved;
  }

  void save(String key, SavedEvening evening) => _write(_read()..[key] = evening.toJson());

  void forget(String key) {
    final all = _read();
    if (all.remove(key) != null) _write(all);
  }

  /// Every saved evening goes (the account changed).
  void forgetAll() {
    try {
      if (_file.existsSync()) _file.deleteSync();
    } on Object {
      // already gone
    }
  }
}
