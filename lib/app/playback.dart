import 'dart:async';

import 'package:flutter/material.dart';

import '../api/api.dart';
import '../cast/cast_screen.dart';
import '../player/player_screen.dart';
import '../utils/stream_quality.dart';
import 'app_scope.dart';
import 'settings.dart';

/// Start playing an item: ask the server how to play it at the chosen quality, then open the player,
/// resuming where the user left off unless [fromStart], or from [startAt] when given. An episode
/// offers (and rolls into) the next. With [here], it plays in this app even while a TV is
/// connected for casting (another device asked this one to play it).
Future<void> playItem(BuildContext context, BaseItem item, {bool fromStart = false, Duration? startAt, bool here = false}) async {
  final api = AppScope.of(context).api;
  final navigator = Navigator.of(context);
  final settings = AppScope.of(context).settings;
  final cast = AppScope.of(context).cast;
  if (cast.connected && !here) {
    // A TV is connected: play it there, and show the remote here.
    final choice = Settings.qualityChoices.indexWhere((c) => c.$2 == settings.maxStreamingBitrate);
    unawaited(cast.cast(
      api,
      item,
      start: fromStart ? Duration.zero : (item.userData?.position ?? Duration.zero),
      maxBitrate: settings.maxStreamingBitrate,
      maxHeight: choice < 0 ? null : Settings.qualityHeights[choice],
      imageUrl: api.posterUrl(item, maxHeight: 720)?.toString(),
      subtitleLanguage: settings.subtitlesOn ? settings.preferredSubtitleLanguage : null,
      autoNext: settings.autoPlayNextEpisode,
    ));
    await openCastRemote(navigator);
    return;
  }
  final route = await _playerRoute(api, navigator, settings, item, fromStart: fromStart, startAt: startAt);
  if (route == null || !navigator.mounted) return;
  await navigator.push(route);
}

bool _remoteOpen = false;

/// Show the remote-control screen for what is playing on the cast device (once: asking again while
/// it is up does nothing). Completes when it is closed.
Future<void> openCastRemote(NavigatorState navigator) async {
  if (_remoteOpen) return;
  _remoteOpen = true;
  try {
    await navigator.push(MaterialPageRoute<void>(settings: const RouteSettings(name: 'cast'), builder: (_) => const CastScreen()));
  } finally {
    _remoteOpen = false;
  }
}

String _trackLabel(MediaStream s) => s.displayTitle ?? [if (s.title != null) s.title!, if (s.language != null) s.language!.toUpperCase()].join('  ·  ');

/// One way of playing [item]: the original file when [maxBitrate] is null (or the server allows it
/// at that cap), otherwise a stream the server converts on the fly.
Future<PlayerStream?> _resolve(JellyfinClient api, BaseItem item, {int? maxBitrate, int? audioStreamIndex}) async {
  // Each quality is a picture size with a bit rate behind it; pass both, so a larger picture is
  // converted down even when its bit rate would fit.
  final choice = Settings.qualityChoices.indexWhere((c) => c.$2 == maxBitrate);
  final maxHeight = choice < 0 ? null : Settings.qualityHeights[choice];
  final info = await api.playbackInfo(item.id, maxStreamingBitrate: maxBitrate, maxHeight: maxHeight, audioStreamIndex: audioStreamIndex);
  if (info.mediaSources.isEmpty) return null;
  final source = info.mediaSources.first;
  final session = info.playSessionId;
  final converted = source.needsTranscoding ? api.transcodeUrl(source) : null;
  final url = converted ?? api.streamUrl(item.id, mediaSourceId: source.id, playSessionId: session);
  final transcoding = converted != null;
  final qualityInfo = StreamQualityInfo.fromMediaSource(source, isTranscoding: transcoding, maxHeight: maxHeight);
  return PlayerStream(
    url: url.toString(),
    transcoding: transcoding,
    qualityInfo: qualityInfo,
    audioIndex: audioStreamIndex ?? source.mediaStreams.where((s) => s.isAudio && s.isDefault).firstOrNull?.index,
    // The converted stream carries one audio track and no subtitles, so offer the server's own lists.
    audio: [for (final s in source.mediaStreams.where((s) => s.isAudio)) ServerTrack(index: s.index, label: _trackLabel(s))],
    subtitles: [
      for (final s in source.mediaStreams.where((s) => s.isSubtitle && _textSubtitle(s)))
        ServerTrack(index: s.index, label: _trackLabel(s), url: api.subtitleUrl(item.id, mediaSourceId: source.id, streamIndex: s.index).toString()),
    ],
    report: PlaybackReport(
      itemId: item.id,
      mediaSourceId: source.id,
      playSessionId: session,
      playMethod: transcoding ? 'Transcode' : 'DirectPlay',
      onStopped: transcoding && session != null ? () => api.stopEncoding(session) : null,
    ),
  );
}

/// Text subtitles can be fetched as a file; picture-based ones (PGS, DVD) cannot.
bool _textSubtitle(MediaStream s) => const {'subrip', 'srt', 'ass', 'ssa', 'vtt', 'webvtt', 'mov_text', 'text'}.contains((s.codec ?? '').toLowerCase());

/// The player for [item], ready to push, for a programme of several titles (see programme.dart):
/// [bumper] says whether the Intros bumper may play first (still only before a film started from
/// the beginning, and only with the setting on), and [onNext] replaces the next-episode step, so
/// Next and the end of the title move the programme on. Null when the server has nothing to play.
Future<Route<void>?> programmePlayerRoute(BuildContext context, BaseItem item, {required bool bumper, required Future<void> Function() onNext, bool fromStart = true, Duration? startAt}) {
  final scope = AppScope.of(context);
  return _playerRoute(scope.api, Navigator.of(context), scope.settings, item, fromStart: fromStart, startAt: startAt, bumper: bumper, programmeNext: onNext);
}

Future<Route<void>?> _playerRoute(JellyfinClient api, NavigatorState navigator, Settings settings, BaseItem item, {required bool fromStart, Duration? startAt, bool bumper = true, Future<void> Function()? programmeNext}) async {
  final stream = await _resolve(api, item, maxBitrate: settings.maxStreamingBitrate);
  if (stream == null) return null;
  final start = startAt ?? (fromStart ? Duration.zero : (item.userData?.position ?? Duration.zero));
  final title = item.isEpisode ? '${item.seriesName ?? ''}  ${item.episodeCode ?? ''}  ${item.name}'.trim() : item.name;

  // Fetch bumper, media segments, chapters, and next episode in parallel instead of serially.
  final preRollFuture = (bumper && item.isMovie && start == Duration.zero && settings.playBumper)
      ? api.randomIntro().then<String?>((intro) => (intro != null && intro.mediaSources.isNotEmpty) ? api.streamUrl(intro.id, mediaSourceId: intro.mediaSources.first.id).toString() : null, onError: (_) => null)
      : Future<String?>.value(null);
  final segmentsFuture = api.mediaSegments(item.id).then<List<MediaSegment>>((s) => s, onError: (_) => const <MediaSegment>[]);
  final chaptersFuture = item.chapters.isNotEmpty
      ? Future<List<Chapter>>.value(item.chapters)
      : api.item(item.id).then<List<Chapter>>((it) => it.chapters, onError: (_) => const <Chapter>[]);
  final nextFuture = (programmeNext == null && item.isEpisode && item.seriesId != null)
      ? api.episodes(item.seriesId!).then<BaseItem?>((all) {
          final i = all.indexWhere((e) => e.id == item.id);
          return (i >= 0 && i + 1 < all.length) ? all[i + 1] : null;
        }, onError: (_) => null)
      : Future<BaseItem?>.value(null);

  final results = await Future.wait<Object?>([preRollFuture, segmentsFuture, chaptersFuture, nextFuture]);
  final preRoll = results[0] as String?;
  final segments = results[1] as List<MediaSegment>;
  final chapters = results[2] as List<Chapter>;
  final next = results[3] as BaseItem?;

  return MaterialPageRoute<void>(
    settings: const RouteSettings(name: 'player'),
    builder: (_) => PlayerScreen(
      url: stream.url,
      title: title,
      startPosition: start,
      preRollUrl: preRoll,
      audioDelayMs: settings.audioDelayMs,
      onAudioDelayChanged: (ms) => settings.audioDelayMs = ms,
      preferredAudioLanguage: settings.preferredAudioLanguage,
      subtitleLanguage: settings.subtitlesOn ? settings.preferredSubtitleLanguage : null,
      report: stream.report,
      transcoding: stream.transcoding,
      qualityInfo: stream.qualityInfo,
      serverAudio: stream.audio,
      serverSubtitles: stream.subtitles,
      serverAudioIndex: stream.audioIndex,
      quality: PlayerQuality(
        choices: Settings.qualityChoices,
        current: settings.maxStreamingBitrate,
        open: (maxBitrate, position, audioStreamIndex) => _resolve(api, item, maxBitrate: maxBitrate, audioStreamIndex: audioStreamIndex),
        onChanged: (maxBitrate) => settings.maxStreamingBitrate = maxBitrate,
      ),
      segments: segments,
      chapters: chapters,
      skipIntros: settings.skipIntros,
      skipCredits: settings.skipCredits,
      // a programme always moves on by itself; the setting is about a show's next episode
      autoPlayNext: programmeNext != null || settings.autoPlayNextEpisode,
      isEpisode: item.isEpisode,
      seriesId: item.seriesId,
      seriesName: item.seriesName,
      backdropUrl: api.backdropUrl(item, maxWidth: 1920)?.toString(),
      nextLabel: programmeNext != null ? 'Next' : (next == null ? null : (next.episodeCode ?? 'Next')),
      onNext: programmeNext ?? (next == null
          ? null
          : () async {
              final route = await _playerRoute(api, navigator, settings, next!, fromStart: true);
              if (route != null && navigator.mounted) await navigator.pushReplacement(route);
            }),
    ),
  );
}
