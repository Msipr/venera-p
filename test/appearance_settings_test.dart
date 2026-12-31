import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('appearance_smoke_test_');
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
    await AppTranslation.init();
  });

  tearDownAll(() {
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('AppearanceSettings Smoke Tests', () {
    testWidgets('Opens AppearanceSettings with default settings (duration=250) without error', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      appdata.settings['navStatusButtonEnabled'] = true;
      appdata.settings['navStatusAnimationDuration'] = 250;
      appdata.settings['navStatusAnimationEnabled'] = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(AppearanceSettings), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Animation duration'),
        500,
        scrollable: find.byType(Scrollable).first,
      );

      // Verify the animation duration dropdown is present and has value 250
      final dropdownFinder = find.byWidgetPredicate(
        (w) => w is DropdownButton<int> && w.value == 250,
      );
      expect(dropdownFinder, findsOneWidget);
    });

    testWidgets('Opens AppearanceSettings with duration not in options (e.g. 999 or 42) without crash', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Test value 999 (should clamp to 500)
      appdata.settings['navStatusButtonEnabled'] = true;
      appdata.settings['navStatusAnimationDuration'] = 999;
      appdata.settings['navStatusAnimationEnabled'] = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.text('Animation duration'),
        500,
        scrollable: find.byType(Scrollable).first,
      );

      // Clamped to closest option 500
      final dropdownFinder500 = find.byWidgetPredicate(
        (w) => w is DropdownButton<int> && w.value == 500,
      );
      expect(dropdownFinder500, findsOneWidget);

      // Test value 42 (should clamp to closest option 150)
      appdata.settings['navStatusAnimationDuration'] = 42;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.text('Animation duration'),
        500,
        scrollable: find.byType(Scrollable).first,
      );

      final dropdownFinder150 = find.byWidgetPredicate(
        (w) => w is DropdownButton<int> && w.value == 150,
      );
      expect(dropdownFinder150, findsOneWidget);
    });

    testWidgets('Quick Nav switches (quickNavEnabled & quickNavReaderPagingEnabled) display and toggle properly', (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavReaderPagingEnabled'] = true;
      appdata.settings['navStatusAnimationEnabled'] = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Find "Enable navigation shortcut buttons"
      final quickNavSwitchTile = find.widgetWithText(
        ListTile,
        'Enable navigation shortcut buttons',
      );
      expect(quickNavSwitchTile, findsOneWidget);

      // Find "Page through panel reader with buttons"
      final readerPagingTile = find.widgetWithText(
        ListTile,
        'Page through panel reader with buttons',
      );
      expect(readerPagingTile, findsOneWidget);

      // Toggle reader paging switch
      final readerSwitch = find.descendant(
        of: readerPagingTile,
        matching: find.byType(Switch),
      );
      expect(readerSwitch, findsOneWidget);
      await tester.tap(readerSwitch);
      await tester.pumpAndSettle();
      expect(appdata.settings['quickNavReaderPagingEnabled'], isFalse);

      // Toggle quickNavEnabled to false -> reader paging switch should disappear
      final quickNavSwitch = find.descendant(
        of: quickNavSwitchTile,
        matching: find.byType(Switch),
      );
      await tester.tap(quickNavSwitch);
      await tester.pumpAndSettle();
      expect(appdata.settings['quickNavEnabled'], isFalse);
      expect(
        find.widgetWithText(ListTile, 'Page through panel reader with buttons'),
        findsNothing,
      );

      // Toggle quickNavEnabled back to true -> reader paging switch should reappear
      await tester.tap(quickNavSwitch);
      await tester.pumpAndSettle();
      expect(appdata.settings['quickNavEnabled'], isTrue);
      expect(
        find.widgetWithText(ListTile, 'Page through panel reader with buttons'),
        findsOneWidget,
      );
    });

    testWidgets('Tab settings build without bool assertion error when tabsEnabled is true', (tester) async {
      tester.view.physicalSize = const Size(1200, 2500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prevTabs = appdata.settings['tabsEnabled'];
      final prevHist = appdata.settings['tabHistoryEnabled'];
      addTearDown(() {
        appdata.settings['tabsEnabled'] = prevTabs;
        appdata.settings['tabHistoryEnabled'] = prevHist;
      });

      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabHistoryEnabled'] = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(AppearanceSettings), findsOneWidget);

      // Verify that all boolean tab settings evaluate strictly to bool
      expect(appdata.settings['tabPreviewEnabled'], isA<bool>());
      expect(appdata.settings['tabSwipeDismissEnabled'], isA<bool>());
      expect(appdata.settings['tabHistoryEnabled'], isA<bool>());
      expect(appdata.settings['tabHistoryRecordReader'], isA<bool>());
    });

    testWidgets('Old user upgrade simulation: missing tab keys return defaults and build without bool assertion', (tester) async {
      tester.view.physicalSize = const Size(1200, 2500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prevTabs = appdata.settings['tabsEnabled'];
      addTearDown(() {
        appdata.settings['tabsEnabled'] = prevTabs;
      });

      // Simulate missing keys in _data from an older version
      final keys = [
        'tabPreviewEnabled',
        'tabSwipeDismissEnabled',
        'tabHistoryEnabled',
        'tabHistoryRecordReader',
        'readerTabBarMode',
        'tabCardSize',
        'tabReorderMode',
        'tabHistoryMaxCount',
      ];
      for (final k in keys) {
        appdata.settings.removeForTesting(k);
      }

      // Verify operator [] safely falls back to non-null booleans/strings/ints
      expect(appdata.settings['tabPreviewEnabled'], isTrue);
      expect(appdata.settings['tabSwipeDismissEnabled'], isTrue);
      expect(appdata.settings['tabHistoryEnabled'], isTrue);
      expect(appdata.settings['tabHistoryRecordReader'], isTrue);
      expect(appdata.settings['readerTabBarMode'], equals('autoHide'));
      expect(appdata.settings['tabCardSize'], equals('adaptive'));
      expect(appdata.settings['tabReorderMode'], equals('insertion'));
      expect(appdata.settings['tabHistoryMaxCount'], equals(100));

      appdata.settings['tabsEnabled'] = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    test('Settings type compatibility and error resilience for all Tab settings', () {
      final prevTabs = appdata.settings['tabsEnabled'];
      addTearDown(() {
        appdata.settings['tabsEnabled'] = prevTabs;
        appdata.settings['tabPreviewEnabled'] = true;
        appdata.settings['tabSwipeDismissEnabled'] = true;
        appdata.settings['tabHistoryEnabled'] = true;
        appdata.settings['tabHistoryRecordReader'] = true;
        appdata.settings['readerTabBarMode'] = 'autoHide';
        appdata.settings['tabCardSize'] = 'adaptive';
        appdata.settings['tabReorderMode'] = 'insertion';
        appdata.settings['tabHistoryMaxCount'] = 100;
        appdata.settings['tabBookmarks'] = <Map<String, dynamic>>[];
        appdata.settings['tabHistoryRecords'] = <Map<String, dynamic>>[];
      });

      // 1. bool legitimate true / false
      appdata.settings['tabPreviewEnabled'] = true;
      expect(appdata.settings['tabPreviewEnabled'], isTrue);
      appdata.settings['tabPreviewEnabled'] = false;
      expect(appdata.settings['tabPreviewEnabled'], isFalse);

      appdata.settings['tabSwipeDismissEnabled'] = true;
      expect(appdata.settings['tabSwipeDismissEnabled'], isTrue);
      appdata.settings['tabSwipeDismissEnabled'] = false;
      expect(appdata.settings['tabSwipeDismissEnabled'], isFalse);

      appdata.settings['tabHistoryEnabled'] = true;
      expect(appdata.settings['tabHistoryEnabled'], isTrue);
      appdata.settings['tabHistoryEnabled'] = false;
      expect(appdata.settings['tabHistoryEnabled'], isFalse);

      appdata.settings['tabHistoryRecordReader'] = true;
      expect(appdata.settings['tabHistoryRecordReader'], isTrue);
      appdata.settings['tabHistoryRecordReader'] = false;
      expect(appdata.settings['tabHistoryRecordReader'], isFalse);

      // 2. bool missing (key removed) -> returns default true
      appdata.settings.removeForTesting('tabPreviewEnabled');
      expect(appdata.settings['tabPreviewEnabled'], isTrue);
      appdata.settings.removeForTesting('tabSwipeDismissEnabled');
      expect(appdata.settings['tabSwipeDismissEnabled'], isTrue);
      appdata.settings.removeForTesting('tabHistoryEnabled');
      expect(appdata.settings['tabHistoryEnabled'], isTrue);
      appdata.settings.removeForTesting('tabHistoryRecordReader');
      expect(appdata.settings['tabHistoryRecordReader'], isTrue);

      // 3. bool null in storage -> returns default true
      appdata.settings.setRawForTesting('tabPreviewEnabled', null);
      expect(appdata.settings['tabPreviewEnabled'], isTrue);
      appdata.settings.setRawForTesting('tabSwipeDismissEnabled', null);
      expect(appdata.settings['tabSwipeDismissEnabled'], isTrue);
      appdata.settings.setRawForTesting('tabHistoryEnabled', null);
      expect(appdata.settings['tabHistoryEnabled'], isTrue);
      appdata.settings.setRawForTesting('tabHistoryRecordReader', null);
      expect(appdata.settings['tabHistoryRecordReader'], isTrue);

      // 4. bool wrong types (String, int, double, List) in storage -> returns default true
      appdata.settings.setRawForTesting('tabPreviewEnabled', 'wrong_string');
      expect(appdata.settings['tabPreviewEnabled'], isTrue);
      appdata.settings.setRawForTesting('tabSwipeDismissEnabled', 123);
      expect(appdata.settings['tabSwipeDismissEnabled'], isTrue);
      appdata.settings.setRawForTesting('tabHistoryEnabled', 3.14);
      expect(appdata.settings['tabHistoryEnabled'], isTrue);
      appdata.settings.setRawForTesting('tabHistoryRecordReader', ['not', 'a', 'bool']);
      expect(appdata.settings['tabHistoryRecordReader'], isTrue);

      // 5. String enum wrong types (invalid enum string, non-string int, null)
      appdata.settings.setRawForTesting('readerTabBarMode', 'invalidEnum');
      expect(appdata.settings['readerTabBarMode'], equals('autoHide'));
      appdata.settings.setRawForTesting('readerTabBarMode', 999);
      expect(appdata.settings['readerTabBarMode'], equals('autoHide'));
      appdata.settings.setRawForTesting('readerTabBarMode', null);
      expect(appdata.settings['readerTabBarMode'], equals('autoHide'));

      appdata.settings.setRawForTesting('tabCardSize', 'invalidSize');
      expect(appdata.settings['tabCardSize'], equals('adaptive'));
      appdata.settings.setRawForTesting('tabCardSize', 42);
      expect(appdata.settings['tabCardSize'], equals('adaptive'));
      appdata.settings.setRawForTesting('tabCardSize', null);
      expect(appdata.settings['tabCardSize'], equals('adaptive'));

      appdata.settings.setRawForTesting('tabReorderMode', 'invalidMode');
      expect(appdata.settings['tabReorderMode'], equals('insertion'));
      appdata.settings.setRawForTesting('tabReorderMode', false);
      expect(appdata.settings['tabReorderMode'], equals('insertion'));
      appdata.settings.setRawForTesting('tabReorderMode', null);
      expect(appdata.settings['tabReorderMode'], equals('insertion'));

      // 6. int setting wrong types (invalid string, bool, null, clamp min/max)
      appdata.settings.setRawForTesting('tabHistoryMaxCount', 'notAnInt');
      expect(appdata.settings['tabHistoryMaxCount'], equals(100));
      appdata.settings.setRawForTesting('tabHistoryMaxCount', true);
      expect(appdata.settings['tabHistoryMaxCount'], equals(100));
      appdata.settings.setRawForTesting('tabHistoryMaxCount', null);
      expect(appdata.settings['tabHistoryMaxCount'], equals(100));
      appdata.settings.setRawForTesting('tabHistoryMaxCount', 2); // below min 10
      expect(appdata.settings['tabHistoryMaxCount'], equals(10));
      appdata.settings.setRawForTesting('tabHistoryMaxCount', 9999); // above max 500
      expect(appdata.settings['tabHistoryMaxCount'], equals(500));
      appdata.settings.setRawForTesting('tabHistoryMaxCount', 250); // legitimate valid
      expect(appdata.settings['tabHistoryMaxCount'], equals(250));

      // 7. List setting wrong types (String, int, null, valid List)
      appdata.settings.setRawForTesting('tabBookmarks', 'notAList');
      expect(appdata.settings['tabBookmarks'], isA<List>());
      expect(appdata.settings['tabBookmarks'], isEmpty);
      appdata.settings.setRawForTesting('tabBookmarks', null);
      expect(appdata.settings['tabBookmarks'], isA<List>());
      expect(appdata.settings['tabBookmarks'], isEmpty);

      appdata.settings.setRawForTesting('tabHistoryRecords', 12345);
      expect(appdata.settings['tabHistoryRecords'], isA<List>());
      expect(appdata.settings['tabHistoryRecords'], isEmpty);
      appdata.settings.setRawForTesting('tabHistoryRecords', null);
      expect(appdata.settings['tabHistoryRecords'], isA<List>());
      expect(appdata.settings['tabHistoryRecords'], isEmpty);
    });

    testWidgets('AppearanceSettings tab options and navigation options are localized in zh_CN', (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prevLang = appdata.settings['language'];
      final prevTabs = appdata.settings['tabsEnabled'];
      final prevHist = appdata.settings['tabHistoryEnabled'];
      addTearDown(() {
        appdata.settings['language'] = prevLang;
        appdata.settings['tabsEnabled'] = prevTabs;
        appdata.settings['tabHistoryEnabled'] = prevHist;
      });

      appdata.settings['language'] = 'zh-CN';
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabHistoryEnabled'] = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      // Check key localized strings in Chinese
      expect(find.text('启用多任务标签系统'.tl), findsOneWidget);
      expect(find.text('平板标签栏显示范围'.tl), findsOneWidget);
      expect(find.text('列表结果打开方式'.tl), findsOneWidget);
      expect(find.text('漫画详情打开方式'.tl), findsOneWidget);
      expect(find.text('阅读器标签栏模式'.tl), findsOneWidget);
      expect(find.text('显示页面内容预览'.tl), findsOneWidget);
      expect(find.text('Tab 多任务卡片大小'.tl), findsOneWidget);
      expect(find.text('Tab 拖拽排序模式'.tl), findsOneWidget);
      expect(find.text('左滑关闭标签'.tl), findsOneWidget);
      expect(find.text('启用标签历史记录'.tl), findsOneWidget);
      expect(find.text('在标签历史中记录阅读进度'.tl), findsOneWidget);
      expect(find.text('主导航栏位置'.tl), findsOneWidget);
      expect(find.text('主导航展开样式'.tl), findsOneWidget);
    });
  });
}
