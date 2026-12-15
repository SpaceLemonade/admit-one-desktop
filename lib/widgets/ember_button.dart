import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/ember.dart';

/// The Ember button, as on the TV app: a pill that turns solid white when it has focus (or the
/// mouse is over it). [primary] is orange at rest, others are olive. With no [label] it is round.
/// A round button shows its [tooltip] as a small label underneath while it has focus or the mouse
/// is over it. Enter, Space or a click activates it.
class EmberButton extends StatefulWidget {
  const EmberButton({super.key, this.label, this.icon, required this.onPressed, this.primary = false, this.autofocus = false, this.focusNode, this.tooltip, this.busy = false});

  final String? label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool autofocus;
  final FocusNode? focusNode;
  final String? tooltip;

  /// Shows a spinner in place of the icon and ignores presses.
  final bool busy;

  @override
  State<EmberButton> createState() => _EmberButtonState();
}

class _EmberButtonState extends State<EmberButton> {
  bool _focused = false;
  bool _hovered = false;
  bool _down = false; // a finger is on it: it dips a little, so a touch is felt

  void _press() {
    if (!widget.busy) widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final lit = enabled && (_focused || _hovered);
    final background = lit ? Ember.white : (widget.primary ? Ember.accent : Ember.raised);
    final foreground = lit ? Ember.groundDeep : (widget.primary ? Ember.onAccent : Ember.white);
    final round = widget.label == null;
    Widget child = AnimatedScale(
      scale: _down ? 0.95 : (_focused ? 1.05 : 1),
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 46,
        constraints: BoxConstraints(minWidth: round ? 46 : 0),
        padding: EdgeInsets.symmetric(horizontal: round ? 0 : 22),
        decoration: BoxDecoration(
          color: background.withValues(alpha: enabled ? 1 : 0.4),
          borderRadius: BorderRadius.circular(23),
          border: Border.all(color: lit ? Ember.white : Colors.white.withValues(alpha: widget.primary ? 0.22 : 0.1), width: 1.2),
          boxShadow: enabled
              ? [
                  if (lit || widget.primary) BoxShadow(color: Ember.accent.withValues(alpha: lit ? 0.42 : 0.32), blurRadius: lit ? 18 : 14, offset: const Offset(0, 4)),
                  BoxShadow(color: Colors.black.withValues(alpha: lit ? 0.42 : 0.24), blurRadius: 12, offset: const Offset(0, 4)),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.busy)
              SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: foreground))
            else if (widget.icon != null)
              Icon(widget.icon, size: 22, color: foreground),
            if (!round) ...[
              if (widget.busy || widget.icon != null) const SizedBox(width: 8),
              Flexible(
                child: Text(
                  widget.label!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge!.copyWith(color: foreground),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    // Our own label, not Material's Tooltip: wrapped in a Tooltip the icon was not drawn at all
    // in the real window (release build), although it was in tests.
    if (widget.tooltip != null) {
      child = Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          child,
          Positioned(
            top: 52,
            left: -90,
            right: -90,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _focused || _hovered ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Ember.groundDeep.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(6)),
                    child: Text(widget.tooltip!, maxLines: 1, softWrap: false, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Ember.white, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label ?? widget.tooltip,
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        shortcuts: const {SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.space): ActivateIntent()},
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _press())},
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        child: GestureDetector(
          onTap: _press,
          onTapDown: enabled ? (_) => setState(() => _down = true) : null,
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          behavior: HitTestBehavior.opaque,
          child: child,
        ),
      ),
    );
  }
}
