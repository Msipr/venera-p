import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/reader/reader.dart';

void main() {
  group('Reader Tap Zone Resolution Unit Tests', () {
    const percent = 0.3;

    test('Fullscreen mode (1920x1080): global = local coordinates', () {
      const size = Size(1920, 1080);

      // Center click (x=960, y=540)
      final centerZone = resolveReaderTapZone(const Offset(960, 540), size, percent);
      expect(centerZone.isCenter, isTrue);
      expect(centerZone.isLeft, isFalse);
      expect(centerZone.isRight, isFalse);

      // Left edge click (x=200)
      final leftZone = resolveReaderTapZone(const Offset(200, 540), size, percent);
      expect(leftZone.isLeft, isTrue);
      expect(leftZone.isCenter, isFalse);

      // Right edge click (x=1500)
      final rightZone = resolveReaderTapZone(const Offset(1500, 540), size, percent);
      expect(rightZone.isRight, isTrue);
      expect(rightZone.isCenter, isFalse);
    });

    test('Right panel mode (window 1920, panel left 934, width 986, height 1080)', () {
      const panelSize = Size(986, 1080);
      const panelLeft = 934.0;

      // Click center of right panel in global coordinates: x = 934 + 986/2 = 1427
      const globalCenter = Offset(1427, 540);
      final localCenter = Offset(globalCenter.dx - panelLeft, globalCenter.dy); // Offset(493, 540)

      final centerZone = resolveReaderTapZone(localCenter, panelSize, percent);
      expect(centerZone.isCenter, isTrue);
      expect(centerZone.isRight, isFalse);
      expect(centerZone.isLeft, isFalse);

      // Click right edge of right panel in global coordinates: x = 1850
      const globalRightEdge = Offset(1850, 540);
      final localRightEdge = Offset(globalRightEdge.dx - panelLeft, globalRightEdge.dy); // Offset(916, 540)

      final rightZone = resolveReaderTapZone(localRightEdge, panelSize, percent);
      expect(rightZone.isRight, isTrue);
      expect(rightZone.isCenter, isFalse);
    });

    test('Left panel mode (window 1920, panel left 92, width 918, height 1080)', () {
      const panelSize = Size(918, 1080);
      const panelLeft = 92.0;

      // Click center of left panel in global coordinates: x = 92 + 918/2 = 551
      const globalCenter = Offset(551, 540);
      final localCenter = Offset(globalCenter.dx - panelLeft, globalCenter.dy); // Offset(459, 540)

      final centerZone = resolveReaderTapZone(localCenter, panelSize, percent);
      expect(centerZone.isCenter, isTrue);
      expect(centerZone.isLeft, isFalse);
      expect(centerZone.isRight, isFalse);
    });
  });
}
