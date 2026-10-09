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
        colorScheme: const ColorScheme.dark(
          surface: ground,
          primary: accent,
          onPrimary: groundDeep,
          secondary: white,
          onSurface: text,
        ),
        fontFamily: textFont,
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
