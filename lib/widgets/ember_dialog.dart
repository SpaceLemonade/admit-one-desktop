import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/ember.dart';

/// A small Ember panel over the page: a title, a line of explanation, the [children] (fields, a
/// message) and a row of [actions]. Esc or a click outside closes it.
class EmberDialog extends StatelessWidget {
  const EmberDialog({super.key, required this.title, this.note, required this.children, required this.actions});

  final String title;
  final String? note;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Dialog(
      backgroundColor: Ember.ground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: Ember.line)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
          child: FocusTraversalGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title.toUpperCase(), style: t.displayMedium!.copyWith(fontSize: 34)),
                if (note != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(note!, style: t.bodyMedium!.copyWith(color: Ember.textMuted))),
                const SizedBox(height: 18),
                ...children,
                const SizedBox(height: 20),
                Wrap(alignment: WrapAlignment.end, spacing: 12, runSpacing: 12, children: actions),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A one-line text field in the Ember look, as on the sign-in screen. Up and Down leave it for the
/// field above or below (a single line has nowhere else for them to go).
class EmberField extends StatelessWidget {
  const EmberField({super.key, required this.controller, required this.label, this.hint, this.focusNode, this.icon, this.suffixIcon, this.obscure = false, this.autofocus = false, this.enabled = true, this.digitsOnly = false, this.maxLength, this.big = false, this.onChanged, this.onSubmitted});

  final TextEditingController controller;
  final String label;
  final String? hint;
  final FocusNode? focusNode;
  final IconData? icon;
  final Widget? suffixIcon;
  final bool obscure;
  final bool autofocus;
  final bool enabled;

  /// Accepts only the digits 0 to 9 (a code).
  final bool digitsOnly;
  final int? maxLength;

  /// Large, spaced-out, centred text: for typing a short code.
  final bool big;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color c, double w) => OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c, width: w));
    final base = Theme.of(context).textTheme.bodyLarge!.copyWith(color: Ember.white, fontSize: 16);
    return Builder(
      builder: (context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => FocusScope.of(context).nextFocus(),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => FocusScope.of(context).previousFocus(),
        },
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          obscureText: obscure,
          autofocus: autofocus,
          enabled: enabled,
          autocorrect: false,
          enableSuggestions: false,
          cursorColor: Ember.accent,
          keyboardType: digitsOnly ? TextInputType.number : null,
          inputFormatters: [if (digitsOnly) FilteringTextInputFormatter.digitsOnly, if (maxLength != null) LengthLimitingTextInputFormatter(maxLength)],
          textAlign: big ? TextAlign.center : TextAlign.start,
          style: big ? base.copyWith(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 8) : base,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            hintStyle: TextStyle(color: Ember.textMuted.withValues(alpha: 0.7)),
            prefixIcon: icon == null ? null : Icon(icon, size: 22),
            prefixIconColor: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.focused) ? Ember.white : Ember.textMuted),
            suffixIcon: suffixIcon,
            labelStyle: TextStyle(color: Ember.textMuted, letterSpacing: 0, fontSize: 16, fontWeight: FontWeight.w400),
            floatingLabelStyle: const TextStyle(color: Ember.white, letterSpacing: 0, fontSize: 16, fontWeight: FontWeight.w400),
            filled: true,
            fillColor: Ember.groundDeep.withValues(alpha: 0.6),
            enabledBorder: border(Ember.line, 1),
            disabledBorder: border(Ember.line, 1),
            focusedBorder: border(Ember.white, 2),
          ),
        ),
      ),
    );
  }
}

/// The line under a dialog's fields: an error in orange, or good news in white.
class EmberDialogMessage extends StatelessWidget {
  const EmberDialogMessage(this.text, {super.key, this.good = false});

  final String? text;
  final bool good;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: SizedBox(
      height: 40,
      child: text == null ? null : Text(text!, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: good ? Ember.white : Ember.accent, fontWeight: FontWeight.w700)),
    ),
  );
}
