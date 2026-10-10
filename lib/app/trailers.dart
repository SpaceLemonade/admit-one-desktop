import 'package:flutter/material.dart';

import '../api/api.dart';
import '../player/player_screen.dart';
import 'app_scope.dart';

/// Where a title's trailer comes from: a YouTube link streamed online (the default), or a trailer
/// file on the server as a fallback.
class TrailerSource {
  const TrailerSource({required this.url, required this.online, required this.name});
  final String url;
  final bool online;
  final String name;
}

int _rank(RemoteTrailer t) {
  final n = (t.name ?? '').toLowerCase();
  if (n.contains('official trailer')) return 0;
  if (n.contains('trailer') && !n.contains('teaser')) return 1;
  return 2;
}

/// The trailer to play for [item]: its best-named YouTube trailer, else the first trailer file on
/// the server, else null.
Future<TrailerSource?> findTrailer(JellyfinClient api, BaseItem item) async {
  final online = [...item.remoteTrailers.where((t) => t.url.contains('youtube.com/') || t.url.contains('youtu.be/'))]..sort((a, b) => _rank(a).compareTo(_rank(b)));
  if (online.isNotEmpty) return TrailerSource(url: online.first.url, online: true, name: online.first.name ?? 'Trailer');
  try {
    final local = await api.localTrailers(item.id);
    if (local.isNotEmpty) {
      final info = await api.playbackInfo(local.first.id);
      if (info.mediaSources.isNotEmpty) {
        final url = api.streamUrl(local.first.id, mediaSourceId: info.mediaSources.first.id, playSessionId: info.playSessionId);
        return TrailerSource(url: url.toString(), online: false, name: local.first.name);
      }
    }
  } catch (_) {}
  return null;
}

/// Play [item]'s trailer full-window. Does nothing when there is none.
Future<void> playTrailer(BuildContext context, BaseItem item) async {
  final source = await findTrailer(AppScope.of(context).api, item);
  if (source == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(settings: const RouteSettings(name: 'player'), builder: (_) => PlayerScreen(url: source.url, title: '${item.name}: trailer')));
}
