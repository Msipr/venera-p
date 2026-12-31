import 'package:flutter/material.dart';

/// Scales a [TextTheme] without `TextTheme.apply(fontSizeFactor:)`.
///
/// `apply` asserts when a style has no `fontSize` and the factor is
/// not 1.0 — sparse themes (e.g. `ThemeData().textTheme` built from
/// a color scheme) contain such styles, so adjusting the font scale
/// crashed the app on every launch once persisted. Here each style
/// is scaled only when it actually carries a size; sizeless styles
/// pass through (color still applied). A non-finite or non-positive
/// [factor] is treated as 1.0 so corrupt prefs cannot brick startup.
TextTheme scaleTextThemeSafely(
  TextTheme theme,
  double factor, {
  Color? bodyColor,
  Color? displayColor,
}) {
  final safeFactor = (factor.isFinite && factor > 0) ? factor : 1.0;
  TextStyle? scale(TextStyle? style, Color? color) {
    if (style == null) return null;
    return style.copyWith(
      fontSize: style.fontSize == null ? null : style.fontSize! * safeFactor,
      color: color ?? style.color,
    );
  }

  return TextTheme(
    displayLarge: scale(theme.displayLarge, displayColor),
    displayMedium: scale(theme.displayMedium, displayColor),
    displaySmall: scale(theme.displaySmall, displayColor),
    headlineLarge: scale(theme.headlineLarge, displayColor),
    headlineMedium: scale(theme.headlineMedium, displayColor),
    headlineSmall: scale(theme.headlineSmall, displayColor),
    titleLarge: scale(theme.titleLarge, displayColor),
    titleMedium: scale(theme.titleMedium, displayColor),
    titleSmall: scale(theme.titleSmall, displayColor),
    bodyLarge: scale(theme.bodyLarge, bodyColor),
    bodyMedium: scale(theme.bodyMedium, bodyColor),
    bodySmall: scale(theme.bodySmall, bodyColor),
    labelLarge: scale(theme.labelLarge, bodyColor),
    labelMedium: scale(theme.labelMedium, bodyColor),
    labelSmall: scale(theme.labelSmall, bodyColor),
  );
}
