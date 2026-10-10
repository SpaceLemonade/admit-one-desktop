import 'dart:async';

import 'package:flutter/material.dart';

import '../api/api.dart';
import '../widgets/ember_button.dart';
import '../widgets/ember_dialog.dart';

/// Opens the panel for changing the signed-in user's password on the server [api].
Future<void> showChangePassword(BuildContext context, JellyfinClient api) => showDialog<void>(context: context, builder: (_) => ChangePasswordDialog(api: api));

/// Change the account's password: the current one, the new one twice. The server checks the
/// current password, so a wrong one is reported and nothing changes.
class ChangePasswordDialog extends StatefulWidget {
  const ChangePasswordDialog({super.key, required this.api});

  final JellyfinClient api;

  @override
  State<ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<ChangePasswordDialog> {
  final _current = TextEditingController(), _next = TextEditingController(), _again = TextEditingController();
  final _currentFocus = FocusNode(), _nextFocus = FocusNode(), _againFocus = FocusNode();
  bool _busy = false, _done = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_current, _next, _again]) {
      c.dispose();
    }
    for (final f in [_currentFocus, _nextFocus, _againFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  void _fail(String message, FocusNode focus) {
    setState(() {
      _busy = false;
      _error = message;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focus.requestFocus();
    });
  }

  Future<void> _change() async {
    if (_busy || _done) return;
    if (_next.text.isEmpty) return _fail('Type a new password.', _nextFocus);
    if (_next.text != _again.text) return _fail('The two new passwords are not the same.', _againFocus);
    if (_next.text == _current.text) return _fail('The new password is the same as the current one.', _nextFocus);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.changePassword(current: _current.text, next: _next.text);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _done = true;
      });
    } on Object catch (e) {
      if (!mounted) return;
      switch (e) {
        case JellyfinException(isUnauthorized: true):
          _current.selection = TextSelection(baseOffset: 0, extentOffset: _current.text.length);
          _fail('The current password is wrong. Nothing was changed.', _currentFocus);
        case JellyfinException(statusCode: 0) || TimeoutException():
          _fail("Can't reach the server. Nothing was changed.", _currentFocus);
        case JellyfinException(:final statusCode):
          _fail('The server refused the change (error $statusCode).', _currentFocus);
        default:
          _fail('The password was not changed.', _currentFocus);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.api.userName;
    if (_done) {
      return EmberDialog(
        title: 'Password changed',
        note: 'Use the new password from now on. This computer stays signed in; other devices on this account may be asked to sign in again.',
        actions: [EmberButton(label: 'Done', icon: Icons.check_rounded, primary: true, autofocus: true, onPressed: () => Navigator.of(context).pop())],
        children: const [],
      );
    }
    return EmberDialog(
      title: 'Change password',
      note: name == null ? 'For the account signed in here.' : 'For $name, on every device.',
      actions: [
        EmberButton(label: 'Cancel', onPressed: _busy ? null : () => Navigator.of(context).pop()),
        EmberButton(label: _busy ? 'Changing' : 'Change password', icon: Icons.check_rounded, primary: true, busy: _busy, onPressed: _change),
      ],
      children: [
        EmberField(controller: _current, focusNode: _currentFocus, label: 'Current password', icon: Icons.lock_outline, obscure: true, autofocus: true, enabled: !_busy, onSubmitted: (_) => _nextFocus.requestFocus()),
        const SizedBox(height: 12),
        EmberField(controller: _next, focusNode: _nextFocus, label: 'New password', icon: Icons.key_rounded, obscure: true, enabled: !_busy, onSubmitted: (_) => _againFocus.requestFocus()),
        const SizedBox(height: 12),
        EmberField(controller: _again, focusNode: _againFocus, label: 'New password again', icon: Icons.key_rounded, obscure: true, enabled: !_busy, onSubmitted: (_) => _change()),
        EmberDialogMessage(_error),
      ],
    );
  }
}
