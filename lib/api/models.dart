/// Plain data classes for the parts of Jellyfin's JSON the app uses.
/// Nothing here imports Flutter or does any I/O.
library;

/// Jellyfin measures time in ticks: 10,000,000 per second.
const int ticksPerSecond = 10000000;

Duration ticksToDuration(int ticks) => Duration(microseconds: ticks ~/ 10);
int durationToTicks(Duration d) => d.inMicroseconds * 10;

T? _as<T>(Object? v) => v is T ? v : null;
// (a number too large for JSON's doubles arrives as infinity, which can't become an int: missing)
int? _int(Object? v) => v is int ? v : (v is num && v.isFinite ? v.toInt() : null);
double? _double(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
List<String> _strings(Object? v) => v is List ? v.whereType<String>().toList() : const [];
Map<String, String> _stringMap(Object? v) =>
    v is Map ? {for (final e in v.entries) if (e.value is String) e.key.toString(): e.value as String} : const {};

/// What the signed-in user has done with an item.
class UserData {
  const UserData({this.playedPercentage, this.playbackPositionTicks = 0, this.played = false, this.playCount = 0, this.isFavorite = false, this.unplayedItemCount, this.lastPlayedDate});

  final double? playedPercentage;
  final int playbackPositionTicks;
  final bool played;
  final int playCount;
  final bool isFavorite;

  /// For a series or season: episodes not watched yet.
  final int? unplayedItemCount;

  /// When the user last finished or stopped watching it (the server keeps only the latest time).
  final DateTime? lastPlayedDate;

  Duration get position => ticksToDuration(playbackPositionTicks);

  factory UserData.fromJson(Map<String, dynamic> j) => UserData(
        playedPercentage: _double(j['PlayedPercentage']),
        playbackPositionTicks: _int(j['PlaybackPositionTicks']) ?? 0,
        played: j['Played'] == true,
        playCount: _int(j['PlayCount']) ?? 0,
        isFavorite: j['IsFavorite'] == true,
        unplayedItemCount: _int(j['UnplayedItemCount']),
        lastPlayedDate: j['LastPlayedDate'] is String ? DateTime.tryParse(j['LastPlayedDate'] as String) : null,
      );
}

/// One video, audio or subtitle track inside a file.
class MediaStream {
  const MediaStream({
    required this.index,
    required this.type,
    this.codec,
    this.language,
    this.title,
    this.displayTitle,
    this.channels,
    this.width,
    this.height,
    this.videoRange,
    this.videoRangeType,
    this.videoDoViTitle,
    this.isDefault = false,
    this.isForced = false,
    this.isExternal = false,
    this.deliveryUrl,
  });

  final int index;

  /// "Video", "Audio" or "Subtitle".
  final String type;
  final String? codec;
  final String? language;
  final String? title;
  final String? displayTitle;
  final int? channels;
  final int? width;
  final int? height;
  final String? videoRange;
  final String? videoRangeType;
  final String? videoDoViTitle;
  final bool isDefault;
  final bool isForced;
  final bool isExternal;

  /// For an external subtitle the server can hand out: a path relative to the server.
  final String? deliveryUrl;

  bool get isVideo => type == 'Video';
  bool get isAudio => type == 'Audio';
  bool get isSubtitle => type == 'Subtitle';

  static const textSubtitleCodecs = {'subrip', 'srt', 'ass', 'ssa', 'vtt', 'webvtt', 'mov_text', 'text'};

  /// True for text subtitle codecs that can be served as standalone files (picture-based ones like PGS/DVD cannot).
  static bool isTextSubtitleCodec(String? codec) => textSubtitleCodecs.contains((codec ?? '').toLowerCase());

  bool get isTextSubtitle => isTextSubtitleCodec(codec);

  /// Human-friendly track label for menus.
  String get trackLabel => displayTitle ?? [?title, ?language?.toUpperCase()].join('  ·  ');

  factory MediaStream.fromJson(Map<String, dynamic> j) => MediaStream(
        index: _int(j['Index']) ?? 0,
        type: _as<String>(j['Type']) ?? '',
        codec: _as<String>(j['Codec']),
        language: _as<String>(j['Language']),
        title: _as<String>(j['Title']),
        displayTitle: _as<String>(j['DisplayTitle']),
        channels: _int(j['Channels']),
        width: _int(j['Width']),
        height: _int(j['Height']),
        videoRange: _as<String>(j['VideoRange']),
        videoRangeType: _as<String>(j['VideoRangeType']),
        videoDoViTitle: _as<String>(j['VideoDoViTitle']),
        isDefault: j['IsDefault'] == true,
        isForced: j['IsForced'] == true,
        isExternal: j['IsExternal'] == true,
        deliveryUrl: _as<String>(j['DeliveryUrl']),
      );
}

/// One playable version of an item (usually exactly one file).
class MediaSource {
  const MediaSource({required this.id, this.name, this.container, this.path, this.size, this.bitrate, this.runTimeTicks, this.supportsDirectPlay = true, this.supportsDirectStream = true, this.supportsTranscoding = true, this.transcodingUrl, this.mediaStreams = const []});

  final String id;
  final String? name;
  final String? container;
  final String? path;
  final int? size;
  final int? bitrate;
  final int? runTimeTicks;

  /// Whether the file can be played as it is, under the limits given to `playbackInfo`.
  final bool supportsDirectPlay;

  /// Whether the server can repackage the file without re-encoding it.
  final bool supportsDirectStream;
  final bool supportsTranscoding;

  /// Where the converted stream is, when the server decided to convert: a path and query relative
  /// to the server, already carrying the access key. Null when the file is to be played directly.
  final String? transcodingUrl;
  final List<MediaStream> mediaStreams;

  /// True when the server's answer is to play a converted stream rather than the file itself.
  bool get needsTranscoding => (transcodingUrl?.isNotEmpty ?? false) && !supportsDirectPlay;

  factory MediaSource.fromJson(Map<String, dynamic> j) => MediaSource(
        id: _as<String>(j['Id']) ?? '',
        name: _as<String>(j['Name']),
        container: _as<String>(j['Container']),
        path: _as<String>(j['Path']),
        size: _int(j['Size']),
        bitrate: _int(j['Bitrate']),
        runTimeTicks: _int(j['RunTimeTicks']),
        supportsDirectPlay: j['SupportsDirectPlay'] != false,
        supportsDirectStream: j['SupportsDirectStream'] != false,
        supportsTranscoding: j['SupportsTranscoding'] != false,
        transcodingUrl: _as<String>(j['TranscodingUrl']),
        mediaStreams: _list(j['MediaStreams'], MediaStream.fromJson),
      );
}

List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) f) =>
    v is List ? [for (final e in v) if (e is Map<String, dynamic>) f(e)] : const [];

/// A trailer hosted elsewhere, usually on YouTube.
class RemoteTrailer {
  const RemoteTrailer({required this.url, this.name});

  final String url;
  final String? name;

  static RemoteTrailer? fromJson(Map<String, dynamic> j) {
    final url = _as<String>(j['Url']);
    return url == null || url.isEmpty ? null : RemoteTrailer(url: url, name: _as<String>(j['Name']));
  }
}

/// A film, show, season, episode, collection, library or any other Jellyfin item.
/// A chapter marker inside a film or episode (from the file's own metadata).
class Chapter {
  const Chapter({required this.name, required this.start});
  final String name;
  final Duration start;

  factory Chapter.fromJson(Map<String, dynamic> j) =>
      Chapter(name: _as<String>(j['Name']) ?? '', start: ticksToDuration(_int(j['StartPositionTicks']) ?? 0));
}

/// A stretch of a film or episode the server has marked: an intro, the credits, a recap, a
/// preview or a commercial break. [type] is as the server names it: "Intro", "Outro", "Recap",
/// "Preview", "Commercial" or "Unknown".
class MediaSegment {
  const MediaSegment({required this.itemId, required this.type, required this.start, required this.end});
  final String itemId;
  final String type;
  final Duration start;
  final Duration end;

  bool get isIntro => type == 'Intro';
  bool get isCredits => type == 'Outro';
  bool contains(Duration at) => at >= start && at < end;

  factory MediaSegment.fromJson(Map<String, dynamic> j) => MediaSegment(
        itemId: _as<String>(j['ItemId']) ?? '',
        type: _as<String>(j['Type']) ?? 'Unknown',
        start: ticksToDuration(_int(j['StartTicks']) ?? 0),
        end: ticksToDuration(_int(j['EndTicks']) ?? 0),
      );
}

class BaseItem {
  const BaseItem({
    required this.id,
    required this.name,
    required this.type,
    this.overview,
    this.productionYear,
    this.officialRating,
    this.communityRating,
    this.runTimeTicks,
    this.imageTags = const {},
    this.backdropImageTags = const [],
    this.parentBackdropItemId,
    this.parentBackdropImageTags = const [],
    this.chapters = const [],
    this.userData,
    this.mediaStreams = const [],
    this.mediaSources = const [],
    this.genres = const [],
    this.seriesName,
    this.seriesId,
    this.seasonId,
    this.parentIndexNumber,
    this.indexNumber,
    this.collectionType,
    this.childCount,
    this.remoteTrailers = const [],
    this.providerIds = const {},
    this.directors = const [],
  });

  final String id;
  final String name;

  /// "Movie", "Series", "Season", "Episode", "BoxSet", "CollectionFolder", "Video", ...
  final String type;
  final String? overview;
  final int? productionYear;
  final String? officialRating;
  final double? communityRating;
  final int? runTimeTicks;

  /// Image type ("Primary", "Logo", "Thumb", ...) to cache tag.
  final Map<String, String> imageTags;

  /// Chapter markers, when the item was fetched with the 'Chapters' field (empty otherwise).
  final List<Chapter> chapters;
  final List<String> backdropImageTags;

  /// Episodes and seasons borrow their show's backdrop.
  final String? parentBackdropItemId;
  final List<String> parentBackdropImageTags;
  final UserData? userData;
  final List<MediaStream> mediaStreams;
  final List<MediaSource> mediaSources;
  final List<String> genres;
  final String? seriesName;
  final String? seriesId;
  final String? seasonId;

  /// Season number, for an episode.
  final int? parentIndexNumber;

  /// Episode number, or season number for a season.
  final int? indexNumber;

  /// For a library: "movies", "tvshows", "boxsets", "homevideos".
  final String? collectionType;
  final int? childCount;

  /// Online trailers (asked for with the RemoteTrailers field).
  final List<RemoteTrailer> remoteTrailers;

  /// The item's ids in online catalogues (asked for with the ProviderIds field): "Tmdb", "Imdb",
  /// and for a film that belongs to a series of films, "TmdbCollection".
  final Map<String, String> providerIds;

  /// Who directed it (asked for with the People field): (id, name) pairs.
  final List<({String id, String name})> directors;

  Duration? get runTime => runTimeTicks == null ? null : ticksToDuration(runTimeTicks!);
  bool get isMovie => type == 'Movie';
  bool get isSeries => type == 'Series';
  bool get isEpisode => type == 'Episode';
  bool get hasPrimaryImage => imageTags.containsKey('Primary');
  bool get hasLogo => imageTags.containsKey('Logo');

  /// "S01E02" for an episode, otherwise null.
  String? get episodeCode {
    if (!isEpisode || indexNumber == null) return null;
    String two(int n) => n.toString().padLeft(2, '0');
    return parentIndexNumber == null ? 'E${two(indexNumber!)}' : 'S${two(parentIndexNumber!)}E${two(indexNumber!)}';
  }

  factory BaseItem.fromJson(Map<String, dynamic> j) => BaseItem(
        id: _as<String>(j['Id']) ?? '',
        name: _as<String>(j['Name']) ?? '',
        type: _as<String>(j['Type']) ?? '',
        overview: _as<String>(j['Overview']),
        productionYear: _int(j['ProductionYear']),
        officialRating: _as<String>(j['OfficialRating']),
        communityRating: _double(j['CommunityRating']),
        runTimeTicks: _int(j['RunTimeTicks']),
        imageTags: _stringMap(j['ImageTags']),
        backdropImageTags: _strings(j['BackdropImageTags']),
        parentBackdropItemId: _as<String>(j['ParentBackdropItemId']),
        parentBackdropImageTags: _strings(j['ParentBackdropImageTags']),
        chapters: _list(j['Chapters'], Chapter.fromJson),
        userData: j['UserData'] is Map<String, dynamic> ? UserData.fromJson(j['UserData'] as Map<String, dynamic>) : null,
        mediaStreams: _list(j['MediaStreams'], MediaStream.fromJson),
        mediaSources: _list(j['MediaSources'], MediaSource.fromJson),
        genres: _strings(j['Genres']),
        seriesName: _as<String>(j['SeriesName']),
        seriesId: _as<String>(j['SeriesId']),
        seasonId: _as<String>(j['SeasonId']),
        parentIndexNumber: _int(j['ParentIndexNumber']),
        indexNumber: _int(j['IndexNumber']),
        collectionType: _as<String>(j['CollectionType']),
        childCount: _int(j['ChildCount']),
        remoteTrailers: j['RemoteTrailers'] is List ? [for (final e in j['RemoteTrailers'] as List) if (e is Map<String, dynamic>) ?RemoteTrailer.fromJson(e)] : const [],
        providerIds: _stringMap(j['ProviderIds']),
        directors: [
          for (final p in j['People'] is List ? j['People'] as List : const [])
            if (p is Map && p['Type'] == 'Director' && p['Id'] is String && p['Name'] is String) (id: p['Id'] as String, name: p['Name'] as String),
        ],
      );

  @override
  String toString() => '$type "$name" ($id)';
}

/// What an online catalogue says about something looked up through the server: its name there and
/// a picture of it.
class RemoteMatch {
  const RemoteMatch({required this.name, this.imageUrl});

  final String name;
  final String? imageUrl;

  static RemoteMatch? fromJson(Map<String, dynamic> j) {
    final name = _as<String>(j['Name']);
    return name == null || name.isEmpty ? null : RemoteMatch(name: name, imageUrl: _as<String>(j['ImageUrl']));
  }
}

/// A page of items plus how many exist in total.
class ItemsResult {
  const ItemsResult({required this.items, required this.totalRecordCount, this.startIndex = 0});

  final List<BaseItem> items;
  final int totalRecordCount;
  final int startIndex;

  factory ItemsResult.fromJson(Map<String, dynamic> j) {
    final items = _list(j['Items'], BaseItem.fromJson);
    return ItemsResult(items: items, totalRecordCount: _int(j['TotalRecordCount']) ?? items.length, startIndex: _int(j['StartIndex']) ?? 0);
  }
}

/// The server's answer to "how do I play this?".
class PlaybackInfo {
  const PlaybackInfo({required this.mediaSources, this.playSessionId});

  final List<MediaSource> mediaSources;
  final String? playSessionId;

  factory PlaybackInfo.fromJson(Map<String, dynamic> j) =>
      PlaybackInfo(mediaSources: _list(j['MediaSources'], MediaSource.fromJson), playSessionId: _as<String>(j['PlaySessionId']));
}

/// Result of signing in.
class AuthResult {
  const AuthResult({required this.userId, required this.userName, required this.accessToken, this.serverId});

  final String userId;
  final String userName;
  final String accessToken;
  final String? serverId;

  factory AuthResult.fromJson(Map<String, dynamic> j) {
    final user = j['User'] is Map<String, dynamic> ? j['User'] as Map<String, dynamic> : const <String, dynamic>{};
    return AuthResult(
      userId: _as<String>(user['Id']) ?? '',
      userName: _as<String>(user['Name']) ?? '',
      accessToken: _as<String>(j['AccessToken']) ?? '',
      serverId: _as<String>(j['ServerId']),
    );
  }
}

/// A Quick Connect sign-in in progress: the [code] to show the user, the [secret] this device
/// keeps to itself (it is what turns an approved code into a session), and whether a signed-in
/// device has approved it yet.
class QuickConnect {
  const QuickConnect({required this.secret, required this.code, this.authenticated = false});

  final String secret;
  final String code;
  final bool authenticated;

  factory QuickConnect.fromJson(Map<String, dynamic> j) => QuickConnect(secret: _as<String>(j['Secret']) ?? '', code: _as<String>(j['Code']) ?? '', authenticated: _as<bool>(j['Authenticated']) ?? false);
}

/// One of the user's devices as the server sees it, for "Play on…".
class RemoteSession {
  const RemoteSession({required this.id, required this.deviceName, this.deviceId, this.client, this.userId, this.canPlayVideo = false});

  final String id;
  final String deviceName;
  final String? deviceId;

  /// The app it is ("Admit One TV", "Jellyfin Web").
  final String? client;
  final String? userId;

  /// It can be remote-controlled and plays video.
  final bool canPlayVideo;

  factory RemoteSession.fromJson(Map<String, dynamic> j) {
    final types = j['PlayableMediaTypes'] ?? (j['Capabilities'] is Map ? (j['Capabilities'] as Map)['PlayableMediaTypes'] : null);
    return RemoteSession(
      id: _as<String>(j['Id']) ?? '',
      deviceName: _as<String>(j['DeviceName']) ?? 'Device',
      deviceId: _as<String>(j['DeviceId']),
      client: _as<String>(j['Client']),
      userId: _as<String>(j['UserId']),
      canPlayVideo: (_as<bool>(j['SupportsRemoteControl']) ?? false) && types is List && types.contains('Video'),
    );
  }
}

/// A user as listed on the sign-in screen.
class PublicUser {
  const PublicUser({required this.id, required this.name, this.hasPassword = true, this.primaryImageTag});

  final String id;
  final String name;
  final bool hasPassword;
  final String? primaryImageTag;

  factory PublicUser.fromJson(Map<String, dynamic> j) => PublicUser(
        id: _as<String>(j['Id']) ?? '',
        name: _as<String>(j['Name']) ?? '',
        hasPassword: j['HasPassword'] != false,
        primaryImageTag: _as<String>(j['PrimaryImageTag']),
      );
}

/// Image kinds the URL builder knows.
enum ImageKind {
  primary('Primary'),
  backdrop('Backdrop'),
  logo('Logo'),
  thumb('Thumb'),
  banner('Banner');

  const ImageKind(this.apiName);
  final String apiName;
}

/// Item sort orders used by the app.
enum SortBy {
  random('Random'),
  sortName('SortName'),
  dateCreated('DateCreated'),
  datePlayed('DatePlayed'),
  premiereDate('PremiereDate'),
  communityRating('CommunityRating');

  const SortBy(this.apiName);
  final String apiName;
}
