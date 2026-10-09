import 'package:flutter/material.dart';

import '../api/api.dart';
import '../player/player_screen.dart';
import 'app_scope.dart';

/// Start playing an item: resolve its stream through the server, then open the player, resuming
/// where the user left off unless [fromStart].
Future<void> playItem(BuildContext context, BaseItem item, {bool fromStart = false}) async {
  final api = AppScope.of(context).api;
  final info = await api.playbackInfo(item.id);
  if (info.mediaSources.isEmpty) return;
  final source = info.mediaSources.first;
  final url = api.streamUrl(item.id, mediaSourceId: source.id, playSessionId: info.playSessionId);
  final start = fromStart ? Duration.zero : (item.userData?.position ?? Duration.zero);
  final title = item.isEpisode ? '${item.seriesName ?? ''} ${item.episodeCode ?? ''} ${item.name}'.trim() : item.name;
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => PlayerScreen(
      url: url.toString(),
      title: title,
      startPosition: start,
      report: PlaybackReport(itemId: item.id, mediaSourceId: source.id, playSessionId: info.playSessionId),
    ),
  ));
}
