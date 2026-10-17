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
  await _placeCertificates();
}

/// On a phone: the certificate authorities mpv checks https servers against, as a file (mpv there
/// can't see the system's own). Null on the laptop, where mpv uses the system's.
String? mpvCaFile;

Future<void> _placeCertificates() async {
  try {
    final bundle = await rootBundle.load('assets/certs/cacert.pem');
    final file = File('$mobileConfigBase/cacert.pem');
    final bytes = bundle.buffer.asUint8List(bundle.offsetInBytes, bundle.lengthInBytes);
    // written again whenever an update brings a different list
    if (!file.existsSync() || file.lengthSync() != bytes.length) await file.writeAsBytes(bytes, flush: true);
    mpvCaFile = file.path;
  } catch (_) {}
}

/// Settings every mpv player gets: https servers must show a valid certificate (mpv's own default
/// is not to check, which would hand the access key in a stream's address to anyone in between).
Future<void> secureMpv(dynamic mpv) async {
  await mpv.setProperty('tls-verify', 'yes');
  if (mpvCaFile != null) await mpv.setProperty('tls-ca-file', mpvCaFile);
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
