import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../theme/ember.dart';

/// Two-finger swipe on a trackpad to go back, the way a browser does it, and (where the app says
/// so) forward: the app uses the pair to step through its tabs.
///
/// A swipe that moves a row of posters sideways belongs to that row; one that moves nothing (the
/// row is at its start, or there is no row under the fingers) is a back gesture. Its sideways
/// travel builds up, an arrow slides in from the left edge to show it, and
/// past the threshold the page goes back. One swipe goes back once, however long it coasts.
class SwipeBack extends StatefulWidget {
  const SwipeBack({super.key, required this.child, required this.canGoBack, required this.onBack, this.canGoForward, this.onForward});

  final Widget child;

  /// Whether a swipe with the fingers moving right has anywhere to go (back a page, or to the
  /// tab on the left). The arrow does not show otherwise. [overRow] is true when the swipe began
  /// over a sideways row ([SwipeBack.rowArea]) or just after one was scrolled: the app should
  /// then refuse anything as large as changing tabs.
  final bool Function(bool overRow) canGoBack;
  final VoidCallback onBack;

  /// The same for the fingers moving left (the tab on the right). Null: no such gesture.
  final bool Function(bool overRow)? canGoForward;
  final VoidCallback? onForward;

  /// Wrap a sideways-scrolling row (its heading and the space around it too) in this, so that a
  /// swipe meant for the row is never taken for a swipe between pages.
  static Widget rowArea({required Widget child}) => MetaData(metaData: _rowMarker, behavior: HitTestBehavior.translucent, child: child);

  static const Object _rowMarker = _RowMarker();

  /// How long after a row last moved sideways a new swipe still counts as "for the rows".
  static const Duration afterRowScroll = Duration(milliseconds: 900);

  /// Sideways travel, in logical pixels, that counts as "go back".
  static const double threshold = 180;

  @override
  State<SwipeBack> createState() => _SwipeBackState();
}

class _SwipeBackState extends State<SwipeBack> {
  double _travel = 0; // how far the swipe has come, 0 and up
  bool _forward = false; // which way: fingers moving left
  bool _fired = false; // this swipe has already gone back (its coasting is ignored)
  bool _rowScrolled = false; // a row moved sideways during this swipe: the swipe was for the row
  bool _overRow = false; // this swipe began over a row, or right after one was scrolled
  DateTime _rowMovedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _idle;

  // A trackpad swipe reaches the app in one of two forms. On Linux (and macOS) it is a "pan"
  // gesture with a running total; scrollables follow it like a finger drag. Elsewhere, and for
  // mice with a sideways wheel, it is a series of scroll events.

  void _onPanStart(PointerPanZoomStartEvent event) {
    _idle?.cancel();
    _fired = false;
    _rowScrolled = false;
    _overRow = _startsOverRow(event.position, event.viewId);
    if (_travel != 0) setState(() => _travel = 0);
  }

  /// Whether a swipe starting at [position] belongs to the rows: it is over one, or one was being
  /// scrolled a moment ago (the hand is still working the rows and drifted off).
  bool _startsOverRow(Offset position, int viewId) {
    if (DateTime.now().difference(_rowMovedAt) < SwipeBack.afterRowScroll) return true;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, position, viewId);
    return result.path.any((e) => e.target is RenderMetaData && (e.target as RenderMetaData).metaData == SwipeBack._rowMarker);
  }

  void _onPanUpdate(PointerPanZoomUpdateEvent event) {
    if (_fired || _rowScrolled) return;
    final pan = event.pan; // the fingers' travel so far: rightwards is positive
    final forward = pan.dx < 0;
    // clearly sideways: twice as far across as up or down
    if (pan.dx == 0 || pan.dx.abs() < pan.dy.abs() * 2 || !_can(forward)) {
      if (_travel != 0) setState(() => _travel = 0);
      return;
    }
    _advance(pan.dx.abs(), forward);
  }

  void _onPanEnd(PointerPanZoomEndEvent event) => _end();

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final d = event.scrollDelta;
    if (d.dx.abs() < d.dy.abs() * 1.5 || d.dx == 0) return; // mostly up-and-down: not ours
    // Inner scrollables register first and win; this only runs when none of them wanted it.
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      if (_travel == 0 && !_fired) _overRow = _startsOverRow(e.position, e.viewId);
      _idle?.cancel();
      _idle = Timer(const Duration(milliseconds: 220), _end);
      if (_fired) return;
      // scrolling a row back towards its start is a negative delta; the same motion is "back"
      final dx = (e as PointerScrollEvent).scrollDelta.dx;
      final forward = _travel == 0 ? dx > 0 : _forward;
      if (!_can(forward)) return;
      _advance(_travel + (forward ? dx : -dx), forward);
    });
  }

  /// A row of posters moving sideways means the swipe is scrolling that row, not going back.
  bool _onScroll(ScrollNotification n) {
    if (n is ScrollUpdateNotification && n.metrics.axis == Axis.horizontal && (n.scrollDelta ?? 0) != 0) {
      _rowScrolled = true;
      _rowMovedAt = DateTime.now();
      if (_travel != 0) setState(() => _travel = 0);
    }
    return false;
  }

  bool _can(bool forward) => forward ? (widget.onForward != null && (widget.canGoForward?.call(_overRow) ?? true)) : widget.canGoBack(_overRow);

  void _advance(double travel, bool forward) {
    final next = travel.clamp(0.0, SwipeBack.threshold * 1.2);
    if (next == _travel && forward == _forward) return;
    setState(() {
      _travel = next;
      _forward = forward;
    });
    if (_travel >= SwipeBack.threshold) {
      _fired = true;
      forward ? widget.onForward!() : widget.onBack();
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
            left: _forward ? null : -52 + 76 * Curves.easeOut.transform(t),
            right: _forward ? -52 + 76 * Curves.easeOut.transform(t) : null,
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
                      color: Color.lerp(Ember.groundDeep.withValues(alpha: 0.9), Ember.white, t > 0.92 ? 1 : 0),
                      shape: BoxShape.circle,
                      boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 12)],
                    ),
                    child: Icon(_forward ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded, size: 24, color: t > 0.92 ? Ember.groundDeep : Ember.white),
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

class _RowMarker {
  const _RowMarker();
}
