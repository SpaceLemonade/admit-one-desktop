import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app/form_factor.dart';

/// Picture in picture on a phone: the film carries on in a small window over other apps. The
/// player says when that is allowed (and how the picture is shaped); Android shrinks the app when
/// the viewer goes home, and reports the window's buttons and its closing back here.
abstract final class PictureInPicture {
  static const _channel = MethodChannel('admitone/pip');

  /// True while the app is shown as the small window: the player then hides its controls.
  static final ValueNotifier<bool> active = ValueNotifier(false);

  /// A button in the small window: 'play', 'pause', 'back' or 'forward'.
  static void Function(String action)? onAction;

  /// The small window was closed (swiped away or its X): the film should end.
  static VoidCallback? onClosed;

  static bool _listening = false;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'changed':
          active.value = (call.arguments as Map)['inPip'] == true;
        case 'action':
          onAction?.call(call.arguments as String);
        case 'closed':
          active.value = false;
          onClosed?.call();
      }
    });
  }

  /// Whether going home may shrink the film into the small window, the picture's size (for the
  /// window's shape), and whether it is playing (for its play/pause button).
  static Future<void> update({required bool allowed, int? width, int? height, bool playing = true}) async {
    if (!isMobile) return;
    _listen();
    try {
      await _channel.invokeMethod<void>('update', {'allowed': allowed, 'width': width ?? 16, 'height': height ?? 9, 'playing': playing});
    } catch (_) {}
  }

  /// Shrink into the small window now (the player's button). False when the phone can't.
  static Future<bool> enter() async {
    if (!isMobile) return false;
    _listen();
    try {
      return await _channel.invokeMethod<bool>('enter') ?? false;
    } catch (_) {
      return false;
    }
  }
}
