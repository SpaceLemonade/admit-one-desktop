import 'dart:async';

import 'package:flutter/material.dart';

import '../api/api.dart';
import '../widgets/ember_button.dart';
import '../widgets/ember_dialog.dart';

/// Opens the panel for approving a Quick Connect code shown on another device, signing that
/// device in as the user of [api].
Future<void> showApproveCode(BuildContext context, JellyfinClient api) => showDialog<void>(context: context, builder: (_) => ApproveCodeDialog(api: api));

/// Type the six-digit code a TV, phone or browser is showing on its sign-in screen (Quick
/// Connect) to sign it in to this account, with no password typed over there.
class ApproveCodeDialog extends StatefulWidget {
  const ApproveCodeDialog({super.key, required this.api});

  final JellyfinClient api;

  @override
  State<ApproveCodeDialog> createState() => _ApproveCodeDialogState();
}

class _ApproveCodeDialogState extends State<ApproveCodeDialog> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false, _done = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _fail(String message) {
    setState(() {
      _busy = false;
      _error = message;
    });
    _code.selection = TextSelection(baseOffset: 0, extentOffset: _code.text.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  Future<void> _approve() async {
    if (_busy || _done) return;
    final code = _code.text.trim();
    if (code.length != 6) return _fail('The code has six digits.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.quickConnectAuthorize(code);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _done = true;
      });
    } on Object catch (e) {
      if (!mounted) return;
      _fail(switch (e) {
        JellyfinException(statusCode: 404) => 'No device is waiting with that code. Check it and try again.',
        JellyfinException(statusCode: 0) || TimeoutException() => "Can't reach the server.",
        JellyfinException(isUnauthorized: true) => 'The server does not let this account approve codes.',
        JellyfinException(:final statusCode) => 'The server refused the code (error $statusCode).',
        _ => 'The code was not approved.',
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.api.userName;
    if (_done) {
      return EmberDialog(
        title: 'Approved',
        note: 'The other device is signing in${name == null ? '' : ' as $name'}. It can take a few seconds.',
        actions: [EmberButton(label: 'Done', icon: Icons.check_rounded, primary: true, autofocus: true, onPressed: () => Navigator.of(context).pop())],
        children: const [],
      );
    }
    return EmberDialog(
      title: 'Sign in another device',
      note: 'On the TV, phone or browser choose Quick Connect on its sign-in screen, then type the six-digit code it shows. It is signed in${name == null ? '' : ' as $name'} with no password typed there. Only approve a code from a device of your own.',
      actions: [
        EmberButton(label: 'Cancel', onPressed: _busy ? null : () => Navigator.of(context).pop()),
        EmberButton(label: _busy ? 'Approving' : 'Approve', icon: Icons.check_rounded, primary: true, busy: _busy, onPressed: _approve),
      ],
      children: [
        EmberField(controller: _code, focusNode: _focus, label: 'Code', digitsOnly: true, maxLength: 6, big: true, autofocus: true, enabled: !_busy, onSubmitted: (_) => _approve()),
        EmberDialogMessage(_error),
      ],
    );
  }
}
