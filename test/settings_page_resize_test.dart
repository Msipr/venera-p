import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('settings_resize_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        return tempDir.path;
      },
    );

    await appdata.init();
    HistoryManager.cache = null;
    await HistoryManager().init();
    LocalFavoritesManager.cache = null;
    await LocalFavoritesManager().init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    await AppTranslation.init();
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    HistoryManager.cache = null;
    LocalFavoritesManager.cache = null;
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  testWidgets('SettingsPage remains stable across responsive layout rebuilds', (
    tester,
  ) async {
    await AppTranslation.init();
    const baseSize = Size(1200, 900);
    const narrowSize = Size(500, 900);

    tester.binding.window.physicalSizeTestValue = baseSize;
    tester.binding.window.devicePixelRatioTestValue = 1.0;
    addTearDown(() {
      tester.binding.window.clearPhysicalSizeTestValue();
      tester.binding.window.clearDevicePixelRatioTestValue();
    });

    await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
    await tester.pump();
    expect(tester.takeException(), isNull);

    tester.binding.window.physicalSizeTestValue = narrowSize;
    await tester.pump();
    expect(tester.takeException(), isNull);

    tester.binding.window.physicalSizeTestValue = baseSize;
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'SettingsPage two-pane category switches do not crash Navigator or throw assertion errors',
    (tester) async {
      await AppTranslation.init();
      const baseSize = Size(1200, 900);

      tester.binding.window.physicalSizeTestValue = baseSize;
      tester.binding.window.devicePixelRatioTestValue = 1.0;
      addTearDown(() {
        tester.binding.window.clearPhysicalSizeTestValue();
        tester.binding.window.clearDevicePixelRatioTestValue();
      });

      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Tap Reading category
      final readingItem = find.text("Reading".tl);
      if (readingItem.evaluate().isNotEmpty) {
        await tester.tap(readingItem.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
      }

      // Tap Appearance category
      final appearanceItem = find.text("Appearance".tl);
      if (appearanceItem.evaluate().isNotEmpty) {
        await tester.tap(appearanceItem.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
      }

      // Tap APP category
      final appItem = find.text("APP".tl);
      if (appItem.evaluate().isNotEmpty) {
        await tester.tap(appItem.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
      }
    },
  );
}

