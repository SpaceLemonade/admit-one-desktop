import 'dart:async';

import 'package:flutter/widgets.dart';

import '../api/api.dart';
import '../player/player_screen.dart';
import 'app_scope.dart';
import 'playback.dart';
import 'remote_control.dart';

/// What the app does with a command from another of the user's devices. [navigator] is the app's
/// own navigator; [openItem] opens a title page.
///
/// - Play: whatever is open in the player gives way, and the title plays here from the position
///   sent (even while a TV is connected for casting: the other device chose this one).
/// - Pause, carry on, stop, seek, next episode: applied to the open player; ignored without one.
/// - Show a title: its page opens.
Future<void> handleRemoteCommand(NavigatorState navigator, RemoteCommand command, {required void Function(BaseItem item) openItem}) async {
  final context = navigator.context;
  final api = AppScope.of(context).client.value;
  if (api == null) return;
  switch (command) {
    case RemotePlay(:final itemIds, :final start):
      final BaseItem item;
      try {
        item = await api.item(itemIds.first);
      } on Object {
        return; // not something this account can see, or the server is away
      }
      await closePlayer();
      if (!navigator.mounted) return;
      await playItem(navigator.context, item, startAt: start, here: true);
    case RemotePlaystate(:final command, :final seekTo):
      remotePlaystate(command, seekTo: seekTo);
    case RemoteShow(:final itemId):
      try {
        final item = await api.item(itemId);
        if (navigator.mounted) openItem(item);
      } on Object {
        // nothing to show
      }
  }
}
