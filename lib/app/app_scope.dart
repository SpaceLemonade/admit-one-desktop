import 'package:flutter/widgets.dart';

import '../api/api.dart';
import '../cast/cast_controller.dart';
import 'disk_cache.dart';
import 'double_feature.dart';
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
    if (client.value?.userId != c.userId || client.value?.serverUrl != c.serverUrl) EveningStore(directory: store.directory).forgetAll();
    c.responseCache = const DiskResponseCache();
    client.value = c;
    await store.save(c.session!);
  }

  /// Sign out here (Switch user and Sign out both come here). The session is ended on the server
  /// too, when it is one this app signed in and saved: its key is then useless to anyone who
  /// copied it. A key that came from elsewhere is left alone, as something else may rely on it.
  Future<void> signOut() async {
    await cast.disconnect(); // what is playing on the TV was started with this account
    final api = client.value;
    final saved = await store.load();
    if (api != null && saved != null && api.accessToken != null && saved.accessToken == api.accessToken) {
      try {
        await api.signOut().timeout(const Duration(seconds: 5));
      } on Object {
        // the server is unreachable: signing out here is still right
      }
    }
    await store.clear();
    DiskCache.clearReplies(); // the saved lists belong to the account that just left
    EveningStore(directory: store.directory).forgetAll(); // and so does a double feature in progress
    client.value = null;
  }

  static AppScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  static AppScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>();

  @override
  bool updateShouldNotify(AppScope old) => old.client != client;
}
