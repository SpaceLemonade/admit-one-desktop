import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_scope.dart';
import '../app/form_factor.dart';
import '../theme/ember.dart';
import 'cast_channel.dart';
import 'cast_controller.dart';

/// The cast button in the top bar. Not connected: opens the list of devices. Connected and
/// playing: opens the remote. Connected and idle: opens the list, to disconnect or switch.
class CastButton extends StatefulWidget {
  const CastButton({super.key, required this.onOpenRemote});

  /// Show the remote-control screen.
  final VoidCallback onOpenRemote;

  @override
  State<CastButton> createState() => _CastButtonState();
}

class _CastButtonState extends State<CastButton> {
  bool _focused = false;
  bool _hovered = false;

  void _open() {
    final cast = AppScope.of(context).cast;
    if (cast.connected && cast.active) {
      widget.onOpenRemote();
    } else {
      showCastDevices(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cast = AppScope.of(context).cast;
    return ListenableBuilder(
      listenable: cast,
      builder: (context, _) {
        final lit = _focused || _hovered;
        final on = cast.connected;
        return Semantics(
          button: true,
          label: on ? 'Casting to ${cast.device?.name}' : 'Cast to a device',
          child: Tooltip(
            message: on ? 'Casting to ${cast.device?.name}' : 'Cast to a TV',
            waitDuration: const Duration(milliseconds: 600),
            child: FocusableActionDetector(
              mouseCursor: SystemMouseCursors.click,
              shortcuts: const {
                SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
              },
              actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => _open())},
              onShowFocusHighlight: (v) => setState(() => _focused = v),
              onShowHoverHighlight: (v) => setState(() => _hovered = v),
              child: GestureDetector(
                onTap: _open,
                behavior: HitTestBehavior.opaque,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: lit ? Ember.white : Colors.transparent, shape: BoxShape.circle),
                  child: Icon(
                    on ? Icons.cast_connected_rounded : Icons.cast_rounded,
                    size: 22,
                    color: lit ? Ember.groundDeep : (on ? Ember.accent : Ember.white),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The list of devices that can be cast to; picking one connects to it.
Future<void> showCastDevices(BuildContext context) {
  final cast = AppScope.of(context).cast;
  cast.search();
  return showDialog<void>(
    context: context,
    barrierColor: const Color(0xAA000000),
    builder: (context) => _DevicesDialog(cast: cast),
  );
}

class _DevicesDialog extends StatelessWidget {
  const _DevicesDialog({required this.cast});
  final CastController cast;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Dialog(
      backgroundColor: Ember.raised,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 22, 12, 14),
          child: ListenableBuilder(
            listenable: cast,
            builder: (context, _) {
              final connected = cast.connected ? cast.device : null;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        Expanded(child: Text('Cast to', style: t.titleLarge)),
                        if (cast.searching) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Ember.accent)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (cast.error != null && !cast.connecting)
                    Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 8), child: Text(cast.error!, style: t.bodyLarge?.copyWith(color: Ember.accent))),
                  if (cast.devices.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                      child: Text(
                        cast.searching ? 'Looking for Chromecast devices on your network…' : 'No Chromecast devices found. The TV has to be on and on the same network as this ${isMobile ? 'phone' : 'computer'}.',
                        style: t.bodyLarge?.copyWith(color: Ember.textMuted),
                      ),
                    ),
                  for (final (i, d) in cast.devices.indexed)
                    _DeviceRow(
                      device: d,
                      autofocus: i == 0,
                      state: d == connected ? 'Connected' : (cast.connecting && d == cast.device ? 'Connecting…' : null),
                      onTap: () async {
                        if (d == connected) return;
                        await cast.connect(d);
                        if (cast.connected && context.mounted) Navigator.of(context).pop();
                      },
                    ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (!cast.searching) TextButton(onPressed: cast.search, child: const Text('Search again')),
                      if (connected != null)
                        TextButton(
                          onPressed: () async {
                            await cast.disconnect();
                            if (context.mounted) Navigator.of(context).pop();
                          },
                          child: const Text('Disconnect'),
                        ),
                      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.device, required this.onTap, this.state, this.autofocus = false});
  final CastDevice device;
  final VoidCallback onTap;
  final String? state;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Material(
      color: Colors.transparent,
      child: ListTile(
        autofocus: autofocus,
        onTap: onTap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        focusColor: const Color(0x33FFFFFF),
        hoverColor: const Color(0x1AFFFFFF),
        leading: Icon(state == 'Connected' ? Icons.cast_connected_rounded : Icons.tv_rounded, color: state == 'Connected' ? Ember.accent : Ember.white),
        title: Text(device.name, style: t.labelLarge?.copyWith(color: Ember.white, fontSize: 16)),
        subtitle: Text(state ?? device.model ?? 'Chromecast', style: t.bodyLarge?.copyWith(color: state == null ? Ember.textMuted : Ember.accent, fontSize: 13)),
      ),
    );
  }
}
