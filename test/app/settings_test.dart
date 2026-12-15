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
    expect([s.audioDelayMs, s.preferredAudioLanguage, s.subtitlesOn, s.preferredSubtitleLanguage, s.startFullscreen, s.playBumper, s.streamTrailersOnline, s.showExplore], [0, 'eng', false, 'eng', false, true, true, true]);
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
    s.showExplore = false;
    expect(told, 5);
    final again = Settings.load(directory: Directory('${dir.path}/new/place'));
    expect([again.audioDelayMs, again.subtitlesOn, again.preferredSubtitleLanguage, again.playBumper, again.startFullscreen, again.showExplore], [-150, true, 'spa', false, false, false]);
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

  group('settings kept on the server', () {
    test('the server\'s copy is taken; an empty language there leaves the one chosen here', () {
      final s = Settings.load(directory: dir);
      var told = 0;
      s.addListener(() => told++);
      s.applyServer({'AudioLanguagePreference': 'JPN', 'SubtitleLanguagePreference': '', 'SubtitleMode': 'Always', 'EnableNextEpisodeAutoPlay': false});
      expect([s.preferredAudioLanguage, s.preferredSubtitleLanguage, s.subtitlesOn, s.autoPlayNextEpisode], ['jpn', 'eng', true, false]);
      expect(told, 1);
      expect(s.unsent, isEmpty, reason: 'what came from the server is not sent back');
      s.applyServer({'AudioLanguagePreference': 'jpn', 'SubtitleMode': 'Always', 'EnableNextEpisodeAutoPlay': false});
      expect(told, 1, reason: 'nothing changed');
      final again = Settings.load(directory: dir);
      expect([again.preferredAudioLanguage, again.subtitlesOn, again.autoPlayNextEpisode], ['jpn', true, false], reason: 'the last known values apply when the server is away');
    });

    test('only "always" counts as subtitles on; a missing or odd value changes nothing', () {
      final s = Settings();
      for (final mode in ['Default', 'OnlyForced', 'None', 'Smart']) {
        s.applyServer({'SubtitleMode': 'Always'});
        s.applyServer({'SubtitleMode': mode});
        expect(s.subtitlesOn, isFalse, reason: mode);
      }
      s.applyServer({'SubtitleMode': 'Always'});
      s.applyServer({'SubtitleMode': 7, 'EnableNextEpisodeAutoPlay': 'yes', 'AudioLanguagePreference': null});
      expect([s.subtitlesOn, s.autoPlayNextEpisode, s.preferredAudioLanguage], [true, true, 'eng']);
    });

    test('a change made here waits to be sent, survives a restart, and beats the server\'s older copy', () {
      final s = Settings.load(directory: dir);
      s.audioDelayMs = 40; // stays on this computer
      expect(s.unsent, isEmpty);
      s.subtitlesOn = true;
      s.preferredAudioLanguage = 'spa';
      expect(s.unsent, {'subtitlesOn': true, 'preferredAudioLanguage': 'spa'});
      final again = Settings.load(directory: dir);
      expect(again.unsent, {'subtitlesOn': true, 'preferredAudioLanguage': 'spa'});
      again.applyServer({'AudioLanguagePreference': 'eng', 'SubtitleMode': 'None', 'SubtitleLanguagePreference': 'ger'});
      expect([again.preferredAudioLanguage, again.subtitlesOn, again.preferredSubtitleLanguage], ['spa', true, 'ger']);
    });

    test('once sent it stops waiting, unless it was changed again meanwhile', () {
      final s = Settings.load(directory: dir);
      s.subtitlesOn = true;
      s.autoPlayNextEpisode = false;
      final sending = s.unsent;
      s.subtitlesOn = false; // changed while the first send was on its way
      s.markSent(sending);
      expect(s.unsent, {'subtitlesOn': false});
      expect(Settings.load(directory: dir).unsent, {'subtitlesOn': false});
      s.forgetUnsent();
      expect(Settings.load(directory: dir).unsent, isEmpty);
    });

    test('only the changed values are written into what the server sent', () {
      const server = {'AudioLanguagePreference': 'eng', 'PlayDefaultAudioTrack': true, 'SubtitleMode': 'Smart', 'SubtitleLanguagePreference': 'eng', 'EnableNextEpisodeAutoPlay': true, 'OrderedViews': ['a', 'b']};
      expect(Settings.mergeIntoServer(server, {'autoPlayNextEpisode': false}), {...server, 'EnableNextEpisodeAutoPlay': false});
      expect(Settings.mergeIntoServer(server, {'preferredAudioLanguage': 'jpn'}), {...server, 'AudioLanguagePreference': 'jpn', 'PlayDefaultAudioTrack': false}, reason: 'or the language would be ignored for the file\'s default track');
      expect(Settings.mergeIntoServer(server, {'subtitlesOn': true, 'preferredSubtitleLanguage': 'spa'}), {...server, 'SubtitleMode': 'Always', 'SubtitleLanguagePreference': 'spa'});
    });

    test('turning subtitles off puts back the server\'s own choice, not a flat "none"', () {
      final s = Settings.load(directory: dir);
      s.applyServer({'SubtitleMode': 'Smart'});
      s.subtitlesOn = true;
      s.markSent(s.unsent);
      s.applyServer({'SubtitleMode': 'Always'});
      final back = Settings.load(directory: dir)..subtitlesOn = false;
      expect(Settings.mergeIntoServer(const {'SubtitleMode': 'Always'}, back.unsent, subtitleModeWhenOff: back.subtitleModeWhenOff), {'SubtitleMode': 'Smart'});
    });

    test('Reset sends the defaults for whatever it changed', () {
      final s = Settings()..applyServer({'AudioLanguagePreference': 'jpn', 'EnableNextEpisodeAutoPlay': false});
      s.reset();
      expect(s.unsent, {'preferredAudioLanguage': 'eng', 'autoPlayNextEpisode': true});
    });
  });
}
