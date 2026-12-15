import 'package:flutter/painting.dart';

/// The colours of one theme. A theme is chosen as two colours, a main colour (the ground every
/// page sits on) and an accent (buttons, highlights, progress); every other shade is worked out
/// from those two by [Palette.from], the same way in the TV app, so a theme looks alike everywhere.
class Palette {
  const Palette({
    required this.ground,
    required this.groundDeep,
    required this.raised,
    required this.line,
    required this.accent,
    required this.onAccent,
    required this.text,
    required this.textMuted,
  });

  /// The page background.
  final Color ground;

  /// Darker: the bars, the player's panels, and text on white or on the accent.
  final Color groundDeep;

  /// Lighter: cards, hovered rows, empty poster frames.
  final Color raised;

  /// Lighter still: outlines and dividers.
  final Color line;

  final Color accent;

  /// Text and icons drawn on the accent.
  final Color onAccent;

  final Color text;
  final Color textMuted;

  /// The original look: olive ground, orange accent. Kept exactly, rather than worked out.
  static const ember = Palette(
    ground: Color(0xFF2F3128),
    groundDeep: Color(0xFF1C1D17),
    raised: Color(0xFF3D4034),
    line: Color(0xFF565948),
    accent: Color(0xFFF56E0F),
    onAccent: Color(0xFF1C1D17),
    text: Color(0xFFE4E6D6),
    textMuted: Color(0xFFA9AC98),
  );

  /// Every shade from a [main] colour and an [accent]. The main colour is kept dark (its lightness
  /// held between 6 and 22 per cent) so white text and posters always read well on it; the shades
  /// keep its hue, and the text takes a little of it.
  static Palette from(Color main, Color accent) {
    final m = HSLColor.fromColor(main.withValues(alpha: 1));
    final l = m.lightness.clamp(0.06, 0.22);
    final s = m.saturation;
    HSLColor shade(double lightness, [double? saturation]) => HSLColor.fromAHSL(1, m.hue, saturation ?? s, lightness.clamp(0, 1));
    final groundDeep = shade(l * 0.57).toColor();
    final a = accent.withValues(alpha: 1);
    return Palette(
      ground: shade(l).toColor(),
      groundDeep: groundDeep,
      raised: shade(l + 0.052).toColor(),
      line: shade(l + 0.141).toColor(),
      accent: a,
      onAccent: a.computeLuminance() > 0.3 ? groundDeep : const Color(0xFFFFFFFF),
      text: shade(0.87, (s * 2.35).clamp(0, 0.24)).toColor(),
      textMuted: shade(0.635, s.clamp(0, 0.15)).toColor(),
    );
  }
}

/// A built-in theme.
class ThemePreset {
  const ThemePreset(this.id, this.name, this.main, this.accent);

  /// Stored in the settings and on the server; never shown.
  final String id;
  final String name;
  final Color main;
  final Color accent;

  Palette get palette => id == 'ember' ? Palette.ember : Palette.from(main, accent);
}

/// The built-in themes, in the order they are offered. The first is the default.
const themePresets = [
  ThemePreset('ember', 'Ember', Color(0xFF2F3128), Color(0xFFF56E0F)),
  ThemePreset('velvet', 'Velvet', Color(0xFF2B1A1E), Color(0xFFE8B04A)),
  ThemePreset('drive-in', 'Drive-In', Color(0xFF161B2E), Color(0xFFFF4F9A)),
  ThemePreset('matinee', 'Matinee', Color(0xFF1E2B2C), Color(0xFFF2C94C)),
  ThemePreset('noir', 'Noir', Color(0xFF1C1C1E), Color(0xFFE0313E)),
  ThemePreset('arcade', 'Arcade', Color(0xFF1F1633), Color(0xFF2EE6D6)),
  ThemePreset('forest', 'Forest', Color(0xFF1B2A20), Color(0xFFFF9F1C)),
  ThemePreset('rental-night', 'Rental Night', Color(0xFF14204F), Color(0xFFF7C600)),
  ThemePreset('cyberpunk', 'Cyberpunk', Color(0xFF111328), Color(0xFFFCEE0A)),
  ThemePreset('midnight-gold', 'Midnight Gold', Color(0xFF0E1525), Color(0xFFE6B84C)),
  ThemePreset('vhs-sunset', 'VHS Sunset', Color(0xFF22132B), Color(0xFFFF6B4A)),
  ThemePreset('scifi-ice', 'Sci-Fi Ice', Color(0xFF101E28), Color(0xFF38BDF8)),
  ThemePreset('crimson-cinema', 'Crimson Cinema', Color(0xFF240E14), Color(0xFFFF3B5C)),
  ThemePreset('emerald-lounge', 'Emerald Lounge', Color(0xFF0F211B), Color(0xFF34D399)),
];

/// Main colours offered for a custom theme, all dark.
const customMainColors = [
  Color(0xFF2F3128), // olive
  Color(0xFF1C1C1E), // charcoal
  Color(0xFF222831), // slate
  Color(0xFF161B2E), // navy
  Color(0xFF14204F), // royal
  Color(0xFF1E2B2C), // teal
  Color(0xFF1B2A20), // forest
  Color(0xFF2A1B33), // plum
  Color(0xFF1F1633), // violet
  Color(0xFF2B1A1E), // burgundy
  Color(0xFF2B2119), // brown
  Color(0xFF1E1714), // espresso
];

/// Accent colours offered for a custom theme.
const customAccentColors = [
  Color(0xFFF56E0F), // orange
  Color(0xFFFF9F1C), // amber
  Color(0xFFE8B04A), // gold
  Color(0xFFF7C600), // yellow
  Color(0xFFA3D94F), // lime
  Color(0xFF3DCB6C), // green
  Color(0xFF22C4B0), // teal
  Color(0xFF2EE6D6), // cyan
  Color(0xFF4FA3FF), // sky
  Color(0xFF3D6BFF), // blue
  Color(0xFF8C6BFF), // violet
  Color(0xFFC15CFF), // purple
  Color(0xFFFF4F9A), // pink
  Color(0xFFFF6B81), // rose
  Color(0xFFE0313E), // red
  Color(0xFFC9CCD1), // silver
];

/// "#RRGGBB" for a colour, as stored on the server.
String colorToHex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// A colour from "#RRGGBB" (or "RRGGBB"), or null for anything else.
Color? colorFromHex(Object? hex) {
  if (hex is! String) return null;
  final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(hex.trim());
  return m == null ? null : Color(0xFF000000 | int.parse(m[1]!, radix: 16));
}
