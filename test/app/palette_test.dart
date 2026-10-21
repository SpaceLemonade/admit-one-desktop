// Themes: the shades worked out from two colours, and the theme setting.
import 'package:admit_one/app/settings.dart';
import 'package:admit_one/theme/palette.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  int distance(Color a, Color b) => [(a.r - b.r).abs(), (a.g - b.g).abs(), (a.b - b.b).abs()].map((d) => (d * 255).round()).reduce((x, y) => x > y ? x : y);

  test('working the shades out from olive and orange gives (almost) the original look', () {
    final made = Palette.from(Palette.ember.ground, Palette.ember.accent);
    const e = Palette.ember;
    for (final (a, b) in [(made.ground, e.ground), (made.groundDeep, e.groundDeep), (made.raised, e.raised), (made.line, e.line), (made.text, e.text), (made.textMuted, e.textMuted), (made.onAccent, e.onAccent)]) {
      expect(distance(a, b), lessThanOrEqualTo(4), reason: '$a vs $b');
    }
  });

  test('a main colour that is too light is darkened, so text stays readable', () {
    final p = Palette.from(const Color(0xFFDDEEFF), const Color(0xFF3D6BFF));
    expect(HSLColor.fromColor(p.ground).lightness, closeTo(0.22, 0.01));
    expect(p.text.computeLuminance(), greaterThan(0.6));
  });

  test('text on the accent is dark on a bright accent and white on a dark one', () {
    expect(Palette.from(const Color(0xFF161B2E), const Color(0xFFF7C600)).onAccent.computeLuminance(), lessThan(0.05));
    expect(Palette.from(const Color(0xFF161B2E), const Color(0xFF3D6BFF)).onAccent, const Color(0xFFFFFFFF));
  });

  test('colours to and from "#RRGGBB"', () {
    expect(colorToHex(const Color(0xFF2EE6D6)), '#2EE6D6');
    expect(colorFromHex('#2ee6d6'), const Color(0xFF2EE6D6));
    expect(colorFromHex('2EE6D6'), const Color(0xFF2EE6D6));
    for (final bad in ['#2EE6D', 'red', '', null, 7, '#2EE6D6FF']) {
      expect(colorFromHex(bad), isNull, reason: '$bad');
    }
  });

  test('every preset and swatch keeps the ground dark and the accent visible on it', () {
    for (final p in themePresets) {
      expect(HSLColor.fromColor(p.main).lightness, lessThanOrEqualTo(0.22), reason: p.name);
      expect(p.accent.computeLuminance() - p.palette.ground.computeLuminance(), greaterThan(0.1), reason: p.name);
    }
    for (final c in customMainColors) {
      expect(HSLColor.fromColor(c).lightness, lessThanOrEqualTo(0.22), reason: '$c');
    }
    expect(themePresets.map((p) => p.id).toSet().length, themePresets.length);
  });

  test('the theme setting: presets, custom colours, the file, and a server copy', () {
    final s = Settings();
    expect(s.themeId, 'ember');
    expect(identical(s.palette, Palette.ember), isTrue);
    s.chooseCustom(main: customMainColors[3]);
    expect([s.themeId, s.themeMain, s.themeAccent], ['custom', customMainColors[3], Palette.ember.accent]);
    expect(s.unsent.keys, ['theme']);
    final copy = Settings()..applyServerTheme(s.themePrefs);
    expect([copy.themeId, copy.themeMain], ['custom', customMainColors[3]]);
    // an unknown theme, or a custom one with a broken colour, changes nothing
    copy.applyServerTheme({'theme': 'from-the-future'});
    copy.applyServerTheme({'theme': 'custom', 'themeMain': 'blue', 'themeAccent': '#FFFFFF'});
    expect(copy.themeMain, customMainColors[3]);
    s.reset();
    expect(s.themeId, 'ember');
  });
}
