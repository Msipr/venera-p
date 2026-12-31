import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/system_ui_controller.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/main.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final recordedSystemUiCalls = <MethodCall>[];

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('venera_fullscreen_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (MethodCall methodCall) async => false,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/charging'),
      (MethodCall methodCall) async => null,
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

  setUp(() {
    recordedSystemUiCalls.clear();
    SystemUiController.resetForTest();
    App.debugIsAndroidOverride = null;
    App.debugIsIOSOverride = null;
    App.isInitialized = true;
    appdata.settings['fullscreenMode'] = false;
    appdata.settings['showSystemStatusBar'] = false;
    appdata.settings['authorizationRequired'] = false;
    appdata.settings['quickNavEnabled'] = false;
    appdata.settings['eventsEnabled'] = false;
    TabRouter.ensureSessionProvidersInitialized();
    DesktopManager.instance.resetForTest();
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    TabSessionManager.instance.hasHandledLaunch = true;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall methodCall) async {
        if (methodCall.method == 'SystemChrome.setEnabledSystemUIMode' ||
            methodCall.method == 'SystemChrome.setEnabledSystemUIOverlays') {
          recordedSystemUiCalls.add(methodCall);
        }
        return null;
      },
    );
  });

  tearDown(() {
    App.debugIsAndroidOverride = null;
    App.debugIsIOSOverride = null;
    SystemUiController.resetForTest();
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    DesktopManager.instance.resetForTest();
    WindowFrame.titleStripOwners.value = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('SystemUiController & Settings persistence', () {
    test('Default fullscreenMode is false and keeps SystemUiMode.edgeToEdge', () async {
      App.debugIsAndroidOverride = true;
      expect(appdata.settings.fullscreenMode, isFalse);

      await SystemUiController.applyAppMode();

      expect(recordedSystemUiCalls.length, 1);
      expect(
        recordedSystemUiCalls.last.method,
        'SystemChrome.setEnabledSystemUIMode',
      );
      expect(recordedSystemUiCalls.last.arguments, 'SystemUiMode.edgeToEdge');
    });

    test('Enabling fullscreenMode hides top status bar and keeps bottom navigation bar on Android', () async {
      App.debugIsAndroidOverride = true;
      appdata.settings['fullscreenMode'] = true;

      await SystemUiController.applyAppMode();

      expect(recordedSystemUiCalls.length, 1);
      expect(
        recordedSystemUiCalls.last.method,
        'SystemChrome.setEnabledSystemUIOverlays',
      );
      expect(
        recordedSystemUiCalls.last.arguments,
        equals(<String>['SystemUiOverlay.bottom']),
      );
    });

    test('Enabling fullscreenMode hides status bar on iOS while keeping home indicator', () async {
      App.debugIsIOSOverride = true;
      appdata.settings['fullscreenMode'] = true;

      await SystemUiController.applyAppMode();

      expect(recordedSystemUiCalls.length, 1);
      expect(
        recordedSystemUiCalls.last.method,
        'SystemChrome.setEnabledSystemUIOverlays',
      );
      expect(
        recordedSystemUiCalls.last.arguments,
        equals(<String>['SystemUiOverlay.bottom']),
      );
    });

    test('Disabling fullscreenMode restores SystemUiMode.edgeToEdge', () async {
      App.debugIsIOSOverride = true;
      appdata.settings['fullscreenMode'] = true;
      await SystemUiController.applyAppMode();
      recordedSystemUiCalls.clear();

      appdata.settings['fullscreenMode'] = false;
      await SystemUiController.applyAppMode();

      expect(recordedSystemUiCalls.length, 1);
      expect(
        recordedSystemUiCalls.last.method,
        'SystemChrome.setEnabledSystemUIMode',
      );
      expect(recordedSystemUiCalls.last.arguments, 'SystemUiMode.edgeToEdge');
    });

    test('Non-mobile desktop platforms remain unaffected even if fullscreenMode is true', () async {
      App.debugIsAndroidOverride = false;
      App.debugIsIOSOverride = false;
      appdata.settings['fullscreenMode'] = true;

      await SystemUiController.applyAppMode();

      expect(recordedSystemUiCalls.length, 1);
      expect(
        recordedSystemUiCalls.last.method,
        'SystemChrome.setEnabledSystemUIMode',
      );
      expect(recordedSystemUiCalls.last.arguments, 'SystemUiMode.edgeToEdge');
    });

    test('Persistence across restart & safe fallback on corrupted value', () async {
      final appdataFile = File('${tempDir.path}/appdata.json');

      // 1. Valid persisted true
      appdata.settings['fullscreenMode'] = true;
      await appdata.saveData(false);
      appdata.settings['fullscreenMode'] = false;
      await appdata.reloadFromDiskForTesting();
      expect(appdata.settings.fullscreenMode, isTrue);

      // 2. Corrupted non-bool value falls back safely to false
      final decoded = jsonDecode(await appdataFile.readAsString()) as Map<String, dynamic>;
      (decoded['settings'] as Map<String, dynamic>)['fullscreenMode'] = 'invalid_bool';
      await appdataFile.writeAsString(jsonEncode(decoded));

      await appdata.reloadFromDiskForTesting();
      expect(appdata.settings['fullscreenMode'], isFalse);
      expect(appdata.settings.fullscreenMode, isFalse);

      // 3. Direct non-bool assignment fallback
      appdata.settings['fullscreenMode'] = 123;
      expect(appdata.settings.fullscreenMode, isFalse);
    });
  });

  group('AppearanceSettings UI & immediate activation', () {
    testWidgets('Fullscreen mode switch is hidden on non-mobile platforms', (tester) async {
      App.debugIsAndroidOverride = false;
      App.debugIsIOSOverride = false;

      await tester.binding.setSurfaceSize(const Size(1200, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AppearanceSettings()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Fullscreen mode'.tl), findsNothing);
    });

    testWidgets('Fullscreen mode switch appears on mobile, toggles immediately, and persists', (tester) async {
      App.debugIsAndroidOverride = true;
      App.debugIsIOSOverride = false;
      App.isInitialized = false;

      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AppearanceSettings()),
        ),
      );
      await tester.pumpAndSettle();

      final titleFinder = find.text('Fullscreen mode'.tl);
      expect(titleFinder, findsOneWidget);

      final switchFinder = find.descendant(
        of: find.ancestor(of: titleFinder, matching: find.byType(ListTile)),
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(switchFinder).value, isFalse);

      // Toggle ON
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(tester.widget<Switch>(switchFinder).value, isTrue);
      expect(appdata.settings.fullscreenMode, isTrue);
      expect(
        recordedSystemUiCalls.last.method,
        'SystemChrome.setEnabledSystemUIOverlays',
      );
      expect(
        recordedSystemUiCalls.last.arguments,
        equals(<String>['SystemUiOverlay.bottom']),
      );

      // Toggle OFF
      recordedSystemUiCalls.clear();
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(tester.widget<Switch>(switchFinder).value, isFalse);
      expect(appdata.settings.fullscreenMode, isFalse);
      expect(
        recordedSystemUiCalls.last.method,
        'SystemChrome.setEnabledSystemUIMode',
      );
      expect(recordedSystemUiCalls.last.arguments, 'SystemUiMode.edgeToEdge');
    });

    testWidgets(
      'SettingsPage -> Home & Navigation renders Fullscreen mode visibly on phone (390x844) and tablet (1000x800) with zh-CN translation',
      (tester) async {
        App.debugIsIOSOverride = true;
        App.isInitialized = false;
        final prevLang = appdata.settings['language'];
        appdata.settings['language'] = 'zh-CN';
        addTearDown(() {
          appdata.settings['language'] = prevLang;
        });

        // 1. Phone single-view navigation: SettingsPage -> Appearance
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: const SettingsPage(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('主页与导航'), findsOneWidget);
        await tester.tap(find.text('主页与导航'));
        await tester.pumpAndSettle();

        final phoneTitle = find.text('全屏模式');
        expect(phoneTitle, findsOneWidget);
        expect(find.text('隐藏系统状态栏'), findsOneWidget);
        expect(tester.getRect(phoneTitle).top, lessThan(844));

        final phoneSwitch = find.descendant(
          of: find.ancestor(of: phoneTitle, matching: find.byType(ListTile)),
          matching: find.byType(Switch),
        );
        await tester.tap(phoneSwitch);
        await tester.pumpAndSettle();
        expect(appdata.settings.fullscreenMode, isTrue);
        expect(
          recordedSystemUiCalls.last.arguments,
          equals(<String>['SystemUiOverlay.bottom']),
        );

        // 2. Tablet two-view layout: SettingsPage -> Appearance
        App.rootNavigatorKey.currentState!.pop();
        await tester.pumpAndSettle();
        appdata.settings['fullscreenMode'] = false;
        recordedSystemUiCalls.clear();
        tester.view.physicalSize = const Size(1000, 800);
        await tester.pumpAndSettle();

        await tester.tap(find.text('主页与导航'));
        await tester.pumpAndSettle();

        final tabletTitle = find.text('全屏模式');
        expect(tabletTitle, findsOneWidget);
        expect(tester.getRect(tabletTitle).left, greaterThanOrEqualTo(280));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'MainPage -> Settings -> Home & Navigation shows Fullscreen mode switch without build-time setState errors',
      (tester) async {
        App.debugIsAndroidOverride = true;
        App.isInitialized = false;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletDualPaneEnabled'] = false;

        final capturedErrors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          capturedErrors.add(details);
          prevOnError?.call(details);
        };
        addTearDown(() => FlutterError.onError = prevOnError);

        tester.view.physicalSize = const Size(900, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: MainPage()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.settings));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsPage), findsOneWidget);

        await tester.tap(find.text('Home & Navigation'.tl));
        await tester.pumpAndSettle();

        final titleFinder = find.text('Fullscreen mode'.tl);
        expect(titleFinder, findsOneWidget);

        final switchFinder = find.descendant(
          of: find.ancestor(of: titleFinder, matching: find.byType(ListTile)),
          matching: find.byType(Switch),
        );
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();

        expect(appdata.settings.fullscreenMode, isTrue);
        expect(
          recordedSystemUiCalls.last.arguments,
          equals(<String>['SystemUiOverlay.bottom']),
        );
        expect(capturedErrors, isEmpty);

        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        await tester.pumpAndSettle();
      },
    );
  });

  group('Reader & Lifecycle integration', () {
    test('Reader immersive enter/exit & toolbar toggle preserve fullscreenMode', () async {
      App.debugIsAndroidOverride = true;
      appdata.settings['fullscreenMode'] = true;
      await SystemUiController.applyAppMode();
      recordedSystemUiCalls.clear();

      final readerOwner = Object();

      // Enter Reader immersive
      await SystemUiController.setReaderImmersive(readerOwner, true);
      expect(recordedSystemUiCalls.last.method, 'SystemChrome.setEnabledSystemUIMode');
      expect(recordedSystemUiCalls.last.arguments, 'SystemUiMode.immersive');

      // Open toolbar -> exits immersive, must restore bottom-only (not edgeToEdge)
      await SystemUiController.setReaderImmersive(readerOwner, false);
      expect(recordedSystemUiCalls.last.method, 'SystemChrome.setEnabledSystemUIOverlays');
      expect(
        recordedSystemUiCalls.last.arguments,
        equals(<String>['SystemUiOverlay.bottom']),
      );

      // Close toolbar -> re-enters immersive
      await SystemUiController.setReaderImmersive(readerOwner, true);
      expect(recordedSystemUiCalls.last.arguments, 'SystemUiMode.immersive');

      // Exit Reader -> restores bottom-only when fullscreenMode is true
      await SystemUiController.setReaderImmersive(readerOwner, false);
      expect(recordedSystemUiCalls.last.method, 'SystemChrome.setEnabledSystemUIOverlays');
      expect(
        recordedSystemUiCalls.last.arguments,
        equals(<String>['SystemUiOverlay.bottom']),
      );

      // When fullscreenMode is off, exiting Reader restores edgeToEdge
      appdata.settings['fullscreenMode'] = false;
      await SystemUiController.setReaderImmersive(readerOwner, true);
      await SystemUiController.setReaderImmersive(readerOwner, false);
      expect(recordedSystemUiCalls.last.method, 'SystemChrome.setEnabledSystemUIMode');
      expect(recordedSystemUiCalls.last.arguments, 'SystemUiMode.edgeToEdge');
    });

    testWidgets('MyApp applies fullscreen on startup, setting change, and lifecycle resume', (tester) async {
      App.debugIsIOSOverride = true;
      appdata.settings['fullscreenMode'] = true;
      App.isInitialized = false;
      final prevErrorBuilder = ErrorWidget.builder;

      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(const MyApp(skipBackgroundServices: true));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        recordedSystemUiCalls.any(
          (c) =>
              c.method == 'SystemChrome.setEnabledSystemUIOverlays' &&
              c.arguments.toString() == '[SystemUiOverlay.bottom]',
        ),
        isTrue,
      );

      // Lifecycle resume re-applies fullscreen overlays
      recordedSystemUiCalls.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(
        recordedSystemUiCalls.any(
          (c) =>
              c.method == 'SystemChrome.setEnabledSystemUIOverlays' &&
              c.arguments.toString() == '[SystemUiOverlay.bottom]',
        ),
        isTrue,
      );

      // Toggling setting off while app is running immediately restores edgeToEdge
      recordedSystemUiCalls.clear();
      appdata.settings['fullscreenMode'] = false;
      await tester.pump();
      expect(
        recordedSystemUiCalls.any(
          (c) =>
              c.method == 'SystemChrome.setEnabledSystemUIMode' &&
              c.arguments == 'SystemUiMode.edgeToEdge',
        ),
        isTrue,
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      ErrorWidget.builder = prevErrorBuilder;
    });

    testWidgets('Switching TickerMode off/on around Reader preserves fullscreenMode', (tester) async {
      App.debugIsAndroidOverride = true;
      appdata.settings['fullscreenMode'] = true;
      appdata.settings['showSystemStatusBar'] = false;
      App.isInitialized = false;

      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Widget buildReaderInTicker(bool active) {
        return MaterialApp(
          home: TickerMode(
            enabled: active,
            child: Reader(
              type: ComicType(1),
              cid: 'fs_reader_1',
              name: 'Test Comic',
              author: 'Test Author',
              tags: const <String>[],
              chapters: ComicChapters.fromJson({'c1': 'Chapter 1'}),
              history: History.fromMap({
                'type': 1,
                'time': 0,
                'title': 'Test Comic',
                'subtitle': '',
                'cover': '',
                'ep': 1,
                'page': 1,
                'id': 'fs_reader_1',
              }),
              initialChapter: 1,
              initialPage: 1,
            ),
          ),
        );
      }

      await tester.pumpWidget(buildReaderInTicker(true));
      await tester.pump();
      expect(SystemUiController.isReaderImmersiveActive, isTrue);

      // Simulate switching tab away from Reader (IndexedStack TickerMode false)
      recordedSystemUiCalls.clear();
      await tester.pumpWidget(buildReaderInTicker(false));
      await tester.pump();
      expect(SystemUiController.isReaderImmersiveActive, isFalse);
      expect(
        recordedSystemUiCalls.last.method,
        'SystemChrome.setEnabledSystemUIOverlays',
      );
      expect(
        recordedSystemUiCalls.last.arguments,
        equals(<String>['SystemUiOverlay.bottom']),
      );

      // Switch tab back to Reader
      recordedSystemUiCalls.clear();
      await tester.pumpWidget(buildReaderInTicker(true));
      await tester.pump();
      expect(SystemUiController.isReaderImmersiveActive, isTrue);
      expect(
        recordedSystemUiCalls.last.arguments,
        'SystemUiMode.immersive',
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 400));
      expect(SystemUiController.isReaderImmersiveActive, isFalse);
    });
  });
}
