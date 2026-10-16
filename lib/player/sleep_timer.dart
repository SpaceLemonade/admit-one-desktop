/// The sleep timer offered in the player and on the cast remote: stop playback after a while, or
/// at the end of what is playing, fading the sound out over the last [fade] first.
library;

/// The choices, in the order they are offered.
enum SleepChoice {
  off(null),
  endOfItem(null),
  min15(15),
  min30(30),
  min60(60),
  min90(90);

  const SleepChoice(this.minutes);

  /// Length of a timed choice; null for Off and for the end of the item.
  final int? minutes;

  /// How the choice is offered; [episode] names the end of an episode rather than of a film.
  String label({bool episode = false}) => switch (this) {
    off => 'Off',
    endOfItem => episode ? 'End of this episode' : 'End of this film',
    _ => '$minutes minutes',
  };
}

/// One running sleep timer. A timed one counts down on the clock (pausing does not hold it up);
/// the end-of-item one follows the playing position.
class SleepTimer {
  SleepTimer(this.choice, {required DateTime now}) : deadline = choice.minutes == null ? null : now.add(Duration(minutes: choice.minutes!));

  final SleepChoice choice;

  /// When a timed choice runs out; null for the end of the item.
  final DateTime? deadline;

  /// How long the sound takes to fade away before playback stops.
  static const fade = Duration(seconds: 10);

  /// Time left before playback stops, or null when it cannot be told (Off, or a film whose length
  /// is not known yet).
  Duration? timeLeft({required DateTime now, required Duration position, required Duration duration}) {
    if (choice == SleepChoice.off) return null;
    final d = deadline;
    if (d != null) return _atLeastZero(d.difference(now));
    if (duration <= Duration.zero) return null;
    return _atLeastZero(duration - position);
  }

  /// How loud to play, from 1 (as normal) down to 0 when playback is about to stop.
  double volumeFactor({required DateTime now, required Duration position, required Duration duration}) {
    final left = timeLeft(now: now, position: position, duration: duration);
    if (left == null || left >= fade) return 1;
    return left.inMilliseconds / fade.inMilliseconds;
  }

  /// True once playback should stop.
  bool isDue({required DateTime now, required Duration position, required Duration duration}) {
    final left = timeLeft(now: now, position: position, duration: duration);
    return left != null && left <= Duration.zero;
  }

  /// A short note of what is left, for the control bar: "28 min", "0:45" in the last minute, or
  /// "End of film" / "End of episode".
  String shortLabel({required DateTime now, required Duration position, required Duration duration, bool episode = false}) {
    if (choice == SleepChoice.endOfItem) return episode ? 'End of episode' : 'End of film';
    final left = timeLeft(now: now, position: position, duration: duration) ?? Duration.zero;
    if (left < const Duration(minutes: 1)) return '0:${left.inSeconds.toString().padLeft(2, '0')}';
    return '${(left.inSeconds / 60).ceil()} min';
  }

  static Duration _atLeastZero(Duration d) => d.isNegative ? Duration.zero : d;
}
