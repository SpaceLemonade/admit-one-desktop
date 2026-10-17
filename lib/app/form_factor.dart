import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// A phone (or tablet): touch first, no window to manage, the app's files in its own folders.
final bool isMobile = Platform.isAndroid || Platform.isIOS;

/// Whether screens use the phone layout: a bottom tab bar, one column, touch-sized controls.
/// On a phone always; on the laptop with ADMITONE_PHONE=1 (a development aid), or set by a test.
bool phoneLayout = isMobile || Platform.environment['ADMITONE_PHONE'] == '1';

/// The side margin of a page: [wide] on the laptop, a phone's usual 16 on a phone.
double gutter(double wide) => phoneLayout ? 16 : wide;

/// Where the app keeps its settings and sign-in, and its caches, on a phone (the laptop uses the
/// XDG folders). Set once at start, before anything reads or writes them.
String? mobileConfigBase, mobileCacheBase;

Future<void> findMobileFolders() async {
  if (!isMobile) return;
  mobileConfigBase = (await getApplicationSupportDirectory()).path;
  mobileCacheBase = (await getApplicationCacheDirectory()).path;
}

const _screen = MethodChannel('admitone/screen');

/// Keeps the phone's screen on while a film plays (and lets it sleep again afterwards).
Future<void> keepScreenOn(bool on) async {
  if (!isMobile) return;
  try {
    await _screen.invokeMethod<void>('keepOn', on);
  } catch (_) {}
}

/// How many screens are holding the phone sideways. One player hands over to the next (an episode,
/// a programme's intermission) with both briefly open, so only the last one out turns it back.
int _sideways = 0;

/// The player turns the phone sideways and hides the status and navigation bars; leaving it puts
/// them back.
Future<void> enterPlayerMode() async {
  if (!isMobile) return;
  _sideways++;
  await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  await keepScreenOn(true);
}

/// Browsing on a phone is upright, like other video apps; only the player turns sideways.
Future<void> browseUpright() async {
  if (!isMobile) return;
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
}

Future<void> leavePlayerMode() async {
  if (!isMobile) return;
  if (_sideways > 0) _sideways--;
  if (_sideways > 0) return;
  await browseUpright();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await keepScreenOn(false);
}
