import 'package:flutter/material.dart';

import '../api/api.dart';
import '../player/player_screen.dart';
import 'app_scope.dart';
import 'settings.dart';

/// Start playing an item: resolve its stream through the server, then open the player, resuming
/// where the user left off unless [fromStart]. An episode offers (and rolls into) the next one.
Future<void> playItem(BuildContext context, BaseItem item, {bool fromStart = false}) async {
  final api = AppScope.of(context).api;
  final navigator = Navigator.of(context);
  final settings = AppScope.of(context).settings;
  final route = await _playerRoute(api, navigator, settings, item, fromStart: fromStart);
  if (route == null || !navigator.mounted) return;
  await navigator.push(route);
}

Future<Route<void>?> _playerRoute(JellyfinClient api, NavigatorState navigator, Settings settings, BaseItem item, {required bool fromStart}) async {
  final info = await api.playbackInfo(item.id);
  if (info.mediaSources.isEmpty) return null;
  final source = info.mediaSources.first;
  final url = api.streamUrl(item.id, mediaSourceId: source.id, playSessionId: info.playSessionId);
  final start = fromStart ? Duration.zero : (item.userData?.position ?? Duration.zero);
  final title = item.isEpisode ? '${item.seriesName ?? ''}  ${item.episodeCode ?? ''}  ${item.name}'.trim() : item.name;

  // The bumper (a random clip from the server's "Intros" library): only before a film that starts
  // from the beginning, and only when the setting is on.
  String? preRoll;
  if (item.isMovie && start == Duration.zero && settings.playBumper) {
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
    settings: const RouteSettings(name: 'player'),
    builder: (_) => PlayerScreen(
      url: url.toString(),
      title: title,
      startPosition: start,
      preRollUrl: preRoll,
      audioDelayMs: settings.audioDelayMs,
      onAudioDelayChanged: (ms) => settings.audioDelayMs = ms,
      preferredAudioLanguage: settings.preferredAudioLanguage,
      subtitleLanguage: settings.subtitlesOn ? settings.preferredSubtitleLanguage : null,
      report: PlaybackReport(itemId: item.id, mediaSourceId: source.id, playSessionId: info.playSessionId),
      nextLabel: next == null ? null : (next.episodeCode ?? 'Next'),
      onNext: next == null
          ? null
          : () async {
              final route = await _playerRoute(api, navigator, settings, next!, fromStart: true);
              if (route != null && navigator.mounted) await navigator.pushReplacement(route);
            },
    ),
  );
}
