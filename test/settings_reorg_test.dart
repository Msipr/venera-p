import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/settings/settings_framework.dart';
import 'package:venera/pages/settings/settings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('settings_reorg_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;
  });

  group('P0 sync isolation', () {
    test('43 isolated keys absent from sync JSON, user fields removed, '
        'original not mutated, groupId stripped', () {
      expect(Appdata.syncIsolatedSettingsKeys.length, 43);
      expect(
        Appdata.syncIsolatedSettingsKeys,
        contains('heroRandomGroupHistoryPrefs'),
      );
      expect(
        Appdata.syncIsolatedSettingsKeys.toSet().length,
        43,
        reason: 'no duplicates',
      );
      for (final key in Appdata.syncIsolatedSettingsKeys) {
        appdata.settings[key] = 'secret-$key';
        expect(Appdata.isLocalOnlySetting(key), isTrue, reason: key);
      }
      appdata.settings['disableSyncFields'] = 'cacheSize, language';
      appdata.settings['cacheSize'] = 4096;
      appdata.settings['tabCurrentSession'] = {
        'tabs': [
          {'id': 't1', 'groupId': 'g1', 'lastActivatedAt': 123},
        ],
      };

      final sync = appdata.buildSyncJson();
      final settings = sync['settings'] as Map<String, dynamic>;
      for (final key in Appdata.syncIsolatedSettingsKeys) {
        expect(settings.containsKey(key), isFalse, reason: key);
      }
      expect(settings.containsKey('cacheSize'), isFalse);
      expect(settings.containsKey('language'), isFalse);
      expect(jsonEncode(sync).contains('secret-'), isFalse);
      expect(jsonEncode(sync).contains('groupId'), isFalse);
      expect(jsonEncode(sync).contains('lastActivatedAt'), isFalse);
      // Original object not mutated.
      expect(appdata.settings['webdav'], 'secret-webdav');
      expect(appdata.settings['cacheSize'], 4096);
      expect(
        jsonEncode(appdata.settings['tabCurrentSession']).contains('g1'),
        isTrue,
      );
    });

    test('inbound syncData does not overwrite isolated keys', () async {
      appdata.settings['disableSyncFields'] = '';
      appdata.settings['webdav'] = ['https://local', 'u', 'p'];
      appdata.settings['proxy'] = 'direct';
      appdata.settings['enableCustomImageProcessing'] = false;
      appdata.settings['customImageProcessing'] = 'local-script';
      appdata.settings['themeSystemPrefs'] = {'local': true};
      appdata.settings['language'] = 'zh-CN';

      appdata.syncData({
        'settings': {
          'webdav': ['https://remote', 'x', 'y'],
          'proxy': 'remote-proxy',
          'enableCustomImageProcessing': true,
          'customImageProcessing': 'remote-script',
          'themeSystemPrefs': {'remote': true},
          'language': 'en-US',
        },
        'searchHistory': <String>[],
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(appdata.settings['webdav'], ['https://local', 'u', 'p']);
      expect(appdata.settings['proxy'], 'direct');
      expect(appdata.settings['enableCustomImageProcessing'], false);
      expect(appdata.settings['customImageProcessing'], 'local-script');
      expect(appdata.settings['themeSystemPrefs'], {'local': true});
      expect(appdata.settings['language'], 'en-US');
    });
  });

  group('scope', () {
    setUp(() {
      appdata.settings['deviceId'] = 'device-test';
      appdata.settings['comicSpecificSettings'] =
          <String, Map<String, dynamic>>{};
      appdata.settings['deviceSpecificSettings'] =
          <String, Map<String, dynamic>>{};
    });

    test('effective reader setting comic > device > global', () {
      final s = appdata.settings;
      s['enableLongPressToZoom'] = true;
      s.setEnabledDeviceSpecificSettings(true);
      s.setDeviceReaderSetting('enableLongPressToZoom', false);
      expect(
        s.getEffectiveReaderSetting('c1', 'src', 'enableLongPressToZoom'),
        false,
      );
      s.setEnabledComicSpecificSettings('c1', 'src', true);
      s.setReaderSetting('c1', 'src', 'enableLongPressToZoom', true);
      expect(
        s.getEffectiveReaderSetting('c1', 'src', 'enableLongPressToZoom'),
        true,
      );
      // Comic disabled: device layer applies again.
      s.setEnabledComicSpecificSettings('c1', 'src', false);
      expect(
        s.getEffectiveReaderSetting('c1', 'src', 'enableLongPressToZoom'),
        false,
      );
    });

    test('OCR nullable tri-state: inherit / system default / value, '
        'legacy null is system default', () {
      final s = appdata.settings;
      s['ocrRevision'] = 2; // global value
      s.setEnabledDeviceSpecificSettings(true);
      s.setEnabledComicSpecificSettings('c1', 'src', true);
      // Inherit: no override -> global.
      expect(s.getReaderSetting('c1', 'src', 'ocrRevision'), 2);
      // System default sentinel overrides lower value.
      s.setReaderSetting(
        'c1',
        'src',
        'ocrRevision',
        Settings.ocrSystemDefaultSentinel,
      );
      expect(s.getReaderSetting('c1', 'src', 'ocrRevision'), isNull);
      // Legacy explicit null also means system default.
      s.setReaderSetting('c1', 'src', 'ocrRevision', null);
      expect(s.getReaderSetting('c1', 'src', 'ocrRevision'), isNull);
      // Concrete value, then restore inherit.
      s.setReaderSetting('c1', 'src', 'ocrRevision', 3);
      expect(s.getReaderSetting('c1', 'src', 'ocrRevision'), 3);
      s.removeComicReaderSetting('c1', 'src', 'ocrRevision');
      expect(s.getReaderSetting('c1', 'src', 'ocrRevision'), 2);
      // Device-level system default.
      s.setDeviceReaderSetting(
        'ocrRevision',
        Settings.ocrSystemDefaultSentinel,
      );
      expect(s.getDeviceReaderSetting('ocrRevision'), isNull);
    });

    test('page filter clear split from comic settings clear', () {
      final s = appdata.settings;
      s.setEnabledComicSpecificSettings('c1', 'src', true);
      s.setReaderSetting('c1', 'src', 'readerMode', 'continuousTopToBottom');
      s.setReaderSetting('c1', 'src', 'skipFrontPages', 2);
      s.clearComicReaderSettingsPreservingPageFilter('c1@src');
      expect(s.getSkipFrontPages('c1', 'src'), 2);
      expect(s.hasAnyComicReaderSettings('c1', 'src'), isFalse);
      // Clearable while disabled.
      s.setEnabledComicSpecificSettings('c1', 'src', false);
      s.clearComicPageFilter('c1', 'src');
      expect(s.getSkipFrontPages('c1', 'src'), 0);
      expect(s.hasComicPageFilter('c1', 'src'), isFalse);
    });

    test('smartDualPaneLayout bool migration + tier auto', () {
      final s = appdata.settings;
      s.applyFromJson({'smartDualPaneLayout': true});
      expect(s['smartDualPaneLayout'], 'auto');
      s.applyFromJson({'smartDualPaneLayout': false});
      expect(s['smartDualPaneLayout'], 'off');
      s.applyFromJson({'smartDualPaneLayout': 'force'});
      expect(s['smartDualPaneLayout'], 'force');
      s['processingCapabilityTier'] = 'auto';
      expect(s.isProcessingCapabilityTierAuto, isTrue);
      s.setProcessingCapabilityTier(null);
      expect(s.processingCapabilityTierWire, 'auto');
    });
  });

  group('framework', () {
    test('8 stable categories in order', () {
      expect(settingsCategories.map((c) => c.id).toList(), [
        'reader',
        'homeNav',
        'appearance',
        'browse',
        'library',
        'network',
        'data',
        'appMaintenance',
      ]);
      expect(readerSections.map((s) => s.id).toList(), [
        'reading',
        'layout',
        'gesture',
        'display',
        'image',
        'ocr',
        'pageFilter',
        'collab',
      ]);
    });

    test('search matches translated title, alias and key', () {
      final byTitle = searchSettings(
        '代理',
        translate: (k) => k == 'Proxy' ? '代理' : k,
      );
      expect(byTitle.any((e) => e.settingKey == 'proxy'), isTrue);
      final byKey = searchSettings('ignoreBadCertificate');
      expect(byKey.single.categoryId, 'network');
      final byAlias = searchSettings('webdav');
      expect(byAlias.any((e) => e.categoryId == 'data'), isTrue);
      expect(searchSettings(''), isEmpty);
      // Every registry entry points at a real category.
      for (final e in settingsSearchRegistry) {
        expect(
          settingsCategoryById(e.categoryId),
          isNotNull,
          reason: e.titleKey,
        );
      }
    });
  });

  testWidgets('reader sidebar width400: L2 sections, back, onChanged, '
      'no overflow', (tester) async {
    appdata.settings['deviceId'] = 'device-test';
    appdata.settings['comicSpecificSettings'] =
        <String, Map<String, dynamic>>{};
    appdata.settings['deviceSpecificSettings'] =
        <String, Map<String, dynamic>>{};
    appdata.settings['language'] = 'en-US';
    App.isInitialized = false;
    appdata.settings['webdav'] = [];
    appdata.settings['disableSyncFields'] = '';
    final changed = <String>[];
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: ReaderSettings(
              comicId: 'c1',
              comicSource: 'src',
              useSectionNavigation: true,
              onChanged: changed.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Common settings'), findsNothing);
    expect(find.textContaining('Scope:'), findsNothing);
    expect(find.text('Reading mode'), findsWidgets);
    expect(find.text('Gallery (Right to Left)'), findsOneWidget);
    await tester.tap(find.text('Gallery (Right to Left)'));
    await tester.pumpAndSettle();
    expect(appdata.settings['readerMode'], 'galleryRightToLeft');
    expect(find.text('Landscape pages per screen'), findsOneWidget);
    expect(find.byType(Slider), findsWidgets);
    await tester.scrollUntilVisible(find.text('Number of images preloaded'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Number of images preloaded'), findsOneWidget);
    // Restored lost settings: page layout split + reading remainder +
    // background fill are all expanded in the sidebar index.
    for (final label in [
      'Auto split double page',
      'Auto page turning interval',
      'Continuous chapter transition',
      'Reader background color',
    ]) {
      for (var i = 0;
          i < 80 && find.text(label).evaluate().isEmpty;
          i++) {
        await tester.drag(
            find.byType(CustomScrollView).first, const Offset(0, -120));
        await tester.pump();
      }
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.byKey(const ValueKey('reader-section-ocr')), findsNothing);
    // OCR is collapsed at the bottom by default: expand it, then
    // scroll to the OCR debug switch.
    for (
      var i = 0;
      i < 30 &&
          find
              .byKey(const ValueKey('reader_ocr_expand_toggle'))
              .evaluate()
              .isEmpty;
      i++
    ) {
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -300),
      );
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('reader_ocr_expand_toggle')));
    await tester.pumpAndSettle();
    for (
      var i = 0;
      i < 20 && find.text('OCR Debug Mode').evaluate().isEmpty;
      i++
    ) {
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -300),
      );
      await tester.pump();
    }
    expect(find.text('OCR Debug Mode'), findsOneWidget);
    expect(tester.takeException(), isNull);

    expect(find.byKey(const ValueKey('reader-section-gesture')), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('reader-gesture-trio-combined')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('reader-gesture-trio-combined')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // Expanded group toggle fires onChanged with comic context.
    await tester.scrollUntilVisible(
      find.text('Tap to turn Pages'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final tapTile = find.text('Tap to turn Pages');
    expect(tapTile, findsOneWidget);
    final sw = find.descendant(
      of: find.ancestor(of: tapTile, matching: find.byType(ListTile)),
      matching: find.byType(Switch),
    );
    await tester.tap(sw);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(changed, contains('enableTapToTurnPages'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings page shows 8 categories and search deep-links', (
    tester,
  ) async {
    appdata.settings['language'] = 'en-US';
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
    await tester.pumpAndSettle();
    for (final id in [
      'reader',
      'homeNav',
      'appearance',
      'browse',
      'library',
      'network',
      'data',
      'appMaintenance',
    ]) {
      expect(
        find.byKey(ValueKey('settings-category-$id')),
        findsOneWidget,
        reason: id,
      );
    }
    expect(find.text('Reading Stats'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('settings-search-field')),
      'proxy',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-search-network-Proxy')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('settings-search-network-Proxy')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Network & Services'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('appearance category not blank; reader expanded groups direct', (tester) async {
    appdata.settings['language'] = 'en-US';
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-category-appearance')));
    await tester.pumpAndSettle();
    expect(find.text('Theme Mode'), findsOneWidget);
    expect(find.text('Theme Color'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('appearance-icon-studio-entry')), 300, scrollable: find.byType(Scrollable).last);
    expect(find.text('Icon Studio'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('settings-category-homeNav')));
    await tester.pumpAndSettle();
    for (var i = 0;
        i < 80 && find.text('Panes & Tab Bar').evaluate().isEmpty;
        i++) {
      await tester.drag(
          find.byType(CustomScrollView).last, const Offset(0, -200));
      await tester.pump();
    }
    expect(find.text('Panes & Tab Bar'), findsOneWidget);
    expect(find.text('Enable tab system'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings-category-reader')));
    await tester.pumpAndSettle();
    expect(find.text('Common settings'), findsNothing);
    expect(find.text('Reading mode'), findsWidgets);
    expect(find.text('Gallery (Right to Left)'), findsOneWidget);
    await tester.tap(find.text('Gallery (Right to Left)'));
    await tester.pumpAndSettle();
    expect(appdata.settings['readerMode'], 'galleryRightToLeft');
    expect(find.text('Landscape pages per screen'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Number of images preloaded'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('Number of images preloaded'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('scroll chain accumulator threshold lock direction', () {
    final a = ScrollChainAccumulator(threshold: 50);
    final t = DateTime(2026);
    expect(a.add(20, now: t), isNull);
    expect(a.add(20, now: t), isNull);
    expect(a.add(20, now: t), 1);
    expect(a.add(100, now: t.add(const Duration(milliseconds: 100))), isNull);
    // Reverse direction is not locked by the forward chain.
    expect(a.add(-60, now: t.add(const Duration(milliseconds: 100))), -1);
    expect(a.add(-60, now: t.add(const Duration(seconds: 1))), -1);
  });

  testWidgets('scroll chaining past bottom switches category', (tester) async {
    SettingsScrollChaining.debugResetChainLock();
    final dirs = <int>[];
    await tester.pumpWidget(MaterialApp(home: SettingsScrollChaining(
      onChain: dirs.add,
      child: ListView(children: [for (var i=0;i<5;i++) SizedBox(height:100, child:Text('item $i'))]),
    )));
    await tester.pumpAndSettle();
    // fling to bottom then keep dragging beyond boundary
    await tester.fling(find.byType(ListView), const Offset(0,-600), 2000);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0,-300));
    await tester.pumpAndSettle();
    expect(dirs, contains(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('mouse wheel past boundary chains category', (tester) async {
    SettingsScrollChaining.debugResetChainLock();
    final dirs = <int>[];
    await tester.pumpWidget(MaterialApp(home: SettingsScrollChaining(
      onChain: dirs.add,
      child: ListView(
        physics: const ClampingScrollPhysics(),
        children: [for (var i=0;i<20;i++) SizedBox(height:100, child:Text('item $i'))],
      ),
    )));
    await tester.pumpAndSettle();
    Future<void> wheel(double dy) async {
      await tester.sendEventToBinding(PointerScrollEvent(
        position: const Offset(400, 300),
        scrollDelta: Offset(0, dy),
      ));
      await tester.pumpAndSettle();
    }
    // Reaching the bottom must not chain by itself.
    await wheel(5000);
    expect(dirs, isEmpty);
    // Continued wheel at the bottom chains to next.
    await wheel(120);
    expect(dirs, [1]);
    // Back to top, then continued wheel up chains to previous.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 800)));
    await wheel(-5000);
    await wheel(-120);
    expect(dirs, [1, -1]);
    expect(tester.takeException(), isNull);
  });
}
