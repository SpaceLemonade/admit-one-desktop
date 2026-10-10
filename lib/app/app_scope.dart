import 'package:flutter/widgets.dart';

import '../api/api.dart';
import '../cast/cast_controller.dart';
import 'disk_cache.dart';
import 'settings.dart';
import 'settings_sync.dart';

/// What every screen needs: the signed-in Jellyfin client, the session store and the settings. Provided once at the
/// top of the widget tree; read with `AppScope.of(context)`. `client.value` is null until sign-in;
/// the app shell watches it and swaps between the sign-in screen and home.
class AppScope extends InheritedWidget {
  AppScope({super.key, required this.store, required this.deviceId, JellyfinClient? client, Settings? settings, required super.child})
    : client = ValueNotifier<JellyfinClient?>(client),
      settings = settings ?? Settings() {
    settingsSync = SettingsSync(this.settings, this.client);
  }

  final SessionStore store;
  final String deviceId;
  final ValueNotifier<JellyfinClient?> client;

  /// The user's preferences; a [Listenable]. In-memory defaults when none were given (tests).
  final Settings settings;

  /// Carries the account's settings (languages, subtitles, next episode) to and from the server:
  /// read at start and at every sign-in, sent whenever one is changed here.
  late final SettingsSync settingsSync;

  /// Casting to a TV: the devices found, the one connected, what it is playing.
  final CastController cast = CastController();

  /// The signed-in client; throws if used before sign-in (screens past sign-in may assume it).
  JellyfinClient get api => client.value!;

  /// After a successful sign-in: keep the client and persist its session.
  Future<void> signedIn(JellyfinClient c) async {
    DiskCache.clearReplies(); // a new sign-in starts clean: nothing saved for whoever was here before
    c.responseCache = const DiskResponseCache();
    client.value = c;
    await store.save(c.session!);
  }

  Future<void> signOut() async {
    await cast.disconnect(); // what is playing on the TV was started with this account
    await store.clear();
    DiskCache.clearReplies(); // the saved lists belong to the account that just left
    client.value = null;
  }

  static AppScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope old) => old.client != client;
}
