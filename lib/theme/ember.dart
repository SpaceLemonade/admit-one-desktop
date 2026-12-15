import 'dart:io';

import 'package:flutter/material.dart';

import 'palette.dart';

/// The Ember look, shared with the TV app: a dark ground, an accent colour, white selection,
/// Bebas Neue for titles and Hanken Grotesk for everything else. The colours are those of the
/// theme in force ([palette]; olive and orange unless another is chosen in Settings).
abstract final class Ember {
  /// The theme in force. Set by the app when the theme setting changes, before it redraws.
  static Palette palette = Palette.ember;

  static Color get ground => palette.ground;
  static Color get groundDeep => palette.groundDeep;
  static Color get raised => palette.raised;
  static Color get line => palette.line;
  static Color get accent => palette.accent;
  static Color get onAccent => palette.onAccent;
  static Color get text => palette.text;
  static Color get textMuted => palette.textMuted;
  static const white = Color(0xFFFFFFFF);

  static const titleFont = 'BebasNeue';
  static const textFont = 'HankenGrotesk';

  static ThemeData theme() => ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: ground,
    colorScheme: ColorScheme.dark(surface: ground, primary: accent, onPrimary: onAccent, secondary: white, onSurface: text),
    fontFamily: textFont,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {TargetPlatform.linux: _SlidePages()}),
    textTheme: TextTheme(
      displayLarge: const TextStyle(fontFamily: titleFont, fontSize: 64, height: 1, color: white, letterSpacing: 1),
      displayMedium: const TextStyle(fontFamily: titleFont, fontSize: 44, height: 1, color: white, letterSpacing: 1),
      titleLarge: const TextStyle(fontFamily: textFont, fontSize: 22, fontWeight: FontWeight.w700, color: white),
      bodyLarge: TextStyle(fontFamily: textFont, fontSize: 16, color: text, height: 1.35),
      bodyMedium: TextStyle(fontFamily: textFont, fontSize: 14, color: text, height: 1.35),
      labelLarge: const TextStyle(fontFamily: textFont, fontSize: 15, fontWeight: FontWeight.w700),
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
    if (route.settings.name == 'player') return FadeTransition(opacity: animation, child: RepaintBoundary(child: child));
    final from = route.settings.arguments == -1 ? -1.0 : 1.0;
    // Each page is its own layer, so sliding it only moves a finished picture: nothing on the page
    // is redrawn per frame. (Dimming the page underneath was dropped: fading a whole page costs a
    // full-screen blend every frame, which showed as stutter when opening a title.)
    final page = RepaintBoundary(child: child);
    // An experiment, off unless ADMITONE_HIDE_UNDER=1: not drawing the page underneath during the
    // slide. It measured no faster and the new page then slides over an empty background.
    final hideUnder = Platform.environment['ADMITONE_HIDE_UNDER'] == '1';
    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondaryAnimation]),
      child: page,
      builder: (context, child) {
        // (the experiment: while another page slides in over this one, this one is not drawn)
        final beingCovered = hideUnder && secondaryAnimation.status == AnimationStatus.forward;
        final leaving = animation.status == AnimationStatus.reverse;
        final t = (leaving ? Curves.easeInCubic.flipped : Curves.easeOutCubic).transform(animation.value);
        return Visibility(
          visible: !beingCovered,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: FractionalTranslation(translation: Offset((leaving ? 1.0 : from) * (1 - t), 0), child: child),
        );
      },
    );
  }
}
