// Development aid: talk to a Cast device from the command line.
//   dart run tool/cast_probe.dart <host[:port]> [media url] [content type] [start seconds]
// Launches Google's stock player, plays the address if one is given, prints what the device reports
// for half a minute, then stops it. For the emulator: adb forward tcp:8009 tcp:8009, host 127.0.0.1.
import 'dart:io';

import 'package:admit_one/cast/cast_channel.dart';

Future<void> main(List<String> args) async {
  final target = args.first.split(':');
  final device = CastDevice(name: 'probe', host: target[0], port: target.length > 1 ? int.parse(target[1]) : 8009);
  final session = await CastSession.connect(device);
  stdout.writeln('connected');
  await session.launch();
  stdout.writeln('player launched, volume ${session.volume}');
  session.mediaStatus.listen((s) => stdout.writeln('status ${s.state.name} at ${s.position.inSeconds}s of ${s.duration?.inSeconds}s ${s.idleReason ?? ''}'));
  if (args.length > 1) {
    final type = args.length > 2 ? args[2] : 'video/mp4';
    final first = await session.load(
      CastMedia(url: args[1], contentType: type, title: 'Probe', hlsSegments: type.contains('mpegURL') ? (args.length > 4 ? args[4] : 'ts') : null),
      start: Duration(seconds: args.length > 3 ? int.parse(args[3]) : 0),
    );
    stdout.writeln('loaded: ${first.state.name}');
    for (var i = 0; i < 10 && !session.isClosed; i++) {
      await Future<void>.delayed(const Duration(seconds: 3));
      await session.refresh();
    }
    await session.stopMedia();
  }
  await session.stopApp();
  stdout.writeln('closed');
  exit(0);
}
