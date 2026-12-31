import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/ocr_scheduler.dart';
import 'package:venera/foundation/ocr/ocr_storage.dart';

OcrDocument _buildSinglePageOcrDoc({
  required String sourceKey,
  required String cid,
  required String eid,
  required int rawIndex,
  required String text,
  String sourceLanguage = 'ja-JP',
}) {
  return OcrDocument(
    sourceKey: sourceKey,
    cid: cid,
    title: 'comic-$cid',
    sourceLanguage: sourceLanguage,
    ocrEngine: 'AppleVision',
    ocrRevision: '1',
    recognitionLevel: 'accurate',
    usesLanguageCorrection: true,
    recognitionLanguages: [sourceLanguage],
    appVersion: 'test',
    chapters: [
      OcrChapter(
        eid: eid,
        pages: [
          OcrPage(
            rawIndex: rawIndex,
            pageNumber: rawIndex + 1,
            imageKey: 'img-$rawIndex',
            imageWidth: 1000,
            imageHeight: 1400,
            sha256: 'sha-$rawIndex',
            elapsedMs: 12,
            lines: [
              OcrLine(
                text: text,
                confidence: 0.99,
                bounds: const OcrBounds(
                  left: 0.1,
                  top: 0.1,
                  right: 0.8,
                  bottom: 0.2,
                ),
                quad: const [
                  [0.1, 0.1],
                  [0.8, 0.1],
                  [0.8, 0.2],
                  [0.1, 0.2],
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

OcrDecodedPagePayload _fakeDecodedPayload(OcrScheduledTask task) {
  return OcrDecodedPagePayload(
    imageKey: 'img-${task.identity.rawIndex}',
    bytes: Uint8List.fromList([task.identity.rawIndex]),
    sha256: 'sha-${task.identity.rawIndex}',
    flutterWidth: 1000,
    flutterHeight: 1400,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Scenario 1: ocrAutoRecognize defaults to false, null does not fall back to global, and disabled auto schedule performs zero cache/decode/recognize calls while manual works',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc1_');
      App.dataPath = tempDir.path;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        appdata.settings.setRawForTesting('ocrAutoRecognize', false);
        appdata.settings.setEnabledDeviceSpecificSettings(false);
        appdata.settings.resetDeviceReaderSettings();
        appdata.settings.resetComicReaderSettings('c1@src1');
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      // Default is false
      expect(appdata.settings['ocrAutoRecognize'], isFalse);
      expect(appdata.settings.getDeviceReaderSetting('ocrAutoRecognize'), isFalse);
      expect(
        appdata.settings.getReaderSetting('c1', 'src1', 'ocrAutoRecognize'),
        isFalse,
      );

      // Missing / null / non-bool at global safely returns false
      appdata.settings.removeForTesting('ocrAutoRecognize');
      expect(appdata.settings['ocrAutoRecognize'], isFalse);
      expect(appdata.settings.getDeviceReaderSetting('ocrAutoRecognize'), isFalse);
      expect(
        appdata.settings.getReaderSetting('c1', 'src1', 'ocrAutoRecognize'),
        isFalse,
      );

      appdata.settings.setRawForTesting('ocrAutoRecognize', null);
      expect(appdata.settings['ocrAutoRecognize'], isFalse);
      appdata.settings.setRawForTesting('ocrAutoRecognize', 'true');
      expect(appdata.settings['ocrAutoRecognize'], isFalse);

      // operator[]= coerces non-bool to false
      appdata.settings['ocrAutoRecognize'] = 'true';
      expect(appdata.settings['ocrAutoRecognize'], isFalse);
      appdata.settings['ocrAutoRecognize'] = 1;
      expect(appdata.settings['ocrAutoRecognize'], isFalse);

      // Explicit null at device/comic layer MUST NOT fall back to global=true
      appdata.settings['ocrAutoRecognize'] = true;
      expect(appdata.settings['ocrAutoRecognize'], isTrue);

      appdata.settings.setEnabledDeviceSpecificSettings(true);
      appdata.settings.setDeviceReaderSetting('ocrAutoRecognize', null);
      expect(appdata.settings.getDeviceReaderSetting('ocrAutoRecognize'), isFalse);
      expect(
        appdata.settings.getReaderSetting('c1', 'src1', 'ocrAutoRecognize'),
        isFalse,
      );

      appdata.settings.setDeviceReaderSetting('ocrAutoRecognize', 'invalid');
      expect(appdata.settings.getDeviceReaderSetting('ocrAutoRecognize'), isFalse);

      appdata.settings.setDeviceReaderSetting('ocrAutoRecognize', true);
      expect(appdata.settings.getDeviceReaderSetting('ocrAutoRecognize'), isTrue);

      appdata.settings.setEnabledComicSpecificSettings('c1', 'src1', true);
      appdata.settings.setReaderSetting('c1', 'src1', 'ocrAutoRecognize', null);
      expect(
        appdata.settings.getReaderSetting('c1', 'src1', 'ocrAutoRecognize'),
        isFalse,
      );

      appdata.settings.setReaderSetting('c1', 'src1', 'ocrAutoRecognize', 42);
      expect(
        appdata.settings.getReaderSetting('c1', 'src1', 'ocrAutoRecognize'),
        isFalse,
      );

      // Disk reload recovery
      final appdataFile = File('${tempDir.path}${Platform.pathSeparator}appdata.json');
      await appdataFile.writeAsString(
        jsonEncode({
          'settings': {
            'deviceId': 'dev-1',
            'ocrAutoRecognize': null,
          },
          'searchHistory': [],
          'searchFavorites': [],
        }),
      );
      await appdata.reloadFromDiskForTesting();
      expect(appdata.settings['ocrAutoRecognize'], isFalse);

      // Scheduler behavior when ocrAutoRecognize is false vs manual schedule
      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      var cacheChecks = 0;
      var decodes = 0;
      var recognizes = 0;
      final ctx = OcrSchedulerContext(
        sourceKey: 'src1',
        cid: 'c1',
        eid: 'e1',
        paramHash: paramHash,
      );

      final scheduler = OcrTaskScheduler(
        readContext: () => ctx,
        isAutoRecognizeEnabled: () =>
            appdata.settings.getReaderSetting('c1', 'src1', 'ocrAutoRecognize') ==
            true,
        currentVisibleRawIndices: () => const {0, 1},
        checkCached: (task) async {
          cacheChecks++;
          return OcrStorage.hasExactCachedPage(
            sourceKey: task.identity.sourceKey,
            cid: task.identity.cid,
            eid: task.identity.eid,
            paramHash: task.identity.paramHash,
            rawIndex: task.identity.rawIndex,
          );
        },
        decodePage: (task) async {
          decodes++;
          return _fakeDecodedPayload(task);
        },
        recognizePage: (task, decoded) async {
          recognizes++;
          return _buildSinglePageOcrDoc(
            sourceKey: task.identity.sourceKey,
            cid: task.identity.cid,
            eid: task.identity.eid,
            rawIndex: task.identity.rawIndex,
            text: 'manual-${task.identity.rawIndex}',
          );
        },
      );
      addTearDown(scheduler.dispose);

      // Ensure comic-specific setting is false
      appdata.settings.setReaderSetting('c1', 'src1', 'ocrAutoRecognize', false);
      scheduler.scheduleAutoVisiblePages([0, 1]);
      await scheduler.waitForIdle();
      expect(cacheChecks, 0);
      expect(decodes, 0);
      expect(recognizes, 0);

      // Manual schedule still works when auto is disabled
      scheduler.scheduleManualPages([0]);
      await scheduler.waitForIdle();
      expect(cacheChecks, 1);
      expect(decodes, 1);
      expect(recognizes, 1);
      expect(
        await OcrStorage.hasExactCachedPage(
          sourceKey: 'src1',
          cid: 'c1',
          eid: 'e1',
          paramHash: paramHash,
          rawIndex: 0,
        ),
        isTrue,
      );
    },
  );

  test(
    'Scenario 2: Double-page ordered deduplication preserves caller fragment order [5, 4] and split-page same rawIndex (subPageIndex 0 -> 1) never duplicates recognition',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc2_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final recognizedOrder = <int>[];
      var decodeCount = 0;
      final splitFirstInFlightGate = Completer<void>();
      final splitFirstEntered = Completer<void>();

      final scheduler = OcrTaskScheduler(
        readContext: () => OcrSchedulerContext(
          sourceKey: 'src2',
          cid: 'c2',
          eid: 'e2',
          paramHash: paramHash,
        ),
        isAutoRecognizeEnabled: () => true,
        currentVisibleRawIndices: () => const {5, 4, 3},
        decodePage: (task) async {
          decodeCount++;
          return _fakeDecodedPayload(task);
        },
        recognizePage: (task, decoded) async {
          recognizedOrder.add(task.identity.rawIndex);
          if (task.identity.rawIndex == 3 && !splitFirstEntered.isCompleted) {
            splitFirstEntered.complete();
            await splitFirstInFlightGate.future;
          }
          return _buildSinglePageOcrDoc(
            sourceKey: 'src2',
            cid: 'c2',
            eid: 'e2',
            rawIndex: task.identity.rawIndex,
            text: 'page-${task.identity.rawIndex}',
          );
        },
      );
      addTearDown(scheduler.dispose);

      // RTL double-page fragments [5, 4, 5] preserve [5, 4] order (not sorted [4, 5])
      scheduler.scheduleAutoVisiblePages([5, 4, 5]);
      await scheduler.waitForIdle();
      expect(recognizedOrder, [5, 4]);
      expect(decodeCount, 2);

      // Same screen split fragments [3, 3] + immediate flip subPageIndex 0 -> 1 while rawIndex 3 is in-flight
      scheduler.scheduleAutoVisiblePages([3, 3]);
      await splitFirstEntered.future;
      scheduler.scheduleAutoVisiblePages([3]); // subPageIndex 0 -> 1 while in-flight
      splitFirstInFlightGate.complete();
      await scheduler.waitForIdle();

      // Sequential flip subPageIndex 0 -> 1 after already cached
      scheduler.scheduleAutoVisiblePages([3]);
      await scheduler.waitForIdle();

      expect(recognizedOrder.where((i) => i == 3).length, 1);
      expect(decodeCount, 3);
    },
  );

  test(
    'Scenario 3: Rapid page flipping evicts pending unstarted autoVisible tasks while preserving latest visible tasks and pending manual tasks',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc3_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final p0Started = Completer<void>();
      final releaseP0 = Completer<void>();
      final executed = <int>[];

      final scheduler = OcrTaskScheduler(
        readContext: () => OcrSchedulerContext(
          sourceKey: 'src3',
          cid: 'c3',
          eid: 'e3',
          paramHash: paramHash,
        ),
        isAutoRecognizeEnabled: () => true,
        currentVisibleRawIndices: () => const {10, 11},
        decodePage: (task) async => _fakeDecodedPayload(task),
        recognizePage: (task, decoded) async {
          executed.add(task.identity.rawIndex);
          if (task.identity.rawIndex == 0) {
            p0Started.complete();
            await releaseP0.future;
          }
          return _buildSinglePageOcrDoc(
            sourceKey: 'src3',
            cid: 'c3',
            eid: 'e3',
            rawIndex: task.identity.rawIndex,
            text: 'p-${task.identity.rawIndex}',
          );
        },
      );
      addTearDown(scheduler.dispose);

      scheduler.scheduleAutoVisiblePages([0]);
      await p0Started.future;

      scheduler.scheduleAutoVisiblePages([1, 2]);
      scheduler.scheduleManualPages([9], force: false);
      scheduler.scheduleAutoVisiblePages([3, 4]);
      scheduler.scheduleAutoVisiblePages([10, 11]);

      expect(
        scheduler.pendingTasks.map((t) => (t.identity.rawIndex, t.priority)),
        [
          (9, OcrTaskPriority.manualNormal),
          (10, OcrTaskPriority.autoVisible),
          (11, OcrTaskPriority.autoVisible),
        ],
      );

      releaseP0.complete();
      await scheduler.waitForIdle();

      expect(executed, [0, 9, 10, 11]);
    },
  );

  test(
    'Scenario 4: Concurrency is strictly 1 and blocking P0 auto task with queued autoVisible(P1), manualNormal(P2), manualForce(P3) executes P0 -> P3 -> P2 -> P1',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc4_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      expect(OcrTaskPriority.manualForce.rank, 0);
      expect(OcrTaskPriority.manualNormal.rank, 1);
      expect(OcrTaskPriority.autoVisible.rank, 2);
      expect(OcrTaskPriority.autoPreload.rank, 3);
      expect(OcrTaskPriority.chapterBatch.rank, 4);

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final p0Started = Completer<void>();
      final releaseP0 = Completer<void>();
      var activeCount = 0;
      var maxConcurrent = 0;
      final executionOrder = <int>[];

      final scheduler = OcrTaskScheduler(
        readContext: () => OcrSchedulerContext(
          sourceKey: 'src4',
          cid: 'c4',
          eid: 'e4',
          paramHash: paramHash,
        ),
        isAutoRecognizeEnabled: () => true,
        currentVisibleRawIndices: () => const {1},
        decodePage: (task) async {
          activeCount++;
          if (activeCount > maxConcurrent) maxConcurrent = activeCount;
          return _fakeDecodedPayload(task);
        },
        recognizePage: (task, decoded) async {
          executionOrder.add(task.identity.rawIndex);
          if (task.identity.rawIndex == 0) {
            p0Started.complete();
            await releaseP0.future;
          }
          activeCount--;
          return _buildSinglePageOcrDoc(
            sourceKey: 'src4',
            cid: 'c4',
            eid: 'e4',
            rawIndex: task.identity.rawIndex,
            text: 'p-${task.identity.rawIndex}',
          );
        },
      );
      addTearDown(scheduler.dispose);

      scheduler.scheduleAutoVisiblePages([0]);
      await p0Started.future;

      scheduler.scheduleAutoVisiblePages([1]);
      scheduler.scheduleManualPages([2], force: false);
      scheduler.scheduleManualPages([3], force: true);

      releaseP0.complete();
      await scheduler.waitForIdle();

      expect(maxConcurrent, 1);
      expect(executionOrder, [0, 3, 2, 1]);
    },
  );

  test(
    'Scenario 5: manualForce anti-coalescing runs a second full recognition when same-page autoVisible is in-flight and preserves other pages in chapter',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc5_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      // Pre-seed P1 on disk
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src5',
        cid: 'c5',
        eid: 'e5',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src5',
          cid: 'c5',
          eid: 'e5',
          rawIndex: 1,
          text: 'P1-preserved',
        ),
      );

      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      var p0RecognizeCalls = 0;
      var cacheCheckCalls = 0;

      final scheduler = OcrTaskScheduler(
        readContext: () => OcrSchedulerContext(
          sourceKey: 'src5',
          cid: 'c5',
          eid: 'e5',
          paramHash: paramHash,
        ),
        isAutoRecognizeEnabled: () => true,
        currentVisibleRawIndices: () => const {0},
        checkCached: (task) async {
          cacheCheckCalls++;
          return OcrStorage.hasExactCachedPage(
            sourceKey: task.identity.sourceKey,
            cid: task.identity.cid,
            eid: task.identity.eid,
            paramHash: task.identity.paramHash,
            rawIndex: task.identity.rawIndex,
          );
        },
        decodePage: (task) async => _fakeDecodedPayload(task),
        recognizePage: (task, decoded) async {
          p0RecognizeCalls++;
          if (p0RecognizeCalls == 1) {
            firstStarted.complete();
            await releaseFirst.future;
            return _buildSinglePageOcrDoc(
              sourceKey: 'src5',
              cid: 'c5',
              eid: 'e5',
              rawIndex: 0,
              text: 'P0-auto-first',
            );
          }
          return _buildSinglePageOcrDoc(
            sourceKey: 'src5',
            cid: 'c5',
            eid: 'e5',
            rawIndex: 0,
            text: 'P0-manual-force-second',
          );
        },
      );
      addTearDown(scheduler.dispose);

      scheduler.scheduleAutoVisiblePages([0]);
      await firstStarted.future;

      // Submit manualForce for P0 while autoVisible(P0) is in-flight
      scheduler.scheduleManualPages([0], force: true);
      expect(scheduler.pendingCount, 1);
      expect(scheduler.pendingTasks.single.priority, OcrTaskPriority.manualForce);
      expect(scheduler.pendingTasks.single.bypassCache, isTrue);

      releaseFirst.complete();
      await scheduler.waitForIdle();

      expect(p0RecognizeCalls, 2);
      expect(cacheCheckCalls, 1); // manualForce bypassed cache

      final saved = await OcrStorage.readExactPageDocument(
        sourceKey: 'src5',
        cid: 'c5',
        eid: 'e5',
        paramHash: paramHash,
      );
      expect(saved, isNotNull);
      final pages = saved!.chapters.single.pages;
      expect(pages.map((p) => p.rawIndex).toList(), [1, 0]);
      expect(pages[0].lines.single.text, 'P1-preserved');
      expect(pages[1].lines.single.text, 'P0-manual-force-second');
    },
  );

  test(
    'Scenario 6: Three-layer validity separation (same-chapter flip P10->P15 persists & refreshes overlay without current-screen notify; chapter/comic/param/dispose blocks all; unmounted blocks UI only)',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc6_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramA = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final paramB = buildOcrParamHash(
        sourceLanguage: 'en-US',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );

      var ctx = OcrSchedulerContext(
        sourceKey: 'src6',
        cid: 'c6',
        eid: 'ep1',
        paramHash: paramA,
      );
      var visible = <int>{10};
      var mounted = true;
      final overlayRefreshed = <int>[];
      final screenNotified = <int>[];

      Completer<void>? gate;
      Completer<void>? entered;

      final scheduler = OcrTaskScheduler(
        readContext: () => ctx,
        isAutoRecognizeEnabled: () => true,
        isMounted: () => mounted,
        currentVisibleRawIndices: () => visible,
        decodePage: (task) async => _fakeDecodedPayload(task),
        recognizePage: (task, decoded) async {
          final currentEntered = entered;
          if (currentEntered != null && !currentEntered.isCompleted) {
            currentEntered.complete();
          }
          final currentGate = gate;
          if (currentGate != null) {
            await currentGate.future;
          }
          return _buildSinglePageOcrDoc(
            sourceKey: task.identity.sourceKey,
            cid: task.identity.cid,
            eid: task.identity.eid,
            rawIndex: task.identity.rawIndex,
            text: 'txt-${task.identity.rawIndex}',
          );
        },
        onOverlayRefresh: (task, _) => overlayRefreshed.add(task.identity.rawIndex),
        onCurrentScreenNotify: (task, _) =>
            screenNotified.add(task.identity.rawIndex),
      );
      addTearDown(scheduler.dispose);

      // Part A: P10 in-flight, flip to P15 in same chapter & same paramHash
      final genBeforeFlip = scheduler.generation;
      gate = Completer<void>();
      entered = Completer<void>();
      scheduler.scheduleAutoVisiblePages([10]);
      await entered.future;

      final inFlightP10 = scheduler.inFlightTask!;
      visible = {15};
      scheduler.scheduleAutoVisiblePages([15]);

      expect(scheduler.generation, genBeforeFlip);
      expect(scheduler.canPersist(inFlightP10), isTrue);
      expect(scheduler.canRefreshOverlay(inFlightP10), isTrue);
      expect(scheduler.canNotifyCurrentScreen(inFlightP10), isFalse);

      final p10Gate = gate;
      gate = null;
      p10Gate.complete();
      await scheduler.waitForIdle();

      expect(overlayRefreshed, [10, 15]);
      expect(screenNotified, [15]); // P10 did NOT notify P15's current screen
      expect(
        await OcrStorage.hasExactCachedPage(
          sourceKey: 'src6',
          cid: 'c6',
          eid: 'ep1',
          paramHash: paramA,
          rawIndex: 10,
        ),
        isTrue,
      );

      // Unmounted blocks UI refresh & current-screen notify, but allows persistence
      mounted = false;
      overlayRefreshed.clear();
      screenNotified.clear();
      visible = {16};
      scheduler.scheduleAutoVisiblePages([16]);
      await scheduler.waitForIdle();
      expect(overlayRefreshed, isEmpty);
      expect(screenNotified, isEmpty);
      expect(
        await OcrStorage.hasExactCachedPage(
          sourceKey: 'src6',
          cid: 'c6',
          eid: 'ep1',
          paramHash: paramA,
          rawIndex: 16,
        ),
        isTrue,
      );
      mounted = true;

      // Part B1: chapter switch invalidates in-flight task (no write, no UI refresh)
      gate = Completer<void>();
      entered = Completer<void>();
      visible = {20};
      scheduler.scheduleAutoVisiblePages([20]);
      await entered.future;
      final p20Task = scheduler.inFlightTask!;
      ctx = OcrSchedulerContext(
        sourceKey: 'src6',
        cid: 'c6',
        eid: 'ep2',
        paramHash: paramA,
      );
      scheduler.invalidateContext();
      expect(scheduler.canPersist(p20Task), isFalse);
      expect(scheduler.canRefreshOverlay(p20Task), isFalse);
      expect(scheduler.canNotifyCurrentScreen(p20Task), isFalse);
      final p20Gate = gate;
      gate = null;
      p20Gate.complete();
      await scheduler.waitForIdle();
      expect(
        await OcrStorage.hasExactCachedPage(
          sourceKey: 'src6',
          cid: 'c6',
          eid: 'ep1',
          paramHash: paramA,
          rawIndex: 20,
        ),
        isFalse,
      );

      // Part B2: paramHash change invalidates in-flight task
      gate = Completer<void>();
      entered = Completer<void>();
      visible = {21};
      scheduler.scheduleAutoVisiblePages([21]);
      await entered.future;
      ctx = OcrSchedulerContext(
        sourceKey: 'src6',
        cid: 'c6',
        eid: 'ep2',
        paramHash: paramB,
      );
      scheduler.invalidateContext();
      final p21Gate = gate;
      gate = null;
      p21Gate.complete();
      await scheduler.waitForIdle();
      expect(
        await OcrStorage.hasExactCachedPage(
          sourceKey: 'src6',
          cid: 'c6',
          eid: 'ep2',
          paramHash: paramA,
          rawIndex: 21,
        ),
        isFalse,
      );

      // Part B3: dispose() invalidates in-flight task
      gate = Completer<void>();
      entered = Completer<void>();
      visible = {22};
      scheduler.scheduleAutoVisiblePages([22]);
      await entered.future;
      final p22Task = scheduler.inFlightTask!;
      scheduler.dispose();
      expect(scheduler.canPersist(p22Task), isFalse);
      expect(scheduler.canRefreshOverlay(p22Task), isFalse);
      expect(scheduler.canNotifyCurrentScreen(p22Task), isFalse);
      gate.complete();
      await scheduler.waitForIdle();
      expect(
        await OcrStorage.hasExactCachedPage(
          sourceKey: 'src6',
          cid: 'c6',
          eid: 'ep2',
          paramHash: paramB,
          rawIndex: 22,
        ),
        isFalse,
      );
      expect(overlayRefreshed, isEmpty);
      expect(screenNotified, isEmpty);
    },
  );

  test(
    'Scenario 7: Deterministic .tmp -> rename clear race (Check B prevents resurrection and cleans .tmp for both clearChapterCache and clearAllCache)',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc7_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        final comicDir = Directory(OcrStorage.comicDirectory('src7', 'c7'));
        if (await comicDir.exists()) {
          await Process.run('chmod', ['0755', comicDir.path]);
        }
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );

      // Case A: clearChapterCache while commit paused between .tmp write and rename
      final tempWrittenA = Completer<void>();
      final proceedRenameA = Completer<void>();
      final targetPath = OcrStorage.chapterFilePath('src7', 'c7', 'ep1', paramHash);
      final tempFile = File('$targetPath.tmp');

      final commitFutureA = OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src7',
        cid: 'c7',
        eid: 'ep1',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src7', 'c7', 'ep1'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src7',
          cid: 'c7',
          eid: 'ep1',
          rawIndex: 0,
          text: 'stale-race-a',
        ),
        debugOnTempWritten: () async {
          expect(await tempFile.exists(), isTrue);
          tempWrittenA.complete();
        },
        debugProceedRename: () => proceedRenameA.future,
      );

      await tempWrittenA.future;
      final clearChapterFuture = OcrStorage.clearChapterCache(
        sourceKey: 'src7',
        cid: 'c7',
        eid: 'ep1',
      );
      proceedRenameA.complete();

      final outcomeA = await commitFutureA;
      await clearChapterFuture;

      expect(outcomeA.document, isNull);
      expect(outcomeA.error, isNotNull);
      final comicDir = Directory(OcrStorage.comicDirectory('src7', 'c7'));
      final remainingA = await comicDir.exists()
          ? await comicDir.list().toList()
          : <FileSystemEntity>[];
      expect(remainingA, isEmpty);

      // Case B: clearAllCache while commit paused between .tmp write and rename
      final tempWrittenB = Completer<void>();
      final proceedRenameB = Completer<void>();
      final commitFutureB = OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src7',
        cid: 'c7',
        eid: 'ep1',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src7', 'c7', 'ep1'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src7',
          cid: 'c7',
          eid: 'ep1',
          rawIndex: 0,
          text: 'stale-race-b',
        ),
        debugOnTempWritten: () async {
          expect(await tempFile.exists(), isTrue);
          tempWrittenB.complete();
        },
        debugProceedRename: () => proceedRenameB.future,
      );

      await tempWrittenB.future;
      final clearAllFuture = OcrStorage.clearAllCache();
      proceedRenameB.complete();

      final outcomeB = await commitFutureB;
      await clearAllFuture;

      expect(outcomeB.document, isNull);
      expect(outcomeB.error, isNotNull);
      expect(await Directory('${tempDir.path}/ocr').exists(), isFalse);

      // Case C: Check B records specific exception diagnostic when .tmp delete fails
      final tempWrittenC = Completer<void>();
      final proceedRenameC = Completer<void>();
      var chmodApplied = false;
      final commitFutureC = OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src7',
        cid: 'c7',
        eid: 'ep1',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src7', 'c7', 'ep1'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src7',
          cid: 'c7',
          eid: 'ep1',
          rawIndex: 0,
          text: 'stale-race-c',
        ),
        debugOnTempWritten: () async {
          final res = await Process.run('chmod', ['0555', comicDir.path]);
          chmodApplied = res.exitCode == 0;
          tempWrittenC.complete();
        },
        debugProceedRename: () => proceedRenameC.future,
      );

      await tempWrittenC.future;
      final clearChapterFutureC = OcrStorage.clearChapterCache(
        sourceKey: 'src7',
        cid: 'c7',
        eid: 'ep1',
      );
      proceedRenameC.complete();

      final outcomeC = await commitFutureC;
      if (chmodApplied) {
        await Process.run('chmod', ['0755', comicDir.path]);
      }
      await clearChapterFutureC;

      expect(outcomeC.document, isNull);
      expect(outcomeC.error, isNotNull);
      if (chmodApplied) {
        expect(outcomeC.error, contains('清理残余临时文件失败'));
      }
    },
  );

  test(
    'Scenario 8: T1~T6 sequence and anti-dirty-read while clear is queued behind in-flight T_old (readExactPageDocument/hasExactCachedPage/selectChapter miss, T_old discarded, T_new lands)',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc8_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      // Seed existing cached page 0
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src8',
        cid: 'c8',
        eid: 'ep8',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src8',
          cid: 'c8',
          eid: 'ep8',
          rawIndex: 0,
          text: 'old-cached-p0',
        ),
      );

      final timeline = <String>[];
      final oldCommitAtRename = Completer<void>();
      final releaseOldCommit = Completer<void>();
      var oldCommitErrorReported = false;

      late OcrTaskScheduler scheduler;
      scheduler = OcrTaskScheduler(
        readContext: () => OcrSchedulerContext(
          sourceKey: 'src8',
          cid: 'c8',
          eid: 'ep8',
          paramHash: paramHash,
        ),
        isAutoRecognizeEnabled: () => true,
        currentVisibleRawIndices: () => const {0, 2},
        decodePage: (task) async => _fakeDecodedPayload(task),
        recognizePage: (task, decoded) async {
          final isOld = task.identity.rawIndex == 1;
          timeline.add(isOld ? 'T_old:recognize' : 'T_new:recognize:${task.identity.rawIndex}');
          return _buildSinglePageOcrDoc(
            sourceKey: 'src8',
            cid: 'c8',
            eid: 'ep8',
            rawIndex: task.identity.rawIndex,
            text: isOld ? 'old-p1' : 'fresh-${task.identity.rawIndex}',
          );
        },
        commitDocument: (task, doc, shouldCommit) async {
          if (task.identity.rawIndex == 1) {
            final outcome = await OcrStorage.commitRecognizedChapterDocument(
              sourceKey: task.identity.sourceKey,
              cid: task.identity.cid,
              eid: task.identity.eid,
              paramHash: task.identity.paramHash,
              expectedGlobalEpoch: task.globalCacheEpoch,
              expectedChapterEpoch: task.chapterEpoch,
              newDocument: doc,
              shouldCommit: shouldCommit,
              debugOnTempWritten: () async {
                timeline.add('T_old:tempWritten');
                oldCommitAtRename.complete();
              },
              debugProceedRename: () => releaseOldCommit.future,
            );
            oldCommitErrorReported = outcome.error != null;
            timeline.add('T_old:commitReturned(${outcome.error != null})');
            return outcome;
          }
          final outcome = await OcrStorage.commitRecognizedChapterDocument(
            sourceKey: task.identity.sourceKey,
            cid: task.identity.cid,
            eid: task.identity.eid,
            paramHash: task.identity.paramHash,
            expectedGlobalEpoch: task.globalCacheEpoch,
            expectedChapterEpoch: task.chapterEpoch,
            newDocument: doc,
            shouldCommit: shouldCommit,
          );
          timeline.add('T_new:commit(${task.identity.rawIndex})');
          return outcome;
        },
      );
      addTearDown(scheduler.dispose);

      // Start T_old (page 1) and hold _storageQueueTail before rename
      scheduler.scheduleManualPages([1], force: true);
      await oldCommitAtRename.future;

      // Queue clearChapterCache while T_old holds the FIFO queue
      final clearFuture = OcrStorage.clearChapterCache(
        sourceKey: 'src8',
        cid: 'c8',
        eid: 'ep8',
      );
      timeline.add('clear:queued');

      // Anti-dirty-read checks while clear is pending in queue (old file still on disk!)
      expect(
        await OcrStorage.readExactPageDocument(
          sourceKey: 'src8',
          cid: 'c8',
          eid: 'ep8',
          paramHash: paramHash,
        ),
        isNull,
      );
      expect(
        await OcrStorage.hasExactCachedPage(
          sourceKey: 'src8',
          cid: 'c8',
          eid: 'ep8',
          paramHash: paramHash,
          rawIndex: 0,
        ),
        isFalse,
      );
      expect(
        await OcrStorage.selectChapter(
          sourceKey: 'src8',
          cid: 'c8',
          eid: 'ep8',
          paramHash: paramHash,
        ),
        isNull,
      );

      // Enqueue T_new while clear is still pending
      scheduler.scheduleManualPages([0, 2]);
      timeline.add('T_new:scheduled');

      // Release T_old
      releaseOldCommit.complete();
      await clearFuture;
      timeline.add('clear:completed');
      await scheduler.waitForIdle();

      expect(oldCommitErrorReported, isTrue);
      final finalDoc = await OcrStorage.readExactPageDocument(
        sourceKey: 'src8',
        cid: 'c8',
        eid: 'ep8',
        paramHash: paramHash,
      );
      expect(finalDoc, isNotNull);
      final finalPages = finalDoc!.chapters.single.pages;
      expect(finalPages.map((p) => p.rawIndex).toList(), [0, 2]);
      expect(finalPages[0].lines.single.text, 'fresh-0');
      expect(finalPages[1].lines.single.text, 'fresh-2');

      expect(
        timeline.indexOf('T_old:commitReturned(true)'),
        lessThan(timeline.indexOf('T_new:commit(0)')),
      );
      expect(
        timeline.indexOf('clear:completed'),
        lessThan(timeline.indexOf('T_new:commit(0)')),
      );
    },
  );

  test(
    'Scenario 9: FIFO queue exception recovery (write failure returns error to caller without deadlocking subsequent clear and commit)',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc9_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      await OcrStorage.ensureDirectory('src9', 'c9');
      final targetPath = OcrStorage.chapterFilePath('src9', 'c9', 'ep9', paramHash);
      final blockingTempDir = Directory('$targetPath.tmp');
      await blockingTempDir.create(recursive: true);

      // 1) writeDocumentAtomic throws FileSystemException to caller
      await expectLater(
        OcrStorage.writeDocumentAtomic(
          sourceKey: 'src9',
          cid: 'c9',
          eid: 'ep9',
          paramHash: paramHash,
          document: _buildSinglePageOcrDoc(
            sourceKey: 'src9',
            cid: 'c9',
            eid: 'ep9',
            rawIndex: 0,
            text: 'fail-write',
          ),
        ),
        throwsA(isA<FileSystemException>()),
      );

      // 2) commitRecognizedChapterDocument returns failure outcome on .tmp write failure
      final failedOutcome = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src9',
        cid: 'c9',
        eid: 'ep9',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src9', 'c9', 'ep9'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src9',
          cid: 'c9',
          eid: 'ep9',
          rawIndex: 0,
          text: 'fail-commit',
        ),
      );
      expect(failedOutcome.document, isNull);
      expect(failedOutcome.error, isNotNull);

      // 3) debugOnTempWritten throwing propagates exception without deadlocking queue
      await blockingTempDir.delete(recursive: true);
      await expectLater(
        OcrStorage.commitRecognizedChapterDocument(
          sourceKey: 'src9',
          cid: 'c9',
          eid: 'ep9',
          paramHash: paramHash,
          expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
          expectedChapterEpoch: OcrStorage.chapterEpochFor('src9', 'c9', 'ep9'),
          newDocument: _buildSinglePageOcrDoc(
            sourceKey: 'src9',
            cid: 'c9',
            eid: 'ep9',
            rawIndex: 0,
            text: 'fail-hook',
          ),
          debugOnTempWritten: () async => throw StateError('simulated hook error'),
        ),
        throwsA(isA<StateError>()),
      );

      // 4) Subsequent clearChapterCache and new commit complete cleanly (queue not deadlocked)
      await OcrStorage.clearChapterCache(
        sourceKey: 'src9',
        cid: 'c9',
        eid: 'ep9',
      );
      final recovered = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src9',
        cid: 'c9',
        eid: 'ep9',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src9', 'c9', 'ep9'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src9',
          cid: 'c9',
          eid: 'ep9',
          rawIndex: 0,
          text: 'recovered-ok',
        ),
      );
      expect(recovered.error, isNull);
      expect(
        recovered.document!.chapters.single.pages.single.lines.single.text,
        'recovered-ok',
      );
    },
  );

  test(
    'Scenario 10: Collision-free OcrChapterKey and 3-Reader cross-tab isolated invalidation broadcast, translation preservation, global clear, and dispose unregister',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_sc10_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final param1 = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final param2 = buildOcrParamHash(
        sourceLanguage: 'en-US',
        recognitionLevel: 'fast',
        usesLanguageCorrection: false,
      );

      // Part A: Collision-free OcrChapterKey with '@' delimiter
      expect(
        ocrChapterKey('a@b', 'c', 'e'),
        isNot(equals(ocrChapterKey('a', 'b@c', 'e'))),
      );
      final epochBeforeKeyTest = OcrStorage.chapterEpochFor('a', 'b@c', 'e');
      await OcrStorage.clearChapterCache(sourceKey: 'a@b', cid: 'c', eid: 'e');
      expect(
        OcrStorage.chapterEpochFor('a', 'b@c', 'e'),
        epochBeforeKeyTest,
      );

      // Part B: Seed disk files for ep_1 (2 paramHashes), ep_2 (1 paramHash), and translation file
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src10',
        cid: 'comicX',
        eid: 'ep_1',
        paramHash: param1,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src10',
          cid: 'comicX',
          eid: 'ep_1',
          rawIndex: 0,
          text: 'ep1-p1',
        ),
      );
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src10',
        cid: 'comicX',
        eid: 'ep_1',
        paramHash: param2,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src10',
          cid: 'comicX',
          eid: 'ep_1',
          rawIndex: 0,
          text: 'ep1-p2',
          sourceLanguage: 'en-US',
        ),
      );
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src10',
        cid: 'comicX',
        eid: 'ep_2',
        paramHash: param1,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src10',
          cid: 'comicX',
          eid: 'ep_2',
          rawIndex: 0,
          text: 'ep2-existing',
        ),
      );
      final translationDoc = const TranslationDocument(
        schemaVersion: 1,
        sourceKey: 'src10',
        cid: 'comicX',
        eid: 'ep_1',
        ocrParamHash: 'param1',
        pages: [
          TranslationPage(
            rawIndex: 0,
            regions: [
              TranslationRegion(
                regionId: 'r0',
                rawIndex: 0,
                sourceLineIndices: [0],
                originalText: 'orig',
                translatedText: '译文保留',
                bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
                quad: [
                  [0.1, 0.1],
                  [0.5, 0.1],
                  [0.5, 0.2],
                  [0.1, 0.2],
                ],
                status: 'translated',
              ),
            ],
          ),
        ],
      );
      await TranslationStorage.writeDocumentAtomic(
        sourceKey: 'src10',
        cid: 'comicX',
        eid: 'ep_1',
        ocrParamHash: param1,
        document: translationDoc,
      );
      final translationFile = File(
        TranslationStorage.chapterFilePath('src10', 'comicX', 'ep_1', param1),
      );
      final translationBytesBefore = await translationFile.readAsBytes();

      // Three active schedulers: R_A(ep_1), R_B(ep_1), R_C(ep_2)
      final aEntered = Completer<void>();
      final aRelease = Completer<void>();
      final bEntered = Completer<void>();
      final bRelease = Completer<void>();
      final cEntered = Completer<void>();
      final cRelease = Completer<void>();

      var aOverlayCount = 0;
      var bOverlayCount = 0;
      var cOverlayCount = 0;
      var cScreenCount = 0;

      final rA = OcrTaskScheduler(
        readContext: () => OcrSchedulerContext(
          sourceKey: 'src10',
          cid: 'comicX',
          eid: 'ep_1',
          paramHash: param1,
        ),
        isAutoRecognizeEnabled: () => true,
        currentVisibleRawIndices: () => const {5},
        decodePage: (task) async => _fakeDecodedPayload(task),
        recognizePage: (task, decoded) async {
          if (!aEntered.isCompleted) aEntered.complete();
          await aRelease.future;
          return _buildSinglePageOcrDoc(
            sourceKey: 'src10',
            cid: 'comicX',
            eid: 'ep_1',
            rawIndex: task.identity.rawIndex,
            text: 'a-${task.identity.rawIndex}',
          );
        },
        onOverlayRefresh: (_, _) => aOverlayCount++,
      );
      final rB = OcrTaskScheduler(
        readContext: () => OcrSchedulerContext(
          sourceKey: 'src10',
          cid: 'comicX',
          eid: 'ep_1',
          paramHash: param1,
        ),
        isAutoRecognizeEnabled: () => true,
        currentVisibleRawIndices: () => const {5},
        decodePage: (task) async => _fakeDecodedPayload(task),
        recognizePage: (task, decoded) async {
          if (!bEntered.isCompleted) bEntered.complete();
          await bRelease.future;
          return _buildSinglePageOcrDoc(
            sourceKey: 'src10',
            cid: 'comicX',
            eid: 'ep_1',
            rawIndex: task.identity.rawIndex,
            text: 'b-${task.identity.rawIndex}',
          );
        },
        onOverlayRefresh: (_, _) => bOverlayCount++,
      );
      final rC = OcrTaskScheduler(
        readContext: () => OcrSchedulerContext(
          sourceKey: 'src10',
          cid: 'comicX',
          eid: 'ep_2',
          paramHash: param1,
        ),
        isAutoRecognizeEnabled: () => true,
        currentVisibleRawIndices: () => const {5, 6},
        decodePage: (task) async => _fakeDecodedPayload(task),
        recognizePage: (task, decoded) async {
          if (!cEntered.isCompleted) cEntered.complete();
          await cRelease.future;
          return _buildSinglePageOcrDoc(
            sourceKey: 'src10',
            cid: 'comicX',
            eid: 'ep_2',
            rawIndex: task.identity.rawIndex,
            text: 'c-${task.identity.rawIndex}',
          );
        },
        onOverlayRefresh: (_, _) => cOverlayCount++,
        onCurrentScreenNotify: (_, _) => cScreenCount++,
      );
      addTearDown(() {
        rA.dispose();
        rB.dispose();
        rC.dispose();
      });

      rA.scheduleManualPages([5, 6], force: true);
      rB.scheduleManualPages([5, 6], force: true);
      rC.scheduleManualPages([5, 6], force: true);

      await Future.wait([aEntered.future, bEntered.future, cEntered.future]);
      final inFlightA = rA.inFlightTask!;
      final inFlightB = rB.inFlightTask!;
      final inFlightC = rC.inFlightTask!;
      final genABefore = rA.generation;
      final genBBefore = rB.generation;
      final genCBefore = rC.generation;

      // Clear ep_1: synchronously broadcasts to R_A and R_B only, leaving R_C untouched
      final clearEp1Future = OcrStorage.clearChapterCache(
        sourceKey: 'src10',
        cid: 'comicX',
        eid: 'ep_1',
      );

      expect(rA.generation, genABefore + 1);
      expect(rB.generation, genBBefore + 1);
      expect(rC.generation, genCBefore);
      expect(rA.pendingCount, 0);
      expect(rB.pendingCount, 0);
      expect(rC.pendingCount, 1);
      expect(rA.canPersist(inFlightA), isFalse);
      expect(rB.canPersist(inFlightB), isFalse);
      expect(rC.canPersist(inFlightC), isTrue);

      aRelease.complete();
      bRelease.complete();
      cRelease.complete();
      final deletedCount = await clearEp1Future;
      await Future.wait([rA.waitForIdle(), rB.waitForIdle(), rC.waitForIdle()]);

      expect(deletedCount, 2);
      expect(aOverlayCount, 0);
      expect(bOverlayCount, 0);
      expect(cOverlayCount, 2);
      expect(cScreenCount, 2);

      // ep_1 files across all paramHashes are deleted
      expect(
        await File(
          OcrStorage.chapterFilePath('src10', 'comicX', 'ep_1', param1),
        ).exists(),
        isFalse,
      );
      expect(
        await File(
          OcrStorage.chapterFilePath('src10', 'comicX', 'ep_1', param2),
        ).exists(),
        isFalse,
      );
      // ep_2 OCR file has existing P0 + newly recognized P5 & P6
      final ep2Doc = await OcrStorage.readExactPageDocument(
        sourceKey: 'src10',
        cid: 'comicX',
        eid: 'ep_2',
        paramHash: param1,
      );
      expect(ep2Doc, isNotNull);
      expect(ep2Doc!.chapters.single.pages.map((p) => p.rawIndex).toList(), [
        0,
        5,
        6,
      ]);
      // Translation file under ocr_translations/ is byte-for-byte untouched
      expect(await translationFile.readAsBytes(), translationBytesBefore);

      // Global clear synchronously invalidates all active schedulers
      final genA2 = rA.generation;
      final genB2 = rB.generation;
      final genC2 = rC.generation;
      final clearAllFuture = OcrStorage.clearAllCache();
      expect(rA.generation, genA2 + 1);
      expect(rB.generation, genB2 + 1);
      expect(rC.generation, genC2 + 1);
      await clearAllFuture;
      expect(await Directory('${tempDir.path}/ocr').exists(), isFalse);
      expect(await translationFile.readAsBytes(), translationBytesBefore);

      // After dispose(), scheduler no longer receives broadcasts
      rA.dispose();
      final genADisposed = rA.generation;
      await OcrStorage.clearChapterCache(
        sourceKey: 'src10',
        cid: 'comicX',
        eid: 'ep_1',
      );
      await OcrStorage.clearAllCache();
      expect(rA.generation, genADisposed);
    },
  );

  OcrDocument buildPagesOcrDoc({
    required String sourceKey,
    required String cid,
    required String eid,
    required List<(int rawIndex, String text)> entries,
  }) {
    return OcrDocument(
      sourceKey: sourceKey,
      cid: cid,
      title: 'comic-$cid',
      sourceLanguage: 'ja-JP',
      ocrEngine: 'AppleVision',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      recognitionLanguages: const ['ja-JP'],
      appVersion: 'test',
      chapters: [
        OcrChapter(
          eid: eid,
          pages: [
            for (final (rawIndex, text) in entries)
              OcrPage(
                rawIndex: rawIndex,
                pageNumber: rawIndex + 1,
                imageKey: 'img-$rawIndex',
                imageWidth: 1000,
                imageHeight: 1400,
                sha256: 'sha-$rawIndex-$text',
                elapsedMs: 12,
                lines: [
                  OcrLine(
                    text: text,
                    confidence: 0.99,
                    bounds: const OcrBounds(
                      left: 0.1,
                      top: 0.1,
                      right: 0.8,
                      bottom: 0.2,
                    ),
                    quad: const [
                      [0.1, 0.1],
                      [0.8, 0.1],
                      [0.8, 0.2],
                      [0.1, 0.2],
                    ],
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  test(
    'Order-preserving merge keeps [5, 2] + [2, 8, 1] strictly as [5, 2, 8, 1] and updates rawIndex 2 in place',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_order_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );

      final existingDoc = buildPagesOcrDoc(
        sourceKey: 'src_ord',
        cid: 'c_ord',
        eid: 'ep_ord',
        entries: const [(5, 'old-5'), (2, 'old-2')],
      );
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_ord',
        cid: 'c_ord',
        eid: 'ep_ord',
        paramHash: paramHash,
        document: existingDoc,
      );

      final newDoc = buildPagesOcrDoc(
        sourceKey: 'src_ord',
        cid: 'c_ord',
        eid: 'ep_ord',
        entries: const [(2, 'new-2'), (8, 'new-8'), (1, 'new-1')],
      );

      final outcome = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_ord',
        cid: 'c_ord',
        eid: 'ep_ord',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_ord',
          'c_ord',
          'ep_ord',
        ),
        newDocument: newDoc,
      );

      expect(outcome.error, isNull);
      final pages = outcome.document!.chapters.single.pages;
      expect(pages.map((p) => p.rawIndex).toList(), [5, 2, 8, 1]);
      expect(pages.map((p) => p.lines.single.text).toList(), [
        'old-5',
        'new-2',
        'new-8',
        'new-1',
      ]);

      final reloaded = await OcrStorage.readExactPageDocument(
        sourceKey: 'src_ord',
        cid: 'c_ord',
        eid: 'ep_ord',
        paramHash: paramHash,
      );
      expect(
        reloaded!.chapters.single.pages.map((p) => p.rawIndex).toList(),
        [5, 2, 8, 1],
      );
      expect(reloaded.chapters.single.pages[1].lines.single.text, 'new-2');
    },
  );

  test(
    '.bak cleanup lifecycle: clearChapterCache removes .json/.tmp/.bak for target chapter only and clearAllCache removes .bak under ocr/',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_bak_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );

      final ep1Target = File(
        OcrStorage.chapterFilePath('src_bak', 'c_bak', 'ep1', paramHash),
      );
      final ep1Tmp = File('${ep1Target.path}.tmp');
      final ep1LegacyBak = File('${ep1Target.path}.bak');
      final ep1UniqueBak = File('${ep1Target.path}.1700000000000_1.bak');
      final ep2Target = File(
        OcrStorage.chapterFilePath('src_bak', 'c_bak', 'ep2', paramHash),
      );
      final ep2LegacyBak = File('${ep2Target.path}.bak');
      final ep2UniqueBak = File('${ep2Target.path}.1700000000000_2.bak');

      await OcrStorage.ensureDirectory('src_bak', 'c_bak');
      await ep1Target.writeAsString('{}');
      await ep1Tmp.writeAsString('{}');
      await ep1LegacyBak.writeAsString('{}');
      await ep1UniqueBak.writeAsString('{}');
      await ep2Target.writeAsString('{}');
      await ep2LegacyBak.writeAsString('{}');
      await ep2UniqueBak.writeAsString('{}');

      final deleted = await OcrStorage.clearChapterCache(
        sourceKey: 'src_bak',
        cid: 'c_bak',
        eid: 'ep1',
      );
      expect(deleted, 4);
      expect(await ep1Target.exists(), isFalse);
      expect(await ep1Tmp.exists(), isFalse);
      expect(await ep1LegacyBak.exists(), isFalse);
      expect(await ep1UniqueBak.exists(), isFalse);
      expect(await ep2Target.exists(), isTrue);
      expect(await ep2LegacyBak.exists(), isTrue);
      expect(await ep2UniqueBak.exists(), isTrue);

      await OcrStorage.clearAllCache();
      expect(await Directory('${tempDir.path}/ocr').exists(), isFalse);
    },
  );

  test(
    'Check B .tmp cleanup failure deterministic 7-step sequence via debugDeleteFile preserves target and includes temp.path + exception',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_tmp_df_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final originalDoc = _buildSinglePageOcrDoc(
        sourceKey: 'src_tmp',
        cid: 'c_tmp',
        eid: 'ep_tmp',
        rawIndex: 0,
        text: 'original-target',
      );
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_tmp',
        cid: 'c_tmp',
        eid: 'ep_tmp',
        paramHash: paramHash,
        document: originalDoc,
      );

      final targetPath = OcrStorage.chapterFilePath(
        'src_tmp',
        'c_tmp',
        'ep_tmp',
        paramHash,
      );
      final expectedTempPath = '$targetPath.tmp';

      final step1TempWritten = Completer<void>();
      final step3ReleaseProceed = Completer<void>();
      var stillValid = true;
      var debugDeleteCalledOnTmp = false;

      final commitFuture = OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_tmp',
        cid: 'c_tmp',
        eid: 'ep_tmp',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_tmp',
          'c_tmp',
          'ep_tmp',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_tmp',
          cid: 'c_tmp',
          eid: 'ep_tmp',
          rawIndex: 1,
          text: 'stale-new',
        ),
        shouldCommit: () => stillValid,
        debugOnTempWritten: () async {
          expect(await File(expectedTempPath).exists(), isTrue);
          step1TempWritten.complete();
        },
        debugProceedRename: () => step3ReleaseProceed.future,
        debugDeleteFile: (file) async {
          if (file.path == expectedTempPath) {
            debugDeleteCalledOnTmp = true;
            throw FileSystemException(
              'injected tmp delete failure',
              file.path,
            );
          }
          await file.delete();
        },
      );

      // Step 1: confirm .tmp written
      await step1TempWritten.future;
      // Step 2: invalidate while blocked in debugProceedRename
      stillValid = false;
      // Step 3: release debugProceedRename -> Check B failure -> Step 4 & 5
      step3ReleaseProceed.complete();

      final outcome = await commitFuture;
      // Step 6: error contains temp.path and cleanup failure reason
      expect(debugDeleteCalledOnTmp, isTrue);
      expect(outcome.document, isNull);
      expect(outcome.error, isNotNull);
      expect(outcome.error, contains(expectedTempPath));
      expect(outcome.error, contains('injected tmp delete failure'));

      // Step 7: original target document is preserved intact
      final reloaded = await OcrStorage.readExactPageDocument(
        sourceKey: 'src_tmp',
        cid: 'c_tmp',
        eid: 'ep_tmp',
        paramHash: paramHash,
      );
      expect(reloaded, isNotNull);
      expect(reloaded!.chapters.single.pages.map((p) => p.rawIndex), [0]);
      expect(
        reloaded.chapters.single.pages.single.lines.single.text,
        'original-target',
      );
    },
  );

  test(
    'Fallback rename/delete fault injection (cases 1-4): backup+retry success, backup delete failure warning+clear, second rename failure restore, and invalidation before second rename',
    () async {
      OcrStorage.debugLastBackupCleanupWarning = null;
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_fb14_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        OcrStorage.debugLastBackupCleanupWarning = null;
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );

      // Case 1: first rename fails -> target moved to .bak -> second rename succeeds -> no .bak/.tmp left
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_fb',
        cid: 'c1',
        eid: 'ep1',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb',
          cid: 'c1',
          eid: 'ep1',
          rawIndex: 0,
          text: 'v1',
        ),
      );
      final target1 = File(
        OcrStorage.chapterFilePath('src_fb', 'c1', 'ep1', paramHash),
      );
      final temp1 = File('${target1.path}.tmp');
      String? bak1Path;
      var renameAttempt1 = 0;
      final outcome1 = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb',
        cid: 'c1',
        eid: 'ep1',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src_fb', 'c1', 'ep1'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb',
          cid: 'c1',
          eid: 'ep1',
          rawIndex: 1,
          text: 'v2',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp1.path && newPath == target1.path) {
            renameAttempt1++;
            if (renameAttempt1 == 1) {
              throw FileSystemException('first rename blocked', target1.path);
            }
          }
          if (source.path == target1.path && newPath.endsWith('.bak')) {
            bak1Path = newPath;
          }
          await source.rename(newPath);
        },
      );
      expect(outcome1.error, isNull);
      expect(
        outcome1.document!.chapters.single.pages.map((p) => p.rawIndex),
        [0, 1],
      );
      expect(bak1Path, isNotNull);
      expect(await target1.exists(), isTrue);
      expect(await temp1.exists(), isFalse);
      expect(await File(bak1Path!).exists(), isFalse);

      // Case 2: second rename succeeds, debugDeleteFile throws on .bak -> still success, warning recorded, clearChapterCache cleans .bak
      OcrStorage.debugLastBackupCleanupWarning = null;
      var renameAttempt2 = 0;
      String? bak2Path;
      final outcome2 = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb',
        cid: 'c1',
        eid: 'ep1',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src_fb', 'c1', 'ep1'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb',
          cid: 'c1',
          eid: 'ep1',
          rawIndex: 2,
          text: 'v3',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp1.path && newPath == target1.path) {
            renameAttempt2++;
            if (renameAttempt2 == 1) {
              throw FileSystemException('first rename blocked', target1.path);
            }
          }
          if (source.path == target1.path && newPath.endsWith('.bak')) {
            bak2Path = newPath;
          }
          await source.rename(newPath);
        },
        debugDeleteFile: (file) async {
          if (file.path == bak2Path) {
            throw FileSystemException('bak delete failed', file.path);
          }
          await file.delete();
        },
      );
      expect(outcome2.error, isNull);
      expect(outcome2.document, isNotNull);
      expect(bak2Path, isNotNull);
      expect(await File(bak2Path!).exists(), isTrue);
      expect(OcrStorage.debugLastBackupCleanupWarning, isNotNull);
      expect(OcrStorage.debugLastBackupCleanupWarning, contains(bak2Path!));
      expect(
        OcrStorage.debugLastBackupCleanupWarning,
        contains('bak delete failed'),
      );
      final reloaded2 = await OcrStorage.readExactPageDocument(
        sourceKey: 'src_fb',
        cid: 'c1',
        eid: 'ep1',
        paramHash: paramHash,
      );
      expect(
        reloaded2!.chapters.single.pages.map((p) => p.rawIndex),
        [0, 1, 2],
      );
      // clearChapterCache is NOT affected by commit's debugDeleteFile and cleans .bak
      final clearedCount = await OcrStorage.clearChapterCache(
        sourceKey: 'src_fb',
        cid: 'c1',
        eid: 'ep1',
      );
      expect(clearedCount, 2);
      expect(await File(bak2Path!).exists(), isFalse);
      expect(await target1.exists(), isFalse);

      // Case 3: first rename fails -> backup created -> second rename fails -> .bak restored, no .tmp left
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_fb',
        cid: 'c3',
        eid: 'ep3',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb',
          cid: 'c3',
          eid: 'ep3',
          rawIndex: 0,
          text: 'case3-original',
        ),
      );
      final target3 = File(
        OcrStorage.chapterFilePath('src_fb', 'c3', 'ep3', paramHash),
      );
      final temp3 = File('${target3.path}.tmp');
      String? bak3Path;
      final outcome3 = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb',
        cid: 'c3',
        eid: 'ep3',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src_fb', 'c3', 'ep3'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb',
          cid: 'c3',
          eid: 'ep3',
          rawIndex: 1,
          text: 'case3-new',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp3.path && newPath == target3.path) {
            throw FileSystemException('temp rename blocked', target3.path);
          }
          if (source.path == target3.path && newPath.endsWith('.bak')) {
            bak3Path = newPath;
          }
          await source.rename(newPath);
        },
      );
      expect(outcome3.document, isNull);
      expect(outcome3.error, isNotNull);
      expect(bak3Path, isNotNull);
      expect(await target3.exists(), isTrue);
      expect(await File(bak3Path!).exists(), isFalse);
      expect(await temp3.exists(), isFalse);
      final reloaded3 = await OcrStorage.readExactPageDocument(
        sourceKey: 'src_fb',
        cid: 'c3',
        eid: 'ep3',
        paramHash: paramHash,
      );
      expect(
        reloaded3!.chapters.single.pages.map((p) => p.rawIndex),
        [0],
      );
      expect(
        reloaded3.chapters.single.pages.single.lines.single.text,
        'case3-original',
      );

      // Case 4a: invalidation via shouldCommit before second rename intercepts rename & restores .bak
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_fb',
        cid: 'c4',
        eid: 'ep4',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb',
          cid: 'c4',
          eid: 'ep4',
          rawIndex: 0,
          text: 'case4-original',
        ),
      );
      final target4 = File(
        OcrStorage.chapterFilePath('src_fb', 'c4', 'ep4', paramHash),
      );
      final temp4 = File('${target4.path}.tmp');
      String? bak4aPath;
      var valid4 = true;
      var tempRenameCalls4 = 0;
      final outcome4a = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb',
        cid: 'c4',
        eid: 'ep4',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src_fb', 'c4', 'ep4'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb',
          cid: 'c4',
          eid: 'ep4',
          rawIndex: 1,
          text: 'case4-stale',
        ),
        shouldCommit: () => valid4,
        debugRenameFile: (source, newPath) async {
          if (source.path == temp4.path && newPath == target4.path) {
            tempRenameCalls4++;
            throw FileSystemException('first rename blocked', target4.path);
          }
          await source.rename(newPath);
          if (source.path == target4.path && newPath.endsWith('.bak')) {
            bak4aPath = newPath;
            valid4 = false;
          }
        },
      );
      expect(tempRenameCalls4, 1); // second rename intercepted
      expect(outcome4a.document, isNull);
      expect(outcome4a.error, isNotNull);
      expect(bak4aPath, isNotNull);
      expect(await target4.exists(), isTrue);
      expect(await File(bak4aPath!).exists(), isFalse);
      expect(await temp4.exists(), isFalse);
      final reloaded4a = await OcrStorage.readExactPageDocument(
        sourceKey: 'src_fb',
        cid: 'c4',
        eid: 'ep4',
        paramHash: paramHash,
      );
      expect(
        reloaded4a!.chapters.single.pages.single.lines.single.text,
        'case4-original',
      );

      // Case 4b: clearChapterCache triggered right before second rename intercepts rename & queued clear deletes restored file
      final backupDone4b = Completer<void>();
      final proceedAfterBackup4b = Completer<void>();
      var tempRenameCalls4b = 0;
      String? bak4bPath;
      final commit4bFuture = OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb',
        cid: 'c4',
        eid: 'ep4',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor('src_fb', 'c4', 'ep4'),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb',
          cid: 'c4',
          eid: 'ep4',
          rawIndex: 2,
          text: 'case4b-stale',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp4.path && newPath == target4.path) {
            tempRenameCalls4b++;
            throw FileSystemException('first rename blocked', target4.path);
          }
          await source.rename(newPath);
          if (source.path == target4.path && newPath.endsWith('.bak')) {
            bak4bPath = newPath;
            backupDone4b.complete();
            await proceedAfterBackup4b.future;
          }
        },
      );
      await backupDone4b.future;
      final clear4bFuture = OcrStorage.clearChapterCache(
        sourceKey: 'src_fb',
        cid: 'c4',
        eid: 'ep4',
      );
      proceedAfterBackup4b.complete();
      final outcome4b = await commit4bFuture;
      await clear4bFuture;

      expect(tempRenameCalls4b, 1);
      expect(outcome4b.document, isNull);
      expect(outcome4b.error, isNotNull);
      expect(bak4bPath, isNotNull);
      expect(await target4.exists(), isFalse);
      expect(await File(bak4bPath!).exists(), isFalse);
      expect(await temp4.exists(), isFalse);
    },
  );

  test(
    'Fallback rename/delete fault injection (cases 5-6): backup move exception disk checks and recovery safety gates + restore failure re-check',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_fb56_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );

      // Case 5a: backup move throws AFTER moving target -> backup (!targetExists && backupExists) => auto recovers target
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_fb56',
        cid: 'c5a',
        eid: 'ep5a',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c5a',
          eid: 'ep5a',
          rawIndex: 0,
          text: 'orig-5a',
        ),
      );
      final target5a = File(
        OcrStorage.chapterFilePath('src_fb56', 'c5a', 'ep5a', paramHash),
      );
      final temp5a = File('${target5a.path}.tmp');
      String? bak5aPath;
      final outcome5a = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb56',
        cid: 'c5a',
        eid: 'ep5a',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_fb56',
          'c5a',
          'ep5a',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c5a',
          eid: 'ep5a',
          rawIndex: 1,
          text: 'new-5a',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp5a.path && newPath == target5a.path) {
            throw FileSystemException('first rename blocked', target5a.path);
          }
          if (source.path == target5a.path && newPath.endsWith('.bak')) {
            bak5aPath = newPath;
            await source.rename(newPath);
            throw FileSystemException('backup move threw after move', newPath);
          }
          await source.rename(newPath);
        },
      );
      expect(outcome5a.document, isNull);
      expect(outcome5a.error, isNotNull);
      expect(bak5aPath, isNotNull);
      expect(await target5a.exists(), isTrue);
      expect(await File(bak5aPath!).exists(), isFalse);
      expect(await temp5a.exists(), isFalse);
      final reloaded5a = await OcrStorage.readExactPageDocument(
        sourceKey: 'src_fb56',
        cid: 'c5a',
        eid: 'ep5a',
        paramHash: paramHash,
      );
      expect(
        reloaded5a!.chapters.single.pages.single.lines.single.text,
        'orig-5a',
      );

      // Case 5b: backup move throws with targetExists && backupExists => preserves both and reports both paths
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_fb56',
        cid: 'c5b',
        eid: 'ep5b',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c5b',
          eid: 'ep5b',
          rawIndex: 0,
          text: 'orig-5b',
        ),
      );
      final target5b = File(
        OcrStorage.chapterFilePath('src_fb56', 'c5b', 'ep5b', paramHash),
      );
      final temp5b = File('${target5b.path}.tmp');
      String? bak5bPath;
      final outcome5b = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb56',
        cid: 'c5b',
        eid: 'ep5b',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_fb56',
          'c5b',
          'ep5b',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c5b',
          eid: 'ep5b',
          rawIndex: 1,
          text: 'new-5b',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp5b.path && newPath == target5b.path) {
            throw FileSystemException('first rename blocked', target5b.path);
          }
          if (source.path == target5b.path && newPath.endsWith('.bak')) {
            bak5bPath = newPath;
            await target5b.copy(newPath);
            throw FileSystemException('backup move left both files', newPath);
          }
          await source.rename(newPath);
        },
      );
      expect(outcome5b.document, isNull);
      expect(bak5bPath, isNotNull);
      expect(outcome5b.error, contains(target5b.path));
      expect(outcome5b.error, contains(bak5bPath!));
      expect(await target5b.exists(), isTrue);
      expect(await File(bak5bPath!).exists(), isTrue);
      expect(await temp5b.exists(), isFalse);

      // Case 5c: backup move throws with !targetExists && !backupExists => reports both paths unavailable
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_fb56',
        cid: 'c5c',
        eid: 'ep5c',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c5c',
          eid: 'ep5c',
          rawIndex: 0,
          text: 'orig-5c',
        ),
      );
      final target5c = File(
        OcrStorage.chapterFilePath('src_fb56', 'c5c', 'ep5c', paramHash),
      );
      final temp5c = File('${target5c.path}.tmp');
      String? bak5cPath;
      final outcome5c = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb56',
        cid: 'c5c',
        eid: 'ep5c',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_fb56',
          'c5c',
          'ep5c',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c5c',
          eid: 'ep5c',
          rawIndex: 1,
          text: 'new-5c',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp5c.path && newPath == target5c.path) {
            throw FileSystemException('first rename blocked', target5c.path);
          }
          if (source.path == target5c.path && newPath.endsWith('.bak')) {
            bak5cPath = newPath;
            await target5c.delete();
            throw FileSystemException('both gone', newPath);
          }
          await source.rename(newPath);
        },
      );
      expect(outcome5c.document, isNull);
      expect(bak5cPath, isNotNull);
      expect(outcome5c.error, contains(target5c.path));
      expect(outcome5c.error, contains(bak5cPath!));
      expect(outcome5c.error, contains('均不可用'));

      // Case 5d: backup move throws with targetExists && !backupExists => original file intact at target
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_fb56',
        cid: 'c5d',
        eid: 'ep5d',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c5d',
          eid: 'ep5d',
          rawIndex: 0,
          text: 'orig-5d',
        ),
      );
      final target5d = File(
        OcrStorage.chapterFilePath('src_fb56', 'c5d', 'ep5d', paramHash),
      );
      final temp5d = File('${target5d.path}.tmp');
      String? bak5dPath;
      final outcome5d = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb56',
        cid: 'c5d',
        eid: 'ep5d',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_fb56',
          'c5d',
          'ep5d',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c5d',
          eid: 'ep5d',
          rawIndex: 1,
          text: 'new-5d',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp5d.path && newPath == target5d.path) {
            throw FileSystemException('first rename blocked', target5d.path);
          }
          if (source.path == target5d.path && newPath.endsWith('.bak')) {
            bak5dPath = newPath;
            throw FileSystemException('backup move denied', newPath);
          }
          await source.rename(newPath);
        },
      );
      expect(outcome5d.document, isNull);
      expect(bak5dPath, isNotNull);
      expect(outcome5d.error, contains(target5d.path));
      expect(outcome5d.error, contains(bak5dPath!));
      expect(outcome5d.error, contains('backup move denied'));
      expect(await target5d.exists(), isTrue);
      expect(await File(bak5dPath!).exists(), isFalse);
      expect(await temp5d.exists(), isFalse);

      // Case 6a: recoverBackupSafely when targetExists && backupExists => never invokes restore rename, never deletes/overwrites either
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_fb56',
        cid: 'c6a',
        eid: 'ep6a',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c6a',
          eid: 'ep6a',
          rawIndex: 0,
          text: 'target-6a',
        ),
      );
      final target6a = File(
        OcrStorage.chapterFilePath('src_fb56', 'c6a', 'ep6a', paramHash),
      );
      final temp6a = File('${target6a.path}.tmp');
      String? bak6aPath;
      var restoreCalled6a = false;
      final outcome6a = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb56',
        cid: 'c6a',
        eid: 'ep6a',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_fb56',
          'c6a',
          'ep6a',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c6a',
          eid: 'ep6a',
          rawIndex: 1,
          text: 'new-6a',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp6a.path && newPath == target6a.path) {
            throw FileSystemException('temp rename blocked', newPath);
          }
          if (source.path == target6a.path && newPath.endsWith('.bak')) {
            bak6aPath = newPath;
            await target6a.copy(newPath);
            // target6a remains on disk alongside bak6a; second rename will fail and invoke recoverBackupSafely
            return;
          }
          if (newPath == target6a.path && source.path.endsWith('.bak')) {
            restoreCalled6a = true;
          }
          await source.rename(newPath);
        },
      );
      expect(restoreCalled6a, isFalse);
      expect(bak6aPath, isNotNull);
      expect(outcome6a.document, isNull);
      expect(outcome6a.error, contains('双份并存'));
      expect(outcome6a.error, contains(target6a.path));
      expect(outcome6a.error, contains(bak6aPath!));
      expect(await target6a.exists(), isTrue);
      expect(await File(bak6aPath!).exists(), isTrue);
      expect(await temp6a.exists(), isFalse);

      // Case 6b: recoverBackupSafely when backup -> target rename itself throws => re-checks disk, preserves .bak, includes full diagnostic
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_fb56',
        cid: 'c6b',
        eid: 'ep6b',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c6b',
          eid: 'ep6b',
          rawIndex: 0,
          text: 'orig-6b',
        ),
      );
      final target6b = File(
        OcrStorage.chapterFilePath('src_fb56', 'c6b', 'ep6b', paramHash),
      );
      final temp6b = File('${target6b.path}.tmp');
      String? bak6bPath;
      final outcome6b = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_fb56',
        cid: 'c6b',
        eid: 'ep6b',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_fb56',
          'c6b',
          'ep6b',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_fb56',
          cid: 'c6b',
          eid: 'ep6b',
          rawIndex: 1,
          text: 'new-6b',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == temp6b.path && newPath == target6b.path) {
            throw FileSystemException('temp rename failed', newPath);
          }
          if (source.path == target6b.path && newPath.endsWith('.bak')) {
            bak6bPath = newPath;
          }
          if (source.path == bak6bPath && newPath == target6b.path) {
            throw FileSystemException('restore rename failed', newPath);
          }
          await source.rename(newPath);
        },
      );
      expect(outcome6b.document, isNull);
      expect(bak6bPath, isNotNull);
      expect(outcome6b.error, contains(target6b.path));
      expect(outcome6b.error, contains(bak6bPath!));
      expect(outcome6b.error, contains('restore rename failed'));
      expect(outcome6b.error, contains('exists=false'));
      expect(outcome6b.error, contains('exists=true'));
      expect(await File(bak6bPath!).exists(), isTrue);
      expect(await temp6b.exists(), isFalse);
    },
  );

  test(
    'Sequential commits with leftover unique .bak preserve historical backup, allow second commit to succeed, clean all backups on clearChapterCache, and preserve backup on restore failure',
    () async {
      OcrStorage.debugLastBackupCleanupWarning = null;
      final tempDir = await Directory.systemTemp.createTemp('venera_s2_seq_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        OcrStorage.debugLastBackupCleanupWarning = null;
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final paramHash = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );

      // Seed target chapter (v1) and unrelated chapter ep_other in the same comic
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_seq',
        cid: 'comic_seq',
        eid: 'ep_seq',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_seq',
          cid: 'comic_seq',
          eid: 'ep_seq',
          rawIndex: 0,
          text: 'v1-initial',
        ),
      );
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_seq',
        cid: 'comic_seq',
        eid: 'ep_other',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_seq',
          cid: 'comic_seq',
          eid: 'ep_other',
          rawIndex: 0,
          text: 'other-chapter-preserved',
        ),
      );

      final target = File(
        OcrStorage.chapterFilePath('src_seq', 'comic_seq', 'ep_seq', paramHash),
      );
      final temp = File('${target.path}.tmp');
      final otherTarget = File(
        OcrStorage.chapterFilePath(
          'src_seq',
          'comic_seq',
          'ep_other',
          paramHash,
        ),
      );
      final initialBytes = await target.readAsBytes();

      // 1) First commit: first rename fails -> unique backup1 created -> second rename succeeds -> deleteFile(backup1) throws
      final firstRenames = <(String, String)>[];
      String? backup1Path;
      var firstCommitTempAttempts = 0;
      final firstOutcome = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_seq',
        cid: 'comic_seq',
        eid: 'ep_seq',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_seq',
          'comic_seq',
          'ep_seq',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_seq',
          cid: 'comic_seq',
          eid: 'ep_seq',
          rawIndex: 1,
          text: 'v2-commit1',
        ),
        debugRenameFile: (source, newPath) async {
          firstRenames.add((source.path, newPath));
          if (source.path == temp.path && newPath == target.path) {
            firstCommitTempAttempts++;
            if (firstCommitTempAttempts == 1) {
              throw FileSystemException('commit1 first rename blocked', newPath);
            }
          }
          if (source.path == target.path && newPath.endsWith('.bak')) {
            backup1Path = newPath;
          }
          await source.rename(newPath);
        },
        debugDeleteFile: (file) async {
          if (file.path == backup1Path) {
            throw FileSystemException('commit1 bak delete failed', file.path);
          }
          await file.delete();
        },
      );

      expect(firstOutcome.error, isNull);
      expect(firstOutcome.document, isNotNull);
      expect(backup1Path, isNotNull);
      expect(firstRenames, [
        (temp.path, target.path),
        (target.path, backup1Path!),
        (temp.path, target.path),
      ]);
      expect(OcrStorage.debugLastBackupCleanupWarning, contains(backup1Path!));
      expect(
        OcrStorage.debugLastBackupCleanupWarning,
        contains('commit1 bak delete failed'),
      );
      final backup1File = File(backup1Path!);
      expect(await backup1File.exists(), isTrue);
      expect(await backup1File.readAsBytes(), initialBytes);
      expect(await temp.exists(), isFalse);

      // 2) Second commit on the SAME (sourceKey, cid, eid, paramHash):
      //    first rename fails -> allocates distinct unique backup2 -> second rename succeeds -> backup2 deleted, backup1 untouched
      OcrStorage.debugLastBackupCleanupWarning = null;
      final secondRenames = <(String, String)>[];
      String? backup2Path;
      var secondCommitTempAttempts = 0;
      final secondOutcome = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_seq',
        cid: 'comic_seq',
        eid: 'ep_seq',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_seq',
          'comic_seq',
          'ep_seq',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_seq',
          cid: 'comic_seq',
          eid: 'ep_seq',
          rawIndex: 2,
          text: 'v3-commit2',
        ),
        debugRenameFile: (source, newPath) async {
          secondRenames.add((source.path, newPath));
          if (source.path == temp.path && newPath == target.path) {
            secondCommitTempAttempts++;
            if (secondCommitTempAttempts == 1) {
              throw FileSystemException('commit2 first rename blocked', newPath);
            }
          }
          if (source.path == target.path && newPath.endsWith('.bak')) {
            backup2Path = newPath;
          }
          await source.rename(newPath);
        },
      );

      expect(secondOutcome.error, isNull);
      expect(secondOutcome.document, isNotNull);
      expect(backup2Path, isNotNull);
      expect(backup2Path, isNot(equals(backup1Path)));
      expect(secondRenames, [
        (temp.path, target.path),
        (target.path, backup2Path!),
        (temp.path, target.path),
      ]);
      expect(OcrStorage.debugLastBackupCleanupWarning, isNull);

      final reloadedAfterSecond = await OcrStorage.readExactPageDocument(
        sourceKey: 'src_seq',
        cid: 'comic_seq',
        eid: 'ep_seq',
        paramHash: paramHash,
      );
      expect(reloadedAfterSecond, isNotNull);
      expect(
        reloadedAfterSecond!.chapters.single.pages.map((p) => p.rawIndex),
        [0, 1, 2],
      );
      expect(
        reloadedAfterSecond.chapters.single.pages[2].lines.single.text,
        'v3-commit2',
      );
      expect(await File(backup2Path!).exists(), isFalse);
      expect(await temp.exists(), isFalse);
      // Historical leftover backup1 from commit 1 is still intact byte-for-byte
      expect(await backup1File.exists(), isTrue);
      expect(await backup1File.readAsBytes(), initialBytes);

      // 3) clearChapterCache deletes target.json + leftover backup1 while preserving ep_other
      final deletedCount = await OcrStorage.clearChapterCache(
        sourceKey: 'src_seq',
        cid: 'comic_seq',
        eid: 'ep_seq',
      );
      expect(deletedCount, 2);
      expect(await target.exists(), isFalse);
      expect(await backup1File.exists(), isFalse);
      expect(await otherTarget.exists(), isTrue);

      // 4) Restore failure preserves unique backup on disk and reports both paths + restoreError without overwriting target
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'src_seq',
        cid: 'comic_seq',
        eid: 'ep_restore_fail',
        paramHash: paramHash,
        document: _buildSinglePageOcrDoc(
          sourceKey: 'src_seq',
          cid: 'comic_seq',
          eid: 'ep_restore_fail',
          rawIndex: 0,
          text: 'orig-restore-fail',
        ),
      );
      final targetRf = File(
        OcrStorage.chapterFilePath(
          'src_seq',
          'comic_seq',
          'ep_restore_fail',
          paramHash,
        ),
      );
      final tempRf = File('${targetRf.path}.tmp');
      final origRfBytes = await targetRf.readAsBytes();
      String? backupRfPath;

      final restoreFailOutcome = await OcrStorage.commitRecognizedChapterDocument(
        sourceKey: 'src_seq',
        cid: 'comic_seq',
        eid: 'ep_restore_fail',
        paramHash: paramHash,
        expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
        expectedChapterEpoch: OcrStorage.chapterEpochFor(
          'src_seq',
          'comic_seq',
          'ep_restore_fail',
        ),
        newDocument: _buildSinglePageOcrDoc(
          sourceKey: 'src_seq',
          cid: 'comic_seq',
          eid: 'ep_restore_fail',
          rawIndex: 1,
          text: 'new-restore-fail',
        ),
        debugRenameFile: (source, newPath) async {
          if (source.path == tempRf.path && newPath == targetRf.path) {
            throw FileSystemException('rf temp rename failed', newPath);
          }
          if (source.path == targetRf.path && newPath.endsWith('.bak')) {
            backupRfPath = newPath;
          }
          if (source.path == backupRfPath && newPath == targetRf.path) {
            throw FileSystemException('rf backup restore denied', newPath);
          }
          await source.rename(newPath);
        },
      );

      expect(restoreFailOutcome.document, isNull);
      expect(backupRfPath, isNotNull);
      expect(restoreFailOutcome.error, contains(targetRf.path));
      expect(restoreFailOutcome.error, contains(backupRfPath!));
      expect(restoreFailOutcome.error, contains('rf backup restore denied'));
      expect(restoreFailOutcome.error, contains('exists=false'));
      expect(restoreFailOutcome.error, contains('exists=true'));
      expect(await targetRf.exists(), isFalse);
      expect(await File(backupRfPath!).exists(), isTrue);
      expect(await File(backupRfPath!).readAsBytes(), origRfBytes);
      expect(await tempRf.exists(), isFalse);
    },
  );
}
