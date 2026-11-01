import 'package:flutter/widgets.dart';

/// A shortcut on a plain letter. While a text box has the focus it stands aside, so the letter
/// is typed instead of being taken by the shortcut.
class LetterKeyAction<T extends Intent> extends Action<T> {
  LetterKeyAction(this.run);

  final VoidCallback run;

  @override
  bool get isActionEnabled => FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() == null;

  @override
  Object? invoke(T intent) {
    run();
    return null;
  }
}
