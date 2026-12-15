import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/form_factor.dart';
import '../app/settings.dart';
import '../theme/ember.dart';
import '../theme/palette.dart';

/// The Theme section of Settings: a tile for each built-in theme and one for Custom, each drawn in
/// its own colours. With Custom chosen, two rows of swatches below pick its main colour and its
/// accent. Arrow keys move between tiles and swatches; Enter, Space or a click chooses.
class ThemePicker extends StatelessWidget {
  const ThemePicker({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final custom = settings.themeId == Settings.customTheme;
    final t = Theme.of(context).textTheme;
    Widget label(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Text(text, style: t.titleLarge!.copyWith(fontSize: phoneLayout ? 16 : 17)),
    );
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0;
        final inner = box.maxWidth - 32;
        // a phone shows three tiles a row; a wider window five (three rows of five for the 14 presets + Custom)
        final tileWidth = phoneLayout ? (inner - 2 * gap) / 3 : ((inner - 4 * gap) / 5).clamp(110.0, 134.0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text('The colours of every page. Applies on every device signed in to this account.', style: t.bodyMedium!.copyWith(color: Ember.textMuted)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final preset in themePresets)
                    _ThemeTile(
                      width: tileWidth,
                      name: preset.name,
                      palette: preset.palette,
                      chosen: settings.themeId == preset.id,
                      onChoose: () => settings.choosePreset(preset),
                    ),
                  _ThemeTile(
                    width: tileWidth,
                    name: 'Custom',
                    palette: Palette.from(settings.themeMain, settings.themeAccent),
                    chosen: custom,
                    custom: true,
                    onChoose: () => settings.chooseCustom(),
                  ),
                ],
              ),
            ),
            if (custom) ...[
              label('Main colour'),
              _Swatches(colors: customMainColors, chosen: settings.themeMain, onChoose: (c) => settings.chooseCustom(main: c), names: 'Main colour'),
              label('Accent colour'),
              _Swatches(colors: customAccentColors, chosen: settings.themeAccent, onChoose: (c) => settings.chooseCustom(accent: c), names: 'Accent colour'),
            ],
          ],
        );
      },
    );
  }
}

/// Something that can be chosen with Enter, Space or a click, and scrolls itself into view when
/// it gets focus. [builder] draws it, knowing whether it is focused or hovered.
class _Choosable extends StatefulWidget {
  const _Choosable({required this.label, required this.onChoose, required this.builder});

  final String label;
  final VoidCallback onChoose;
  final Widget Function(bool focused, bool hovered) builder;

  @override
  State<_Choosable> createState() => _ChoosableState();
}

class _ChoosableState extends State<_Choosable> {
  bool _focused = false, _hovered = false;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    child: FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onChoose())},
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      onFocusChange: (has) {
        if (has) Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 160), alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      },
      child: GestureDetector(onTap: widget.onChoose, behavior: HitTestBehavior.opaque, child: widget.builder(_focused, _hovered)),
    ),
  );
}

/// One theme, drawn as a tiny page in its colours: a row of poster frames, an accent button and
/// the theme's name. The chosen one carries a tick; the focused one a white ring.
class _ThemeTile extends StatelessWidget {
  const _ThemeTile({required this.width, required this.name, required this.palette, required this.chosen, required this.onChoose, this.custom = false});

  final double width;
  final String name;
  final Palette palette;
  final bool chosen;
  final bool custom;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) => _Choosable(
    label: '$name theme${chosen ? ', chosen' : ''}',
    onChoose: onChoose,
    builder: (focused, hovered) {
      final height = width * 0.66;
      final frame = width * 0.15;
      return AnimatedScale(
        scale: focused || hovered ? 1.05 : 1,
        duration: const Duration(milliseconds: 120),
        child: Container(
          width: width,
          height: height,
          padding: EdgeInsets.all(width * 0.07),
          decoration: BoxDecoration(
            color: palette.ground,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: focused ? Ember.white : (chosen ? palette.accent : palette.line), width: focused || chosen ? 3 : 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    Container(width: frame, height: frame * 1.45, decoration: BoxDecoration(color: palette.raised, borderRadius: BorderRadius.circular(3))),
                    SizedBox(width: frame * 0.3),
                  ],
                  const Spacer(),
                  if (chosen)
                    Container(
                      width: frame * 1.1,
                      height: frame * 1.1,
                      decoration: BoxDecoration(color: palette.accent, shape: BoxShape.circle),
                      child: Icon(Icons.check_rounded, size: frame * 0.85, color: palette.onAccent),
                    )
                  else if (custom)
                    Icon(Icons.palette_outlined, size: frame * 1.1, color: palette.textMuted),
                ],
              ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: Ember.textFont, fontWeight: FontWeight.w800, fontSize: phoneLayout ? 12.5 : 14, color: palette.text)),
                  ),
                  Container(width: frame * 1.6, height: frame * 0.55, decoration: BoxDecoration(color: palette.accent, borderRadius: BorderRadius.circular(frame))),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// A row of colour swatches; the chosen one has a tick, the focused one a white ring.
class _Swatches extends StatelessWidget {
  const _Swatches({required this.colors, required this.chosen, required this.onChoose, required this.names});

  final List<Color> colors;
  final Color chosen;
  final ValueChanged<Color> onChoose;
  final String names;

  @override
  Widget build(BuildContext context) {
    final size = phoneLayout ? 34.0 : 38.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final (i, c) in colors.indexed)
            _Choosable(
              label: '$names ${i + 1}${c == chosen ? ', chosen' : ''}',
              onChoose: () => onChoose(c),
              builder: (focused, hovered) => AnimatedScale(
                scale: focused || hovered ? 1.12 : 1,
                duration: const Duration(milliseconds: 120),
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(color: focused ? Ember.white : (c == chosen ? Ember.text : Ember.line), width: focused || c == chosen ? 3 : 1),
                  ),
                  child: c == chosen ? Icon(Icons.check_rounded, size: size * 0.55, color: c.computeLuminance() > 0.3 ? const Color(0xFF1C1D17) : Ember.white) : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
