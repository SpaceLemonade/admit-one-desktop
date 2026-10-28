import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/double_feature.dart';
import 'package:admit_one/app/form_factor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const runtime = Duration(minutes: 120);
  final start = DateTime(2026, 10, 27, 20);

  bool done(Duration position, {bool played = false, Duration? outro, int elapsedMinutes = 60}) =>
      filmDone(position: position, runtime: runtime, played: played, outroStart: outro, stageStartedAt: start, now: start.add(Duration(minutes: elapsedMinutes)));

  test('Back at 30 % is not done; at 90 % or more it is', () {
    expect(done(const Duration(minutes: 36)), isFalse);
    expect(done(const Duration(minutes: 108)), isTrue);
  });

  test('Back inside the end credits is done, even before 90 %', () {
    expect(done(const Duration(minutes: 103), outro: const Duration(minutes: 102)), isTrue);
    expect(done(const Duration(minutes: 101), outro: const Duration(minutes: 102)), isFalse);
    expect(done(const Duration(minutes: 110), outro: const Duration(minutes: 114)), isFalse, reason: 'past 90 % but before the credits');
  });

  test('played with no position: done only once most of the film has had time to play', () {
    expect(done(Duration.zero, played: true, elapsedMinutes: 118), isTrue);
    expect(done(Duration.zero, played: true, elapsedMinutes: 4), isFalse);
    expect(done(Duration.zero, elapsedMinutes: 118), isFalse);
  });

  test('left at 92 % with the credits later: not done, and carried on from where the app saw it stop', () {
    const at = Duration(minutes: 110); // 92 % of 120; the server drops positions from 90 %
    expect(done(at, outro: const Duration(minutes: 114)), isFalse);
    expect(resumeAt(noted: at, server: Duration.zero, runtime: runtime), at);
    // after a restart there is no note: the server's position decides
    expect(resumeAt(noted: null, server: const Duration(minutes: 36), runtime: runtime), const Duration(minutes: 36));
    // under the resume threshold: from the start
    expect(resumeAt(noted: const Duration(minutes: 3), server: Duration.zero, runtime: runtime), Duration.zero);
  });

  test('the server keeps no position under 5 %', () {
    expect(resumable(const Duration(minutes: 5), runtime), isFalse);
    expect(resumable(const Duration(minutes: 7), runtime), isTrue);
  });

  test('the carry-on lines read as on the TV and the Roku', () {
    expect(stoppedLine(EveningStage.firstFilm, 'Alien', const Duration(minutes: 42, seconds: 10)), 'Stopped during Alien at 42:10');
    expect(stoppedLine(EveningStage.secondFilm, 'Aliens', const Duration(hours: 1, minutes: 5, seconds: 30)), 'Stopped during Aliens at 1:05:30');
    expect(stoppedLine(EveningStage.intermission, null, Duration.zero), 'Stopped at the intermission');
    expect(stoppedLine(EveningStage.lobby, null, Duration.zero), 'Stopped at the intermission');
    expect(stoppedLine(EveningStage.firstFilm, 'Alien', Duration.zero), 'Stopped near the start of Alien');
  });

  test('a stop noted in this app counts only for the current stage', () {
    FilmStops.note('a', const Duration(minutes: 104), now: DateTime(2026, 1, 1, 12));
    expect(FilmStops.since('a', DateTime(2026, 1, 1, 11)), const Duration(minutes: 104));
    expect(FilmStops.since('a', DateTime(2026, 1, 1, 13)), isNull);
    expect(FilmStops.since('nothing', DateTime(2000)), isNull);
  });

  group('the saved evenings', () {
    late Directory dir;
    late EveningStore store;
    final saved = SavedEvening(stage: EveningStage.secondFilm, firstId: 'a', secondId: 'b', reason: 'Both by Ridley Scott', stageStartedAt: DateTime(2026, 10, 27, 20), savedAt: DateTime(2026, 10, 27, 20));

    setUp(() {
      dir = Directory.systemTemp.createTempSync('evening');
      store = EveningStore(directory: dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('read back as written, per account', () {
      store.save('server|me', saved);
      final back = store.load('server|me', now: DateTime(2026, 10, 27, 21))!;
      expect([back.stage, back.firstId, back.secondId, back.reason], [EveningStage.secondFilm, 'a', 'b', 'Both by Ridley Scott']);
      expect(store.load('server|someone-else', now: DateTime(2026, 10, 27, 21)), isNull);
    });

    test('forgotten after 12 hours', () {
      store.save('k', saved);
      expect(store.load('k', now: DateTime(2026, 10, 28, 8, 1)), isNull);
      expect(store.load('k', now: DateTime(2026, 10, 28, 7, 59)), isNull); // already forgotten by the read above
    });

    test('forget and forgetAll', () {
      store.save('k1', saved);
      store.save('k2', saved);
      store.forget('k1');
      expect(store.load('k1', now: DateTime(2026, 10, 27, 21)), isNull);
      expect(store.load('k2', now: DateTime(2026, 10, 27, 21)), isNotNull);
      store.forgetAll();
      expect(store.load('k2', now: DateTime(2026, 10, 27, 21)), isNull);
    });

    test('a damaged file reads as none', () {
      File('${dir.path}/double-feature.json').writeAsStringSync('not json');
      expect(store.load('k'), isNull);
    });
  });

  test('on the phone the saved evenings live in the app\'s own folder, beside the session', () {
    final base = Directory.systemTemp.createTempSync('phone-support');
    addTearDown(() {
      mobileConfigBase = null;
      base.deleteSync(recursive: true);
    });
    mobileConfigBase = base.path;
    expect(SessionStore.defaultDirectory().path, base.path);
    EveningStore().save('k', SavedEvening(stage: EveningStage.lobby, firstId: 'a', secondId: 'b', reason: '', stageStartedAt: DateTime.now(), savedAt: DateTime.now()));
    expect(File('${base.path}/double-feature.json').existsSync(), isTrue);
    expect(EveningStore().load('k')?.stage, EveningStage.lobby);
  });
}
