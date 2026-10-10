import 'dart:convert';
import 'dart:io';

import 'package:admit_one/app/settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('admit-one-settings-'));
  tearDown(() => dir.deleteSync(recursive: true));
  File file() => File('${dir.path}/settings.json');

  test('defaults when there is no file', () {
    final s = Settings.load(directory: dir);
    expect([s.audioDelayMs, s.preferredAudioLanguage, s.subtitlesOn, s.preferredSubtitleLanguage, s.startFullscreen, s.playBumper, s.streamTrailersOnline], [0, 'eng', false, 'eng', false, true, true]);
    expect(file().existsSync(), isFalse, reason: 'nothing is written until something changes');
  });

  test('a change is saved at once, announced once, and read back', () {
    final s = Settings.load(directory: Directory('${dir.path}/new/place'));
    var told = 0;
    s.addListener(() => told++);
    s.audioDelayMs = -150;
    s.audioDelayMs = -150; // no change: no second announcement
    s.subtitlesOn = true;
    s.preferredSubtitleLanguage = ' SPA ';
    s.playBumper = false;
    expect(told, 4);
    final again = Settings.load(directory: Directory('${dir.path}/new/place'));
    expect([again.audioDelayMs, again.subtitlesOn, again.preferredSubtitleLanguage, again.playBumper, again.startFullscreen], [-150, true, 'spa', false, false]);
    expect(Directory('${dir.path}/new/place').listSync().map((f) => f.uri.pathSegments.last), ['settings.json'], reason: 'no temporary file left behind');
  });

  test('audio delay is kept within a second either way', () {
    final s = Settings()..audioDelayMs = 5000;
    expect(s.audioDelayMs, 1000);
    s.audioDelayMs = -5000;
    expect(s.audioDelayMs, -1000);
  });

  test('damaged files and wrong types fall back to defaults; unknown keys are ignored', () {
    file().writeAsStringSync('{"audioDelayMs": ');
    expect(Settings.load(directory: dir).audioDelayMs, 0);
    file().writeAsStringSync(jsonEncode({'audioDelayMs': 'loud', 'subtitlesOn': true, 'playBumper': 0, 'future': 1, 'startFullscreen': true}));
    final s = Settings.load(directory: dir);
    expect([s.audioDelayMs, s.subtitlesOn, s.playBumper, s.startFullscreen], [0, true, true, true]);
    file().writeAsStringSync('[1, 2]');
    expect(Settings.load(directory: dir).playBumper, isTrue);
  });

  test('streaming quality: named by picture size; Original by default; always one of the choices', () {
    final s = Settings.load(directory: dir);
    expect(s.maxStreamingBitrate, isNull);
    expect([s.qualityLabel, s.maxVideoHeight], ['Original', null]);
    expect(Settings.qualityChoices.map((c) => c.$1).toList(), ['Original', '1080p', '720p', '480p', '360p']);
    expect(Settings.qualityChoices.map((c) => c.$2).toList(), [null, 10000000, 4000000, 2000000, 1000000]);
    expect(Settings.qualityHeights, hasLength(Settings.qualityChoices.length));
    s.maxStreamingBitrate = 4000000;
    expect([s.qualityLabel, s.maxVideoHeight], ['720p', 720]);
    expect(Settings.load(directory: dir).maxStreamingBitrate, 4000000);
    s.maxStreamingBitrate = 6000000; // not a choice: becomes the nearest at or under it
    expect([s.maxStreamingBitrate, s.qualityLabel], [4000000, '720p']);
    s.maxStreamingBitrate = 500;
    expect([s.maxStreamingBitrate, s.qualityLabel, s.maxVideoHeight], [1000000, '360p', 360]);
    s.maxStreamingBitrate = 0;
    expect(s.maxStreamingBitrate, isNull);
    s.maxStreamingBitrate = 2000000;
    s.maxStreamingBitrate = null;
    expect(Settings.load(directory: dir).maxStreamingBitrate, isNull);
    // values saved by the earlier, bitrate-named list
    file().writeAsStringSync('{"maxStreamingBitrate": 20000000}');
    expect(Settings.load(directory: dir).qualityLabel, '1080p');
    expect(Settings.load(directory: dir).maxStreamingBitrate, 10000000);
    file().writeAsStringSync('{"maxStreamingBitrate": "fast"}');
    expect(Settings.load(directory: dir).maxStreamingBitrate, isNull);
  });

  test('reset restores the defaults and saves them', () {
    final s = Settings.load(directory: dir)
      ..audioDelayMs = 40
      ..startFullscreen = true;
    s.reset();
    expect(Settings.load(directory: dir).toJson(), Settings().toJson());
  });

  test('in-memory settings never touch the disk', () {
    Settings().audioDelayMs = 20;
    expect(dir.listSync(), isEmpty);
  });
}
