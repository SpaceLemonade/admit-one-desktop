import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api.dart';
import '../player/player_screen.dart';
import 'app_scope.dart';
import 'form_factor.dart';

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

bool? _ytDlp;

/// Whether yt-dlp is installed: mpv needs it to play YouTube links. Checked once.
bool get canStreamOnline {
  if (_ytDlp != null) return _ytDlp!;
  final path = Platform.environment['PATH'] ?? '';
  final exe = Platform.isWindows ? 'yt-dlp.exe' : 'yt-dlp';
  return _ytDlp = path.split(Platform.isWindows ? ';' : ':').any((dir) => dir.isNotEmpty && File('$dir${Platform.pathSeparator}$exe').existsSync());
}

/// The trailer to play for [item]: its best-named YouTube trailer, else the first trailer file on
/// the server, else null. Online trailers need yt-dlp; without it only server files are used.
Future<TrailerSource?> findTrailer(JellyfinClient api, BaseItem item, {bool allowOnline = true}) async {
  final online = [...item.remoteTrailers.where((t) => t.url.contains('youtube.com/') || t.url.contains('youtu.be/'))]..sort((a, b) => _rank(a).compareTo(_rank(b)));
  if (online.isNotEmpty && allowOnline && canStreamOnline) return TrailerSource(url: online.first.url, online: true, name: online.first.name ?? 'Trailer');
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

/// The YouTube link a phone hands to the YouTube app, when [item] has one (a phone can't stream
/// YouTube in the app's own player: there is no yt-dlp).
Uri? youTubeTrailer(BaseItem item) {
  final online = [...item.remoteTrailers.where((t) => t.url.contains('youtube.com/') || t.url.contains('youtu.be/'))]..sort((a, b) => _rank(a).compareTo(_rank(b)));
  return online.isEmpty ? null : Uri.tryParse(online.first.url);
}

/// Opens a YouTube trailer in the YouTube app (or the browser). False when it couldn't.
Future<bool> openYouTubeTrailer(Uri url) async {
  try {
    return await launchUrl(url, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// Play [item]'s trailer full-window. Does nothing when there is none. On a phone, a trailer that
/// is only on YouTube opens in the YouTube app.
Future<void> playTrailer(BuildContext context, BaseItem item) async {
  final scope = AppScope.of(context);
  final source = await findTrailer(scope.api, item, allowOnline: scope.settings.streamTrailersOnline);
  if (source == null && isMobile) {
    final youTube = youTubeTrailer(item);
    if (youTube != null) await openYouTubeTrailer(youTube);
    return;
  }
  if (source == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(settings: const RouteSettings(name: 'player'), builder: (_) => PlayerScreen(url: source.url, title: '${item.name}: trailer')));
}
