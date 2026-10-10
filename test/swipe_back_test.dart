import 'package:admit_one/widgets/swipe_back.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> swipe(WidgetTester tester, Offset at, double dx, {int steps = 10, double dy = 0}) async {
    final pointer = TestPointer(1, PointerDeviceKind.trackpad);
    pointer.hover(at);
    for (var i = 0; i < steps; i++) {
      await tester.sendEventToBinding(pointer.scroll(Offset(dx / steps, dy / steps)));
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// A trackpad pan as Linux delivers it: start, updates carrying the running total, end.
  Future<void> pan(WidgetTester tester, Offset at, Offset total, {int steps = 10}) async {
    final pointer = TestPointer(2, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(pointer.panZoomStart(at));
    for (var i = 1; i <= steps; i++) {
      await tester.sendEventToBinding(pointer.panZoomUpdate(at, pan: total * (i / steps)));
      await tester.pump(const Duration(milliseconds: 10));
    }
    await tester.sendEventToBinding(pointer.panZoomEnd());
    await tester.pump(const Duration(milliseconds: 50));
  }

  Widget app({required VoidCallback onBack, bool canGoBack = true, Widget? child}) => MaterialApp(
        home: SwipeBack(canGoBack: (_) => canGoBack, onBack: onBack, child: child ?? const ColoredBox(color: Colors.black)),
      );

  testWidgets('a sideways swipe towards back goes back once, however far it coasts', (tester) async {
    var backs = 0;
    await tester.pumpWidget(app(onBack: () => backs++));
    await swipe(tester, const Offset(400, 300), -SwipeBack.threshold * 3);
    expect(backs, 1);
    await tester.pump(const Duration(milliseconds: 400)); // the swipe is over
    await swipe(tester, const Offset(400, 300), -SwipeBack.threshold * 1.1);
    expect(backs, 2, reason: 'a new swipe counts again');
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('a short swipe, a swipe the other way, and an up-and-down scroll do nothing', (tester) async {
    var backs = 0;
    await tester.pumpWidget(app(onBack: () => backs++));
    await swipe(tester, const Offset(400, 300), -SwipeBack.threshold * 0.6);
    await tester.pump(const Duration(milliseconds: 400));
    await swipe(tester, const Offset(400, 300), SwipeBack.threshold * 3);
    await tester.pump(const Duration(milliseconds: 400));
    await swipe(tester, const Offset(400, 300), -40, dy: 900);
    await tester.pump(const Duration(milliseconds: 400));
    expect(backs, 0);
  });

  testWidgets('nothing happens when there is nowhere to go back to', (tester) async {
    var backs = 0;
    await tester.pumpWidget(app(onBack: () => backs++, canGoBack: false));
    await swipe(tester, const Offset(400, 300), -SwipeBack.threshold * 3);
    expect(backs, 0);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('a row that can still scroll back takes the swipe; at its start the swipe goes back', (tester) async {
    var backs = 0;
    final controller = ScrollController(initialScrollOffset: 600);
    await tester.pumpWidget(app(
      onBack: () => backs++,
      child: ListView.builder(controller: controller, scrollDirection: Axis.horizontal, itemCount: 40, itemBuilder: (_, i) => SizedBox(width: 200, child: Text('$i'))),
    ));
    await swipe(tester, const Offset(400, 300), -400);
    expect(backs, 0, reason: 'the row scrolled instead');
    expect(controller.offset, lessThan(600));
    await tester.pump(const Duration(milliseconds: 400));
    controller.jumpTo(0);
    await tester.pump();
    await swipe(tester, const Offset(400, 300), -SwipeBack.threshold * 1.5);
    expect(backs, 1, reason: 'the row is at its start, so the swipe is a back gesture');
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('with a forward action, fingers moving left go forward and right go back', (tester) async {
    final went = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: SwipeBack(canGoBack: (overRow) => !overRow, onBack: () => went.add('back'), canGoForward: (overRow) => !overRow, onForward: () => went.add('forward'), child: const ColoredBox(color: Colors.black)),
    ));
    await pan(tester, const Offset(400, 300), const Offset(-SwipeBack.threshold * 2, 0));
    await pan(tester, const Offset(400, 300), const Offset(SwipeBack.threshold * 2, 0));
    await swipe(tester, const Offset(400, 300), SwipeBack.threshold * 2);
    await tester.pump(const Duration(milliseconds: 400));
    expect(went, ['forward', 'back', 'forward']);
  });

  testWidgets('a swipe that starts over a row, or just after one was scrolled, is reported as such', (tester) async {
    final went = <String>[];
    final controller = ScrollController(initialScrollOffset: 600);
    await tester.pumpWidget(MaterialApp(
      home: SwipeBack(
        canGoBack: (overRow) => !overRow,
        onBack: () => went.add('back'),
        canGoForward: (overRow) => !overRow,
        onForward: () => went.add('forward'),
        child: Column(
          children: [
            const SizedBox(height: 200, width: double.infinity, child: ColoredBox(color: Colors.black)), // open page above the row
            SwipeBack.rowArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 30), // the row's heading and margins count too
                child: SizedBox(
                  height: 120,
                  child: ListView.builder(controller: controller, scrollDirection: Axis.horizontal, itemCount: 12, itemBuilder: (_, i) => SizedBox(width: 200, child: Text('$i'))),
                ),
              ),
            ),
          ],
        ),
      ),
    ));
    // on the row's own margin: nothing scrolls there, but it still belongs to the row
    await pan(tester, const Offset(400, 215), const Offset(-SwipeBack.threshold * 2, 0));
    expect(went, isEmpty);
    // the row at its end: a fresh swipe onwards must not become a page change
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    await pan(tester, const Offset(400, 290), const Offset(-SwipeBack.threshold * 2, 0));
    expect(went, isEmpty);
    // scroll the row, then at once swipe in the open space above it: still "for the rows"
    await pan(tester, const Offset(400, 290), const Offset(300, 0));
    await pan(tester, const Offset(400, 100), const Offset(-SwipeBack.threshold * 2, 0));
    expect(went, isEmpty);
    // a moment later the same swipe in open space is a page change
    await tester.pumpAndSettle(); // the row's coasting has stopped
    await tester.runAsync(() => Future<void>.delayed(SwipeBack.afterRowScroll + const Duration(milliseconds: 150)));
    await pan(tester, const Offset(400, 100), const Offset(-SwipeBack.threshold * 2, 0));
    expect(went, ['forward']);
  });

  group('as a trackpad pan (Linux)', () {
    testWidgets('fingers moving right go back once; left, short, or mostly vertical do nothing', (tester) async {
      var backs = 0;
      await tester.pumpWidget(app(onBack: () => backs++));
      await pan(tester, const Offset(400, 300), const Offset(SwipeBack.threshold * 3, 10));
      expect(backs, 1);
      await pan(tester, const Offset(400, 300), const Offset(-SwipeBack.threshold * 3, 0));
      await pan(tester, const Offset(400, 300), const Offset(SwipeBack.threshold * 0.6, 0));
      await pan(tester, const Offset(400, 300), const Offset(SwipeBack.threshold * 1.5, 900));
      expect(backs, 1);
      await pan(tester, const Offset(400, 300), const Offset(SwipeBack.threshold * 1.2, 0));
      expect(backs, 2);
    });

    testWidgets('a row that scrolls takes the swipe; at its start the swipe goes back', (tester) async {
      var backs = 0;
      final controller = ScrollController(initialScrollOffset: 900);
      await tester.pumpWidget(app(
        onBack: () => backs++,
        child: ListView.builder(controller: controller, scrollDirection: Axis.horizontal, itemCount: 40, itemBuilder: (_, i) => SizedBox(width: 200, child: Text('$i'))),
      ));
      await pan(tester, const Offset(400, 300), const Offset(SwipeBack.threshold * 2, 0));
      expect(controller.offset, lessThan(900), reason: 'the row followed the fingers');
      expect(backs, 0);
      controller.jumpTo(0);
      await tester.pump();
      await pan(tester, const Offset(400, 300), const Offset(SwipeBack.threshold * 1.5, 0));
      expect(backs, 1, reason: 'the row is at its start, so the swipe is a back gesture');
    });
  });
}
