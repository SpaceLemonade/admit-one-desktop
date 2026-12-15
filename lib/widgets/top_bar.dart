import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screens/settings_screen.dart';
import '../theme/ember.dart';
import 'marquee_logo.dart';
import 'user_menu.dart';

/// The fixed destinations in the bar. Libraries (films, shows, collections, home videos) are not
/// fixed: the server says which exist, and each gets its own pill under [TopBarItem.library].
enum TopBarItem { home, collections, library, explore, search, roulette }

/// A library shown as a pill in the bar.
class BarLibrary {
  const BarLibrary({required this.id, required this.name, this.kind});
  final String id;
  final String name;

  /// Jellyfin's collection type: movies, tvshows, boxsets, homevideos, musicvideos, or null for a
  /// mixed folder.
  final String? kind;

  @override
  bool operator ==(Object other) => other is BarLibrary && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

/// The bar along the top of every browsing screen: wordmark, Home / Collections / one pill
/// per library / Search, the Roulette shuffle icon, and the clock. Items take keyboard focus like everything else.
class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    required this.active,
    required this.onSelect,
    this.trailing,
    this.onBack,
    this.activeFocusNode,
    this.libraries = const [],
    this.activeLibraryId,
    this.onSelectLibrary,
    this.showCollections = false,
    this.showExplore = true,
  });

  final TopBarItem active;
  final void Function(TopBarItem item) onSelect;

  /// Shown at the right, before the clock. Defaults to the user menu (Settings, Switch user, Sign out).
  final Widget? trailing;

  /// When set, a back arrow is shown at the left.
  final VoidCallback? onBack;

  /// The server's libraries, in its order; each is a pill between Home and Search.
  final List<BarLibrary> libraries;

  /// Whether the library has film collections to offer (a pill between Home and the libraries).
  final bool showCollections;

  /// Whether the Explore tab (Seerr discovery & requests) is shown in the bar.
  final bool showExplore;

  /// Which library pill is lit (when [active] is [TopBarItem.library]).
  final String? activeLibraryId;
  final void Function(BarLibrary library)? onSelectLibrary;

  /// Focus node for the active item, so the app can move the keyboard focus up into the bar.
  final FocusNode? activeFocusNode;

  @override
  Widget build(BuildContext context) {
    // Adapts to the window: full size when wide; a smaller wordmark, tighter pills and no clock
    // when narrow (a half-screen tile); the pills scroll sideways if they still don't fit.
    // The app shell shows one bar above all pages; a screen's own bar then draws nothing.
    if (TopBarHost.isHosting(context)) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final compact = w < 1100;
        final tiny = w < 760;
        final pad = tiny ? 16.0 : (compact ? 28.0 : 48.0);
        return Padding(
          // as slim as the logo allows
          padding: EdgeInsets.fromLTRB(pad, tiny ? 4 : 5, pad, 1),
          child: Row(
            children: [
              // The arrow keeps its space when hidden, so the bar never shifts between pages.
              Visibility(
                visible: onBack != null,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _BackArrow(onPressed: onBack ?? () {}),
                ),
              ),
              // The logo: the Admit One marquee, a little shorter than the bar so it sits inside it.
              SizedBox(
                height: tiny ? 43 : (compact ? 51 : 61),
                child: Center(child: MarqueeLogo(height: tiny ? 34 : (compact ? 40 : 48))),
              ),
              SizedBox(width: tiny ? 12 : (compact ? 24 : 48)),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _Pill(
                        label: 'Home',
                        compact: compact,
                        focusNode: active == TopBarItem.home ? activeFocusNode : null,
                        selected: active == TopBarItem.home,
                        onTap: () => onSelect(TopBarItem.home),
                      ),
                      if (showCollections)
                        _Pill(
                          label: 'Collections',
                          compact: compact,
                          focusNode: active == TopBarItem.collections ? activeFocusNode : null,
                          selected: active == TopBarItem.collections,
                          onTap: () => onSelect(TopBarItem.collections),
                        ),
                      for (final lib in libraries)
                        _Pill(
                          label: lib.name,
                          compact: compact,
                          focusNode: active == TopBarItem.library && activeLibraryId == lib.id ? activeFocusNode : null,
                          selected: active == TopBarItem.library && activeLibraryId == lib.id,
                          onTap: () => onSelectLibrary?.call(lib),
                        ),
                      if (showExplore)
                        _Pill(
                          label: 'Explore',
                          compact: compact,
                          focusNode: active == TopBarItem.explore ? activeFocusNode : null,
                          selected: active == TopBarItem.explore,
                          onTap: () => onSelect(TopBarItem.explore),
                        ),
                      _Pill(
                        label: 'Search',
                        compact: compact,
                        focusNode: active == TopBarItem.search ? activeFocusNode : null,
                        selected: active == TopBarItem.search,
                        onTap: () => onSelect(TopBarItem.search),
                      ),
                      _Pill(
                        icon: Icons.shuffle_rounded,
                        compact: compact,
                        focusNode: active == TopBarItem.roulette ? activeFocusNode : null,
                        selected: active == TopBarItem.roulette,
                        onTap: () => onSelect(TopBarItem.roulette),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              trailing ??
                  UserMenu(onSettings: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()))),
              if (!compact) ...[const SizedBox(width: 16), const _Clock()],
            ],
          ),
        );
      },
    );
  }
}

class _Pill extends StatefulWidget {
  const _Pill({this.label, this.icon, required this.selected, required this.onTap, this.compact = false, this.focusNode});

  final String? label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;
  final FocusNode? focusNode;

  @override
  State<_Pill> createState() => _PillState();
}

class _PillState extends State<_Pill> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final lit = _focused || _hovered; // the keyboard's selection, or the pointer over it
    final bg = lit ? Ember.white : (widget.selected ? Ember.line : Colors.transparent);
    final fg = lit ? Ember.groundDeep : Ember.white;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Focus(
          focusNode: widget.focusNode,
          onFocusChange: (f) => setState(() => _focused = f),
          onKeyEvent: (node, e) {
            if (e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.space)) {
              widget.onTap();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Builder(
            builder: (context) {
              return GestureDetector(
                onTap: () {
                  Focus.of(context).requestFocus();
                  widget.onTap();
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.icon != null ? 12 : (widget.compact ? 12 : 18),
                    vertical: widget.compact ? 7 : 9,
                  ),
                  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(22)),
                  child: widget.icon != null
                      ? Icon(widget.icon, size: 22, color: fg)
                      : Text(
                          widget.label!,
                          style: TextStyle(
                            fontFamily: Ember.textFont,
                            fontSize: widget.compact ? 14 : 16,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                ),
              );
            },
          ),
        ),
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
    return Text(
      '$h:${now.minute.toString().padLeft(2, '0')}',
      style: const TextStyle(fontFamily: Ember.textFont, fontSize: 22, color: Ember.white),
    );
  }
}

/// Marks the part of the app whose pages sit under the shell's fixed top bar.
class TopBarHost extends InheritedWidget {
  const TopBarHost({super.key, this.onSelect, required super.child});

  final void Function(TopBarItem item)? onSelect;

  static bool isHosting(BuildContext context) => context.getInheritedWidgetOfExactType<TopBarHost>() != null;

  static void Function(TopBarItem item)? selectOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TopBarHost>()?.onSelect;

  @override
  bool updateShouldNotify(TopBarHost oldWidget) => onSelect != oldWidget.onSelect;
}

/// The round back arrow at the left of the bar. Mouse only: on the keyboard, Esc goes back.
class _BackArrow extends StatefulWidget {
  const _BackArrow({required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<_BackArrow> createState() => _BackArrowState();
}

class _BackArrowState extends State<_BackArrow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: _hover ? Ember.white : Ember.groundDeep.withValues(alpha: 0.6), shape: BoxShape.circle),
          child: Icon(Icons.arrow_back_rounded, size: 22, color: _hover ? Ember.groundDeep : Ember.white),
        ),
      ),
    );
  }
}

/// The phone's header: back arrow (when there is somewhere to go back to), the marquee, and at the
/// right the cast button and the user menu. Sits under the status bar.
class PhoneHeader extends StatelessWidget {
  const PhoneHeader({super.key, this.onBack, required this.trailing});

  final VoidCallback? onBack;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(onBack == null ? 12 : 4, MediaQuery.paddingOf(context).top + 2, 10, 2),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            if (onBack != null)
              IconButton(
                onPressed: onBack,
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_rounded, color: Ember.white),
              ),
            const MarqueeLogo(height: 34),
            const Spacer(),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// One destination in the phone's tab bar.
class PhoneTab {
  const PhoneTab({required this.label, required this.icon, required this.selected, required this.onTap});
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
}

/// The phone's tab bar along the bottom: Home, Collections, each library, Search, Roulette. The
/// lit tab has an orange pill behind its icon.
class PhoneTabBar extends StatelessWidget {
  const PhoneTabBar({super.key, required this.tabs});

  final List<PhoneTab> tabs;

  /// The icon for a library pill, from its kind.
  static IconData iconFor(String? kind) => switch (kind) {
        'movies' => Icons.movie_outlined,
        'tvshows' => Icons.tv_rounded,
        'boxsets' => Icons.collections_bookmark_outlined,
        'homevideos' => Icons.videocam_outlined,
        'musicvideos' => Icons.music_video_outlined,
        _ => Icons.folder_outlined,
      };

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: Ember.groundDeep, border: Border(top: BorderSide(color: Color(0x33FFFFFF), width: 0.5))),
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              for (final t in tabs)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: t.selected,
                    label: t.label,
                    child: InkResponse(
                      onTap: t.onTap,
                      radius: 36,
                      highlightColor: Colors.transparent,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            width: 52,
                            height: 30,
                            decoration: BoxDecoration(color: t.selected ? Ember.accent : Colors.transparent, borderRadius: BorderRadius.circular(15)),
                            child: Icon(t.icon, size: 22, color: t.selected ? Ember.onAccent : Ember.text),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            t.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontFamily: Ember.textFont, fontSize: 11.5, fontWeight: t.selected ? FontWeight.w800 : FontWeight.w600, color: t.selected ? Ember.white : Ember.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
