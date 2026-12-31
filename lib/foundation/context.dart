import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';

import 'app.dart';
import 'app_page_route.dart';

extension Navigation on BuildContext {
  void pop<T>([T? result]) {
    if (mounted) {
      final nav = Navigator.maybeOf(this);
      if (nav != null && nav.canPop()) {
        nav.pop(result);
      }
    }
  }

  bool canPop() {
    return Navigator.of(this).canPop();
  }

  Future<T?> to<T>(Widget Function() builder) {
    final page = builder();
    final currentNavigatorKey = Navigator.of(this).widget.key;
    final targetContext =
        currentNavigatorKey == App.mainNavigatorKey &&
                App.mainNavigatorKey?.currentContext != null
            ? App.mainNavigatorKey!.currentContext!
            : (App.rootNavigatorKey.currentContext ?? this);
    return Navigator.of(
      targetContext,
    ).push<T>(AppPageRoute(builder: (context) => page));
  }

  Future<void> toReplacement<T>(Widget Function() builder) {
    final page = builder();
    final currentNavigatorKey = Navigator.of(this).widget.key;
    final targetContext =
        currentNavigatorKey == App.mainNavigatorKey &&
                App.mainNavigatorKey?.currentContext != null
            ? App.mainNavigatorKey!.currentContext!
            : (App.rootNavigatorKey.currentContext ?? this);
    Navigator.of(
      targetContext,
    ).pushReplacement(AppPageRoute(builder: (context) => page));
    return Future.value();
  }

  double get width => MediaQuery.of(this).size.width;

  double get height => MediaQuery.of(this).size.height;

  EdgeInsets get padding => MediaQuery.of(this).padding;

  EdgeInsets get viewInsets => MediaQuery.of(this).viewInsets;

  ColorScheme get colorScheme => Theme.of(this).colorScheme;

  Brightness get brightness => Theme.of(this).brightness;

  bool get isDarkMode => brightness == Brightness.dark;

  void showMessage({required String message}) {
    showToast(message: message, context: this);
  }

  Color useBackgroundColor(MaterialColor color) {
    return color[brightness == Brightness.light ? 100 : 800]!;
  }

  Color useTextColor(MaterialColor color) {
    return color[brightness == Brightness.light ? 800 : 100]!;
  }
}
