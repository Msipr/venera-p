import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/text_theme_scale.dart';

void main() {
  group('scaleTextThemeSafely', () {
    test('sparse theme with sizeless styles does not assert at scale != 1', () {
      // Regression: TextTheme.apply(fontSizeFactor: 1.25) threw
      // 'fontSize != null || (fontSizeFactor == 1.0 ...)' on themes
      // whose styles carry no fontSize, bricking every launch once
      // the scale was persisted.
      const sparse = TextTheme(
        bodyMedium: TextStyle(color: Colors.black),
        displayLarge: TextStyle(fontSize: 32),
      );
      final scaled = scaleTextThemeSafely(sparse, 1.25);
      expect(scaled.bodyMedium!.fontSize, isNull);
      expect(scaled.bodyMedium!.color, Colors.black);
      expect(scaled.displayLarge!.fontSize, 40);
    });

    test('ThemeData default text theme scales without throwing', () {
      final base = ThemeData(colorScheme: const ColorScheme.light());
      for (final factor in [0.8, 1.0, 1.25, 1.6]) {
        final scaled = scaleTextThemeSafely(base.textTheme, factor);
        final original = base.textTheme.bodyMedium?.fontSize;
        if (original != null) {
          expect(scaled.bodyMedium!.fontSize, closeTo(original * factor, 1e-9));
        }
      }
    });

    test('corrupt factors fall back to 1.0', () {
      const theme = TextTheme(bodyMedium: TextStyle(fontSize: 14));
      for (final factor in [double.nan, double.infinity, 0.0, -2.0]) {
        expect(
          scaleTextThemeSafely(theme, factor).bodyMedium!.fontSize,
          14,
          reason: 'factor $factor',
        );
      }
    });

    test('body/display colors apply without touching sizes at 1.0', () {
      const theme = TextTheme(
        bodyMedium: TextStyle(fontSize: 14),
        headlineSmall: TextStyle(fontSize: 24),
      );
      final scaled = scaleTextThemeSafely(
        theme,
        1.0,
        bodyColor: Colors.green,
        displayColor: Colors.red,
      );
      expect(scaled.bodyMedium!.color, Colors.green);
      expect(scaled.bodyMedium!.fontSize, 14);
      expect(scaled.headlineSmall!.color, Colors.red);
      expect(scaled.headlineSmall!.fontSize, 24);
    });
  });
}
