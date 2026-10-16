import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_scope.dart';
import '../screens/approve_code.dart';
import '../theme/ember.dart';

enum _Choice { stubs, settings, approveCode, switchUser, signOut }

/// The signed-in user at the end of the top bar: initial and name (the initial alone when the
/// window is narrower than [compactBelow], where the bar is short of room). Enter or a click opens a menu:
/// Stubs (every film watched), Settings, Sign in another device (approve its Quick Connect code), Switch user, Sign out.
///
/// Switch user goes back to the sign-in screen and leaves this device signed in on the server.
/// Sign out also ends the session on the server, when it is one this app signed in itself.
class UserMenu extends StatefulWidget {
  const UserMenu({super.key, this.onStubs, required this.onSettings, this.compactBelow = 1100});

  /// Opens the Stubs page; without it the menu has no Stubs entry.
  final VoidCallback? onStubs;

  /// Opens the Settings screen.
  final VoidCallback onSettings;

  /// Window width under which only the initial shows; the top bar's own compact width.
  final double compactBelow;

  @override
  State<UserMenu> createState() => _UserMenuState();
}

class _UserMenuState extends State<UserMenu> {
  static const double _menuWidth = 260;

  bool _focused = false, _hovered = false;

  Future<void> _open() async {
    final scope = AppScope.of(context);
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final below = box.localToGlobal(Offset(0, box.size.height + 6), ancestor: overlay);
    final t = Theme.of(context).textTheme.labelLarge!;
    PopupMenuItem<_Choice> item(_Choice value, IconData icon, String label) => PopupMenuItem(
      value: value,
      height: 44,
      child: Row(children: [Icon(icon, size: 20, color: Ember.white), const SizedBox(width: 12), Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.copyWith(color: Ember.white)))]),
    );
    final choice = await showMenu<_Choice>(
      context: context,
      position: RelativeRect.fromLTRB(below.dx + box.size.width - _menuWidth, below.dy, overlay.size.width - below.dx - box.size.width, 0),
      color: Ember.raised,
      elevation: 12,
      constraints: const BoxConstraints(minWidth: _menuWidth, maxWidth: _menuWidth),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Ember.line)),
      items: [
        if (widget.onStubs != null) item(_Choice.stubs, Icons.confirmation_number_outlined, 'Stubs'),
        item(_Choice.settings, Icons.settings_outlined, 'Settings'),
        item(_Choice.approveCode, Icons.phonelink_lock_outlined, 'Sign in another device'),
        item(_Choice.switchUser, Icons.switch_account_outlined, 'Switch user'),
        item(_Choice.signOut, Icons.logout_rounded, 'Sign out'),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case _Choice.stubs:
        widget.onStubs?.call();
      case _Choice.settings:
        widget.onSettings();
      case _Choice.approveCode:
        final api = scope.client.value;
        if (api != null) await showApproveCode(context, api);
      case _Choice.switchUser:
        await scope.signOut();
      case _Choice.signOut:
        // Only a session this app signed in (and so saved) is ended on the server. A token that
        // came from elsewhere is left alone: ending it could break whatever else relies on it.
        final api = scope.client.value;
        final saved = await scope.store.load();
        if (api != null && saved != null && saved.accessToken == api.accessToken) {
          try {
            await api.signOut();
          } on Object {
            // the server is unreachable: signing out locally is still right
          }
        }
        await scope.signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = AppScope.of(context).client.value?.userName ?? '';
    final showName = name.isNotEmpty && MediaQuery.sizeOf(context).width >= widget.compactBelow;
    final lit = _focused || _hovered;
    final fg = lit ? Ember.groundDeep : Ember.white;
    return Semantics(
      button: true,
      label: name.isEmpty ? 'User menu' : 'User menu, $name',
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        shortcuts: const {SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.space): ActivateIntent()},
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _open())},
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        child: GestureDetector(
          onTap: _open,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 40,
            padding: EdgeInsets.fromLTRB(5, 0, showName ? 14 : 5, 0),
            decoration: BoxDecoration(color: lit ? Ember.white : Colors.transparent, borderRadius: BorderRadius.circular(20)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: Ember.accent, shape: BoxShape.circle),
                  child: name.isEmpty
                      ? const Icon(Icons.person_rounded, size: 20, color: Ember.groundDeep)
                      : Text(name.characters.first.toUpperCase(), style: const TextStyle(fontFamily: Ember.textFont, fontWeight: FontWeight.w800, fontSize: 15, color: Ember.groundDeep, height: 1)),
                ),
                if (showName) ...[
                  const SizedBox(width: 9),
                  ConstrainedBox(constraints: const BoxConstraints(maxWidth: 160), child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelLarge!.copyWith(color: fg))),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
