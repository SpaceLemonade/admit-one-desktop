/// A small Jellyfin client: only the calls the Admit One app makes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'session.dart';

/// A request the server answered with an error status.
class JellyfinException implements Exception {
  JellyfinException(this.statusCode, this.method, this.path, [this.body = '']);

  final int statusCode;
  final String method;
  final String path;
  final String body;

  bool get isUnauthorized => statusCode == 401 || statusCode == 403;

  @override
  String toString() => 'JellyfinException: $method $path -> $statusCode${body.isEmpty ? '' : ' ($body)'}';
}

/// Talks to one Jellyfin server as one user.
///
/// Every method that needs a user requires [isSignedIn]; [authenticateByName] or [withSession]
/// provide that. Nothing here caches: callers decide what to keep.
class JellyfinClient {
  JellyfinClient({
    required String serverUrl,
    required this.deviceId,
    this.clientName = 'Admit One',
    String? deviceName,
    this.version = '1.0.0',
    this.accessToken,
    this.userId,
    this.userName,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
  })  : serverUrl = serverUrl.replaceAll(RegExp(r'/+$'), ''),
        deviceName = deviceName ?? defaultDeviceName,
        _http = httpClient ?? http.Client();

  /// A client for a saved [session].
  factory JellyfinClient.withSession(Session session, {required String deviceId, http.Client? httpClient}) =>
      JellyfinClient(serverUrl: session.serverUrl, deviceId: deviceId, accessToken: session.accessToken, userId: session.userId, userName: session.userName, httpClient: httpClient);

  /// How this app is listed to the user's other devices (in "Play on…" lists, and on the server's
  /// dashboard). The TV app calls itself "Admit One (TV)".
  /// A computer goes by its own name ("Admit One (den-pc)"), so two of them are told apart; a
  /// phone, which has no such name to read, is "Admit One (Phone)".
  static final defaultDeviceName = Platform.isAndroid || Platform.isIOS ? 'Admit One (Phone)' : 'Admit One (${localDeviceName()})';

  /// This machine's host name, made safe for a header (plain ASCII, no quotes); "Computer" when
  /// it cannot be read.
  static String localDeviceName() {
    String name;
    try {
      name = Platform.localHostname;
    } on Object {
      name = '';
    }
    name = name.replaceAll(RegExp(r'[^\x20-\x7E]|["\\,]'), '').trim();
    return name.isEmpty ? 'Computer' : name;
  }

  /// The fields the list screens ask for with every item.
  static const List<String> defaultFields = ['Overview', 'Genres', 'MediaStreams', 'ProductionYear', 'OfficialRating', 'RunTimeTicks', 'RemoteTrailers'];

  final String serverUrl;
  final String deviceId;
  final String clientName;

  /// How this device is listed on the server: [defaultDeviceName] unless one is given.
  final String deviceName;
  final String version;
  final Duration timeout;
  final http.Client _http;

  String? accessToken;
  String? userId;

  /// The signed-in user's name, when known (for display only).
  String? userName;

  bool get isSignedIn => (accessToken?.isNotEmpty ?? false) && (userId?.isNotEmpty ?? false);

  /// The session to save after signing in.
  Session? get session => isSignedIn ? Session(serverUrl: serverUrl, userId: userId!, accessToken: accessToken!, userName: userName) : null;

  void close() {
    _http.close();
    _changes.close();
  }

  final _changes = StreamController<UserDataChange>.broadcast();

  /// Announces each change this client makes to the user's favourites or watched marks, so
  /// lists built from them (My List, rows that hide watched titles) can reload.
  Stream<UserDataChange> get userDataChanges => _changes.stream;

  void _changed(UserDataChange c) {
    if (!_changes.isClosed) _changes.add(c);
  }

  // ---------------------------------------------------------------------------------------------
  // plumbing

  String get _authorization {
    String q(String v) => v.replaceAll('"', "'");
    final parts = ['Client="${q(clientName)}"', 'Device="${q(deviceName)}"', 'DeviceId="${q(deviceId)}"', 'Version="${q(version)}"', if (accessToken?.isNotEmpty ?? false) 'Token="${q(accessToken!)}"'];
    return 'MediaBrowser ${parts.join(', ')}';
  }

  Map<String, String> get _headers => {'Authorization': _authorization, 'Accept': 'application/json'};

  String get _user {
    final u = userId;
    if (u == null || u.isEmpty) throw StateError('Not signed in: this call needs a user id');
    return u;
  }

  /// Whether [path] is one of the app's own addresses on the server. Ids from the server, or from
  /// another device's command, are put into paths; one that isn't really an id ("../Users/...", or
  /// carrying ?, # or an escape) would aim the request, with this user's key, somewhere else.
  static bool isSafePath(String path) =>
      path.startsWith('/') && !path.contains(RegExp(r'[?#%\\\s]')) && !path.split('/').any((s) => s == '.' || s == '..');

  /// The most a reply may hold. A library's longest list is a few megabytes; anything near this is
  /// a broken or hostile server, and reading it all would exhaust the phone's memory.
  static const maxReplyBytes = 64 << 20;

  Uri _uri(String path, [Map<String, Object?> query = const {}]) {
    if (!isSafePath(path)) throw ArgumentError.value(path, 'path', 'not an address of this app');
    final q = <String, String>{};
    query.forEach((k, v) {
      if (v == null) return;
      if (v is Iterable) {
        if (v.isNotEmpty) q[k] = v.join(',');
      } else {
        q[k] = '$v';
      }
    });
    final base = Uri.parse('$serverUrl$path');
    return q.isEmpty ? base : base.replace(queryParameters: q);
  }

  /// Where replies to read-only requests are kept between runs; null (the default) keeps nothing.
  ResponseCache? responseCache;

  /// Runs [body] answering its read-only requests from [responseCache] where a saved reply exists,
  /// and from the server otherwise. The bool is true when every request was answered from the cache
  /// (so the caller knows the result may be out of date and can fetch a fresh one afterwards).
  Future<(T, bool)> fromCache<T>(Future<T> Function() body) async {
    final use = _CacheUse();
    final value = await runZoned(body, zoneValues: {_cacheFirst: use});
    return (value, use.asked && !use.missed);
  }

  static final Object _cacheFirst = Object();

  /// [keep] false leaves a read-only request out of [responseCache] (its address holds a secret).
  Future<Object?> _send(String method, String path, {Map<String, Object?> query = const {}, Object? body, bool keep = true}) async {
    final uri = _uri(path, query);
    final cache = method == 'GET' && keep ? responseCache : null;
    // The signed-in user is part of the key: the same address answers differently per user.
    final cacheKey = cache == null ? null : '${userId ?? ''} $uri';
    final use = Zone.current[_cacheFirst];
    if (cache != null && use is _CacheUse) {
      use.asked = true;
      final saved = cache.read(cacheKey!);
      if (saved != null) {
        try {
          return jsonDecode(saved);
        } on FormatException {
          // a damaged entry: fall through to the server
        }
      }
      use.missed = true;
    }
    final request = http.Request(method, uri)..headers.addAll(_headers);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final int status;
    final List<int> bytes;
    try {
      final streamed = await _http.send(request).timeout(timeout);
      status = streamed.statusCode;
      bytes = await _readCapped(streamed.stream, maxReplyBytes).timeout(timeout);
    } on SocketException catch (e) {
      throw JellyfinException(0, method, path, 'cannot reach the server: ${e.message}');
    } on _TooLarge {
      throw JellyfinException(0, method, path, 'the reply was larger than $maxReplyBytes bytes');
    }
    if (status < 200 || status >= 300) {
      final body = utf8.decode(bytes, allowMalformed: true);
      final text = body.length > 300 ? '${body.substring(0, 300)}...' : body;
      throw JellyfinException(status, method, path, text);
    }
    if (bytes.isEmpty) return null;
    final text = utf8.decode(bytes);
    final decoded = jsonDecode(text);
    if (cache != null) cache.write(cacheKey!, text);
    return decoded;
  }

  /// Reads [stream] whole, giving up once it passes [limit] bytes.
  static Future<List<int>> _readCapped(Stream<List<int>> stream, int limit) async {
    final out = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      out.add(chunk);
      if (out.length > limit) throw const _TooLarge();
    }
    return out.takeBytes();
  }

  Future<Map<String, dynamic>> _getMap(String path, [Map<String, Object?> query = const {}]) async {
    final r = await _send('GET', path, query: query);
    return r is Map<String, dynamic> ? r : const {};
  }

  Future<List<BaseItem>> _getItemList(String path, [Map<String, Object?> query = const {}]) async {
    final r = await _send('GET', path, query: query);
    if (r is List) return [for (final e in r) if (e is Map<String, dynamic>) BaseItem.fromJson(e)];
    if (r is Map<String, dynamic>) return ItemsResult.fromJson(r).items;
    return const [];
  }

  // ---------------------------------------------------------------------------------------------
  // server and sign-in

  /// Storage usage reported by the server (`/System/Info/Storage`).
  Future<Map<String, dynamic>> systemStorage() => _getMap('/System/Info/Storage');

  /// Name and version of the server; works before signing in. Throws when it cannot be reached.
  Future<Map<String, dynamic>> publicSystemInfo() => _getMap('/System/Info/Public');

  /// Users the server shows on its sign-in screen (may be empty if it hides them).
  Future<List<PublicUser>> publicUsers() async {
    final r = await _send('GET', '/Users/Public');
    return r is List ? [for (final e in r) if (e is Map<String, dynamic>) PublicUser.fromJson(e)] : const [];
  }

  /// Signs in with a name and password and keeps the token and user id on this client.
  Future<AuthResult> authenticateByName(String username, String password) async {
    final r = await _send('POST', '/Users/AuthenticateByName', body: {'Username': username, 'Pw': password});
    return _signedIn(r, '/Users/AuthenticateByName', fallbackName: username);
  }

  AuthResult _signedIn(Object? reply, String path, {String? fallbackName}) {
    final result = AuthResult.fromJson(reply is Map<String, dynamic> ? reply : const {});
    if (result.accessToken.isEmpty || result.userId.isEmpty) throw JellyfinException(0, 'POST', path, 'no token in the reply');
    accessToken = result.accessToken;
    userId = result.userId;
    userName = result.userName.isEmpty ? fallbackName : result.userName;
    return result;
  }

  // Quick Connect: signing a device in without typing a password on it. The new device shows a
  // code; a device already signed in approves that code; the new device is then let in.

  /// Whether the server allows Quick Connect; works before signing in.
  Future<bool> quickConnectEnabled() async => await _send('GET', '/QuickConnect/Enabled', keep: false) == true;

  /// Starts a Quick Connect sign-in for this device and returns the code to show.
  Future<QuickConnect> quickConnectInitiate() async {
    final r = await _send('POST', '/QuickConnect/Initiate');
    final q = QuickConnect.fromJson(r is Map<String, dynamic> ? r : const {});
    if (q.secret.isEmpty || q.code.isEmpty) throw JellyfinException(0, 'POST', '/QuickConnect/Initiate', 'no code in the reply');
    return q;
  }

  /// Where the sign-in started by [quickConnectInitiate] stands. The server answers 404 once the
  /// code has run out.
  Future<QuickConnect> quickConnectState(String secret) async {
    final r = await _send('GET', '/QuickConnect/Connect', query: {'secret': secret}, keep: false);
    return QuickConnect.fromJson(r is Map<String, dynamic> ? r : const {});
  }

  /// Finishes a Quick Connect sign-in that has been approved: keeps the token and user id here.
  Future<AuthResult> authenticateWithQuickConnect(String secret) async {
    final r = await _send('POST', '/Users/AuthenticateWithQuickConnect', body: {'Secret': secret});
    return _signedIn(r, '/Users/AuthenticateWithQuickConnect');
  }

  /// Approves the [code] another device is showing, signing it in as this user. The server
  /// answers 404 when no device is waiting with that code.
  Future<void> quickConnectAuthorize(String code) async {
    final r = await _send('POST', '/QuickConnect/Authorize', query: {'code': code, 'userId': _user});
    if (r == false) throw JellyfinException(404, 'POST', '/QuickConnect/Authorize', 'not approved');
  }

  /// The signed-in user's settings as the server keeps them (Jellyfin's UserConfiguration: audio
  /// and subtitle language, subtitle mode, next-episode autoplay and more), exactly as sent.
  Future<Map<String, dynamic>> userConfiguration() async {
    final user = await _getMap('/Users/$_user');
    final config = user['Configuration'];
    if (config is! Map<String, dynamic>) throw JellyfinException(0, 'GET', '/Users/$_user', 'no settings in the reply');
    return config;
  }

  /// Replaces the user's settings on the server. The server keeps nothing that is left out, so
  /// send what [userConfiguration] returned with only the wanted values changed.
  Future<void> updateUserConfiguration(Map<String, dynamic> configuration) => _postForUser('Configuration', configuration);

  /// One of the signed-in user's display-preferences records ([id] for [client]), exactly as
  /// sent. The server answers with an empty record when there is none yet.
  Future<Map<String, dynamic>> displayPreferences(String id, String client) => _getMap('/DisplayPreferences/$id', {'userId': _user, 'client': client});

  /// Replaces that record. Send what [displayPreferences] returned with only the wanted values changed.
  Future<void> updateDisplayPreferences(String id, String client, Map<String, dynamic> record) async {
    await _send('POST', '/DisplayPreferences/$id', query: {'userId': _user, 'client': client}, body: record);
  }

  /// Reads [displayPreferences], mutates its `CustomPrefs` map, and writes the record back while
  /// preserving unrelated fields (such as sort order or other app keys).
  Future<void> patchDisplayPreferences(String id, String client, void Function(Map<String, dynamic> prefs) mutate) async {
    final existing = await displayPreferences(id, client);
    final record = Map<String, dynamic>.of(existing);
    final rawPrefs = record['CustomPrefs'];
    final prefs = <String, dynamic>{
      if (rawPrefs is Map)
        for (final entry in rawPrefs.entries) '${entry.key}': entry.value,
    };
    mutate(prefs);
    record['CustomPrefs'] = prefs;
    record['Id'] ??= id;
    record['Client'] ??= client;
    await updateDisplayPreferences(id, client, record);
  }

  /// Changes the signed-in user's password. A wrong [current] password is refused by the server
  /// ([JellyfinException.isUnauthorized]). The server signs the account's other devices out.
  Future<void> changePassword({required String current, required String next}) => _postForUser('Password', {'CurrentPw': current, 'NewPw': next});

  /// POST /Users/[what]?userId=…, or /Users/{id}/[what] on a server from before that address existed.
  Future<void> _postForUser(String what, Object body) async {
    try {
      await _send('POST', '/Users/$what', query: {'userId': _user}, body: body);
    } on JellyfinException catch (e) {
      if (e.statusCode != 404 && e.statusCode != 405) rethrow;
      await _send('POST', '/Users/$_user/$what', body: body);
    }
  }

  /// Ends this session on the server and forgets the token.
  Future<void> signOut() async {
    try {
      await _send('POST', '/Sessions/Logout');
    } finally {
      accessToken = null;
      userId = null;
      userName = null;
    }
  }

  // ---------------------------------------------------------------------------------------------
  // browsing

  /// The user's libraries (Movies, Shows, Genres). [includeHidden] also returns libraries hidden
  /// from the home screen, such as Intros.
  Future<List<BaseItem>> userViews({bool includeHidden = false}) =>
      _getItemList('/UserViews', {'userId': _user, if (includeHidden) 'includeHidden': true});

  /// Items under [parentId], or across the whole library when it is null and [recursive] is true.
  /// [lean] leaves out each item's pictures and what the user has done with it: much less for the
  /// server to work out when a long list is only wanted for its names and ids.
  Future<ItemsResult> items({
    String? parentId,
    List<String> includeItemTypes = const [],
    List<SortBy> sortBy = const [],
    bool descending = false,
    int? limit,
    int? startIndex,
    bool recursive = false,
    List<String> fields = defaultFields,
    List<String> genres = const [],
    String? searchTerm,
    bool? isFavorite,
    bool? isPlayed,
    List<String> ids = const [],
    List<String> personIds = const [],
    List<int> years = const [],
    double? minCommunityRating,
    bool lean = false,
  }) async =>
      ItemsResult.fromJson(await _getMap('/Items', {
        'userId': _user,
        'parentId': parentId,
        'includeItemTypes': includeItemTypes,
        'sortBy': [for (final s in sortBy) s.apiName],
        if (sortBy.isNotEmpty) 'sortOrder': descending ? 'Descending' : 'Ascending',
        'limit': limit,
        'startIndex': startIndex,
        if (recursive) 'recursive': true,
        'fields': fields,
        'genres': genres.isEmpty ? null : genres.join('|'),
        'searchTerm': searchTerm,
        'isFavorite': isFavorite,
        'isPlayed': isPlayed,
        'ids': ids,
        'personIds': personIds,
        'years': years.isEmpty ? null : years.join(','),
        'minCommunityRating': minCommunityRating,
        if (lean) 'enableUserData': false,
        if (lean) 'enableImages': false,
        'enableTotalRecordCount': true,
      }));

  /// Jellyfin's own genres (the ones read from each title's metadata), by name. Narrow them to
  /// one library with [parentId] or to kinds of title with [includeItemTypes] (e.g. `['Movie']`),
  /// so only genres that have such titles come back. Each has an id, a name and maybe a Primary
  /// image; list a genre's titles with `items(genres: [name], recursive: true, ...)`.
  Future<List<BaseItem>> genres({String? parentId, List<String> includeItemTypes = const [], int? limit}) =>
      _getItemList('/Genres', {'userId': _user, 'parentId': parentId, 'includeItemTypes': includeItemTypes, 'sortBy': 'SortName', 'sortOrder': 'Ascending', 'limit': limit});

  /// What the server's film catalogue (TMDb) calls the film collection with id [tmdbId], and its
  /// poster there; null when the catalogue has nothing. The server does the asking, so the app
  /// needs no catalogue account of its own. Throws when the server refuses or cannot be reached.
  Future<RemoteMatch?> boxSetLookup({required String tmdbId}) async {
    final r = await _send('POST', '/Items/RemoteSearch/BoxSet', body: {
      'SearchInfo': {
        'ProviderIds': {'Tmdb': tmdbId},
      },
    });
    if (r is! List) return null;
    return r.whereType<Map<String, dynamic>>().map(RemoteMatch.fromJson).nonNulls.firstOrNull;
  }

  /// Posters the server's owner has chosen for film collections, by the series' id in the film
  /// catalogue (TMDb). They are plain files kept beside the server's web pages, in
  /// `/web/admit-one/collection-art/`, with an `index.json` listing them:
  /// `{"posters": {"8945": {"file": "8945.jpg", "v": "<changes when the picture does>"}}}`.
  /// Empty when the server has none (most don't).
  Future<Map<String, Uri>> collectionArt() async {
    const folder = '/web/admit-one/collection-art';
    final Object? index;
    try {
      index = await _send('GET', '$folder/index.json');
    } on JellyfinException catch (e) {
      if (e.statusCode == 404) return const {};
      rethrow;
    } on FormatException {
      return const {}; // something else answers at that address
    }
    final posters = index is Map<String, dynamic> ? index['posters'] : null;
    if (posters is! Map<String, dynamic>) return const {};
    return {
      for (final MapEntry(key: id, value: poster) in posters.entries)
        if (poster is Map<String, dynamic> && poster['file'] is String)
          id: _uri('$folder/${poster['file']}', {'v': poster['v']}),
    };
  }

  /// Recently added items, newest first, optionally within one library.
  Future<List<BaseItem>> latest({String? parentId, List<String> includeItemTypes = const [], int limit = 20, List<String> fields = defaultFields}) =>
      _getItemList('/Items/Latest', {'userId': _user, 'parentId': parentId, 'includeItemTypes': includeItemTypes, 'limit': limit, 'fields': fields});

  /// Continue Watching: items stopped partway through.
  /// [parentId] narrows it to one library or one show.
  Future<ItemsResult> resume({int limit = 20, String? parentId, List<String> fields = defaultFields}) async =>
      ItemsResult.fromJson(await _getMap('/UserItems/Resume', {'userId': _user, 'limit': limit, 'parentId': parentId, 'mediaTypes': 'Video', 'fields': fields}));

  /// The next unwatched episode of each show in progress.
  Future<ItemsResult> nextUp({int limit = 20, String? seriesId, List<String> fields = defaultFields}) async =>
      ItemsResult.fromJson(await _getMap('/Shows/NextUp', {'userId': _user, 'limit': limit, 'seriesId': seriesId, 'fields': fields}));

  /// One item with everything the title page and the player need.
  Future<BaseItem> item(String itemId, {List<String> fields = const ['MediaSources', 'MediaStreams', 'Overview', 'Genres', 'RemoteTrailers', 'Chapters']}) async =>
      BaseItem.fromJson(await _getMap('/Items/$itemId', {'userId': _user, 'fields': fields}));

  /// The stretches of [itemId] the server has marked (intro, credits, recap, preview, commercial),
  /// in order. Empty when nothing is marked or the server has no segment support.
  Future<List<MediaSegment>> mediaSegments(String itemId) async {
    final r = await _getMap('/MediaSegments/$itemId');
    final items = r['Items'];
    return [
      for (final s in (items is List ? items : const []).whereType<Map<String, dynamic>>()) MediaSegment.fromJson(s),
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  /// Seasons of a show.
  Future<List<BaseItem>> seasons(String seriesId, {List<String> fields = defaultFields}) =>
      _getItemList('/Shows/$seriesId/Seasons', {'userId': _user, 'fields': fields});

  /// Episodes of a show, optionally one season.
  Future<List<BaseItem>> episodes(String seriesId, {String? seasonId, List<String> fields = defaultFields}) =>
      _getItemList('/Shows/$seriesId/Episodes', {'userId': _user, 'seasonId': seasonId, 'fields': fields});

  /// Items like this one ("More like this").
  Future<List<BaseItem>> similar(String itemId, {int limit = 12, List<String> fields = defaultFields}) =>
      _getItemList('/Items/$itemId/Similar', {'userId': _user, 'limit': limit, 'fields': fields});

  /// Trailer files stored beside the item on the server.
  Future<List<BaseItem>> localTrailers(String itemId) => _getItemList('/Items/$itemId/LocalTrailers', {'userId': _user});

  /// Search across films, shows, episodes, people and genre collections.
  Future<ItemsResult> search(String term, {List<String> includeItemTypes = const ['Movie', 'Series', 'Episode', 'BoxSet', 'Person'], int limit = 30}) =>
      items(searchTerm: term, includeItemTypes: includeItemTypes, recursive: true, limit: limit);

  /// One clip, picked at random, from the hidden "Intros" library: the theatre bumper the TV app
  /// plays before a film that starts from the beginning. Null when there is no such library.
  Future<BaseItem?> randomIntro({String libraryName = 'Intros'}) async {
    final views = await userViews(includeHidden: true);
    final library = views.where((v) => v.name.toLowerCase() == libraryName.toLowerCase()).firstOrNull;
    if (library == null) return null;
    final result = await items(parentId: library.id, recursive: true, includeItemTypes: const ['Video', 'Movie'], sortBy: const [SortBy.random], limit: 1, fields: const ['MediaSources', 'MediaStreams']);
    return result.items.firstOrNull;
  }

  // ---------------------------------------------------------------------------------------------
  // playback

  /// Asks the server how to play [itemId]. The reply's play session id goes into the reports.
  ///
  /// With [maxStreamingBitrate] (bits per second) the server is held to that rate: a file above
  /// it comes back with a `transcodingUrl` (see [transcodeUrl]) for a converted stream, a file
  /// within it is still played directly. Null means no limit: the original file. [maxHeight]
  /// (pixels, e.g. 720) also limits the picture size: a larger picture is converted down to it,
  /// so a quality named after a picture size delivers that size. Turning off
  /// [enableDirectPlay] and [enableDirectStream] forces conversion.
  Future<PlaybackInfo> playbackInfo(
    String itemId, {
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? startTimeTicks,
    int? maxStreamingBitrate,
    int? maxHeight,
    bool enableDirectPlay = true,
    bool enableDirectStream = true,
    Map<String, dynamic>? profile,
  }) async {
    final r = await _send('POST', '/Items/$itemId/PlaybackInfo', body: {
      'UserId': _user,
      'MediaSourceId': ?mediaSourceId,
      'AudioStreamIndex': ?audioStreamIndex,
      'SubtitleStreamIndex': ?subtitleStreamIndex,
      'StartTimeTicks': ?startTimeTicks,
      'MaxStreamingBitrate': ?maxStreamingBitrate,
      'EnableDirectPlay': enableDirectPlay,
      'EnableDirectStream': enableDirectStream,
      'EnableTranscoding': true,
      'AutoOpenLiveStream': false,
      // [profile] describes another device this app is sending the stream to (a Chromecast)
      'DeviceProfile': profile ?? deviceProfile(maxStreamingBitrate: maxStreamingBitrate, maxHeight: maxHeight),
    });
    return PlaybackInfo.fromJson(r is Map<String, dynamic> ? r : const {});
  }

  /// What this player can do, as Jellyfin wants it described. It plays through mpv, which handles
  /// any container and codec, so everything may be played directly; when the server has to
  /// convert (to fit a bitrate limit) it should make H.264 video with stereo AAC sound as HLS.
  /// Text subtitles can come as separate files; any subtitle inside the file is fine as it is.
  static Map<String, dynamic> deviceProfile({int? maxStreamingBitrate, int? maxHeight}) => {
    'Name': 'Admit One (mpv)',
    'MaxStreamingBitrate': ?maxStreamingBitrate,
    'MaxStaticBitrate': ?maxStreamingBitrate,
    'DirectPlayProfiles': [
      {'Type': 'Video'},
      {'Type': 'Audio'},
    ],
    'TranscodingProfiles': [
      {'Type': 'Video', 'Container': 'ts', 'Protocol': 'hls', 'Context': 'Streaming', 'VideoCodec': 'h264', 'AudioCodec': 'aac', 'MaxAudioChannels': '2', 'BreakOnNonKeyFrames': true},
      {'Type': 'Audio', 'Container': 'ts', 'Protocol': 'hls', 'Context': 'Streaming', 'AudioCodec': 'aac', 'MaxAudioChannels': '2'},
    ],
    // a picture-size limit: the frame must fit a 16:9 box of that height (so a wide 1920x800 film
    // counts as 1080p, not 720p)
    if (maxHeight != null)
      'CodecProfiles': [
        {
          'Type': 'Video',
          'Conditions': [
            {'Condition': 'LessThanEqual', 'Property': 'Height', 'Value': '$maxHeight', 'IsRequired': false},
            {'Condition': 'LessThanEqual', 'Property': 'Width', 'Value': '${(maxHeight * 16 / 9).round()}', 'IsRequired': false},
          ],
        },
      ],
    'SubtitleProfiles': [
      for (final format in ['srt', 'subrip', 'vtt', 'ass', 'ssa']) {'Format': format, 'Method': 'External'},
      for (final format in ['srt', 'subrip', 'vtt', 'ass', 'ssa', 'pgs', 'pgssub', 'dvdsub', 'dvbsub', 'sub', 'mov_text']) {'Format': format, 'Method': 'Embed'},
    ],
  };

  /// The converted stream the server offered for [source], or null when it offered none.
  /// The server's own path and query are kept exactly: they already carry the access key.
  /// Only an address on this same server is taken: anything else (another host, or a scheme
  /// such as file:// that would have mpv open something on this device) is refused.
  Uri? transcodeUrl(MediaSource source) {
    final path = source.transcodingUrl;
    if (path == null || path.isEmpty) return null;
    final server = Uri.parse(serverUrl);
    final url = path.contains('://') ? Uri.tryParse(path) : Uri.tryParse('$serverUrl${path.startsWith('/') ? '' : '/'}$path');
    if (url == null || url.scheme != server.scheme || url.host != server.host || url.port != server.port) return null;
    return url;
  }

  /// Tells the server to stop converting for [playSessionId] and delete its temporary files.
  /// Call it when a converted stream is closed or replaced (a quality change, a seek that
  /// restarts the stream); harmless when nothing is being converted.
  /// Does nothing without a play session id (the server answers 400 to an empty one).
  Future<void> stopEncoding(String? playSessionId) async {
    if (playSessionId == null || playSessionId.isEmpty) return;
    await _send('DELETE', '/Videos/ActiveEncodings', query: {'deviceId': deviceId, 'playSessionId': playSessionId});
  }

  /// The original file, untouched, for mpv to play directly.
  Uri streamUrl(String itemId, {required String mediaSourceId, String? playSessionId}) => _uri('/Videos/$itemId/stream', {
        'static': true,
        'mediaSourceId': mediaSourceId,
        'playSessionId': playSessionId,
        'deviceId': deviceId,
        'api_key': accessToken,
      });

  /// An external subtitle track as a file mpv can load. [format] is "srt", "vtt" or "ass".
  Uri subtitleUrl(String itemId, {required String mediaSourceId, required int streamIndex, String format = 'srt'}) =>
      _uri('/Videos/$itemId/$mediaSourceId/Subtitles/$streamIndex/0/Stream.$format', {'api_key': accessToken});

  /// Tells the server playback began.
  Future<void> reportPlaybackStart({required String itemId, String? mediaSourceId, String? playSessionId, int positionTicks = 0, int? audioStreamIndex, int? subtitleStreamIndex, String playMethod = 'DirectPlay'}) => _send('POST', '/Sessions/Playing', body: {
        'ItemId': itemId,
        'MediaSourceId': ?mediaSourceId,
        'PlaySessionId': ?playSessionId,
        'PositionTicks': positionTicks,
        'PlayMethod': playMethod,
        'CanSeek': true,
        'AudioStreamIndex': ?audioStreamIndex,
        'SubtitleStreamIndex': ?subtitleStreamIndex,
      });

  /// Tells the server where playback is. Send every few seconds and on pause or seek.
  Future<void> reportPlaybackProgress({required String itemId, required int positionTicks, bool isPaused = false, String? mediaSourceId, String? playSessionId, int? audioStreamIndex, int? subtitleStreamIndex, String playMethod = 'DirectPlay'}) => _send('POST', '/Sessions/Playing/Progress', body: {
        'ItemId': itemId,
        'MediaSourceId': ?mediaSourceId,
        'PlaySessionId': ?playSessionId,
        'PositionTicks': positionTicks,
        'IsPaused': isPaused,
        'PlayMethod': playMethod,
        'CanSeek': true,
        'AudioStreamIndex': ?audioStreamIndex,
        'SubtitleStreamIndex': ?subtitleStreamIndex,
      });

  /// Tells the server playback ended, which saves the resume point. ([playMethod] is accepted so
  /// the three reports can be called alike; the server's stop report has no such field.)
  /// Announced as a watched change: the server marks a title watched by itself when it is played
  /// to (near) the end.
  Future<void> reportPlaybackStopped({required String itemId, required int positionTicks, String? mediaSourceId, String? playSessionId, String? playMethod}) async {
    await _send('POST', '/Sessions/Playing/Stopped', body: {
      'ItemId': itemId,
      'MediaSourceId': ?mediaSourceId,
      'PlaySessionId': ?playSessionId,
      'PositionTicks': positionTicks,
    });
    _changed(UserDataChange.played);
  }

  /// Marks an item watched.
  Future<void> markPlayed(String itemId) async {
    await _send('POST', '/UserPlayedItems/$itemId', query: {'userId': _user});
    _changed(UserDataChange.played);
  }

  /// Marks an item unwatched.
  Future<void> markUnplayed(String itemId) async {
    await _send('DELETE', '/UserPlayedItems/$itemId', query: {'userId': _user});
    _changed(UserDataChange.played);
  }

  /// Adds or removes a favourite.
  Future<void> setFavorite(String itemId, bool favorite) async {
    await _send(favorite ? 'POST' : 'DELETE', '/UserFavoriteItems/$itemId', query: {'userId': _user});
    _changed(UserDataChange.favorite);
  }

  // ---------------------------------------------------------------------------------------------
  // other devices: "Play on…", and being told to play

  /// Tells the server what this app can be asked to do from another device: play video, and be
  /// paused, stopped or sent to a title. Send it again after every new connection.
  Future<void> reportCapabilities() => _send('POST', '/Sessions/Capabilities/Full', body: {
        'PlayableMediaTypes': ['Video'],
        'SupportedCommands': ['Play', 'PlayState', 'DisplayContent'],
        'SupportsMediaControl': true,
      });

  /// The user's other devices that can be told to play a video now (this one left out).
  Future<List<RemoteSession>> playTargets() async {
    final r = await _send('GET', '/Sessions', query: {'controllableByUserId': _user, 'activeWithinSeconds': 960}, keep: false);
    if (r is! List) return const [];
    return [
      for (final e in r)
        if (e is Map<String, dynamic>)
          if (RemoteSession.fromJson(e) case final s when s.userId == userId && s.deviceId != deviceId && s.canPlayVideo) s,
    ];
  }

  /// Asks the device in [sessionId] to play [itemId] from [start] at once.
  Future<void> playOn(String sessionId, String itemId, {Duration start = Duration.zero}) => _send('POST', '/Sessions/$sessionId/Playing', query: {
        'playCommand': 'PlayNow',
        'itemIds': itemId,
        'startPositionTicks': start.inMicroseconds * 10,
      });

  /// Where to open the server's live connection, which carries commands from other devices. It
  /// is signed with [socketHeaders] (Jellyfin 12 no longer takes `api_key=` there), so the address
  /// itself holds no secret.
  Uri socketUrl() {
    final base = Uri.parse(serverUrl);
    return base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws', path: '${base.path}/socket', queryParameters: {'deviceId': deviceId});
  }

  /// The headers that sign the live connection as this device and user.
  Map<String, String> get socketHeaders => {'Authorization': _authorization};

  /// The user's favourite films and shows, by name: the My List row. [unwatchedOnly] leaves out
  /// what has been watched (for a show: every episode).
  Future<List<BaseItem>> myList({bool unwatchedOnly = false, int limit = 60}) async => (await items(
        recursive: true,
        includeItemTypes: const ['Movie', 'Series'],
        isFavorite: true,
        isPlayed: unwatchedOnly ? false : null,
        sortBy: const [SortBy.sortName],
        limit: limit,
      ))
          .items;

  // ---------------------------------------------------------------------------------------------
  // images

  /// URL of an item's image. Give [tag] (from [BaseItem.imageTags] or `backdropImageTags`) so the
  /// image can be cached forever and still change when the artwork does. Sizes are in pixels:
  /// max* keeps the aspect ratio inside a box; fill* crops to fill it.
  Uri imageUrl(String itemId, {ImageKind kind = ImageKind.primary, int index = 0, String? tag, int? maxWidth, int? maxHeight, int? fillWidth, int? fillHeight, int quality = 90}) =>
      _uri('/Items/$itemId/Images/${kind.apiName}${kind == ImageKind.backdrop || index > 0 ? '/$index' : ''}', {
        'tag': tag,
        'maxWidth': maxWidth,
        'maxHeight': maxHeight,
        'fillWidth': fillWidth,
        'fillHeight': fillHeight,
        'quality': quality,
      });

  /// Poster for an item, or null when it has none.
  Uri? posterUrl(BaseItem item, {int? maxWidth, int? maxHeight}) =>
      item.hasPrimaryImage ? imageUrl(item.id, tag: item.imageTags['Primary'], maxWidth: maxWidth, maxHeight: maxHeight) : null;

  /// Backdrop for an item; an episode or season falls back to its show's. Null when neither has one.
  Uri? backdropUrl(BaseItem item, {int? maxWidth}) {
    if (item.backdropImageTags.isNotEmpty) return imageUrl(item.id, kind: ImageKind.backdrop, tag: item.backdropImageTags.first, maxWidth: maxWidth);
    final parent = item.parentBackdropItemId;
    if (parent != null && item.parentBackdropImageTags.isNotEmpty) return imageUrl(parent, kind: ImageKind.backdrop, tag: item.parentBackdropImageTags.first, maxWidth: maxWidth);
    return null;
  }

  /// Title logo for an item, or null when it has none.
  Uri? logoUrl(BaseItem item, {int? maxWidth}) => item.hasLogo ? imageUrl(item.id, kind: ImageKind.logo, tag: item.imageTags['Logo'], maxWidth: maxWidth) : null;
}

/// A store for replies to read-only requests, kept between runs so the app can show the library at
/// once on start and refresh it afterwards. Keys are opaque strings; the client never stores a token.
abstract interface class ResponseCache {
  String? read(String key);
  void write(String key, String body);
}

class _CacheUse {
  bool asked = false;
  bool missed = false;
}

/// What [JellyfinClient.userDataChanges] reports: which kind of mark changed.
enum UserDataChange { favorite, played }

/// A reply over [JellyfinClient.maxReplyBytes].
class _TooLarge implements Exception {
  const _TooLarge();
}
