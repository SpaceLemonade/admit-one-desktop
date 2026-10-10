import 'package:admit_one/api/api.dart';
import 'package:admit_one/cast/cast_channel.dart';
import 'package:admit_one/cast/cast_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a cast message survives being written and read back', () {
    const payload = '{"type":"LOAD","media":{"contentId":"http://x/é.mp4"},"requestId":7}';
    final bytes = encodeCastMessage(source: 'sender-1', destination: 'receiver-0', namespace: 'urn:x-cast:com.google.cast.media', payload: payload * 40);
    final m = decodeCastMessage(bytes);
    expect(m.source, 'sender-1');
    expect(m.destination, 'receiver-0');
    expect(m.namespace, 'urn:x-cast:com.google.cast.media');
    expect(m.payload, payload * 40, reason: 'long payloads need a multi-byte length');
    expect(bytes.sublist(0, 2), [0x08, 0x00], reason: 'protocol version 0 comes first');
  });

  test('the cast profile only offers HEVC when asked, and caps the picture', () {
    final plain = castProfile(hevc: false);
    final direct = (plain['DirectPlayProfiles'] as List).first as Map;
    expect(direct['VideoCodec'], 'h264');
    expect((plain['TranscodingProfiles'] as List).where((p) => (p as Map)['Type'] == 'Video').map((p) => (p as Map)['Container']), ['ts']);
    final hevc = castProfile(hevc: true, maxHeight: 720);
    expect(((hevc['DirectPlayProfiles'] as List).first as Map)['VideoCodec'], 'h264,hevc');
    expect((hevc['TranscodingProfiles'] as List).first, containsPair('Container', 'mp4'));
    final profiles = (hevc['CodecProfiles'] as List).cast<Map>();
    final limits = profiles.firstWhere((p) => p['Codec'] == 'h264')['Conditions'] as List;
    expect(profiles.firstWhere((p) => p['Type'] == 'VideoAudio')['Conditions'], contains(allOf(containsPair('Property', 'AudioChannels'), containsPair('Value', '2'))), reason: 'stereo only');
    expect(limits, contains(allOf(containsPair('Property', 'Height'), containsPair('Value', '720'))));
    expect(limits, contains(allOf(containsPair('Property', 'Width'), containsPair('Value', '1280'))));
  });

  test('what the TV shows: the show and which episode, or the film and its year', () {
    final episode = BaseItem.fromJson({'Id': 'e', 'Name': 'Pilot', 'Type': 'Episode', 'SeriesName': 'What We Do in the Shadows', 'ParentIndexNumber': 1, 'IndexNumber': 1});
    expect(castTitles(episode), ('What We Do in the Shadows', 'Season 1, Episode 1: Pilot'));
    final film = BaseItem.fromJson({'Id': 'f', 'Name': 'Alien', 'Type': 'Movie', 'ProductionYear': 1979});
    expect(castTitles(film), ('Alien', '1979'));
    final bare = BaseItem.fromJson({'Id': 'x', 'Name': 'Home video', 'Type': 'Video'});
    expect(castTitles(bare), ('Home video', null));
  });

  test('subtitles: text tracks are offered as WebVTT files, picture-based ones are left out', () {
    final api = JellyfinClient(serverUrl: 'http://server:8096', deviceId: 'd', deviceName: 't', accessToken: 'tok', userId: 'u');
    final source = MediaSource.fromJson({
      'Id': 'ms1',
      'Container': 'mp4',
      'SupportsDirectPlay': true,
      'MediaStreams': [
        {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
        {'Type': 'Subtitle', 'Codec': 'subrip', 'Index': 2, 'Language': 'eng', 'DisplayTitle': 'English - SUBRIP'},
        {'Type': 'Subtitle', 'Codec': 'pgssub', 'Index': 3, 'Language': 'eng', 'DisplayTitle': 'English - PGS'},
        {'Type': 'Subtitle', 'Codec': 'subrip', 'Index': 4, 'Language': 'spa', 'DisplayTitle': 'Spanish - SUBRIP'},
        {'Type': 'Subtitle', 'Codec': 'subrip', 'Index': 5, 'Language': 'eng', 'DisplayTitle': 'English (Forced) - SUBRIP'},
      ],
    });
    final plan = CastPlan.from(api, 'item1', source, 'ps')!;
    expect(plan.subtitles.map((s) => s.streamIndex), [2, 4, 5]);
    expect(Uri.parse(plan.subtitles.first.url).path, '/Videos/item1/ms1/Subtitles/2/0/Stream.vtt');
    expect(pickSubtitle(plan.subtitles, null), isNull, reason: 'off unless a language is asked for');
    expect(pickSubtitle(plan.subtitles, 'eng')!.streamIndex, 2);
    expect(pickSubtitle(plan.subtitles.reversed.toList(), 'eng')!.streamIndex, 2, reason: 'a full track before a forced one');
    expect(pickSubtitle(plan.subtitles, 'spa')!.streamIndex, 4);
    expect(pickSubtitle(plan.subtitles, 'fre'), isNull);
    final track = const CastTextTrack(id: 1, url: 'http://x/s.vtt', name: 'English', language: 'eng').toJson();
    expect(track, {'trackId': 1, 'type': 'TEXT', 'subtype': 'SUBTITLES', 'trackContentId': 'http://x/s.vtt', 'trackContentType': 'text/vtt', 'name': 'English', 'language': 'eng'});
  });

  group('how a file is sent to the device', () {
    final api = JellyfinClient(serverUrl: 'http://server:8096', deviceId: 'd', deviceName: 't', accessToken: 'tok', userId: 'u');
    MediaSource source(Map<String, dynamic> extra) => MediaSource.fromJson({
          'Id': 'ms1',
          'Container': 'mkv',
          'MediaStreams': [
            {'Type': 'Video', 'Codec': 'hevc', 'Index': 0},
          ],
          ...extra,
        });

    test('a file the device can take is sent as it is', () {
      final plan = CastPlan.from(api, 'item1', source({'Container': 'mp4', 'SupportsDirectPlay': true}), 'ps')!;
      expect(plan.transcoding, isFalse);
      expect(plan.contentType, 'video/mp4');
      expect(plan.hlsSegments, isNull);
      expect(Uri.parse(plan.url).path, '/Videos/item1/stream');
      expect(plan.playMethod, 'DirectPlay');
    });

    test('a repackaged HEVC stream is HLS in fMP4 and is marked as HEVC', () {
      final plan = CastPlan.from(api, 'item1', source({'SupportsDirectPlay': false, 'TranscodingUrl': '/videos/item1/master.m3u8?VideoCodec=hevc,h264&SegmentContainer=mp4&ApiKey=tok'}), 'ps')!;
      expect(plan.transcoding, isTrue);
      expect(plan.contentType, 'application/x-mpegURL');
      expect(plan.hlsSegments, 'fmp4');
      expect(plan.usesHevc, isTrue);
      expect(plan.url, startsWith('http://server:8096/videos/item1/master.m3u8'));
    });

    test('a stream converted to H.264 is HLS in MPEG-TS and is not marked as HEVC', () {
      final plan = CastPlan.from(api, 'item1', source({'SupportsDirectPlay': false, 'TranscodingUrl': '/videos/item1/master.m3u8?VideoCodec=h264&SegmentContainer=ts'}), 'ps')!;
      expect(plan.hlsSegments, 'ts');
      expect(plan.usesHevc, isFalse);
      expect(plan.playMethod, 'Transcode');
    });
  });
}
