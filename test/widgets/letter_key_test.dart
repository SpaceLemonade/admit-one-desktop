import 'package:admit_one/widgets/letter_key.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _LetterIntent extends Intent {
  const _LetterIntent();
}

void main() {
  late int fired;
  late TextEditingController text;
  late FocusNode field;
  late FocusNode button;

  setUp(() {
    fired = 0;
    text = TextEditingController();
    field = FocusNode();
    button = FocusNode();
  });

  tearDown(() {
    text.dispose();
    field.dispose();
    button.dispose();
  });

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Shortcuts(
        shortcuts: const {SingleActivator(LogicalKeyboardKey.keyF): _LetterIntent()},
        child: Actions(
          actions: {_LetterIntent: LetterKeyAction<_LetterIntent>(() => fired++)},
          child: Material(
            child: Column(
              children: [
                TextField(controller: text, focusNode: field),
                Focus(focusNode: button, child: const Text('button')),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('F is left for the text box to type', (tester) async {
    await pump(tester);
    field.requestFocus();
    await tester.pump();
    // unhandled is what lets the character through to the text box
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    expect(handled, isFalse);
    expect(fired, 0);
  });

  testWidgets('F works as the shortcut anywhere else', (tester) async {
    await pump(tester);
    button.requestFocus();
    await tester.pump();
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    expect(fired, 1);
    expect(handled, isTrue);
  });
}
