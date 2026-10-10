// Development aid: print how the server would send items to a Cast device.
//   dart run tool/cast_plan.dart <session.json> <itemId> [itemId ...]
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/cast/cast_plan.dart';

Future<void> main(List<String> args) async {
  final s = jsonDecode(File(args.first).readAsStringSync()) as Map<String, dynamic>;
  final api = JellyfinClient(serverUrl: s['serverUrl'] as String, deviceId: 'admit-one-cast-plan', accessToken: s['accessToken'] as String, userId: s['userId'] as String);
  for (final id in args.skip(1)) {
    final item = await api.item(id);
    for (final hevc in [true, false]) {
      final info = await api.playbackInfo(id, subtitleStreamIndex: -1, profile: castProfile(hevc: hevc));
      final plan = CastPlan.from(api, id, info.mediaSources.first, info.playSessionId);
      stdout.writeln('${item.name} | hevc allowed $hevc | ${plan!.transcoding ? 'HLS ${plan.hlsSegments}' : 'file'} | uses hevc ${plan.usesHevc} | ${plan.contentType}');
      stdout.writeln('   ${redactSecrets(plan.url)}');
      if (stdout.hasTerminal == false && Platform.environment['SHOW_URL'] == '1') stdout.writeln('URL ${plan.url}');
      await api.stopEncoding(info.playSessionId);
    }
  }
  exit(0);
}
