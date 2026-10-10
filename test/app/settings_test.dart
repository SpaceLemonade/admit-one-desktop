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

  test('streaming quality: Original by default, saved as bits per second, odd values tolerated', () {
    final s = Settings.load(directory: dir);
    expect(s.maxStreamingBitrate, isNull);
    expect(s.qualityLabel, 'Original');
    expect(Settings.qualityChoices.first, ('Original', null));
    expect(Settings.qualityChoices.map((c) => c.$2).skip(1).toList(), [20000000, 10000000, 6000000, 4000000, 2000000, 1000000]);
    s.maxStreamingBitrate = 6000000;
    expect(s.qualityLabel, '720p · 6 Mbps');
    expect(Settings.load(directory: dir).maxStreamingBitrate, 6000000);
    s.maxStreamingBitrate = 5000000; // not one of the choices: shown as the nearest at or under it
    expect(s.qualityLabel, '720p · 4 Mbps');
    s.maxStreamingBitrate = 500;
    expect(s.qualityIndex, Settings.qualityChoices.length - 1);
    s.maxStreamingBitrate = 0;
    expect(s.maxStreamingBitrate, isNull);
    s.maxStreamingBitrate = 2000000;
    s.maxStreamingBitrate = null;
    expect(Settings.load(directory: dir).maxStreamingBitrate, isNull);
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
