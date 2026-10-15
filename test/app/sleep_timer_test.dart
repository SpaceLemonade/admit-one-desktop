// The sleep timer's arithmetic: what is left, how loud, when to stop.
import 'package:admit_one/player/sleep_timer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 10, 15, 23);
  const film = Duration(minutes: 100);

  test('the choices, in order, as offered', () {
    expect([for (final c in SleepChoice.values) c.label()], ['Off', 'End of this film', '15 minutes', '30 minutes', '60 minutes', '90 minutes']);
    expect(SleepChoice.endOfItem.label(episode: true), 'End of this episode');
  });

  test('a timed choice counts down on the clock, whatever the position', () {
    final s = SleepTimer(SleepChoice.min30, now: t0);
    expect(s.timeLeft(now: t0, position: Duration.zero, duration: film), const Duration(minutes: 30));
    final later = t0.add(const Duration(minutes: 12, seconds: 10));
    expect(s.timeLeft(now: later, position: const Duration(minutes: 90), duration: film), const Duration(minutes: 17, seconds: 50));
    expect(s.shortLabel(now: later, position: Duration.zero, duration: film), '18 min');
    expect(s.shortLabel(now: t0.add(const Duration(minutes: 29, seconds: 15)), position: Duration.zero, duration: film), '0:45');
    expect(s.isDue(now: t0.add(const Duration(minutes: 29, seconds: 59)), position: Duration.zero, duration: film), isFalse);
    expect(s.isDue(now: t0.add(const Duration(minutes: 30)), position: Duration.zero, duration: film), isTrue);
    expect(s.timeLeft(now: t0.add(const Duration(hours: 2)), position: Duration.zero, duration: film), Duration.zero, reason: 'never below zero');
  });

  test('the sound fades over the last ten seconds, from full to silent', () {
    final s = SleepTimer(SleepChoice.min15, now: t0);
    double at(int secondsBefore) => s.volumeFactor(now: t0.add(Duration(minutes: 15, seconds: -secondsBefore)), position: Duration.zero, duration: film);
    expect(at(60), 1);
    expect(at(10), 1);
    expect(at(5), closeTo(0.5, 0.001));
    expect(at(1), closeTo(0.1, 0.001));
    expect(at(0), 0);
  });

  test('end of the item follows the position, fades in its last ten seconds, and needs a length', () {
    final s = SleepTimer(SleepChoice.endOfItem, now: t0);
    expect(s.deadline, isNull);
    expect(s.timeLeft(now: t0, position: const Duration(minutes: 40), duration: film), const Duration(minutes: 60));
    expect(s.volumeFactor(now: t0, position: film - const Duration(seconds: 2), duration: film), closeTo(0.2, 0.001));
    expect(s.isDue(now: t0, position: film, duration: film), isTrue);
    expect(s.timeLeft(now: t0, position: Duration.zero, duration: Duration.zero), isNull, reason: 'length not known yet');
    expect(s.isDue(now: t0, position: Duration.zero, duration: Duration.zero), isFalse);
    expect(s.shortLabel(now: t0, position: Duration.zero, duration: film, episode: true), 'End of episode');
  });

  test('Off never fades or stops', () {
    final s = SleepTimer(SleepChoice.off, now: t0);
    expect(s.volumeFactor(now: t0, position: film, duration: film), 1);
    expect(s.isDue(now: t0, position: film, duration: film), isFalse);
  });
}
