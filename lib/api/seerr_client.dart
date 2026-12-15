/// Seerr (Overseerr/Jellyseerr) & Jellyfin storage client for Admit One.
///
/// Auto-derives the Seerr URL from [JellyfinClient.serverUrl] (`:8443` for Tailscale Funnel
/// `https://` without an explicit port, `:5055` otherwise) and reads `seerrKey` (and optional
/// `seerrUrl`) from the signed-in user's Jellyfin DisplayPreferences (`admitone`/`admitone`),
/// cached in memory with zero hardcoded keys.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'jellyfin_client.dart';

/// Error thrown when a Seerr call is unconfigured, unreachable, timed out, or fails.
class SeerrException implements Exception {
  SeerrException(this.kind, this.message, {this.statusCode = 0});

  final String kind; // 'config' | 'http' | 'network' | 'timeout' | 'data'
  final String message;
  final int statusCode;

  @override
  String toString() => 'SeerrException($kind, $statusCode): $message';
}

/// Visual label and tag for a Seerr media status code.
///
/// Seerr MediaStatus: 1=UNKNOWN, 2=PENDING, 3=PROCESSING, 4=PARTIALLY_AVAILABLE, 5=AVAILABLE.
enum SeerrStatusKind { available, partial, processing, pending }

class SeerrStatusMeta {
  const SeerrStatusMeta(this.text, this.kind);

  final String text;
  final SeerrStatusKind kind;
}

/// Normalized movie or TV item returned by Seerr discover/search/recommendation endpoints.
class SeerrItem {
  SeerrItem({
    required this.tmdbId,
    required this.mediaType,
    required this.title,
    this.year = '',
    this.overview = '',
    this.rating = 0,
    this.posterPath,
    this.backdropPath,
    this.status = 0,
    this.jellyfinId = '',
  });

  final int tmdbId;
  final String mediaType; // 'movie' | 'tv'
  final String title;
  final String year;
  final String overview;
  final double rating;
  final String? posterPath;
  final String? backdropPath;
  int status;
  String jellyfinId;

  bool get isTv => mediaType == 'tv';
  String? get posterUrl => posterPath != null && posterPath!.isNotEmpty ? 'https://image.tmdb.org/t/p/w342$posterPath' : null;
  String? get backdropUrl => backdropPath != null && backdropPath!.isNotEmpty ? 'https://image.tmdb.org/t/p/w1280$backdropPath' : null;

  static SeerrItem? fromJson(Map<String, dynamic> j, [String? fallbackType]) {
    final idRaw = j['id'];
    final tmdbId = idRaw is int ? idRaw : (idRaw is num ? idRaw.toInt() : null);
    if (tmdbId == null) return null;
    final rawType = j['mediaType'] as String?;
    final type = rawType ?? fallbackType ?? (j['title'] != null ? 'movie' : 'tv');
    if (type != 'movie' && type != 'tv') return null;
    final date = (j['releaseDate'] as String?) ?? (j['firstAirDate'] as String?) ?? '';
    final year = date.length >= 4 ? date.substring(0, 4) : '';
    final mi = j['mediaInfo'] is Map<String, dynamic> ? j['mediaInfo'] as Map<String, dynamic> : null;
    final vote = j['voteAverage'] is num ? (j['voteAverage'] as num).toDouble() : 0.0;
    final title = (j['title'] as String?) ?? (j['name'] as String?) ?? (j['originalTitle'] as String?) ?? (j['originalName'] as String?) ?? 'Untitled';
    return SeerrItem(
      tmdbId: tmdbId,
      mediaType: type,
      title: title,
      year: year,
      overview: (j['overview'] as String?) ?? '',
      rating: vote > 0 ? (vote * 10).round() / 10.0 : 0.0,
      posterPath: j['posterPath'] as String?,
      backdropPath: j['backdropPath'] as String?,
      status: (mi?['status'] as num?)?.toInt() ?? 0,
      jellyfinId: (mi?['jellyfinMediaId'] as String?) ?? '',
    );
  }
}

/// One season from Seerr's TV detail response.
class SeerrSeason {
  const SeerrSeason({required this.seasonNumber, required this.name, this.episodeCount = 0});

  final int seasonNumber;
  final String name;
  final int episodeCount;
}

/// Full detail record returned by `/api/v1/{movie|tv}/{tmdbId}`.
class SeerrDetails {
  const SeerrDetails({
    this.overview = '',
    this.backdropPath,
    this.runtime,
    this.numberOfSeasons,
    this.genres = const [],
    this.status = 0,
    this.jellyfinId = '',
    this.seasonStatus = const {},
    this.seasons = const [],
  });

  final String overview;
  final String? backdropPath;
  final int? runtime;
  final int? numberOfSeasons;
  final List<String> genres;
  final int status;
  final String jellyfinId;
  final Map<int, int> seasonStatus;
  final List<SeerrSeason> seasons;

  String? get backdropUrl => backdropPath != null && backdropPath!.isNotEmpty ? 'https://image.tmdb.org/t/p/w1280$backdropPath' : null;

  factory SeerrDetails.fromJson(Map<String, dynamic> j) {
    final mi = j['mediaInfo'] is Map<String, dynamic> ? j['mediaInfo'] as Map<String, dynamic> : null;
    final seasonStatus = <int, int>{};
    if (mi?['seasons'] is List) {
      for (final ms in mi!['seasons'] as List) {
        if (ms is Map) {
          final num_ = (ms['seasonNumber'] as num?)?.toInt();
          final st = (ms['status'] as num?)?.toInt() ?? 0;
          if (num_ != null && st >= 2) seasonStatus[num_] = st;
        }
      }
    }
    final seasons = <SeerrSeason>[];
    if (j['seasons'] is List) {
      for (final s in j['seasons'] as List) {
        if (s is Map) {
          final num_ = (s['seasonNumber'] as num?)?.toInt() ?? 0;
          if (num_ > 0) {
            seasons.add(SeerrSeason(
              seasonNumber: num_,
              name: (s['name'] as String?) ?? 'Season $num_',
              episodeCount: (s['episodeCount'] as num?)?.toInt() ?? 0,
            ));
          }
        }
      }
    }
    final genres = <String>[
      if (j['genres'] is List)
        for (final g in j['genres'] as List)
          if (g is Map && g['name'] is String) g['name'] as String,
    ];
    return SeerrDetails(
      overview: (j['overview'] as String?) ?? '',
      backdropPath: j['backdropPath'] as String?,
      runtime: (j['runtime'] as num?)?.toInt(),
      numberOfSeasons: (j['numberOfSeasons'] as num?)?.toInt(),
      genres: genres,
      status: (mi?['status'] as num?)?.toInt() ?? 0,
      jellyfinId: (mi?['jellyfinMediaId'] as String?) ?? '',
      seasonStatus: seasonStatus,
      seasons: seasons,
    );
  }
}

/// Warning level for the media drive gauge (`ok` < 82%, `warn` >= 82%, `crit` >= 92%).
enum DriveLevel { ok, warn, crit }

/// Parsed media drive storage usage from Jellyfin `/System/Info/Storage`.
class DriveStorage {
  const DriveStorage({
    required this.usedBytes,
    required this.freeBytes,
    required this.totalBytes,
    required this.pct,
    required this.usedText,
    required this.freeText,
    required this.totalText,
    required this.level,
  });

  final int usedBytes;
  final int freeBytes;
  final int totalBytes;
  final double pct;
  final String usedText;
  final String freeText;
  final String totalText;
  final DriveLevel level;
}

/// Radarr server and quality profile details read from Seerr (`/api/v1/service/radarr`).
class RadarrInfo {
  const RadarrInfo({
    required this.serverId,
    required this.rootFolder,
    required this.defaultProfileId,
    this.profile4kId,
    this.profile4kName = '',
  });

  final int serverId;
  final String rootFolder;
  final int defaultProfileId;
  final int? profile4kId;
  final String profile4kName;

  bool get has4k => profile4kId != null;
}

/// Talks to Seerr for a signed-in [JellyfinClient], and reads live media drive storage from Jellyfin.
class SeerrClient {
  SeerrClient(this.api, {http.Client? httpClient, this.timeout = const Duration(seconds: 12)}) : _http = httpClient ?? http.Client();

  static final Expando<SeerrClient> _byApi = Expando<SeerrClient>('seerr');

  /// The cached [SeerrClient] bound to [api], so `seerrKey` and storage stay cached per session.
  static SeerrClient forApi(JellyfinClient api) => _byApi[api] ??= SeerrClient(api);

  /// Binds a custom [client] (e.g. a mock in tests) to [api].
  static void attach(JellyfinClient api, SeerrClient client) {
    _byApi[api] = client;
  }

  final JellyfinClient api;
  final http.Client _http;
  final Duration timeout;

  String _customUrl = '';
  String _apiKey = '';
  bool _loaded = false;
  DriveStorage? _storageCache;
  DateTime? _storageAt;
  RadarrInfo? _radarrCache;
  final _configChanges = StreamController<void>.broadcast();

  bool get configured => _apiKey.isNotEmpty;
  String get customUrl => _customUrl;
  String get apiKey => _apiKey;
  RadarrInfo? get cachedRadarrInfo => _radarrCache;

  /// Fires whenever Seerr configuration is saved or cleared via [saveConfig] / [clearConfig].
  Stream<void> get configChanges => _configChanges.stream;

  void _notifyConfigChanged() {
    if (!_configChanges.isClosed) _configChanges.add(null);
  }

  /// Translates Seerr's status integer (`2..5`) to badge metadata, or null when unrequested.
  static SeerrStatusMeta? statusMeta(int status) => switch (status) {
    5 => const SeerrStatusMeta('In Library', SeerrStatusKind.available),
    4 => const SeerrStatusMeta('Partial', SeerrStatusKind.partial),
    3 => const SeerrStatusMeta('Requested', SeerrStatusKind.processing),
    2 => const SeerrStatusMeta('Pending', SeerrStatusKind.pending),
    _ => null,
  };

  /// Normalizes a user-supplied Seerr base URL (trims, drops trailing slashes, adds `http://` if missing).
  static String normalizeUrl(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (s.isEmpty) return '';
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(s)) {
      if (s.contains('://')) return '';
      s = 'http://$s';
    }
    final uri = Uri.tryParse(s);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return '';
    return s;
  }

  /// Derives the Seerr base URL from [api.serverUrl] unless `seerrUrl` was set in DisplayPreferences.
  String deriveUrl() {
    if (_customUrl.isNotEmpty) return _customUrl.replaceAll(RegExp(r'/+$'), '');
    final srv = api.serverUrl.replaceAll(RegExp(r'/+$'), '');
    if (srv.isEmpty) return '';
    // Tailscale Funnel (https without explicit port) serves Seerr on :8443
    if (RegExp(r'^https://', caseSensitive: false).hasMatch(srv) && !RegExp(r':\d+$').hasMatch(srv)) {
      return '$srv:8443';
    }
    // LAN or Tailscale IP with :8096 -> swap to :5055
    if (RegExp(r':8096(/|$)').hasMatch(srv)) {
      return srv.replaceFirstMapped(RegExp(r':8096(/|$)'), (m) => ':5055${m[1]}').replaceAll(RegExp(r'/+$'), '');
    }
    return '${srv.replaceAll(RegExp(r':\d+$'), '').replaceAll(RegExp(r'/+$'), '')}:5055';
  }

  /// Loads `seerrKey` and optional `seerrUrl` from Jellyfin DisplayPreferences (`admitone`/`admitone`).
  Future<bool> init() async {
    if (_loaded && _apiKey.isNotEmpty) return true;
    try {
      final rec = await api.displayPreferences('admitone', 'admitone');
      final prefs = rec['CustomPrefs'];
      if (prefs is Map) {
        final key = prefs['seerrKey'];
        final url = prefs['seerrUrl'];
        if (key is String && key.trim().isNotEmpty) _apiKey = key.trim();
        if (url is String && url.trim().isNotEmpty) _customUrl = url.trim();
      }
    } on Object {
      // Keep any previously loaded config and report false if still unconfigured.
    } finally {
      _loaded = true;
    }
    return _apiKey.isNotEmpty;
  }

  /// Auto-detects whether Seerr / Jellyseerr is responding at [baseUrl] (`GET /api/v1/status`, 4s timeout).
  Future<bool> probeStatus(String baseUrl) async {
    final clean = normalizeUrl(baseUrl);
    if (clean.isEmpty) return false;
    try {
      final res = await _sendRaw(
        'GET',
        '$clean/api/v1/status',
        requestTimeout: const Duration(seconds: 4),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) return false;
      final text = res.text.trim();
      if (text.isEmpty) return true;
      return jsonDecode(text) is Map;
    } on Object {
      return false;
    }
  }

  /// Validates [baseUrl] + [apiKey] against `GET /api/v1/settings/main`, returning `null` on 200 OK
  /// or a friendly error message on failure.
  Future<String?> testConnection(String baseUrl, String apiKey) async {
    final cleanBase = normalizeUrl(baseUrl);
    if (cleanBase.isEmpty) {
      return 'Enter a valid Seerr / Jellyseerr URL (e.g. http://192.168.0.10:5055).';
    }
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) return 'Enter your Seerr API key.';

    final ({int statusCode, String text}) res;
    try {
      res = await _sendRaw(
        'GET',
        '$cleanBase/api/v1/settings/main',
        headers: {'X-Api-Key': cleanKey},
      );
    } on TimeoutException {
      return 'Seerr took too long to respond at $cleanBase.';
    } on SocketException {
      return "Can't reach Seerr at $cleanBase.";
    } on http.ClientException {
      return "Can't reach Seerr at $cleanBase.";
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final text = res.text.trim();
      if (text.isNotEmpty) {
        try {
          final decoded = jsonDecode(text);
          if (decoded is! Map && decoded is! List) {
            return 'Unexpected response from $cleanBase — check the URL.';
          }
        } on FormatException {
          return 'Unexpected response from $cleanBase — check the URL.';
        }
      }
      return null;
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      return 'Invalid Seerr API key (check Seerr → Settings → General → API Key).';
    }
    if (res.statusCode == 404) {
      return 'Seerr API not found at $cleanBase — check the URL.';
    }
    var msg = 'Seerr returned HTTP ${res.statusCode}.';
    try {
      final decoded = jsonDecode(res.text);
      if (decoded is Map && decoded['message'] is String && (decoded['message'] as String).isNotEmpty) {
        msg = decoded['message'] as String;
      }
    } on Object {
      // Keep status message.
    }
    return msg;
  }

  /// Updates in-memory Seerr config and persists `seerrUrl` / `seerrKey` into Jellyfin's
  /// `DisplayPreferences/admitone` (`CustomPrefs`), preserving existing keys such as theme settings.
  Future<void> saveConfig(String url, String apiKey) async {
    final cleanUrl = url.trim().isEmpty ? '' : normalizeUrl(url);
    final cleanKey = apiKey.trim();
    await _updateDisplayPrefs((prefs) {
      if (cleanUrl.isNotEmpty) {
        prefs['seerrUrl'] = cleanUrl;
      } else {
        prefs.remove('seerrUrl');
      }
      if (cleanKey.isNotEmpty) {
        prefs['seerrKey'] = cleanKey;
      } else {
        prefs.remove('seerrKey');
      }
    });
    _customUrl = cleanUrl;
    _apiKey = cleanKey;
    _loaded = true;
    _radarrCache = null;
    _notifyConfigChanged();
  }

  /// Clears in-memory Seerr config and removes `seerrUrl` / `seerrKey` from Jellyfin's
  /// `DisplayPreferences/admitone` (`CustomPrefs`), preserving all other keys such as theme settings.
  Future<void> clearConfig() async {
    await _updateDisplayPrefs((prefs) {
      prefs.remove('seerrUrl');
      prefs.remove('seerrKey');
    });
    _customUrl = '';
    _apiKey = '';
    _loaded = true;
    _radarrCache = null;
    _notifyConfigChanged();
  }

  Future<void> _updateDisplayPrefs(void Function(Map<String, dynamic> prefs) mutate) async {
    final existing = await api.displayPreferences('admitone', 'admitone');
    final record = Map<String, dynamic>.of(existing);
    final rawPrefs = record['CustomPrefs'];
    final prefs = <String, dynamic>{
      if (rawPrefs is Map)
        for (final entry in rawPrefs.entries) '${entry.key}': entry.value,
    };
    mutate(prefs);
    record['CustomPrefs'] = prefs;
    record['Id'] ??= 'admitone';
    record['Client'] ??= 'admitone';
    await api.updateDisplayPreferences('admitone', 'admitone', record);
  }

  Future<({int statusCode, String text})> _sendRaw(
    String method,
    String fullUrl, {
    Map<String, String> headers = const {},
    Object? body,
    Duration? requestTimeout,
  }) async {
    final uri = Uri.parse(fullUrl);
    final request = http.Request(method, uri)..headers['Accept'] = 'application/json';
    request.headers.addAll(headers);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final effectiveTimeout = requestTimeout ?? timeout;
    final streamed = await _http.send(request).timeout(effectiveTimeout);
    final bytes = await streamed.stream.toBytes().timeout(effectiveTimeout);
    return (
      statusCode: streamed.statusCode,
      text: bytes.isEmpty ? '' : utf8.decode(bytes, allowMalformed: true),
    );
  }

  Future<Object?> _req(String method, String path, {Object? body}) async {
    await init();
    final base = deriveUrl();
    if (base.isEmpty) throw SeerrException('config', 'No server configured.');
    if (_apiKey.isEmpty) throw SeerrException('config', 'Seerr key not configured.');

    final ({int statusCode, String text}) res;
    try {
      res = await _sendRaw(
        method,
        '$base/api/v1$path',
        headers: {'X-Api-Key': _apiKey},
        body: body,
      );
    } on TimeoutException {
      throw SeerrException('timeout', 'Seerr took too long to answer.');
    } on SocketException {
      throw SeerrException('network', "Can't reach Seerr at $base");
    } on http.ClientException {
      throw SeerrException('network', "Can't reach Seerr at $base");
    }

    final text = res.text;
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (text.isEmpty) return null;
      try {
        return jsonDecode(text);
      } on FormatException {
        throw SeerrException('data', 'Unexpected Seerr response.', statusCode: res.statusCode);
      }
    }
    var msg = 'Seerr error (${res.statusCode})';
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map && decoded['message'] is String && (decoded['message'] as String).isNotEmpty) {
        msg = decoded['message'] as String;
      }
    } on Object {
      // Keep default status message.
    }
    throw SeerrException('http', msg, statusCode: res.statusCode);
  }

  Future<List<SeerrItem>> _listNorm(String path, [String? fallbackType]) async {
    final d = await _req('GET', path);
    if (d is! Map<String, dynamic>) return const [];
    final results = d['results'];
    if (results is! List) return const [];
    return [
      for (final x in results)
        if (x is Map<String, dynamic>) ?SeerrItem.fromJson(x, fallbackType),
    ];
  }

  Future<List<SeerrItem>> movies() => _listNorm('/discover/movies?page=1', 'movie');
  Future<List<SeerrItem>> tv() => _listNorm('/discover/tv?page=1', 'tv');
  Future<List<SeerrItem>> trending() => _listNorm('/discover/trending?page=1');
  Future<List<SeerrItem>> movieGenre(int id) => _listNorm('/discover/movies/genre/$id?page=1', 'movie');
  Future<List<SeerrItem>> tvGenre(int id) => _listNorm('/discover/tv/genre/$id?page=1', 'tv');
  Future<List<SeerrItem>> upcoming() => _listNorm('/discover/movies/upcoming?page=1', 'movie');

  Future<List<SeerrItem>> requests() async {
    final d = await _req('GET', '/request?take=20&skip=0&sort=added');
    if (d is! Map<String, dynamic>) return const [];
    final results = d['results'];
    if (results is! List) return const [];
    final seen = <String>{};
    final picks = <(String, int)>[];
    for (final r in results) {
      if (r is! Map) continue;
      final m = r['media'];
      if (m is! Map) continue;
      final tmdbId = (m['tmdbId'] as num?)?.toInt();
      final mediaType = m['mediaType'];
      if (tmdbId == null || mediaType is! String || (mediaType != 'movie' && mediaType != 'tv')) continue;
      if (!seen.add('$mediaType:$tmdbId')) continue;
      picks.add((mediaType, tmdbId));
      if (picks.length >= 12) break;
    }
    final items = await Future.wait([
      for (final (mediaType, tmdbId) in picks)
        _req('GET', '/$mediaType/$tmdbId').then<SeerrItem?>(
          (det) => det is Map<String, dynamic> ? SeerrItem.fromJson(det, mediaType) : null,
          onError: (_) => null,
        ),
    ]);
    return [for (final it in items) ?it];
  }

  Future<List<SeerrItem>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    return _listNorm('/search?query=${Uri.encodeQueryComponent(q)}&page=1');
  }

  Future<SeerrDetails> details(String mediaType, int tmdbId) async {
    final type = mediaType == 'tv' ? 'tv' : 'movie';
    final d = await _req('GET', '/$type/$tmdbId');
    return d is Map<String, dynamic> ? SeerrDetails.fromJson(d) : const SeerrDetails();
  }

  Future<List<SeerrItem>> recommendations(String mediaType, int tmdbId) {
    final type = mediaType == 'tv' ? 'tv' : 'movie';
    return _listNorm('/$type/$tmdbId/recommendations?page=1', type);
  }

  /// Fetches Radarr server & quality profiles (`GET /api/v1/service/radarr` -> `/service/radarr/{id}`),
  /// cached in memory for this session. Detects `defaultProfileId` and any `4k`/`2160` profile.
  Future<RadarrInfo?> radarrInfo() async {
    if (_radarrCache != null) return _radarrCache;
    try {
      final list = await _req('GET', '/service/radarr');
      if (list is! List || list.isEmpty) return null;
      Map? srv;
      for (final item in list) {
        if (item is Map && item['isDefault'] == true) {
          srv = item;
          break;
        }
      }
      srv ??= list.whereType<Map>().firstOrNull;
      final serverId = (srv?['id'] as num?)?.toInt();
      if (srv == null || serverId == null) return null;

      final det = await _req('GET', '/service/radarr/$serverId');
      if (det is! Map) return null;
      final srvObj = det['server'] is Map ? det['server'] as Map : null;
      final profiles = det['profiles'] is List ? det['profiles'] as List : const [];
      Map? p4k;
      for (final p in profiles) {
        if (p is Map) {
          final name = (p['name'] as String?) ?? '';
          if (RegExp(r'4k|2160', caseSensitive: false).hasMatch(name) && p['id'] is num) {
            p4k = p;
            break;
          }
        }
      }
      final rootFolder = (srvObj?['activeDirectory'] as String?) ?? (srv['activeDirectory'] as String?) ?? '';
      final defaultProfileId = (srvObj?['activeProfileId'] as num?)?.toInt() ?? (srv['activeProfileId'] as num?)?.toInt() ?? 4;
      _radarrCache = RadarrInfo(
        serverId: serverId,
        rootFolder: rootFolder,
        defaultProfileId: defaultProfileId,
        profile4kId: (p4k?['id'] as num?)?.toInt(),
        profile4kName: (p4k?['name'] as String?) ?? '',
      );
      return _radarrCache;
    } on Object {
      return null;
    }
  }

  Future<void> requestMovie(int tmdbId, {int? profileId, int? serverId, String? rootFolder}) async {
    await _req(
      'POST',
      '/request',
      body: {
        'mediaType': 'movie',
        'mediaId': tmdbId,
        'profileId': ?profileId,
        'serverId': ?serverId,
        if (rootFolder != null && rootFolder.isNotEmpty) 'rootFolder': rootFolder,
      },
    );
  }

  Future<void> requestTv(int tmdbId, List<int> seasons) async {
    await _req('POST', '/request', body: {'mediaType': 'tv', 'mediaId': tmdbId, 'seasons': seasons});
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 GB';
    const tbSize = 1099511627776;
    const gbSize = 1073741824;
    final tb = bytes / tbSize;
    if (tb >= 1) return '${tb.toStringAsFixed(2)} TB';
    return '${(bytes / gbSize).round()} GB';
  }

  /// Reads live media drive capacity from Jellyfin (`GET /System/Info/Storage`), cached for 30 s.
  Future<DriveStorage?> storage(JellyfinClient jellyfinApi, {bool force = false}) async {
    final now = DateTime.now();
    if (!force && _storageCache != null && _storageAt != null && now.difference(_storageAt!) < const Duration(seconds: 30)) {
      return _storageCache;
    }
    try {
      final d = await jellyfinApi.systemStorage();
      Map<String, dynamic>? folder;
      final libs = d['Libraries'];
      if (libs is List) {
        for (final lib in libs) {
          if (lib is! Map) continue;
          final folders = lib['Folders'];
          if (folders is! List) continue;
          for (final f in folders) {
            if (f is Map<String, dynamic> && f['FreeSpace'] != null && f['UsedSpace'] != null) {
              folder = f;
              break;
            }
          }
          if (folder != null) break;
        }
      }
      if (folder == null && d['TranscodingTempFolder'] is Map<String, dynamic>) {
        final t = d['TranscodingTempFolder'] as Map<String, dynamic>;
        if (t['UsedSpace'] != null && t['FreeSpace'] != null) folder = t;
      }
      if (folder == null) return null;
      final used = (folder['UsedSpace'] as num?)?.toInt() ?? 0;
      final free = (folder['FreeSpace'] as num?)?.toInt() ?? 0;
      final total = used + free;
      final pct = total > 0 ? ((used / total) * 1000).round() / 10.0 : 0.0;
      final level = pct >= 92 ? DriveLevel.crit : (pct >= 82 ? DriveLevel.warn : DriveLevel.ok);
      final parsed = DriveStorage(
        usedBytes: used,
        freeBytes: free,
        totalBytes: total,
        pct: pct,
        usedText: formatBytes(used),
        freeText: formatBytes(free),
        totalText: formatBytes(total),
        level: level,
      );
      _storageCache = parsed;
      _storageAt = now;
      return parsed;
    } on Object {
      return null;
    }
  }
}
