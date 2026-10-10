import 'dart:io';

import 'package:flutter/material.dart';

/// The Ember look, shared with the TV app: olive ground, orange accent, white selection,
/// Bebas Neue for titles and Hanken Grotesk for everything else.
abstract final class Ember {
  static const ground = Color(0xFF2F3128);
  static const groundDeep = Color(0xFF1C1D17);
  static const raised = Color(0xFF3D4034);
  static const line = Color(0xFF565948);
  static const accent = Color(0xFFF56E0F);
  static const text = Color(0xFFE4E6D6);
  static const textMuted = Color(0xFFA9AC98);
  static const white = Color(0xFFFFFFFF);

  static const titleFont = 'BebasNeue';
  static const textFont = 'HankenGrotesk';

  static ThemeData theme() => ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: ground,
    colorScheme: const ColorScheme.dark(surface: ground, primary: accent, onPrimary: groundDeep, secondary: white, onSurface: text),
    fontFamily: textFont,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {TargetPlatform.linux: _SlidePages()}),
    textTheme: const TextTheme(
      displayLarge: TextStyle(fontFamily: titleFont, fontSize: 64, height: 1, color: white, letterSpacing: 1),
      displayMedium: TextStyle(fontFamily: titleFont, fontSize: 44, height: 1, color: white, letterSpacing: 1),
      titleLarge: TextStyle(fontFamily: textFont, fontSize: 22, fontWeight: FontWeight.w700, color: white),
      bodyLarge: TextStyle(fontFamily: textFont, fontSize: 16, color: text, height: 1.35),
      bodyMedium: TextStyle(fontFamily: textFont, fontSize: 14, color: text, height: 1.35),
      labelLarge: TextStyle(fontFamily: textFont, fontSize: 15, fontWeight: FontWeight.w700),
    ),
  );
}

/// Pages change by sliding sideways under the fixed top bar. A new page comes in from the side its
/// top-bar item lies on (route argument -1 = from the left, anything else = from the right) and
/// leaves to the right when you go back; the page underneath dims a little. The player fades in.
class _SlidePages extends PageTransitionsBuilder {
  const _SlidePages();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 260);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    if (route.settings.name == 'player') return FadeTransition(opacity: animation, child: child);
    final from = route.settings.arguments == -1 ? -1.0 : 1.0;
    // Each page is its own layer, so sliding it only moves a finished picture: nothing on the page
    // is redrawn per frame. (Dimming the page underneath was dropped: fading a whole page costs a
    // full-screen blend every frame, which showed as stutter when opening a title.)
    final page = RepaintBoundary(child: child);
    if (Platform.environment['ADMITONE_OLD_TRANSITION'] == '1') {
      // Development aid: the earlier transition, for comparing frame times.
      return FadeTransition(
        opacity: Tween<double>(begin: 1, end: 0.55).animate(secondaryAnimation),
        child: AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, child) {
            final leaving = animation.status == AnimationStatus.reverse;
            final t = (leaving ? Curves.easeInCubic.flipped : Curves.easeOutCubic).transform(animation.value);
            return FractionalTranslation(translation: Offset((leaving ? 1.0 : from) * (1 - t), 0), child: child);
          },
        ),
      );
    }
    return AnimatedBuilder(
      animation: animation,
      child: page,
      builder: (context, child) {
        final leaving = animation.status == AnimationStatus.reverse;
        final t = (leaving ? Curves.easeInCubic.flipped : Curves.easeOutCubic).transform(animation.value);
        return FractionalTranslation(translation: Offset((leaving ? 1.0 : from) * (1 - t), 0), child: child);
      },
    );
  }
}
