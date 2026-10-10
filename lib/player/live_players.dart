import 'dart:async';

import 'package:media_kit/media_kit.dart';

// Every mpv player that has been made and not yet disposed. mpv calls back into Dart from its own
// thread until the player is disposed; if the app shuts down first, that call lands in memory the
// engine has already freed and the process crashes on the way out.
final _live = <Player>{};

/// Remember a newly made player, so that it is disposed before the app exits.
Player trackPlayer(Player player) {
  _live.add(player);
  return player;
}

/// Dispose a player made with [trackPlayer]. Safe to call more than once.
Future<void> disposePlayer(Player player) async {
  if (!_live.remove(player)) return;
  await player.dispose();
}

/// Before the app exits: dispose every player still alive.
Future<void> disposePlayersForExit() async {
  for (final player in _live.toList()) {
    try {
      await disposePlayer(player).timeout(const Duration(seconds: 3));
    } on Object {
      // out of time, or mpv refused: exit anyway
    }
  }
}
