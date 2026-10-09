import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/ember.dart';

/// A pill button in the Ember style: dark and translucent, solid white with dark text when focused.
class EmberButton extends StatefulWidget {
  const EmberButton({super.key, required this.label, required this.onPressed, this.icon, this.autofocus = false});

  final String label;
  final VoidCallback onPressed;
  final IconData? icon;
  final bool autofocus;

  @override
  State<EmberButton> createState() => _EmberButtonState();
}

class _EmberButtonState extends State<EmberButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final fg = _focused ? Ember.groundDeep : Ember.white;
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent && (e.logicalKey.keyLabel == 'Enter' || e.logicalKey.keyLabel == ' ')) {
          widget.onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(builder: (context) {
        return GestureDetector(
          onTap: () {
            Focus.of(context).requestFocus();
            widget.onPressed();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
            decoration: BoxDecoration(color: _focused ? Ember.white : const Color(0x991C1D17), borderRadius: BorderRadius.circular(24)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[Icon(widget.icon, size: 22, color: fg), const SizedBox(width: 6)],
                Text(widget.label, style: TextStyle(fontFamily: Ember.textFont, fontSize: 16, fontWeight: FontWeight.w700, color: fg)),
              ],
            ),
          ),
        );
      }),
    );
  }
}
