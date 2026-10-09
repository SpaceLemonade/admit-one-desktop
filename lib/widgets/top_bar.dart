import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/ember.dart';

enum TopBarItem { home, genres, movies, shows, search, roulette }

/// The bar along the top of every browsing screen: wordmark, Home / Genres / Movies / Shows /
/// Search, the Roulette shuffle icon, and the clock. Items take keyboard focus like everything else.
class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.active, required this.onSelect});

  final TopBarItem active;
  final void Function(TopBarItem item) onSelect;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(48, 18, 48, 6),
      child: Row(
        children: [
          const Text('BLOCKBUSTER', style: TextStyle(fontFamily: Ember.titleFont, fontSize: 42, color: Ember.accent, letterSpacing: 1.5, height: 1)),
          const SizedBox(width: 48),
          _Pill(label: 'Home', selected: active == TopBarItem.home, onTap: () => onSelect(TopBarItem.home)),
          _Pill(label: 'Genres', selected: active == TopBarItem.genres, onTap: () => onSelect(TopBarItem.genres)),
          _Pill(label: 'Movies', selected: active == TopBarItem.movies, onTap: () => onSelect(TopBarItem.movies)),
          _Pill(label: 'Shows', selected: active == TopBarItem.shows, onTap: () => onSelect(TopBarItem.shows)),
          _Pill(label: 'Search', selected: active == TopBarItem.search, onTap: () => onSelect(TopBarItem.search)),
          _Pill(icon: Icons.shuffle_rounded, selected: active == TopBarItem.roulette, onTap: () => onSelect(TopBarItem.roulette)),
          const Spacer(),
          const _Clock(),
        ],
      ),
    );
  }
}

class _Pill extends StatefulWidget {
  const _Pill({this.label, this.icon, required this.selected, required this.onTap});

  final String? label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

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
              padding: EdgeInsets.symmetric(horizontal: widget.icon != null ? 12 : 18, vertical: 9),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(22)),
              child: widget.icon != null
                  ? Icon(widget.icon, size: 22, color: fg)
                  : Text(widget.label!, style: TextStyle(fontFamily: Ember.textFont, fontSize: 16, fontWeight: FontWeight.w700, color: fg)),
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
