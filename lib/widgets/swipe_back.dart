import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/ember.dart';

/// Two-finger swipe on a trackpad to go back, the way a browser does it.
///
/// A swipe that moves a row of posters sideways belongs to that row; one that moves nothing (the
/// row is at its start, or there is no row under the fingers) is a back gesture. Its sideways
/// travel builds up, an arrow slides in from the left edge to show it, and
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
  bool _rowScrolled = false; // a row moved sideways during this swipe: the swipe was for the row
  Timer? _idle;

  // A trackpad swipe reaches the app in one of two forms. On Linux (and macOS) it is a "pan"
  // gesture with a running total; scrollables follow it like a finger drag. Elsewhere, and for
  // mice with a sideways wheel, it is a series of scroll events.

  void _onPanStart(PointerPanZoomStartEvent event) {
    _idle?.cancel();
    _fired = false;
    _rowScrolled = false;
    if (_travel != 0) setState(() => _travel = 0);
  }

  void _onPanUpdate(PointerPanZoomUpdateEvent event) {
    if (_fired || _rowScrolled || !widget.canGoBack()) return;
    final pan = event.pan; // the fingers' travel so far: rightwards is positive
    if (pan.dx <= 0 || pan.dx < pan.dy.abs() * 1.5) {
      if (_travel != 0) setState(() => _travel = 0);
      return;
    }
    _advance(pan.dx);
  }

  void _onPanEnd(PointerPanZoomEndEvent event) => _end();

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final d = event.scrollDelta;
    if (d.dx.abs() < d.dy.abs() * 1.5 || d.dx == 0) return; // mostly up-and-down: not ours
    // Inner scrollables register first and win; this only runs when none of them wanted it.
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      _idle?.cancel();
      _idle = Timer(const Duration(milliseconds: 220), _end);
      if (_fired || !widget.canGoBack()) return;
      // scrolling a row back towards its start is a negative delta; the same motion is "back"
      _advance(_travel - (e as PointerScrollEvent).scrollDelta.dx);
    });
  }

  /// A row of posters moving sideways means the swipe is scrolling that row, not going back.
  bool _onScroll(ScrollNotification n) {
    if (n is ScrollUpdateNotification && n.metrics.axis == Axis.horizontal && (n.scrollDelta ?? 0) != 0) {
      _rowScrolled = true;
      if (_travel != 0) setState(() => _travel = 0);
    }
    return false;
  }

  void _advance(double travel) {
    final next = travel.clamp(0.0, SwipeBack.threshold * 1.2);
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
    _rowScrolled = false;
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
      onPointerPanZoomStart: _onPanStart,
      onPointerPanZoomUpdate: _onPanUpdate,
      onPointerPanZoomEnd: _onPanEnd,
      child: Stack(
        children: [
          Positioned.fill(child: NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child)),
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
