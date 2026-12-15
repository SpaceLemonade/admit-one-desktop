import 'package:admit_one/api/api.dart';
import 'package:admit_one/player/player_screen.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/utils/stream_quality.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('StreamQualityInfo', () {
    test('4K HDR10 Direct Play', () {
      final source = MediaSource.fromJson({
        'Id': 'src-4k',
        'SupportsDirectPlay': true,
        'MediaStreams': [
          {
            'Index': 0,
            'Type': 'Video',
            'Codec': 'hevc',
            'Width': 3840,
            'Height': 2160,
            'VideoRange': 'HDR',
            'VideoRangeType': 'HDR10',
          },
          {'Index': 1, 'Type': 'Audio', 'Codec': 'truehd', 'Channels': 8},
        ],
      });

      final info = StreamQualityInfo.fromMediaSource(source);

      expect(info.resolution, '4K');
      expect(info.hdr, 'HDR10');
      expect(info.codec, 'HEVC');
      expect(info.isDirectPlay, isTrue);
      expect(info.isTranscode, isFalse);
      expect(info.is4K, isTrue);
      expect(info.detailLabel, '4K HDR10 · HEVC');
      expect(info.osdLabel, '4K HDR10 · HEVC · Direct Play');
    });

    test('4K Dolby Vision and generic HDR / HLG variants', () {
      final dovi = StreamQualityInfo.fromStreams([
        MediaStream.fromJson({
          'Index': 0,
          'Type': 'Video',
          'Codec': 'h265',
          'Width': 3840,
          'Height': 1600,
          'VideoRange': 'HDR',
          'VideoRangeType': 'DOVIWithHDR10',
          'VideoDoViTitle': 'Dolby Vision Profile 8.1',
        }),
      ]);
      expect(dovi.resolution, '4K');
      expect(dovi.hdr, 'Dolby Vision');
      expect(dovi.codec, 'HEVC');
      expect(dovi.osdLabel, '4K Dolby Vision · HEVC · Direct Play');

      final hlg = StreamQualityInfo.fromStreams([
        const MediaStream(index: 0, type: 'Video', codec: 'av1', width: 3840, height: 2160, videoRangeType: 'HLG'),
      ]);
      expect(hlg.detailLabel, '4K HDR · AV1');

      final genericHdr = StreamQualityInfo.fromStreams([
        const MediaStream(index: 0, type: 'Video', codec: 'vp9', width: 3840, height: 2160, videoRange: 'HDR'),
      ]);
      expect(genericHdr.detailLabel, '4K HDR · VP9');
    });

    test('1080p H.264 Direct Play omits SDR', () {
      final source = MediaSource.fromJson({
        'Id': 'src-1080',
        'SupportsDirectPlay': true,
        'MediaStreams': [
          {
            'Index': 0,
            'Type': 'Video',
            'Codec': 'h264',
            'Width': 1920,
            'Height': 1080,
            'VideoRange': 'SDR',
            'VideoRangeType': 'SDR',
          },
        ],
      });

      final info = StreamQualityInfo.fromMediaSource(source);

      expect(info.resolution, '1080p');
      expect(info.hdr, isNull);
      expect(info.codec, 'H.264');
      expect(info.isDirectPlay, isTrue);
      expect(info.is4K, isFalse);
      expect(info.detailLabel, '1080p · H.264');
      expect(info.osdLabel, '1080p · H.264 · Direct Play');
    });

    test('720p Transcode from stream metadata and from 4K transcode URL', () {
      final direct720Transcode = MediaSource.fromJson({
        'Id': 'src-720-tx',
        'SupportsDirectPlay': false,
        'TranscodingUrl': '/videos/item1/master.m3u8?MediaSourceId=src-720-tx',
        'MediaStreams': [
          {'Index': 0, 'Type': 'Video', 'Codec': 'h264', 'Width': 1280, 'Height': 720},
        ],
      });

      final info = StreamQualityInfo.fromMediaSource(direct720Transcode);
      expect(info.resolution, '720p');
      expect(info.hdr, isNull);
      expect(info.codec, 'H.264');
      expect(info.isTranscode, isTrue);
      expect(info.isDirectPlay, isFalse);
      expect(info.detailLabel, '720p · H.264');
      expect(info.osdLabel, '720p · H.264 · Transcode');

      // 4K HDR10 HEVC source transcoded down to 720p H.264 by the server.
      final downscaled4k = MediaSource.fromJson({
        'Id': 'src-4k-tx',
        'SupportsDirectPlay': false,
        'TranscodingUrl': '/videos/item1/master.m3u8?VideoCodec=h264&MaxWidth=1280&MaxHeight=720',
        'MediaStreams': [
          {
            'Index': 0,
            'Type': 'Video',
            'Codec': 'hevc',
            'Width': 3840,
            'Height': 2160,
            'VideoRange': 'HDR',
            'VideoRangeType': 'HDR10',
          },
        ],
      });

      final downscaledInfo = StreamQualityInfo.fromMediaSource(downscaled4k);
      expect(downscaledInfo.resolution, '720p');
      expect(downscaledInfo.hdr, isNull);
      expect(downscaledInfo.codec, 'H.264');
      expect(downscaledInfo.isTranscode, isTrue);
      expect(downscaledInfo.osdLabel, '720p · H.264 · Transcode');

      // Also when capped via maxHeight without MaxWidth/MaxHeight in query string.
      final maxHeightCapped = StreamQualityInfo.fromMediaSource(
        const MediaSource(
          id: 'src-4k-cap',
          supportsDirectPlay: false,
          transcodingUrl: '/videos/item1/master.m3u8?VideoCodec=h264',
          mediaStreams: [
            MediaStream(index: 0, type: 'Video', codec: 'hevc', width: 3840, height: 2160, videoRangeType: 'HDR10'),
          ],
        ),
        maxHeight: 720,
      );
      expect(maxHeightCapped.osdLabel, '720p · H.264 · Transcode');
    });

    test('resolution thresholds and SD classification', () {
      expect(StreamQualityInfo.classifyResolution(width: 3000, height: 1200), '4K');
      expect(StreamQualityInfo.classifyResolution(width: 2560, height: 1600), '4K');
      expect(StreamQualityInfo.classifyResolution(width: 1800, height: 750), '1080p');
      expect(StreamQualityInfo.classifyResolution(width: 1440, height: 900), '1080p');
      expect(StreamQualityInfo.classifyResolution(width: 1200, height: 500), '720p');
      expect(StreamQualityInfo.classifyResolution(width: 800, height: 600), '720p');
      expect(StreamQualityInfo.classifyResolution(width: 720, height: 480), 'SD');
      expect(StreamQualityInfo.classifyResolution(width: null, height: null), isNull);
    });

    test('missing stream fallback', () {
      const emptySource = MediaSource(id: 'empty');
      final emptyDirect = StreamQualityInfo.fromMediaSource(emptySource);
      expect(emptyDirect.resolution, isNull);
      expect(emptyDirect.hdr, isNull);
      expect(emptyDirect.codec, isNull);
      expect(emptyDirect.isDirectPlay, isTrue);
      expect(emptyDirect.detailLabel, '');
      expect(emptyDirect.osdLabel, 'Direct Play');

      final audioOnly = StreamQualityInfo.fromStreams(
        const [MediaStream(index: 1, type: 'Audio', codec: 'aac', channels: 2)],
        isTranscode: true,
      );
      expect(audioOnly.detailLabel, '');
      expect(audioOnly.osdLabel, 'Transcode');

      final emptyVideo = StreamQualityInfo.fromStreams(
        const [MediaStream(index: 0, type: 'Video')],
      );
      expect(emptyVideo.detailLabel, '');
      expect(emptyVideo.osdLabel, 'Direct Play');

      const itemWithSourceOnly = BaseItem(
        id: 'm1',
        name: 'Test',
        type: 'Movie',
        mediaSources: [
          MediaSource(
            id: 'src1',
            mediaStreams: [MediaStream(index: 0, type: 'Video', codec: 'av1', width: 1920, height: 1080)],
          ),
        ],
      );
      expect(StreamQualityInfo.fromItem(itemWithSourceOnly).detailLabel, '1080p · AV1');
    });
  });

  group('StreamQualityPill widget', () {
    Widget wrap(Widget child) => MaterialApp(
          theme: Ember.theme(),
          home: Scaffold(body: Center(child: child)),
        );

    Color? dotColor(WidgetTester tester) {
      final containers = tester.widgetList<Container>(find.descendant(of: find.byType(StreamQualityPill), matching: find.byType(Container)));
      for (final c in containers) {
        final d = c.decoration;
        if (d is BoxDecoration && d.shape == BoxShape.circle) return d.color;
      }
      return null;
    }

    testWidgets('shows dark-glass pill with green dot for Direct Play', (tester) async {
      const info = StreamQualityInfo(resolution: '4K', hdr: 'HDR10', codec: 'HEVC', isTranscode: false);
      await tester.pumpWidget(wrap(const StreamQualityPill(info: info)));

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('4K HDR10 · HEVC · Direct Play'), findsOneWidget);
      expect(dotColor(tester), StreamQualityPill.directPlayDotColor);
    });

    testWidgets('shows dark-glass pill with amber dot for Transcode', (tester) async {
      const info = StreamQualityInfo(resolution: '720p', codec: 'H.264', isTranscode: true);
      await tester.pumpWidget(wrap(const StreamQualityPill(info: info)));

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('720p · H.264 · Transcode'), findsOneWidget);
      expect(dotColor(tester), StreamQualityPill.transcodeDotColor);
    });
  });
}
