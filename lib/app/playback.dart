import 'package:flutter/material.dart';

import '../api/api.dart';
import '../player/player_screen.dart';
import 'app_scope.dart';

/// Whether a film started from the beginning is preceded by a random clip from the server's
/// "Intros" library (the theatre bumper). Replaced by the user's setting once settings exist.
bool playBumperBeforeFilms = true;

/// Start playing an item: resolve its stream through the server, then open the player, resuming
/// where the user left off unless [fromStart]. An episode offers (and rolls into) the next one.
Future<void> playItem(BuildContext context, BaseItem item, {bool fromStart = false}) async {
  final api = AppScope.of(context).api;
  final navigator = Navigator.of(context);
  final route = await _playerRoute(api, navigator, item, fromStart: fromStart);
  if (route == null || !navigator.mounted) return;
  await navigator.push(route);
}

Future<Route<void>?> _playerRoute(JellyfinClient api, NavigatorState navigator, BaseItem item, {required bool fromStart}) async {
  final info = await api.playbackInfo(item.id);
  if (info.mediaSources.isEmpty) return null;
  final source = info.mediaSources.first;
  final url = api.streamUrl(item.id, mediaSourceId: source.id, playSessionId: info.playSessionId);
  final start = fromStart ? Duration.zero : (item.userData?.position ?? Duration.zero);
  final title = item.isEpisode ? '${item.seriesName ?? ''}  ${item.episodeCode ?? ''}  ${item.name}'.trim() : item.name;

  // The bumper: only before a film that starts from the beginning.
  String? preRoll;
  if (item.isMovie && start == Duration.zero && playBumperBeforeFilms) {
    try {
      final intro = await api.randomIntro();
      if (intro != null && intro.mediaSources.isNotEmpty) preRoll = api.streamUrl(intro.id, mediaSourceId: intro.mediaSources.first.id).toString();
    } catch (_) {}
  }

  // The episode after this one, if any.
  BaseItem? next;
  if (item.isEpisode && item.seriesId != null) {
    try {
      final all = await api.episodes(item.seriesId!);
      final i = all.indexWhere((e) => e.id == item.id);
      if (i >= 0 && i + 1 < all.length) next = all[i + 1];
    } catch (_) {}
  }

  return MaterialPageRoute<void>(
    builder: (_) => PlayerScreen(
      url: url.toString(),
      title: title,
      startPosition: start,
      preRollUrl: preRoll,
      report: PlaybackReport(itemId: item.id, mediaSourceId: source.id, playSessionId: info.playSessionId),
      nextLabel: next == null ? null : (next.episodeCode ?? 'Next'),
      onNext: next == null
          ? null
          : () async {
              final route = await _playerRoute(api, navigator, next!, fromStart: true);
              if (route != null && navigator.mounted) await navigator.pushReplacement(route);
            },
    ),
  );
}
