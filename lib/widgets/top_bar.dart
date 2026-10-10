import 'dart:async';

import 'package:flutter/material.dart';

import '../screens/settings_screen.dart';
import '../theme/ember.dart';
import 'user_menu.dart';

enum TopBarItem { home, genres, movies, shows, search, roulette }

/// The bar along the top of every browsing screen: wordmark, Home / Genres / Movies / Shows /
/// Search, the Roulette shuffle icon, and the clock. Items take keyboard focus like everything else.
class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.active, required this.onSelect, this.trailing});

  final TopBarItem active;
  final void Function(TopBarItem item) onSelect;

  /// Shown at the right, before the clock. Defaults to the user menu (Settings, Switch user, Sign out).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    // Adapts to the window: full size when wide; a smaller wordmark, tighter pills and no clock
    // when narrow (a half-screen tile); the pills scroll sideways if they still don't fit.
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final compact = w < 1100;
      final tiny = w < 760;
      final pad = tiny ? 16.0 : (compact ? 28.0 : 48.0);
      // The shell draws a back arrow at the top left on every page but the first: make room for it.
      final back = Navigator.of(context).canPop() ? 44.0 : 0.0;
      return Padding(
        padding: EdgeInsets.fromLTRB(pad + back, tiny ? 10 : 18, pad, 6),
        child: Row(
          children: [
            Text(tiny ? 'BB' : 'BLOCKBUSTER',
                style: TextStyle(fontFamily: Ember.titleFont, fontSize: compact ? 32 : 42, color: Ember.accent, letterSpacing: 1.5, height: 1)),
            SizedBox(width: tiny ? 12 : (compact ? 24 : 48)),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _Pill(label: 'Home', compact: compact, selected: active == TopBarItem.home, onTap: () => onSelect(TopBarItem.home)),
                    _Pill(label: 'Genres', compact: compact, selected: active == TopBarItem.genres, onTap: () => onSelect(TopBarItem.genres)),
                    _Pill(label: 'Movies', compact: compact, selected: active == TopBarItem.movies, onTap: () => onSelect(TopBarItem.movies)),
                    _Pill(label: 'Shows', compact: compact, selected: active == TopBarItem.shows, onTap: () => onSelect(TopBarItem.shows)),
                    _Pill(label: 'Search', compact: compact, selected: active == TopBarItem.search, onTap: () => onSelect(TopBarItem.search)),
                    _Pill(icon: Icons.shuffle_rounded, compact: compact, selected: active == TopBarItem.roulette, onTap: () => onSelect(TopBarItem.roulette)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            trailing ?? UserMenu(onSettings: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()))),
            if (!compact) ...[const SizedBox(width: 16), const _Clock()],
          ],
        ),
      );
    });
  }
}

class _Pill extends StatefulWidget {
  const _Pill({this.label, this.icon, required this.selected, required this.onTap, this.compact = false});

  final String? label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  State<_Pill> createState() => _PillState();
}

class _PillState extends State<_Pill> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bg = _focused ? Ember.white : (widget.selected ? Ember.line : Colors.transparent);
    final fg = _focused ? Ember.groundDeep : Ember.white;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Focus(
        onFocusChange: (f) => setState(() => _focused = f),
        child: Builder(builder: (context) {
          return GestureDetector(
            onTap: () {
              Focus.of(context).requestFocus();
              widget.onTap();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: EdgeInsets.symmetric(horizontal: widget.icon != null ? 12 : (widget.compact ? 12 : 18), vertical: widget.compact ? 7 : 9),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(22)),
              child: widget.icon != null
                  ? Icon(widget.icon, size: 22, color: fg)
                  : Text(widget.label!, style: TextStyle(fontFamily: Ember.textFont, fontSize: widget.compact ? 14 : 16, fontWeight: FontWeight.w700, color: fg)),
            ),
          );
        }),
      ),
    );
  }
}

class _Clock extends StatefulWidget {
  const _Clock();

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  late Timer _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 20), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final h = now.hour % 12 == 0 ? 12 : now.hour % 12;
    return Text('$h:${now.minute.toString().padLeft(2, '0')}', style: const TextStyle(fontFamily: Ember.textFont, fontSize: 22, color: Ember.white));
  }
}
