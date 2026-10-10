import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/ember.dart';

/// Two-finger swipe on a trackpad to go back, the way a browser does it.
///
/// A trackpad swipe arrives as scroll events. Anything on the page that can still scroll that way
/// (a row of posters that is not at its start) takes them first; what nobody takes comes here.
/// Sideways travel towards "back" builds up, an arrow slides in from the left edge to show it, and
/// past the threshold the page goes back. One swipe goes back once, however long it coasts.
class SwipeBack extends StatefulWidget {
  const SwipeBack({super.key, required this.child, required this.canGoBack, required this.onBack});

  final Widget child;

  /// Whether there is anywhere to go back to (the arrow does not show otherwise).
  final bool Function() canGoBack;
  final VoidCallback onBack;

  /// Sideways travel, in logical pixels, that counts as "go back".
  static const double threshold = 180;

  @override
  State<SwipeBack> createState() => _SwipeBackState();
}

class _SwipeBackState extends State<SwipeBack> {
  double _travel = 0; // towards back, 0 and up
  bool _fired = false; // this swipe has already gone back (its coasting is ignored)
  Timer? _idle;

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final d = event.scrollDelta;
    if (d.dx.abs() < d.dy.abs() * 1.5 || d.dx == 0) return; // mostly up-and-down: not ours
    // Inner scrollables register first and win; this only runs when none of them wanted it.
    GestureBinding.instance.pointerSignalResolver.register(event, (e) => _swipe((e as PointerScrollEvent).scrollDelta.dx));
  }

  void _swipe(double dx) {
    _idle?.cancel();
    _idle = Timer(const Duration(milliseconds: 220), _end);
    if (_fired || !widget.canGoBack()) return;
    // Scrolling a row back towards its start is a negative delta; the same motion is "back".
    final next = (_travel - dx).clamp(0.0, SwipeBack.threshold * 1.2);
    if (next == _travel) return;
    setState(() => _travel = next);
    if (_travel >= SwipeBack.threshold) {
      _fired = true;
      widget.onBack();
      setState(() => _travel = 0);
    }
  }

  void _end() {
    _fired = false;
    if (_travel != 0 && mounted) setState(() => _travel = 0);
  }

  @override
  void dispose() {
    _idle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = (_travel / SwipeBack.threshold).clamp(0.0, 1.0);
    return Listener(
      onPointerSignal: _onSignal,
      child: Stack(
        children: [
          Positioned.fill(child: widget.child),
          // the arrow: slides in from the left edge and fills in as the swipe nears the threshold
          Positioned(
            left: -52 + 76 * Curves.easeOut.transform(t),
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Center(
                child: Opacity(
                  opacity: t,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Color.lerp(const Color(0xE61C1D17), Ember.white, t > 0.92 ? 1 : 0),
                      shape: BoxShape.circle,
                      boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 12)],
                    ),
                    child: Icon(Icons.arrow_back_rounded, size: 24, color: t > 0.92 ? Ember.groundDeep : Ember.white),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
