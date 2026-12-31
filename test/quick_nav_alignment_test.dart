import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';

void main() {
  testWidgets(
      'ranking-style overlay appbar: down snap first item fully below appbar, up last fully visible',
      (tester) async {
    tester.view.physicalSize = const Size(800, 733);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = ScrollController();
    addTearDown(controller.dispose);
    final providerKey = GlobalKey<SmoothScrollProviderState>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          extendBodyBehindAppBar: true,
          appBar: AppBar(title: const Text('Ranking')),
          body: SmoothCustomScrollView(
            controller: controller,
            providerKey: providerKey,
            slivers: [
              const SliverToBoxAdapter(
                child: SizedBox(height: 112, child: Text('options')),
              ),
              SliverList.builder(
                itemCount: 100,
                itemBuilder: (context, i) => SizedBox(
                  key: ValueKey('item-$i'),
                  height: 152,
                  child: Text('Comic $i'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Item cut by viewport bottom before scrolling.
    int? cutIndex;
    for (var i = 0; i < 100; i++) {
      final f = find.byKey(ValueKey('item-$i'));
      if (f.evaluate().isEmpty) continue;
      final rect = tester.getRect(f);
      if (rect.top < 733 && rect.bottom > 733) {
        cutIndex = i;
        break;
      }
    }
    expect(cutIndex, isNotNull);

    providerKey.currentState!.jumpByViewport(QuickNavScrollDirection.down);
    await tester.pumpAndSettle();

    final cutRect = tester.getRect(find.byKey(ValueKey('item-$cutIndex')));
    // AppBar height 56: first item must be fully visible below it, not cut.
    expect(cutRect.top, greaterThanOrEqualTo(55.5),
        reason: 'first item top ${cutRect.top} hidden under appbar');
    expect(cutRect.top, lessThanOrEqualTo(56.5),
        reason: 'first item should align to appbar bottom, top=${cutRect.top}');
    expect(cutRect.bottom, lessThanOrEqualTo(733));

    // Up: last fully visible item bottom aligns viewport bottom.
    providerKey.currentState!.jumpByViewport(QuickNavScrollDirection.up);
    await tester.pumpAndSettle();
    expect(controller.position.pixels, 0.0);
  });

  testWidgets(
      'grid row taller than visible band: down first row fully visible, up last row fully visible',
      (tester) async {
    tester.view.physicalSize = const Size(800, 733);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = ScrollController();
    addTearDown(controller.dispose);
    final providerKey = GlobalKey<SmoothScrollProviderState>();

    // Row height 700 > visible band (733 - 56 appbar = 677) but < viewport.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          extendBodyBehindAppBar: true,
          appBar: AppBar(title: const Text('Grid')),
          body: SmoothCustomScrollView(
            controller: controller,
            providerKey: providerKey,
            slivers: [
              const SliverToBoxAdapter(child: SizedBox(height: 112)),
              SliverGrid.builder(
                gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisExtent: 700,
                ),
                itemCount: 40,
                itemBuilder: (context, i) => SizedBox(
                  key: ValueKey('grid-$i'),
                  child: Text('Grid $i'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    providerKey.currentState!.jumpByViewport(QuickNavScrollDirection.down);
    await tester.pumpAndSettle();

    // Row taller than visible band cannot fit entirely; its top must align
    // to the appbar bottom (not an arbitrary 0.9-viewport cut).
    final firstRect = tester.getRect(find.byKey(const ValueKey('grid-0')));
    expect(firstRect.top, closeTo(56, 0.5),
        reason: 'first row top ${firstRect.top} cut by appbar');

    providerKey.currentState!.jumpByViewport(QuickNavScrollDirection.down);
    await tester.pumpAndSettle();
    providerKey.currentState!.jumpByViewport(QuickNavScrollDirection.up);
    await tester.pumpAndSettle();
    // Up aligns the last row's bottom to the viewport bottom.
    var lastBottom = 0.0;
    for (var i = 0; i < 40; i++) {
      final f = find.byKey(ValueKey('grid-$i'));
      if (f.evaluate().isEmpty) continue;
      final rect = tester.getRect(f);
      if (rect.top < 733 && rect.bottom > lastBottom) {
        lastBottom = rect.bottom;
      }
    }
    expect(lastBottom, closeTo(733, 0.5),
        reason: 'last row bottom $lastBottom truncated');
  });

  testWidgets('list down/up repeated: first/last item never truncated',
      (tester) async {
    tester.view.physicalSize = const Size(800, 733);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final providerKey = GlobalKey<SmoothScrollProviderState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          extendBodyBehindAppBar: true,
          appBar: AppBar(title: const Text('List')),
          body: SmoothCustomScrollView(
            controller: controller,
            providerKey: providerKey,
            slivers: [
              const SliverToBoxAdapter(child: SizedBox(height: 112)),
              SliverList.builder(
                itemCount: 100,
                itemBuilder: (context, i) => SizedBox(
                  key: ValueKey('row-$i'),
                  height: 152,
                  child: Text('Row $i'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var step = 0; step < 4; step++) {
      providerKey.currentState!.jumpByViewport(QuickNavScrollDirection.down);
      await tester.pumpAndSettle();
      // First item below appbar fully visible.
      double? firstTop;
      for (var i = 0; i < 100; i++) {
        final f = find.byKey(ValueKey('row-$i'));
        if (f.evaluate().isEmpty) continue;
        final rect = tester.getRect(f);
        if (rect.bottom > 56 && rect.top < 733) {
          firstTop = rect.top;
          expect(rect.top, greaterThanOrEqualTo(55.5),
              reason: 'down step $step first row $i top ${rect.top} cut');
          expect(rect.bottom, lessThanOrEqualTo(733.5));
          break;
        }
      }
      expect(firstTop, closeTo(56, 0.5));
    }
    for (var step = 0; step < 4; step++) {
      if (controller.position.pixels <= 0) break;
      providerKey.currentState!.jumpByViewport(QuickNavScrollDirection.up);
      await tester.pumpAndSettle();
      if (controller.position.pixels <= 0) break;
      // Last item above viewport bottom fully visible, bottom aligned.
      double? lastBottom;
      for (var i = 99; i >= 0; i--) {
        final f = find.byKey(ValueKey('row-$i'));
        if (f.evaluate().isEmpty) continue;
        final rect = tester.getRect(f);
        if (rect.top < 733 && rect.bottom > 56) {
          lastBottom = rect.bottom;
          expect(rect.bottom, lessThanOrEqualTo(733.5),
              reason: 'up step $step last row $i bottom ${rect.bottom} cut');
          expect(rect.top, greaterThanOrEqualTo(55.5));
          break;
        }
      }
      expect(lastBottom, closeTo(733, 0.5));
    }
  });
}
