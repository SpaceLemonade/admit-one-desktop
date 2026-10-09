import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/ember.dart';

/// The Ember button, as on the TV app: a pill that turns solid white when it has focus (or the
/// mouse is over it). [primary] is orange at rest, others are olive. With no [label] it is round.
/// Enter, Space or a click activates it.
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

  void _press() {
    if (!widget.busy) widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final lit = enabled && (_focused || _hovered);
    final background = lit ? Ember.white : (widget.primary ? Ember.accent : Ember.raised);
    final foreground = lit || widget.primary ? Ember.groundDeep : Ember.white;
    final round = widget.label == null;
    Widget child = AnimatedScale(
      scale: _focused ? 1.05 : 1,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 46,
        constraints: BoxConstraints(minWidth: round ? 46 : 0),
        padding: EdgeInsets.symmetric(horizontal: round ? 0 : 22),
        decoration: BoxDecoration(color: background.withValues(alpha: enabled ? 1 : 0.4), borderRadius: BorderRadius.circular(23)),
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
              Text(widget.label!, style: Theme.of(context).textTheme.labelLarge!.copyWith(color: foreground)),
            ],
          ],
        ),
      ),
    );
    if (widget.tooltip != null) child = Tooltip(message: widget.tooltip, waitDuration: const Duration(milliseconds: 500), child: child);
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
        child: GestureDetector(onTap: _press, behavior: HitTestBehavior.opaque, child: child),
      ),
    );
  }
}
