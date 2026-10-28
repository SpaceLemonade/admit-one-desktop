import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api.dart';
import '../player/player_screen.dart';
import '../theme/ember.dart';
import 'app_scope.dart';
import 'form_factor.dart';
import 'playback.dart';

/// One part of a programme: a title to play, or a pause between titles.
sealed class ProgrammeStep {
  const ProgrammeStep();
}

/// Play [item] from the start (or, with [resume], from where it was left), with the theatre
/// bumper first when [bumper] is set and the Bumper setting is on (films only).
class FilmStep extends ProgrammeStep {
  const FilmStep(this.item, {this.bumper = true, this.resume = false, this.startAt});
  final BaseItem item;
  final bool bumper;
  final bool resume;

  /// Where to start when known (a film carried on from where the app saw it stopped), instead of
  /// the position the server keeps, which is gone once a film passes 90 %.
  final Duration? startAt;
}

/// A short clip that is not a library title ("Let's All Go to the Lobby" before an intermission):
/// played in the player from [url] with nothing reported to the server. [url] may be a media_kit
/// asset address, `asset:///assets/clips/…`, which works on every platform. Next skips it.
class ClipStep extends ProgrammeStep {
  const ClipStep(this.url, {required this.title});
  final String url;
  final String title;
}

/// "Let's All Go to the Lobby" (1957, public domain): the snack-bar cartoon played as an
/// intermission begins. Bundled with the app.
const lobbyClip = ClipStep('asset:///assets/clips/lobby.mp4', title: "Let's All Go to the Lobby");

/// A full-screen card between titles (an intermission): [builder] draws it, given [PauseControls]
/// to show the time left and to move on or leave. It moves on by itself after [countdown].
class PauseStep extends ProgrammeStep {
  const PauseStep({required this.builder, required this.countdown});
  final Widget Function(BuildContext context, PauseControls controls) builder;
  final Duration countdown;
}

/// What a [PauseStep]'s card can do and show.
class PauseControls {
  const PauseControls({required this.remaining, required this.next, required this.exit});

  /// Time left before the programme moves on (it counts down once a second).
  final ValueListenable<Duration> remaining;

  /// Move on now.
  final VoidCallback next;

  /// Leave the whole programme.
  final VoidCallback exit;
}

/// Plays [steps] one after another in the player, without going back to the page between them.
/// [more], when given, is asked for further steps whenever the programme is about to run out (an
/// endless channel); returning none ends it. [onNowPlaying] hears each title as it starts.
///
/// In the player Next (N) moves on to the next step and Esc leaves the whole programme; each
/// title reports its progress as usual. The sleep timer's "end of this film" ends the programme
/// with that film. Completes when the programme ends, with the last title that was started.
///
/// With a cast device connected, only the first title is played, on the TV (with its remote);
/// the rest of the programme is not carried over to casting.
/// [onStep] hears each step as it goes on show, with how many of the given [steps] came before it.
Future<BaseItem?> playProgramme(BuildContext context, List<ProgrammeStep> steps, {Future<List<ProgrammeStep>> Function()? more, void Function(BaseItem item)? onNowPlaying, void Function(int index, ProgrammeStep step)? onStep}) async {
  final scope = AppScope.of(context);
  if (scope.cast.connected) {
    final first = steps.whereType<FilmStep>().firstOrNull;
    if (first != null) {
      onStep?.call(steps.indexOf(first), first);
      onNowPlaying?.call(first.item);
      await playItem(context, first.item, fromStart: !first.resume);
    }
    return first?.item;
  }
  final programme = _Programme(context, Navigator.of(context), [...steps], more, onNowPlaying, onStep);
  return programme.run();
}

class _Programme {
  _Programme(this.context, this.navigator, this.queue, this.more, this.onNowPlaying, this.onStep);

  final BuildContext context;
  final NavigatorState navigator;
  final List<ProgrammeStep> queue;
  final Future<List<ProgrammeStep>> Function()? more;
  final void Function(BaseItem item)? onNowPlaying;
  final void Function(int index, ProgrammeStep step)? onStep;
  int _taken = 0; // steps taken off the queue so far (the index of the next one)

  final _done = Completer<BaseItem?>();
  Route<void>? _current; // the route on show; when it is popped (not replaced) the programme is over
  BaseItem? _last;
  bool _moving = false;
  bool _askedForMore = false;

  Future<BaseItem?> run() async {
    final route = await _nextRoute();
    if (route == null) return _last;
    _show(route, replace: false);
    return _done.future;
  }

  void _show(Route<void> route, {required bool replace}) {
    _current = route;
    final shown = replace ? navigator.pushReplacement(route) : navigator.push(route);
    shown.then((_) {
      // replaced by the next step: still going. Popped (Esc, the sleep timer, the end): over.
      if (identical(_current, route) && !_done.isCompleted) _done.complete(_last);
    });
  }

  /// Move on: the next step replaces the one on show, or the programme ends when there is none.
  Future<void> _advance() async {
    if (_moving || _done.isCompleted) return;
    _moving = true;
    try {
      final route = await _nextRoute();
      if (_done.isCompleted || !navigator.mounted) return;
      if (route == null) {
        final shown = _current;
        _current = null;
        if (!_done.isCompleted) _done.complete(_last);
        if (shown != null && shown.isActive) navigator.removeRoute(shown);
        return;
      }
      _show(route, replace: true);
    } finally {
      _moving = false;
    }
  }

  /// The route for the next step that can be played (a title the server cannot play is passed
  /// over), topping the list up from [more] when it runs low. Null when nothing is left.
  Future<Route<void>?> _nextRoute() async {
    for (var tries = 0; tries < 20; tries++) {
      if (queue.length <= 1 && more != null && !_askedForMore) {
        _askedForMore = true;
        try {
          queue.addAll(await more!());
        } on Object {
          // the server is away: play what is left
        } finally {
          _askedForMore = false;
        }
      }
      if (queue.isEmpty) return null;
      final step = queue.removeAt(0);
      final index = _taken++;
      switch (step) {
        case FilmStep(:final item, :final bumper, :final resume, :final startAt):
          Route<void>? route;
          try {
            if (!context.mounted) return null;
            route = await programmePlayerRoute(context, item, bumper: bumper, fromStart: !resume, startAt: startAt, onNext: _advance);
          } on Object {
            route = null;
          }
          if (route == null) continue;
          _last = item;
          onStep?.call(index, step);
          onNowPlaying?.call(item);
          return route;
        case ClipStep(:final url, :final title):
          onStep?.call(index, step);
          return MaterialPageRoute<void>(
            settings: const RouteSettings(name: 'player'),
            builder: (_) => PlayerScreen(url: url, title: title, onNext: _advance, nextLabel: 'Next', autoPlayNext: true),
          );
        case PauseStep():
          onStep?.call(index, step);
          return MaterialPageRoute<void>(settings: const RouteSettings(name: 'player'), builder: (_) => _PauseCard(step: step, next: _advance));
      }
    }
    return null;
  }
}

/// A [PauseStep] on screen: its card, a countdown that moves the programme on, and the keys
/// (Enter or N moves on, Esc leaves).
class _PauseCard extends StatefulWidget {
  const _PauseCard({required this.step, required this.next});
  final PauseStep step;
  final Future<void> Function() next;

  @override
  State<_PauseCard> createState() => _PauseCardState();
}

class _PauseCardState extends State<_PauseCard> {
  late final _remaining = ValueNotifier<Duration>(widget.step.countdown);
  Timer? _tick;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    unawaited(enterPlayerMode()); // a phone stays sideways from one film, through this, to the next
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      final left = _remaining.value - const Duration(seconds: 1);
      _remaining.value = left.isNegative ? Duration.zero : left;
      if (left <= Duration.zero) _next();
    });
  }

  void _next() {
    if (_left) return;
    _left = true;
    _tick?.cancel();
    unawaited(widget.next());
  }

  void _exit() {
    if (_left) return;
    _left = true;
    _tick?.cancel();
    Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _remaining.dispose();
    unawaited(leavePlayerMode());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _exit,
        const SingleActivator(LogicalKeyboardKey.keyN): _next,
        const SingleActivator(LogicalKeyboardKey.enter): _next,
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: Ember.groundDeep,
          child: widget.step.builder(context, PauseControls(remaining: _remaining, next: _next, exit: _exit)),
        ),
      ),
    );
  }
}
