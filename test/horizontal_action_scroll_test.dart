import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/horizontal_action_scroll.dart';

void main() {
  testWidgets('narrow row scrolls with mouse drag, last button reachable',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: HorizontalActionScroll(
                children: [
                  for (var i = 0; i < 6; i++)
                    SizedBox(
                      width: 120,
                      child: FilledButton(
                        onPressed: () {},
                        child: Text('Button $i'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    // Last button starts off-screen (clipped) but exists in scroll extent.
    final scrollable = tester.state<ScrollableState>(
        find.byType(Scrollable).first);
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    // Mouse drag (desktop) scrolls it — plain ListView would not.
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Button 0')),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(scrollable.position.pixels, greaterThan(0));
    final lastRect = tester.getRect(find.text('Button 5'));
    expect(lastRect.right, lessThanOrEqualTo(300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('mouse wheel over row scrolls horizontally directly',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: HorizontalActionScroll(
                children: [
                  for (var i = 0; i < 6; i++)
                    SizedBox(
                      width: 120,
                      child: FilledButton(
                        onPressed: () {},
                        child: Text('Button $i'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final scrollable =
        tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(scrollable.position.pixels, 0);

    // Plain vertical wheel delta drives the horizontal row.
    await tester.sendEventToBinding(const PointerScrollEvent(
      position: Offset(150, 24),
      scrollDelta: Offset(0, 240),
    ));
    await tester.pump();
    expect(scrollable.position.pixels, 240);

    // Horizontal / shift-wheel delta works too, and clamps at the end.
    await tester.sendEventToBinding(const PointerScrollEvent(
      position: Offset(150, 24),
      scrollDelta: Offset(1000, 0),
    ));
    await tester.pump();
    expect(scrollable.position.pixels, scrollable.position.maxScrollExtent);

    // Wheel back up returns toward the start; scrollbar is passive.
    await tester.sendEventToBinding(const PointerScrollEvent(
      position: Offset(150, 24),
      scrollDelta: Offset(0, -120),
    ));
    await tester.pump();
    expect(scrollable.position.pixels,
        scrollable.position.maxScrollExtent - 120);
    final scrollbar = tester.widget<Scrollbar>(find.byType(Scrollbar));
    expect(scrollbar.interactive, isFalse);
    expect(tester.takeException(), isNull);
  });
}
