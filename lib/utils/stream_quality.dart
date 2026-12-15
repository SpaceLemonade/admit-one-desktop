import 'dart:math' as math;

import '../api/models.dart';

/// Parsed video quality and playback mode summary for a Jellyfin stream or item.
class StreamQualityInfo {
  const StreamQualityInfo({
    this.resolution,
    this.hdr,
    this.codec,
    required this.isTranscode,
  });

  /// Resolution tier: `4K`, `1080p`, `720p`, `SD`, or null when dimensions are unknown.
  final String? resolution;

  /// Dynamic range label: `Dolby Vision`, `HDR10`, `HDR`, or null for SDR / unknown.
  final String? hdr;

  /// Normalized video codec label: `HEVC`, `H.264`, `AV1`, `VP9`, etc., or null when unknown.
  final String? codec;

  /// True when the server is transcoding the stream; false for Direct Play.
  final bool isTranscode;

  bool get isDirectPlay => !isTranscode;
  bool get is4K => resolution == '4K';
  String get modeLabel => isTranscode ? 'Transcode' : 'Direct Play';

  /// Badge text for the detail page, e.g. `4K HDR10 · HEVC` or `1080p · H.264`.
  /// Empty when no video stream metadata is available.
  String get detailLabel {
    final resHdr = [?resolution, ?hdr].join(' ');
    return [
      if (resHdr.isNotEmpty) resHdr,
      ?codec,
    ].join(' · ');
  }

  /// Badge text for the player OSD, e.g. `4K HDR10 · HEVC · Direct Play`.
  String get osdLabel {
    final detail = detailLabel;
    return detail.isEmpty ? modeLabel : '$detail · $modeLabel';
  }

  /// Builds [StreamQualityInfo] from a Jellyfin [MediaSource] and optional playback overrides.
  ///
  /// When [isTranscoding] is omitted, it is inferred from [MediaSource.needsTranscoding].
  /// When transcoding, query parameters on [MediaSource.transcodingUrl] (such as `VideoCodec`,
  /// `MaxWidth`, `MaxHeight`) and [maxHeight] are used to reflect the live output stream.
  factory StreamQualityInfo.fromMediaSource(
    MediaSource source, {
    bool? isTranscoding,
    int? maxHeight,
  }) {
    final transcoding = isTranscoding ?? source.needsTranscoding;
    final video = source.mediaStreams.where((s) => s.isVideo).firstOrNull;
    if (!transcoding) {
      return StreamQualityInfo.fromStreams(source.mediaStreams, isTranscode: false);
    }

    final query = _transcodeQuery(source.transcodingUrl);
    final rawTranscodeCodec = _queryParam(query, const ['VideoCodec']);
    final transcodeCodec = rawTranscodeCodec == null
        ? null
        : formatVideoCodec(rawTranscodeCodec.split(',').first);
    final codec = transcodeCodec ?? formatVideoCodec(video?.codec);

    final queryMaxH = int.tryParse(_queryParam(query, const ['MaxHeight', 'Height']) ?? '');
    final queryMaxW = int.tryParse(_queryParam(query, const ['MaxWidth', 'Width']) ?? '');
    final capHeight = _positiveMin(queryMaxH, maxHeight);
    final capWidth = queryMaxW ?? (capHeight != null ? (capHeight * 16 / 9).round() : null);

    final (width, height) = _cappedDimensions(
      video?.width,
      video?.height,
      maxWidth: capWidth,
      maxHeight: capHeight,
    );

    final hdr = codec == 'H.264' ? null : detectHdr(video);
    return StreamQualityInfo(
      resolution: classifyResolution(width: width, height: height),
      hdr: hdr,
      codec: codec,
      isTranscode: true,
    );
  }

  /// Builds [StreamQualityInfo] directly from a list of [MediaStream]s.
  factory StreamQualityInfo.fromStreams(
    List<MediaStream> streams, {
    bool isTranscode = false,
  }) {
    final video = streams.where((s) => s.isVideo).firstOrNull;
    if (video == null) {
      return StreamQualityInfo(isTranscode: isTranscode);
    }
    return StreamQualityInfo(
      resolution: classifyResolution(width: video.width, height: video.height),
      hdr: detectHdr(video),
      codec: formatVideoCodec(video.codec),
      isTranscode: isTranscode,
    );
  }

  /// Builds [StreamQualityInfo] for a library [BaseItem] (for the detail page).
  factory StreamQualityInfo.fromItem(BaseItem item) {
    if (item.mediaStreams.any((s) => s.isVideo)) {
      return StreamQualityInfo.fromStreams(item.mediaStreams);
    }
    final source = item.mediaSources.firstOrNull;
    if (source != null) {
      return StreamQualityInfo.fromMediaSource(source, isTranscoding: false);
    }
    return StreamQualityInfo.fromStreams(item.mediaStreams);
  }

  /// Maps pixel dimensions to a resolution tier (`4K`, `1080p`, `720p`, `SD`),
  /// or null when neither width nor height is known.
  static String? classifyResolution({int? width, int? height}) {
    final w = width ?? 0;
    final h = height ?? 0;
    if (w <= 0 && h <= 0) return null;
    if (w >= 3000 || h >= 1600) return '4K';
    if (w >= 1800 || h >= 900) return '1080p';
    if (w >= 1200 || h >= 600) return '720p';
    return 'SD';
  }

  /// Extracts `Dolby Vision`, `HDR10`, or `HDR` from a video [MediaStream], or null for SDR.
  static String? detectHdr(MediaStream? video) {
    if (video == null) return null;
    if ((video.videoDoViTitle ?? '').trim().isNotEmpty) return 'Dolby Vision';

    final candidates = [video.videoRangeType, video.videoRange];
    for (final raw in candidates) {
      final parsed = _parseHdrTag(raw);
      if (parsed != null) return parsed;
      if (raw != null && raw.trim().toUpperCase() == 'SDR') return null;
    }
    return null;
  }

  static String? _parseHdrTag(String? raw) {
    if (raw == null) return null;
    final v = raw.trim().toUpperCase();
    if (v.isEmpty || v == 'SDR') return null;
    if (v.contains('DOVI') || v.contains('DOLBY')) return 'Dolby Vision';
    if (v.contains('HDR10')) return 'HDR10';
    if (v == 'HDR' || v == 'HLG' || v.contains('HDR')) return 'HDR';
    return null;
  }

  /// Normalizes raw Jellyfin video codec strings into display names (`HEVC`, `H.264`, `AV1`, `VP9`, ...).
  static String? formatVideoCodec(String? raw) {
    if (raw == null) return null;
    final v = raw.trim().toLowerCase();
    if (v.isEmpty) return null;
    return switch (v) {
      'hevc' || 'h265' || 'h.265' || 'x265' || 'hev1' || 'hvc1' => 'HEVC',
      'h264' || 'h.264' || 'avc' || 'avc1' || 'x264' => 'H.264',
      'av1' || 'av01' => 'AV1',
      'vp9' || 'vp09' => 'VP9',
      'vp8' || 'vp08' => 'VP8',
      'mpeg4' || 'mp4v' => 'MPEG-4',
      'mpeg2video' || 'mpeg2' => 'MPEG-2',
      'vc1' => 'VC-1',
      'mjpeg' => 'MJPEG',
      'prores' => 'ProRes',
      _ => v.toUpperCase(),
    };
  }

  static Map<String, String> _transcodeQuery(String? url) {
    if (url == null || url.isEmpty) return const {};
    return Uri.tryParse(url)?.queryParameters ?? const {};
  }

  static String? _queryParam(Map<String, String> params, List<String> names) {
    if (params.isEmpty) return null;
    for (final name in names) {
      final v = params[name];
      if (v != null && v.isNotEmpty) return v;
    }
    final lower = {for (final e in params.entries) e.key.toLowerCase(): e.value};
    for (final name in names) {
      final v = lower[name.toLowerCase()];
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  static int? _positiveMin(int? a, int? b) {
    final va = a != null && a > 0 ? a : null;
    final vb = b != null && b > 0 ? b : null;
    if (va == null) return vb;
    if (vb == null) return va;
    return math.min(va, vb);
  }

  static (int?, int?) _cappedDimensions(
    int? srcW,
    int? srcH, {
    int? maxWidth,
    int? maxHeight,
  }) {
    final w = srcW != null && srcW > 0 ? srcW : null;
    final h = srcH != null && srcH > 0 ? srcH : null;
    if (w == null && h == null) {
      return (maxWidth, maxHeight);
    }
    var scale = 1.0;
    if (w != null && maxWidth != null && maxWidth > 0 && w > maxWidth) {
      scale = math.min(scale, maxWidth / w);
    }
    if (h != null && maxHeight != null && maxHeight > 0 && h > maxHeight) {
      scale = math.min(scale, maxHeight / h);
    }
    return (
      w == null ? null : (w * scale).round(),
      h == null ? null : (h * scale).round(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StreamQualityInfo &&
      other.resolution == resolution &&
      other.hdr == hdr &&
      other.codec == codec &&
      other.isTranscode == isTranscode;

  @override
  int get hashCode => Object.hash(resolution, hdr, codec, isTranscode);

  @override
  String toString() => 'StreamQualityInfo($osdLabel)';
}
