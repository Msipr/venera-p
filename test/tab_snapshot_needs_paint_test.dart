import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/tab_snapshot.dart';

void main() {
  testWidgets('needsPaintForCapture reads debugNeedsPaint only in debug mode', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: key,
          child: const SizedBox(width: 100, height: 100),
        ),
      ),
    );
    final renderObject = key.currentContext!.findRenderObject()!;

    // In release builds kDebugMode is a compile-time false, so the
    // && short-circuits and debugNeedsPaint (whose late local is
    // only assigned inside assert) is never evaluated. In debug
    // builds the real value is returned.
    expect(
      TabSnapshotManager.needsPaintForCapture(renderObject),
      kDebugMode ? renderObject.debugNeedsPaint : isFalse,
    );
  });
}
