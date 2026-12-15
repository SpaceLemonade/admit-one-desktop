import 'dart:async';

import 'package:flutter/material.dart';

import '../api/seerr_client.dart';
import '../theme/ember.dart';
import 'ember_button.dart';
import 'ember_dialog.dart';

/// Shared state & actions for connecting, probing, saving, and disconnecting Seerr / Jellyseerr.
/// Used by both the Explore onboarding card and Settings → Integrations.
class SeerrSetupController extends ChangeNotifier {
  SeerrSetupController(this.seerr)
      : urlController = TextEditingController(
          text: seerr.customUrl.isNotEmpty ? seerr.customUrl : seerr.deriveUrl(),
        ),
        keyController = TextEditingController(text: seerr.apiKey) {
    _probedUrl = urlController.text.trim();
  }

  final SeerrClient seerr;
  final TextEditingController urlController;
  final TextEditingController keyController;
  final FocusNode urlFocus = FocusNode();
  final FocusNode keyFocus = FocusNode();

  bool _disposed = false;
  bool _probing = false;
  bool? _probeDetected;
  String _probedUrl = '';
  bool _busy = false;
  bool _obscureKey = true;
  String? _error;

  bool get probing => _probing;
  bool? get probeDetected => _probeDetected;
  String get probedUrl => _probedUrl;
  bool get busy => _busy;
  bool get obscureKey => _obscureKey;
  String? get error => _error;

  void toggleObscureKey() {
    _obscureKey = !_obscureKey;
    notifyListeners();
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  /// Syncs field text from [seerr] (e.g. if `init()` just loaded a custom URL or key).
  void syncFromClient() {
    final nextUrl = seerr.customUrl.isNotEmpty ? seerr.customUrl : seerr.deriveUrl();
    if (urlController.text.trim().isEmpty && nextUrl.isNotEmpty) {
      urlController.text = nextUrl;
    }
    if (keyController.text.trim().isEmpty && seerr.apiKey.isNotEmpty) {
      keyController.text = seerr.apiKey;
    }
  }

  /// Probes `/api/v1/status` on the current (or derived) URL and updates the live status pill.
  Future<void> probe() async {
    final target = SeerrClient.normalizeUrl(urlController.text);
    _probedUrl = target;
    if (target.isEmpty) {
      _probing = false;
      _probeDetected = false;
      notifyListeners();
      return;
    }
    _probing = true;
    _probeDetected = null;
    notifyListeners();
    final detected = await seerr.probeStatus(target);
    if (_disposed) return;
    _probing = false;
    _probeDetected = detected;
    notifyListeners();
  }

  /// Tests the URL + API key against Seerr and saves them to Jellyfin `DisplayPreferences`.
  Future<bool> connectAndSave() async {
    if (_busy) return false;
    final normalizedUrl = SeerrClient.normalizeUrl(urlController.text);
    final key = keyController.text.trim();
    if (normalizedUrl.isEmpty) {
      _error = 'Enter a valid Seerr / Jellyseerr URL (e.g. http://192.168.0.10:5055).';
      notifyListeners();
      urlFocus.requestFocus();
      return false;
    }
    if (key.isEmpty) {
      _error = 'Enter your Seerr API key.';
      notifyListeners();
      keyFocus.requestFocus();
      return false;
    }

    _busy = true;
    _error = null;
    notifyListeners();
    final String? err;
    try {
      err = await seerr.testConnection(normalizedUrl, key);
    } on Object {
      if (_disposed) return false;
      _busy = false;
      _error = "Can't reach Seerr at $normalizedUrl.";
      notifyListeners();
      return false;
    }
    if (_disposed) return false;
    if (err != null) {
      _busy = false;
      _error = err;
      notifyListeners();
      return false;
    }
    urlController.text = normalizedUrl;
    try {
      await seerr.saveConfig(normalizedUrl, key);
      if (_disposed) return false;
      _busy = false;
      _probedUrl = normalizedUrl;
      _probeDetected = true;
      notifyListeners();
      return true;
    } on Object {
      if (_disposed) return false;
      _busy = false;
      _error = "Connected to Seerr, but couldn't save settings to Jellyfin.";
      notifyListeners();
      return false;
    }
  }

  /// Clears stored Seerr config from memory and Jellyfin `DisplayPreferences`.
  Future<bool> disconnect() async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await seerr.clearConfig();
      if (_disposed) return false;
      keyController.clear();
      urlController.text = seerr.deriveUrl();
      _busy = false;
      notifyListeners();
      return true;
    } on Object {
      if (_disposed) return false;
      _busy = false;
      _error = "Couldn't disconnect Seerr right now.";
      notifyListeners();
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    urlController.dispose();
    keyController.dispose();
    urlFocus.dispose();
    keyFocus.dispose();
    super.dispose();
  }
}

/// Live detection pill shown on the Explore onboarding card and in Settings → Integrations.
class SeerrStatusPill extends StatelessWidget {
  const SeerrStatusPill({super.key, required this.controller});

  final SeerrSetupController controller;

  @override
  Widget build(BuildContext context) {
    final probing = controller.probing;
    final detected = controller.probeDetected == true;
    final url = controller.probedUrl;

    final Color bg;
    final Color border;
    final Color fg;
    final String label;
    final Widget leading;

    if (probing) {
      bg = Ember.groundDeep.withValues(alpha: 0.7);
      border = Ember.line;
      fg = Ember.textMuted;
      label = url.isEmpty ? 'Checking for Seerr…' : 'Checking $url…';
      leading = SizedBox(
        width: 13,
        height: 13,
        child: CircularProgressIndicator(strokeWidth: 2, color: Ember.accent),
      );
    } else if (detected && url.isNotEmpty) {
      bg = const Color(0x2826A269);
      border = const Color(0x8826A269);
      fg = const Color(0xFF8FF0A4);
      label = 'Detected Seerr at $url';
      leading = const Icon(Icons.check_circle_rounded, size: 16, color: Color(0xFF8FF0A4));
    } else {
      bg = Ember.groundDeep.withValues(alpha: 0.7);
      border = Ember.line;
      fg = Ember.textMuted;
      label = 'Enter your Seerr / Jellyseerr address';
      leading = Icon(Icons.dns_outlined, size: 16, color: Ember.textMuted);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          leading,
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: Ember.textFont,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// URL and obscured API key fields shared by the onboarding card and Settings → Integrations dialog.
class SeerrConnectionFields extends StatelessWidget {
  const SeerrConnectionFields({
    super.key,
    required this.controller,
    required this.onSubmit,
    this.autofocusUrl = false,
  });

  final SeerrSetupController controller;
  final VoidCallback onSubmit;
  final bool autofocusUrl;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EmberField(
          controller: controller.urlController,
          focusNode: controller.urlFocus,
          label: 'Seerr URL',
          hint: 'http://192.168.0.10:5055',
          icon: Icons.link_rounded,
          autofocus: autofocusUrl,
          enabled: !controller.busy,
          onChanged: (_) => controller.clearError(),
          onSubmitted: (_) => controller.keyFocus.requestFocus(),
        ),
        const SizedBox(height: 12),
        EmberField(
          controller: controller.keyController,
          focusNode: controller.keyFocus,
          label: 'Seerr API Key',
          hint: 'Paste your API key',
          icon: Icons.key_rounded,
          obscure: controller.obscureKey,
          enabled: !controller.busy,
          suffixIcon: ExcludeFocus(
            child: IconButton(
              tooltip: controller.obscureKey ? 'Show API key' : 'Hide API key',
              icon: Icon(
                controller.obscureKey ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                size: 20,
                color: Ember.textMuted,
              ),
              onPressed: controller.toggleObscureKey,
            ),
          ),
          onChanged: (_) => controller.clearError(),
          onSubmitted: (_) => onSubmit(),
        ),
        const SizedBox(height: 6),
        Text(
          'Find in Seerr → Settings → General → API Key',
          style: t.bodyMedium!.copyWith(color: Ember.textMuted, fontSize: 12.5),
        ),
      ],
    );
  }
}

/// Opens the Settings → Integrations configuration dialog for Seerr / Jellyseerr.
Future<void> showSeerrSettingsDialog(BuildContext context, SeerrClient seerr) {
  return showDialog<void>(
    context: context,
    builder: (_) => _SeerrSettingsDialog(seerr: seerr),
  );
}

class _SeerrSettingsDialog extends StatefulWidget {
  const _SeerrSettingsDialog({required this.seerr});

  final SeerrClient seerr;

  @override
  State<_SeerrSettingsDialog> createState() => _SeerrSettingsDialogState();
}

class _SeerrSettingsDialogState extends State<_SeerrSettingsDialog> {
  late final SeerrSetupController _ctrl = SeerrSetupController(widget.seerr);

  @override
  void initState() {
    super.initState();
    unawaited(_ctrl.probe());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ok = await _ctrl.connectAndSave();
    if (ok && mounted) Navigator.of(context).pop();
  }

  Future<void> _disconnect() async {
    final ok = await _ctrl.disconnect();
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) => EmberDialog(
        title: 'Seerr / Jellyseerr',
        note: 'Connect your Seerr or Jellyseerr server. Saved to your Jellyfin account so your devices share it.',
        actions: [
          EmberButton(
            label: 'Cancel',
            onPressed: _ctrl.busy ? null : () => Navigator.of(context).pop(),
          ),
          if (widget.seerr.configured)
            EmberButton(
              label: 'Disconnect',
              icon: Icons.link_off_rounded,
              onPressed: _ctrl.busy ? null : _disconnect,
            ),
          EmberButton(
            label: _ctrl.busy ? 'Connecting…' : 'Test & Save',
            icon: Icons.check_rounded,
            primary: true,
            busy: _ctrl.busy,
            onPressed: _ctrl.busy ? null : _save,
          ),
        ],
        children: [
          Align(alignment: Alignment.centerLeft, child: SeerrStatusPill(controller: _ctrl)),
          const SizedBox(height: 14),
          SeerrConnectionFields(controller: _ctrl, autofocusUrl: !widget.seerr.configured, onSubmit: _save),
          EmberDialogMessage(_ctrl.error),
        ],
      ),
    );
  }
}
