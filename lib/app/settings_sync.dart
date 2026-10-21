import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/api.dart';
import 'settings.dart';

/// Keeps the account's settings ([Settings.serverKeys]) the same here and on the server.
///
/// When someone signs in, and when the app starts signed in, the server's copy is read and taken
/// ([pull]). When one of those settings is changed here it is sent at once: the server's settings
/// are read, only the changed values are replaced, and the whole set is sent back, so a choice
/// made in another app is never overwritten by an old copy from here. If the server cannot be
/// reached, the saved values go on applying and the change waits; it is sent at the next change
/// or the next start.
class SettingsSync {
  SettingsSync(this.settings, this.client) {
    _user = client.value?.userId;
    client.addListener(_clientChanged);
    settings.addListener(_settingsChanged);
    if (client.value != null) unawaited(pull());
  }

  final Settings settings;
  final ValueListenable<JellyfinClient?> client;

  String? _user;
  bool _sending = false;
  bool _again = false;

  /// Completes when nothing is being read or sent any more (for tests).
  Future<void> get idle async {
    while (_active.isNotEmpty) {
      await Future.wait(_active.toList());
    }
  }

  final Set<Future<void>> _active = {};

  void dispose() {
    client.removeListener(_clientChanged);
    settings.removeListener(_settingsChanged);
  }

  void _clientChanged() {
    final api = client.value;
    if (api?.userId != _user) settings.forgetUnsent(); // those changes were for whoever was signed in before
    _user = api?.userId;
    if (api != null) unawaited(pull());
  }

  void _settingsChanged() {
    if (settings.unsent.isNotEmpty) unawaited(push());
  }

  /// Reads the server's copy and takes it, then sends anything still waiting. False when the
  /// server could not be reached (the saved values stay in force).
  Future<bool> pull() => _track(() async {
    final api = client.value;
    if (api == null) return false;
    try {
      final config = await api.userConfiguration();
      if (!identical(client.value, api)) return false; // signed out, or someone else in, meanwhile
      settings.applyServer(config);
    } on Object catch (e) {
      debugPrint('Settings not read from the server: ${redactSecrets('$e')}');
      return false;
    }
    try {
      final record = await api.displayPreferences(Settings.themeRecord, Settings.themeRecord);
      if (!identical(client.value, api)) return false;
      settings.applyServerTheme(record['CustomPrefs']);
    } on Object catch (e) {
      debugPrint('Theme not read from the server: ${redactSecrets('$e')}'); // the theme saved here goes on applying
    }
    if (settings.unsent.isNotEmpty) return _push();
    return true;
  });

  /// Sends the settings changed here. False when the server could not be reached; they stay waiting.
  Future<bool> push() => _track(_push);

  Future<bool> _push() async {
    if (_sending) {
      _again = true; // a change made while one is on its way: sent as soon as that finishes
      return true;
    }
    _sending = true;
    try {
      do {
        _again = false;
        final api = client.value;
        final changed = settings.unsent;
        if (api == null || changed.isEmpty) return true;
        if (changed.keys.any(Settings.userConfigKeys.contains)) {
          final config = await api.userConfiguration();
          await api.updateUserConfiguration(Settings.mergeIntoServer(config, changed, subtitleModeWhenOff: settings.subtitleModeWhenOff));
        }
        if (changed.containsKey('theme')) {
          // the record is read first and only the theme's values replaced, so anything else in it stays
          final record = Map<String, dynamic>.of(await api.displayPreferences(Settings.themeRecord, Settings.themeRecord));
          final prefs = record['CustomPrefs'];
          record['CustomPrefs'] = {if (prefs is Map) ...prefs, ...settings.themePrefs};
          record['Id'] ??= Settings.themeRecord;
          record['Client'] ??= Settings.themeRecord;
          await api.updateDisplayPreferences(Settings.themeRecord, Settings.themeRecord, record);
        }
        if (identical(client.value, api)) settings.markSent(changed);
      } while (_again || settings.unsent.isNotEmpty);
      return true;
    } on Object catch (e) {
      debugPrint('Settings not sent to the server: ${redactSecrets('$e')}');
      return false;
    } finally {
      _sending = false;
    }
  }

  Future<bool> _track(Future<bool> Function() body) {
    final work = body();
    late final Future<void> mine;
    mine = work.then<void>((_) {}, onError: (_) {}).whenComplete(() => _active.remove(mine));
    _active.add(mine);
    return work;
  }
}
