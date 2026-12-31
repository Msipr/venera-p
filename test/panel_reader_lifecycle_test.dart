import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/tablet_dual_pane.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('panel_reader_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    App.mainNavigatorKey = App.rootNavigatorKey;
    Directory(App.cachePath).createSync(recursive: true);
    appdata.settings['eventsEnabled'] = false;
    await HistoryManager().init();
  });

  tearDownAll(() async {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  setUp(() {
    TabletDualPaneController.activePanelReaderKeys.value = {};
  });

  tearDown(() {
    TabletDualPaneController.activePanelReaderKeys.value = {};
  });

  group('TabletDualPaneController Panel Reader Registration', () {
    test('Token-based multi-instance tracking and unregistration', () {
      final token1 = Object();
      final token2 = Object();

      expect(TabletDualPaneController.isPanelReaderActive('comic_1', 'source_a'), isFalse);

      // Register instance 1
      TabletDualPaneController.registerPanelReader('comic_1', 'source_a', token1);
      expect(TabletDualPaneController.isPanelReaderActive('comic_1', 'source_a'), isTrue);

      // Register instance 2 for same comic
      TabletDualPaneController.registerPanelReader('comic_1', 'source_a', token2);
      expect(TabletDualPaneController.isPanelReaderActive('comic_1', 'source_a'), isTrue);

      // Close instance 1: instance 2 should still keep comic active
      TabletDualPaneController.unregisterPanelReader('comic_1', 'source_a', token1);
      expect(TabletDualPaneController.isPanelReaderActive('comic_1', 'source_a'), isTrue);

      // Duplicate unregister of token 1 should be idempotent and not affect token 2
      TabletDualPaneController.unregisterPanelReader('comic_1', 'source_a', token1);
      expect(TabletDualPaneController.isPanelReaderActive('comic_1', 'source_a'), isTrue);

      // Close instance 2: now it should be inactive
      TabletDualPaneController.unregisterPanelReader('comic_1', 'source_a', token2);
      expect(TabletDualPaneController.isPanelReaderActive('comic_1', 'source_a'), isFalse);
    });

    testWidgets('Deferred notification during persistentCallbacks prevents setState during build', (tester) async {
      bool notificationDuringBuild = false;
      bool buildCompleted = false;

      TabletDualPaneController.activePanelReaderKeys.addListener(() {
        if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
          notificationDuringBuild = true;
        }
      });

      // Widget that calls registerPanelReader during its build phase (simulating legacy behavior)
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              TabletDualPaneController.registerPanelReader('c_test', 's_test', 'build_token');
              buildCompleted = true;
              return const SizedBox();
            },
          ),
        ),
      );

      expect(buildCompleted, isTrue);
      // Notification must NOT have fired during persistentCallbacks
      expect(notificationDuringBuild, isFalse);

      // After pump and post-frame callback, notification delivers cleanly
      await tester.pump();
      expect(TabletDualPaneController.activePanelReaderKeys.value.contains('c_test@s_test'), isTrue);
      expect(TabletDualPaneController.isPanelReaderActive('c_test', 's_test'), isTrue);

      TabletDualPaneController.unregisterPanelReader('c_test', 's_test', 'build_token');
    });

    testWidgets('ReaderHostWidget registers on mount and unregisters on dispose without setState during build', (tester) async {
      final tab = TabItem(
        id: 'reader_source1_comic123',
        title: 'Reader Tab',
        intent: const TabIntent(
          type: 'reader',
          title: 'Reader Tab',
          sourceKey: 'source1',
          params: {'cid': 'comic123', 'sourceKey': 'source1'},
        ),
        cachedComicDetails: ComicDetails.fromJson({
          'comicId': 'comic123',
          'title': 'Test Comic',
          'cover': 'cover.jpg',
          'sourceKey': 'source1',
          'tags': <String, dynamic>{},
          'chapters': {'ep1': 'Ep 1'},
        }),
      );

      // Build ReaderHostWidget inside widget tree
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: Scaffold(
            body: ReaderHostWidget(tab: tab),
          ),
        ),
      );

      // Successfully built without triggering setState during build assertion
      expect(TabletDualPaneController.isPanelReaderActive('comic123', 'source1'), isTrue);

      // Unmount the widget
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: const Scaffold(
            body: SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));

      // Disposed cleanly and unregistered
      expect(TabletDualPaneController.isPanelReaderActive('comic123', 'source1'), isFalse);
    });
  });
}
