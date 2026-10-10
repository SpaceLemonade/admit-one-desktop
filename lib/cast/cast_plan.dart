import '../api/api.dart';

/// One way of playing a file on a Cast device, worked out from the server's answer.
class CastPlan {
  const CastPlan({required this.url, required this.contentType, required this.transcoding, required this.usesHevc, this.hlsSegments, this.mediaSourceId, this.playSessionId});
  final String url;
  final String contentType;

  /// The server is repackaging or converting (an HLS stream), not handing over the file.
  final bool transcoding;
  final bool usesHevc;
  final String? hlsSegments;
  final String? mediaSourceId;
  final String? playSessionId;

  String get playMethod => transcoding ? 'Transcode' : 'DirectPlay';

  static CastPlan? from(JellyfinClient api, String itemId, MediaSource source, String? playSessionId) {
    final video = source.mediaStreams.where((s) => s.isVideo).firstOrNull;
    final sourceIsHevc = const {'hevc', 'h265'}.contains((video?.codec ?? '').toLowerCase());
    final converted = source.needsTranscoding ? api.transcodeUrl(source) : null;
    if (converted != null) {
      final q = converted.queryParameters;
      final fmp4 = (q['SegmentContainer'] ?? q['segmentContainer'] ?? '').toLowerCase() == 'mp4';
      final codecs = (q['VideoCodec'] ?? q['videoCodec'] ?? '').toLowerCase();
      return CastPlan(
        url: converted.toString(),
        contentType: 'application/x-mpegURL',
        transcoding: true,
        usesHevc: sourceIsHevc && (codecs.contains('hevc') || codecs.contains('h265')),
        hlsSegments: fmp4 ? 'fmp4' : 'ts',
        mediaSourceId: source.id,
        playSessionId: playSessionId,
      );
    }
    final container = (source.container ?? '').toLowerCase();
    return CastPlan(
      url: api.streamUrl(itemId, mediaSourceId: source.id, playSessionId: playSessionId).toString(),
      contentType: container.contains('webm') ? 'video/webm' : 'video/mp4',
      transcoding: false,
      usesHevc: sourceIsHevc,
      mediaSourceId: source.id,
      playSessionId: playSessionId,
    );
  }
}

/// What a Cast device's stock player can take, as Jellyfin wants it described: MP4 or WebM files
/// with H.264 (and HEVC, on devices that have it) and AAC or MP3 sound, as they are; anything else
/// as HLS, keeping the picture untouched when it is already H.264 (or HEVC) and converting only
/// what has to be.
Map<String, dynamic> castProfile({required bool hevc, int? maxStreamingBitrate, int? maxHeight}) {
  final video = hevc ? 'h264,hevc' : 'h264';
  final height = maxHeight ?? (hevc ? 2160 : 1080);
  return {
    'Name': 'Admit One (Chromecast)',
    'MaxStreamingBitrate': maxStreamingBitrate ?? 40000000,
    'MaxStaticBitrate': maxStreamingBitrate ?? 40000000,
    'DirectPlayProfiles': [
      {'Type': 'Video', 'Container': 'mp4,m4v', 'VideoCodec': video, 'AudioCodec': 'aac,mp3'},
      {'Type': 'Video', 'Container': 'webm', 'VideoCodec': 'vp8,vp9', 'AudioCodec': 'vorbis,opus'},
      {'Type': 'Audio', 'Container': 'mp3,mp4,m4a,aac,webm,flac,wav'},
    ],
    'TranscodingProfiles': [
      // HEVC only travels in fMP4 segments; H.264 is safest in MPEG-TS
      if (hevc) {'Type': 'Video', 'Container': 'mp4', 'Protocol': 'hls', 'Context': 'Streaming', 'VideoCodec': 'hevc,h264', 'AudioCodec': 'aac', 'MaxAudioChannels': '2', 'MinSegments': '1', 'BreakOnNonKeyFrames': true},
      {'Type': 'Video', 'Container': 'ts', 'Protocol': 'hls', 'Context': 'Streaming', 'VideoCodec': 'h264', 'AudioCodec': 'aac', 'MaxAudioChannels': '2', 'MinSegments': '1', 'BreakOnNonKeyFrames': true},
      {'Type': 'Audio', 'Container': 'mp3', 'Protocol': 'http', 'Context': 'Streaming', 'AudioCodec': 'mp3', 'MaxAudioChannels': '2'},
    ],
    'CodecProfiles': [
      // Stereo only: many TVs' Cast players refuse a stream whose sound is 5.1 AAC (found on a real
      // TV; the emulator plays it). The server then converts just the sound, which is light work.
      {
        'Type': 'VideoAudio',
        'Conditions': [
          {'Condition': 'LessThanEqual', 'Property': 'AudioChannels', 'Value': '2', 'IsRequired': false},
        ],
      },
      {
        'Type': 'Video',
        'Codec': 'h264',
        'Conditions': [
          {'Condition': 'LessThanEqual', 'Property': 'VideoBitDepth', 'Value': '8', 'IsRequired': false},
          {'Condition': 'LessThanEqual', 'Property': 'VideoLevel', 'Value': '51', 'IsRequired': false},
          {'Condition': 'LessThanEqual', 'Property': 'Height', 'Value': '$height', 'IsRequired': false},
          {'Condition': 'LessThanEqual', 'Property': 'Width', 'Value': '${(height * 16 / 9).round()}', 'IsRequired': false},
        ],
      },
      if (hevc)
        {
          'Type': 'Video',
          'Codec': 'hevc',
          'Conditions': [
            {'Condition': 'LessThanEqual', 'Property': 'Height', 'Value': '$height', 'IsRequired': false},
            {'Condition': 'LessThanEqual', 'Property': 'Width', 'Value': '${(height * 16 / 9).round()}', 'IsRequired': false},
          ],
        },
    ],
    // Subtitles are not shown yet. They are declared as something the device can be handed
    // separately, because otherwise the server converts the whole film just to burn in a default
    // subtitle track.
    'SubtitleProfiles': [
      for (final format in ['vtt', 'srt', 'subrip', 'ass', 'ssa']) {'Format': format, 'Method': 'External'},
      for (final format in ['vtt', 'srt', 'subrip', 'ass', 'ssa', 'pgs', 'pgssub', 'dvdsub', 'dvbsub', 'sub', 'mov_text']) {'Format': format, 'Method': 'Embed'},
    ],
  };
}

/// The two lines a Cast device shows for [item]: for an episode the show, then
/// "Season 1, Episode 1: Pilot"; for anything else its name, then its year.
(String title, String? detail) castTitles(BaseItem item) {
  if (item.isEpisode && (item.seriesName ?? '').isNotEmpty) {
    final where = [
      if (item.parentIndexNumber != null) 'Season ${item.parentIndexNumber}',
      if (item.indexNumber != null) 'Episode ${item.indexNumber}',
    ].join(', ');
    return (item.seriesName!, [if (where.isNotEmpty) where, if (item.name.isNotEmpty) item.name].join(': '));
  }
  return (item.name, item.productionYear?.toString());
}
