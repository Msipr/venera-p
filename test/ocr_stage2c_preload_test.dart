import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/ocr/ocr_engine.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/ocr_scheduler.dart';
import 'package:venera/foundation/ocr/ocr_storage.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/network/images.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/io.dart' as app_io;
import 'package:venera/utils/translations.dart';

final Uint8List _kTinyPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, //
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, //
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, //
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, //
  0x42, 0x60, 0x82,
]);

class _ControllableImageHttpAdapter implements HttpClientAdapter {
  _ControllableImageHttpAdapter({this.onFetch});

  final Future<ResponseBody> Function(
    RequestOptions options,
    Future<void>? cancelFuture,
  )?
  onFetch;

  final Map<String, int> requestCounts = <String, int>{};

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri.toString();
    requestCounts[uri] = (requestCounts[uri] ?? 0) + 1;
    if (onFetch != null) {
      return onFetch!(options, cancelFuture);
    }
    return ResponseBody(
      Stream<Uint8List>.value(_kTinyPng),
      200,
      headers: const {
        Headers.contentTypeHeader: <String>['image/png'],
      },
    );
  }
}

class _FakeOcrEngine implements OcrEngine {
  _FakeOcrEngine({this.onRecognize});

  int recognizeCount = 0;
  final Future<OcrPageResult> Function(Uint8List bytes, OcrOptions options)?
  onRecognize;

  @override
  Future<OcrPageResult> recognize(Uint8List bytes, OcrOptions options) async {
    recognizeCount++;
    if (onRecognize != null) {
      return onRecognize!(bytes, options);
    }
    return const OcrPageResult(
      imageWidth: 100,
      imageHeight: 140,
      elapsedMs: 11,
      lines: <OcrLine>[
        OcrLine(
          text: 'STAGE2C_LINE',
          confidence: 0.99,
          bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.8, bottom: 0.2),
          quad: <List<double>>[
            <double>[0.1, 0.1],
            <double>[0.8, 0.1],
            <double>[0.8, 0.2],
            <double>[0.1, 0.2],
          ],
        ),
      ],
      ocrRevision: '3',
    );
  }
}

OcrDocument _buildSinglePageDoc({
  required String sourceKey,
  required String cid,
  required String eid,
  required int rawIndex,
  required String text,
}) {
  return OcrDocument(
    sourceKey: sourceKey,
    cid: cid,
    title: 'comic-$cid',
    sourceLanguage: 'en-US',
    ocrEngine: 'AppleVision',
    ocrRevision: '3',
    recognitionLevel: 'accurate',
    usesLanguageCorrection: true,
    recognitionLanguages: const <String>['en-US'],
    appVersion: 'test',
    chapters: <OcrChapter>[
      OcrChapter(
        eid: eid,
        pages: <OcrPage>[
          OcrPage(
            rawIndex: rawIndex,
            pageNumber: rawIndex + 1,
            imageKey: 'img_$rawIndex',
            imageWidth: 100,
            imageHeight: 140,
            sha256: 'sha_$rawIndex',
            elapsedMs: 10,
            lines: <OcrLine>[
              OcrLine(
                text: text,
                confidence: 0.99,
                bounds: const OcrBounds(
                  left: 0.1,
                  top: 0.1,
                  right: 0.8,
                  bottom: 0.2,
                ),
                quad: const <List<double>>[
                  <double>[0.1, 0.1],
                  <double>[0.8, 0.1],
                  <double>[0.8, 0.2],
                  <double>[0.1, 0.2],
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

OcrDecodedPagePayload _fakePayload(OcrScheduledTask task) =>
    OcrDecodedPagePayload(
      imageKey: 'img_${task.identity.rawIndex}',
      bytes: _kTinyPng,
      sha256: 'sha_${task.identity.rawIndex}',
      flutterWidth: 100,
      flutterHeight: 140,
    );

ComicSource _makeTestSource({
  required String key,
  required Future<Res<List<String>>> Function(String cid, String? eid)
  loadPages,
}) {
  return ComicSource(
    'Test Source $key',
    key,
    null,
    null,
    null,
    null,
    const [],
    null,
    null,
    null,
    null,
    loadPages,
    null,
    null,
    '$key.js',
    'https://example.com',
    '1.0',
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    false,
    false,
    null,
    null,
  );
}

History _makeHistory(String sourceKey, String cid) {
  return History.fromMap(<String, dynamic>{
    'type': ComicType.fromKey(sourceKey).value,
    'time': DateTime.now().millisecondsSinceEpoch,
    'title': 'Comic $cid',
    'subtitle': 'Author',
    'cover': 'https://example.com/cover.png',
    'ep': 1,
    'page': 1,
    'id': cid,
    'readEpisode': <String>['1'],
    'max_page': 6,
  });
}

void _resetSettings() {
  appdata.settings['readerMode'] = 'galleryLeftToRight';
  appdata.settings['enablePageAnimation'] = false;
  appdata.settings['preloadImageCount'] = 0;
  appdata.settings['readerScreenPicNumberForPortrait'] = 1;
  appdata.settings['readerScreenPicNumberForLandscape'] = 1;
  appdata.settings['showSingleImageOnFirstPage'] = false;
  appdata.settings['showChapterComments'] = false;
  appdata.settings['showChapterCommentsAtEnd'] = false;
  appdata.settings['ocrAutoRecognize'] = false;
  appdata.settings.removeForTesting('ocrAutoRecognizeMode');
  appdata.settings['ocrOverlayMode'] = 0;
  appdata.settings['ocrSourceLanguage'] = 'en-US';
  appdata.settings['ocrRecognitionLanguages'] = <String>[];
  appdata.settings['ocrRecognitionLevel'] = 'accurate';
  appdata.settings['ocrUsesLanguageCorrection'] = true;
  appdata.settings['ocrAutomaticallyDetectsLanguage'] = false;
  appdata.settings['ocrMinimumTextHeight'] = null;
  appdata.settings['ocrRegionOfInterest'] = null;
  appdata.settings['ocrRevision'] = null;
  appdata.settings['ocrOrientationOverride'] = null;
  appdata.settings['ocrCustomWords'] = <String>[];
  appdata.settings['translationOverlayEnabled'] = false;
  appdata.settings['eventsEnabled'] = false;
  appdata.settings.setEnabledDeviceSpecificSettings(false);
  appdata.settings.resetDeviceReaderSettings();
  appdata.settings.setRawForTesting(
    'comicSpecificSettings',
    <String, dynamic>{},
  );
}

Future<T> _pumpFutureWithTestLoop<T>(
  WidgetTester tester,
  Future<T> future, {
  String label = 'future',
  int maxSteps = 120,
}) async {
  var done = false;
  Object? err;
  StackTrace? st;
  late T value;
  unawaited(
    future.then<void>(
      (v) {
        value = v;
        done = true;
      },
      onError: (Object e, StackTrace s) {
        err = e;
        st = s;
        done = true;
      },
    ),
  );
  for (var i = 0; i < maxSteps && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 1));
  }
  if (!done) {
    fail('Timed out waiting for $label');
  }
  if (err != null) {
    Error.throwWithStackTrace(err!, st!);
  }
  return value;
}

Future<void> _pumpUntilCondition(
  WidgetTester tester,
  bool Function() predicate, {
  String label = 'condition',
  int maxSteps = 120,
}) async {
  for (var i = 0; i < maxSteps; i++) {
    if (predicate()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 1));
  }
  if (!predicate()) {
    fail('Timed out waiting for $label');
  }
}

Future<void> _unmountReader(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: App.rootNavigatorKey,
      builder: (context, child) => WindowFrame(child ?? const SizedBox()),
      home: const Scaffold(body: SizedBox.shrink()),
    ),
  );
  await tester.pump(const Duration(milliseconds: 200));
  for (final sec in const [2, 4, 8]) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(Duration(seconds: sec));
  }
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump();
  await tester.runAsync(() => OcrStorage.clearAllCache());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('venera_ocr_s2c_');
    AppTranslation.translations = {};
    App.dataPath = p.join(tempDir.path, 'data');
    App.cachePath = p.join(tempDir.path, 'cache');
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => App.dataPath,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_memory_info'),
          (call) async => null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => false,
        );

    _resetSettings();
    await HistoryManager().init();
    HistoryManager().clearHistory();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    DataSync();
    CacheManager();
  });

  tearDownAll(() async {
    AppDio.testHttpClientAdapterFactory = null;
    ImageDownloader.cancelAllLoadingImages();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_memory_info'),
          null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
    App.isInitialized = false;
  });

  final recordedMessages = <String>[];

  setUp(() async {
    AppDio.testHttpClientAdapterFactory = null;
    ImageDownloader.cancelAllLoadingImages();
    _resetSettings();
    recordedMessages.clear();
    debugOnReaderOcrMessage = recordedMessages.add;
    debugOnPreloadRawPageReadyForOcr = null;
    debugForceEmptyVisibleRawIndicesForOcr = false;
    debugPreloadDiskCacheRecheckScheduler = null;
    debugPreloadDiskCacheRecheckDelayOverride = null;
    final ocrRoot = Directory(p.join(App.dataPath, 'ocr'));
    if (ocrRoot.existsSync()) {
      ocrRoot.deleteSync(recursive: true);
    }
    await OcrStorage.clearAllCache();
  });

  tearDown(() {
    AppDio.testHttpClientAdapterFactory = null;
    ImageDownloader.cancelAllLoadingImages();
    debugOnReaderOcrMessage = null;
    debugOnPreloadRawPageReadyForOcr = null;
    debugForceEmptyVisibleRawIndicesForOcr = false;
    debugPreloadDiskCacheRecheckScheduler = null;
    debugPreloadDiskCacheRecheckDelayOverride = null;
  });

  group('1. Configuration Modes & Legacy Compatibility', () {
    test(
      'Three-mode config, scope fallback, new-key precedence masking legacy key, fail-closed invalid values, persistence, and unchanged paramHash',
      () async {
        const cid = 'cfg_c1';
        const sourceKey = 'cfg_src1';

        final baseOptions = readReaderOcrOptions(
          cid: cid,
          sourceKey: sourceKey,
        );
        final baseParamHash = buildOcrParamHashFromOptions(baseOptions);

        // Default is off
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.off,
        );

        // Global legacy fallback: true -> visibleOnly, false/invalid -> off
        appdata.settings['ocrAutoRecognize'] = true;
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.visibleOnly,
        );
        expect(
          appdata.settings['ocrAutoRecognizeMode'],
          OcrAutoRecognizeMode.visibleOnly.wireName,
        );

        // Once new key exists in scope, it takes precedence and masks subsequent legacy key writes
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.visibleAndPreload,
        );
        appdata.settings['ocrAutoRecognize'] = false;
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.visibleAndPreload,
        );

        // paramHash must remain invariant across auto-OCR mode changes
        final afterParamHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        expect(afterParamHash, baseParamHash);

        // Invalid / null values fail-closed to off
        appdata.settings['ocrAutoRecognizeMode'] = 'chapter';
        expect(
          appdata.settings.getOcrAutoRecognizeMode(),
          OcrAutoRecognizeMode.off,
        );
        appdata.settings.setRawForTesting('ocrAutoRecognizeMode', null);
        expect(
          appdata.settings.getOcrAutoRecognizeMode(),
          OcrAutoRecognizeMode.off,
        );

        // Device scope legacy fallback & new key override
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );
        appdata.settings.setEnabledDeviceSpecificSettings(true);
        // Neither key in device scope falls back to global
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.visibleAndPreload,
        );
        // Device legacy false does not fall back to global
        appdata.settings.setDeviceReaderSetting('ocrAutoRecognize', false);
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.off,
        );
        // Device new key overrides device legacy key
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleOnly,
          useDeviceSettings: true,
        );
        expect(
          appdata.settings.getDeviceOcrAutoRecognizeMode(),
          OcrAutoRecognizeMode.visibleOnly,
        );
        appdata.settings.setDeviceReaderSetting('ocrAutoRecognize', false);
        expect(
          appdata.settings.getDeviceOcrAutoRecognizeMode(),
          OcrAutoRecognizeMode.visibleOnly,
        );

        // Comic-specific explicit legacy false must not leak device/global visibleAndPreload
        appdata.settings.setEnabledComicSpecificSettings(cid, sourceKey, true);
        appdata.settings.setReaderSetting(
          cid,
          sourceKey,
          'ocrAutoRecognize',
          false,
        );
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.off,
        );
        appdata.settings.setReaderSetting(
          cid,
          sourceKey,
          'ocrAutoRecognizeMode',
          'invalid_value',
        );
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.off,
        );
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
          comicId: cid,
          sourceKey: sourceKey,
        );
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.visibleAndPreload,
        );

        // Save & reload persistence check (including legacy-only file and invalid mode file)
        await appdata.saveData(false);
        await appdata.reloadFromDiskForTesting();
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: cid,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.visibleAndPreload,
        );

        final appdataFile = File(p.join(App.dataPath, 'appdata.json'));
        await appdataFile.writeAsString(
          jsonEncode(<String, dynamic>{
            'settings': <String, dynamic>{
              'deviceId': 'dev-legacy',
              'ocrAutoRecognize': true,
            },
            'searchHistory': <dynamic>[],
            'searchFavorites': <dynamic>[],
          }),
        );
        await appdata.reloadFromDiskForTesting();
        expect(
          appdata.settings.getOcrAutoRecognizeMode(),
          OcrAutoRecognizeMode.visibleOnly,
        );
      },
    );
  });

  group('2. Scheduler State Machine, Coordination & Settlement', () {
    test(
      'autoPreload/autoVisible upgrade, downgrade, pruning, re-entry, priority order, and chapterBatch/manual isolation',
      () async {
        final paramHash = buildOcrParamHash(
          sourceLanguage: 'en-US',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
        );
        final ctx = OcrSchedulerContext(
          sourceKey: 's2c_sched_1',
          cid: 'c1',
          eid: 'e1',
          paramHash: paramHash,
        );

        final p0Started = Completer<void>();
        final releaseP0 = Completer<void>();
        final executionOrder = <int>[];

        final scheduler = OcrTaskScheduler(
          readContext: () => ctx,
          isAutoRecognizeEnabled: () => true,
          isAutoPreloadEnabled: () => true,
          currentVisibleRawIndices: () => const <int>{0},
          decodePage: (task) async => _fakePayload(task),
          recognizePage: (task, decoded) async {
            executionOrder.add(task.identity.rawIndex);
            if (task.identity.rawIndex == 0 && !p0Started.isCompleted) {
              p0Started.complete();
              await releaseP0.future;
            }
            return _buildSinglePageDoc(
              sourceKey: ctx.sourceKey,
              cid: ctx.cid,
              eid: ctx.eid,
              rawIndex: task.identity.rawIndex,
              text: 'p-${task.identity.rawIndex}',
            );
          },
        );
        addTearDown(scheduler.dispose);

        // Start blocking P0
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: const [1, 2, 3],
          preloadWindowRawIndices: const {1, 2, 3},
        );
        await p0Started.future;

        // Add manualNormal(9) while autoPreload(1,2,3) pending
        scheduler.scheduleManualPages(const [9]);

        // Flip to P1: 1 upgrades autoPreload -> autoVisible; 2,3 stay autoPreload; manual(9) preserved
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [1],
          preloadRawIndices: const [2, 3],
          preloadWindowRawIndices: const {2, 3},
        );
        expect(
          scheduler.pendingTasks
              .where((t) => t.identity.rawIndex == 1)
              .single
              .priority,
          OcrTaskPriority.autoVisible,
        );

        // Flip back to P4 while P1 is still in preload window [1, 3, 5] (2 pruned, 1 downgraded to autoPreload!)
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [4],
          preloadRawIndices: const [1, 3, 5],
          preloadWindowRawIndices: const {1, 3, 5},
        );
        expect(
          scheduler.pendingTasks
              .where((t) => t.identity.rawIndex == 1)
              .single
              .priority,
          OcrTaskPriority.autoPreload,
        );
        expect(
          scheduler.pendingTasks.any((t) => t.identity.rawIndex == 2),
          isFalse,
        );
        expect(
          scheduler.pendingTasks
              .where((t) => t.identity.rawIndex == 9)
              .single
              .priority,
          OcrTaskPriority.manualNormal,
        );

        // Pruned page 2 can re-enter later since it was never executed/settled
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [4],
          preloadRawIndices: const [1, 2, 3],
          preloadWindowRawIndices: const {1, 2, 3},
        );
        expect(
          scheduler.pendingTasks.any((t) => t.identity.rawIndex == 2),
          isTrue,
        );

        // Release P0 and verify order: manualNormal(9) -> autoVisible(4) -> autoPreload(3, 1, 2)
        releaseP0.complete();
        await scheduler.waitForIdle();
        expect(executionOrder.sublist(0, 3), [0, 9, 4]);
        expect(executionOrder.sublist(3).toSet(), {1, 2, 3});
      },
    );

    test(
      'Shared rawIndex across multiple logical screens (spread split) stays autoVisible without duplicate autoPreload until all screens leave visibility',
      () async {
        final paramHash = buildOcrParamHash(
          sourceLanguage: 'en-US',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
        );
        final ctx = OcrSchedulerContext(
          sourceKey: 's2c_split',
          cid: 'c1',
          eid: 'e1',
          paramHash: paramHash,
        );

        final p0Gate = Completer<void>();
        final releaseP0 = Completer<void>();
        final recognized = <int>[];

        final scheduler = OcrTaskScheduler(
          readContext: () => ctx,
          isAutoRecognizeEnabled: () => true,
          isAutoPreloadEnabled: () => true,
          currentVisibleRawIndices: () => const <int>{1},
          decodePage: (task) async => _fakePayload(task),
          recognizePage: (task, decoded) async {
            recognized.add(task.identity.rawIndex);
            if (task.identity.rawIndex == 0 && !p0Gate.isCompleted) {
              p0Gate.complete();
              await releaseP0.future;
            }
            return _buildSinglePageDoc(
              sourceKey: ctx.sourceKey,
              cid: ctx.cid,
              eid: ctx.eid,
              rawIndex: task.identity.rawIndex,
              text: 'split-${task.identity.rawIndex}',
            );
          },
        );
        addTearDown(scheduler.dispose);

        // Screen 1 shows rawIndex 0; split screens 2 & 3 both map to rawIndex 1
        final splitScreenA = DisplayScreen.fromFragments(const [
          DisplayScreenFragment(
            rawImageIndex: 1,
            cropRect: Rect.fromLTWH(0.0, 0.0, 0.5, 1.0),
            subPageIndex: 0,
          ),
        ]);
        final splitScreenB = DisplayScreen.fromFragments(const [
          DisplayScreenFragment(
            rawImageIndex: 1,
            cropRect: Rect.fromLTWH(0.5, 0.0, 0.5, 1.0),
            subPageIndex: 1,
          ),
        ]);

        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: extractOrderedUniqueRawIndicesFromScreens([
            splitScreenA,
            splitScreenB,
          ], totalImages: 4),
          preloadWindowRawIndices: const {1},
        );
        await p0Gate.future;
        expect(scheduler.pendingTasks.single.identity.rawIndex, 1);
        expect(
          scheduler.pendingTasks.single.priority,
          OcrTaskPriority.autoPreload,
        );

        // Enter splitScreenA: rawIndex 1 upgrades to autoVisible (still single pending task)
        scheduler.reconcileAutoTasks(
          visibleRawIndices: extractOrderedUniqueRawIndicesFromScreens([
            splitScreenA,
          ], totalImages: 4),
          preloadRawIndices: extractOrderedUniqueRawIndicesFromScreens([
            splitScreenB,
          ], totalImages: 4),
          preloadWindowRawIndices: const {1},
        );
        expect(scheduler.pendingTasks.length, 1);
        expect(
          scheduler.pendingTasks.single.priority,
          OcrTaskPriority.autoVisible,
        );

        // Flip splitScreenA -> splitScreenB: same rawIndex 1 remains autoVisible
        scheduler.reconcileAutoTasks(
          visibleRawIndices: extractOrderedUniqueRawIndicesFromScreens([
            splitScreenB,
          ], totalImages: 4),
          preloadRawIndices: extractOrderedUniqueRawIndicesFromScreens([
            splitScreenA,
          ], totalImages: 4),
          preloadWindowRawIndices: const {1},
        );
        expect(scheduler.pendingTasks.length, 1);
        expect(
          scheduler.pendingTasks.single.priority,
          OcrTaskPriority.autoVisible,
        );

        // Leave both split screens while rawIndex 1 stays in preload window -> downgrades to autoPreload
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [2],
          preloadRawIndices: const [1],
          preloadWindowRawIndices: const {1},
        );
        expect(
          scheduler.pendingTasks
              .where((t) => t.identity.rawIndex == 1)
              .single
              .priority,
          OcrTaskPriority.autoPreload,
        );

        releaseP0.complete();
        await scheduler.waitForIdle();
        expect(recognized, [0, 2, 1]);
      },
    );

    test(
      'All 6 in-flight + manual/auto coordination cases preserve single-concurrency, cache skipping, and manualForce bypassCache',
      () async {
        final paramHash = buildOcrParamHash(
          sourceLanguage: 'en-US',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
        );
        final ctx = OcrSchedulerContext(
          sourceKey: 's2c_coord',
          cid: 'c1',
          eid: 'e1',
          paramHash: paramHash,
        );

        Future<void> runInFlightCase({
          required String label,
          required int rawIndex,
          required void Function(OcrTaskScheduler s) startFirst,
          required void Function(OcrTaskScheduler s) submitSecond,
          required int expectedRecognizeCalls,
          bool failFirst = false,
        }) async {
          final started = Completer<void>();
          final release = Completer<void>();
          var recognizeCalls = 0;

          final s = OcrTaskScheduler(
            readContext: () => ctx,
            isAutoRecognizeEnabled: () => true,
            isAutoPreloadEnabled: () => true,
            currentVisibleRawIndices: () => <int>{rawIndex},
            decodePage: (task) async => _fakePayload(task),
            recognizePage: (task, decoded) async {
              recognizeCalls++;
              if (recognizeCalls == 1 && !started.isCompleted) {
                started.complete();
                await release.future;
                if (failFirst) {
                  throw StateError('transient failure in $label');
                }
              }
              return _buildSinglePageDoc(
                sourceKey: ctx.sourceKey,
                cid: ctx.cid,
                eid: ctx.eid,
                rawIndex: task.identity.rawIndex,
                text: '$label-$recognizeCalls',
              );
            },
          );
          addTearDown(s.dispose);

          startFirst(s);
          await started.future;
          submitSecond(s);
          release.complete();
          await s.waitForIdle();
          expect(recognizeCalls, expectedRecognizeCalls, reason: label);
        }

        // 1a. autoPreload in-flight (success) + manualNormal -> skips duplicate
        await runInFlightCase(
          label: 'autoPreload+manualNormal(success)',
          rawIndex: 10,
          startFirst: (s) => s.reconcileAutoTasks(
            visibleRawIndices: const [],
            preloadRawIndices: const [10],
          ),
          submitSecond: (s) => s.scheduleManualPages(const [10], force: false),
          expectedRecognizeCalls: 1,
        );

        // 1b. autoPreload in-flight (fail) + manualNormal -> retries
        await runInFlightCase(
          label: 'autoPreload+manualNormal(fail)',
          rawIndex: 11,
          startFirst: (s) => s.reconcileAutoTasks(
            visibleRawIndices: const [],
            preloadRawIndices: const [11],
          ),
          submitSecond: (s) => s.scheduleManualPages(const [11], force: false),
          expectedRecognizeCalls: 2,
          failFirst: true,
        );

        // 2. autoVisible in-flight + manualNormal -> skips duplicate
        await runInFlightCase(
          label: 'autoVisible+manualNormal',
          rawIndex: 12,
          startFirst: (s) => s.reconcileAutoTasks(
            visibleRawIndices: const [12],
            preloadRawIndices: const [],
          ),
          submitSecond: (s) => s.scheduleManualPages(const [12], force: false),
          expectedRecognizeCalls: 1,
        );

        // 3. autoPreload in-flight + manualForce -> bypasses cache and runs twice
        await runInFlightCase(
          label: 'autoPreload+manualForce',
          rawIndex: 13,
          startFirst: (s) => s.reconcileAutoTasks(
            visibleRawIndices: const [],
            preloadRawIndices: const [13],
          ),
          submitSecond: (s) => s.scheduleManualPages(const [13], force: true),
          expectedRecognizeCalls: 2,
        );

        // 4. autoVisible in-flight + manualForce -> runs twice
        await runInFlightCase(
          label: 'autoVisible+manualForce',
          rawIndex: 14,
          startFirst: (s) => s.reconcileAutoTasks(
            visibleRawIndices: const [14],
            preloadRawIndices: const [],
          ),
          submitSecond: (s) => s.scheduleManualPages(const [14], force: true),
          expectedRecognizeCalls: 2,
        );

        // 5. manualNormal in-flight + autoVisible -> auto skips duplicate
        await runInFlightCase(
          label: 'manualNormal+autoVisible',
          rawIndex: 15,
          startFirst: (s) => s.scheduleManualPages(const [15], force: false),
          submitSecond: (s) => s.reconcileAutoTasks(
            visibleRawIndices: const [15],
            preloadRawIndices: const [],
          ),
          expectedRecognizeCalls: 1,
        );

        // 6. manualForce in-flight + autoPreload -> manualForce completes, autoPreload skips duplicate
        await runInFlightCase(
          label: 'manualForce+autoPreload',
          rawIndex: 16,
          startFirst: (s) => s.scheduleManualPages(const [16], force: true),
          submitSecond: (s) => s.reconcileAutoTasks(
            visibleRawIndices: const [],
            preloadRawIndices: const [16],
          ),
          expectedRecognizeCalls: 1,
        );
      },
    );

    test(
      'Settled vs suppressed behavior across cache hit, commit, decode/engine/commit failures, window exit/re-entry, and context/epoch isolation',
      () async {
        var currentParamHash = buildOcrParamHash(
          sourceLanguage: 'en-US',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
        );
        var currentEid = 'e1';
        var failMode = 'none'; // none | decode | recognize | commit
        final decodeCounts = <int, int>{};

        final scheduler = OcrTaskScheduler(
          readContext: () => OcrSchedulerContext(
            sourceKey: 's2c_settled',
            cid: 'c1',
            eid: currentEid,
            paramHash: currentParamHash,
          ),
          isAutoRecognizeEnabled: () => true,
          isAutoPreloadEnabled: () => true,
          currentVisibleRawIndices: () => const <int>{0},
          decodePage: (task) async {
            final idx = task.identity.rawIndex;
            decodeCounts[idx] = (decodeCounts[idx] ?? 0) + 1;
            if (failMode == 'decode' && idx == 2) {
              throw StateError('decode failed');
            }
            return _fakePayload(task);
          },
          recognizePage: (task, decoded) async {
            if (failMode == 'recognize' && task.identity.rawIndex == 3) {
              throw PlatformException(code: 'ERR', message: 'engine boom');
            }
            return _buildSinglePageDoc(
              sourceKey: task.identity.sourceKey,
              cid: task.identity.cid,
              eid: task.identity.eid,
              rawIndex: task.identity.rawIndex,
              text: 'ok-${task.identity.rawIndex}',
            );
          },
          commitDocument: (task, doc, shouldCommit) {
            if (failMode == 'commit' && task.identity.rawIndex == 4) {
              return Future<OcrMergeOutcome>.value(
                const OcrMergeOutcome.failure('disk full'),
              );
            }
            return OcrStorage.commitRecognizedChapterDocument(
              sourceKey: task.identity.sourceKey,
              cid: task.identity.cid,
              eid: task.identity.eid,
              paramHash: task.identity.paramHash,
              expectedGlobalEpoch: task.globalCacheEpoch,
              expectedChapterEpoch: task.chapterEpoch,
              newDocument: doc,
              shouldCommit: shouldCommit,
            );
          },
        );
        addTearDown(scheduler.dispose);

        // Pre-seed page 1 on disk -> cache hit settles page 1
        await OcrStorage.writeDocumentAtomic(
          sourceKey: 's2c_settled',
          cid: 'c1',
          eid: 'e1',
          paramHash: currentParamHash,
          document: _buildSinglePageDoc(
            sourceKey: 's2c_settled',
            cid: 'c1',
            eid: 'e1',
            rawIndex: 1,
            text: 'seeded',
          ),
        );

        // Trigger decode failure on 2, recognize failure on 3, commit failure on 4, cache hit on 1, success on 5
        failMode = 'decode';
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: const [1, 2],
          preloadWindowRawIndices: const {1, 2},
        );
        await scheduler.waitForIdle();
        expect(
          scheduler.debugSettledAutoPreloadRawIndices,
          containsAll([0, 1]),
        );
        expect(scheduler.debugSettledAutoPreloadRawIndices, isNot(contains(2)));
        expect(scheduler.debugSuppressedAutoPreloadRawIndices, contains(2));

        // Staying in window {1, 2} does NOT retry-loop decode for 2
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: const [1, 2],
          preloadWindowRawIndices: const {1, 2},
        );
        await scheduler.waitForIdle();
        expect(decodeCounts[2], 1);

        // Suppressed autoPreload(2) does NOT block autoVisible(2) or manual(2)
        failMode = 'none';
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [2],
          preloadRawIndices: const [],
          preloadWindowRawIndices: const <int>{},
        );
        await scheduler.waitForIdle();
        expect(decodeCounts[2], 2);
        expect(scheduler.debugSettledAutoPreloadRawIndices, contains(2));

        // Test recognize failure (page 3) & commit failure (page 4) -> suppressed in-window, cleared on exit, retried on re-entry
        failMode = 'recognize';
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: const [3],
          preloadWindowRawIndices: const {3},
        );
        await scheduler.waitForIdle();
        expect(scheduler.debugSuppressedAutoPreloadRawIndices, contains(3));
        expect(scheduler.debugSettledAutoPreloadRawIndices, isNot(contains(3)));

        failMode = 'commit';
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: const [3, 4],
          preloadWindowRawIndices: const {3, 4},
        );
        await scheduler.waitForIdle();
        expect(
          scheduler.debugSuppressedAutoPreloadRawIndices,
          containsAll([3, 4]),
        );
        expect(decodeCounts[3], 1); // remained suppressed while still in window

        // Leave preload window -> suppression cleared; re-enter -> retries cleanly
        failMode = 'none';
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: const [],
          preloadWindowRawIndices: const <int>{},
        );
        expect(scheduler.debugSuppressedAutoPreloadRawIndices, isEmpty);
        // Settled indices for 0, 1, 2 must NOT be cleared by ordinary window change!
        expect(
          scheduler.debugSettledAutoPreloadRawIndices,
          containsAll([0, 1, 2]),
        );

        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: const [3, 4],
          preloadWindowRawIndices: const {3, 4},
        );
        await scheduler.waitForIdle();
        expect(decodeCounts[3], 2);
        expect(decodeCounts[4], 2);
        expect(
          scheduler.debugSettledAutoPreloadRawIndices,
          containsAll([3, 4]),
        );

        // paramHash change clears settled
        currentParamHash = buildOcrParamHash(
          sourceLanguage: 'ja-JP',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
        );
        scheduler.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: const [1],
          preloadWindowRawIndices: const {1},
        );
        await scheduler.waitForIdle();
        expect(decodeCounts[1], 1);

        // Chapter epoch clear resets settled
        await OcrStorage.clearChapterCache(
          sourceKey: 's2c_settled',
          cid: 'c1',
          eid: currentEid,
        );
        expect(scheduler.debugSettledAutoPreloadRawIndices, isEmpty);
      },
    );
  });

  group('3. ImageDownloader Shared Completion & Cache Verification', () {
    test(
      'watchInFlightCompletion shares existing download, returns true on bytes, false on error/empty/cancel without hanging',
      () async {
        const sourceKey = 'src_dl';
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => const Res(<String>[]),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        // 1. Success shared with foreground download
        final gate1 = Completer<void>();
        final adapter = _ControllableImageHttpAdapter(
          onFetch: (options, cancelFuture) async {
            if (options.uri.toString().contains('shared_ok')) {
              await gate1.future;
              return ResponseBody(
                Stream<Uint8List>.value(_kTinyPng),
                200,
                headers: const {
                  Headers.contentTypeHeader: <String>['image/png'],
                },
              );
            }
            if (options.uri.toString().contains('fail_err')) {
              throw StateError('network down');
            }
            if (options.uri.toString().contains('empty_body')) {
              return ResponseBody(const Stream<Uint8List>.empty(), 200);
            }
            // cancel_me: hold open until cancelled
            final controller = StreamController<Uint8List>();
            unawaited(
              cancelFuture?.whenComplete(() {
                if (!controller.isClosed) {
                  controller.close();
                }
              }),
            );
            return ResponseBody(controller.stream, 200);
          },
        );
        AppDio.testHttpClientAdapterFactory = () => adapter;

        const urlOk = 'https://img.test/shared_ok.png';
        final cacheKeyOk = ImageDownloader.comicImageCacheKey(
          urlOk,
          'src_dl',
          'c1',
          'e1',
        );
        final fgFuture = ImageDownloader.consumeComicImage(
          imageKey: urlOk,
          sourceKey: 'src_dl',
          cid: 'c1',
          eid: 'e1',
          kind: ImageConsumerKind.foreground,
        );
        for (
          var i = 0;
          i < 50 && (adapter.requestCounts[urlOk] ?? 0) == 0;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        final watchedOk = ImageDownloader.watchInFlightCompletion(cacheKeyOk);
        expect(watchedOk, isNotNull);
        expect(adapter.requestCounts[urlOk], 1);

        gate1.complete();
        expect(await fgFuture, _kTinyPng);
        expect(await watchedOk!, isTrue);
        expect(adapter.requestCounts[urlOk], 1);
        expect(await CacheManager().findCache(cacheKeyOk), isNotNull);

        // 2. Network error -> false
        const urlErr = 'https://img.test/fail_err.png';
        final okErr = await ImageDownloader.preloadComicImage(
          urlErr,
          'src_dl',
          'c1',
          'e1',
        );
        expect(okErr, isFalse);

        // 3. Empty stream -> false
        const urlEmpty = 'https://img.test/empty_body.png';
        final okEmpty = await ImageDownloader.preloadComicImage(
          urlEmpty,
          'src_dl',
          'c1',
          'e1',
        );
        expect(okEmpty, isFalse);

        // 4. Cancellation -> false immediately, watched future also resolves false
        const urlCancel = 'https://img.test/cancel_me.png';
        final cacheKeyCancel = ImageDownloader.comicImageCacheKey(
          urlCancel,
          'src_dl',
          'c1',
          'e1',
        );
        final signal = PreloadCancelSignal();
        final bgCancelFuture = ImageDownloader.preloadComicImage(
          urlCancel,
          'src_dl',
          'c1',
          'e1',
          cancelSignal: signal,
        );
        for (
          var i = 0;
          i < 50 &&
              ImageDownloader.watchInFlightCompletion(cacheKeyCancel) == null;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        final watchedCancel = ImageDownloader.watchInFlightCompletion(
          cacheKeyCancel,
        );
        expect(watchedCancel, isNotNull);
        signal.cancel();
        expect(await bgCancelFuture, isFalse);
        expect(await watchedCancel!, isFalse);
      },
    );
  });

  group('4. End-to-End Reader Preload & Manual Batch Coordination', () {
    testWidgets(
      'visibleAndPreload waits for preload image completion, handles disk cache hit, writeCache miss recovery, cross-chapter isolation, and preload generation separation',
      (tester) async {
        const sourceKey = 's2c_e2e_net_src';
        const cid = 's2c_e2e_net';
        appdata.settings['preloadImageCount'] = 2;
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );

        final p1Gate = Completer<void>();
        final p2Gate = Completer<void>();
        final adapter = _ControllableImageHttpAdapter(
          onFetch: (options, cancelFuture) async {
            final url = options.uri.toString();
            if (url.endsWith('p1.png')) {
              await p1Gate.future;
            } else if (url.endsWith('p2.png')) {
              await p2Gate.future;
            }
            return ResponseBody(
              Stream<Uint8List>.value(_kTinyPng),
              200,
              headers: const {
                Headers.contentTypeHeader: <String>['image/png'],
              },
            );
          },
        );
        AppDio.testHttpClientAdapterFactory = () => adapter;

        // Pre-populate disk cache for p2_cached_ch2 in ch2 and p_disk in ch1?
        // Let's seed p2_disk (index 2 in ch1? Better: preloadImageCount=2 from page 1 -> screen 2 (p1) & screen 3 (p2); ch1 has 2 pages -> p1 in ch1, p0 of ch2 cross-chapter!)
        final ch1Urls = <String>[
          'https://img.test/s2c_ch1_p0.png',
          'https://img.test/s2c_ch1_p1.png',
        ];
        final ch2Urls = <String>[
          'https://img.test/s2c_ch2_p0.png',
          'https://img.test/s2c_ch2_p1.png',
        ];

        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, eid) async => Res(eid == 'ep2' ? ch2Urls : ch1Urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        // Lock p1's disk cache key first so writeCache aborts even after download finishes!
        final p1CacheKey = ImageDownloader.comicImageCacheKey(
          ch1Urls[1],
          sourceKey,
          cid,
          'ep1',
        );
        CacheManager().lockKey(p1CacheKey);

        final decodedOrder = <int>[];
        final fakeEngine = _FakeOcrEngine();
        final readerKey = GlobalKey<ReaderState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                key: readerKey,
                type: ComicType.fromKey(sourceKey),
                cid: cid,
                name: 'S2C Net Comic',
                chapters: const ComicChapters(<String, String>{
                  'ep1': 'Ep 1',
                  'ep2': 'Ep 2',
                }),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async {
                  decodedOrder.add(task.identity.rawIndex);
                  return _fakePayload(task);
                },
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        final scheduler = state.debugOcrScheduler!;
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        // Only visible page 0 should have decoded; p1 is still downloading & ch2 p0 is cross-chapter
        expect(decodedOrder, [0]);

        // Complete p1 download while CacheManager key is locked -> writeCache aborts -> disk cache unreadable -> OCR MUST NOT run!
        p1Gate.complete();
        await _pumpUntilCondition(
          tester,
          () => !state.debugHasPendingPreloadWork,
          label: 'preload idle while locked',
        );
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        expect(decodedOrder, [0]);

        // Unlock p1 key and re-trigger preload -> preload writes disk cache and triggers OCR for p1 (not ch2!)
        CacheManager().unlockKey(p1CacheKey);
        state.schedulePreload();
        await _pumpUntilCondition(
          tester,
          () => decodedOrder.contains(1),
          label: 'p1 OCR after unlock',
        );
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        expect(decodedOrder, [0, 1]);

        // Preload generation reset (preloadImageCount 2 -> 0 -> 2) must NOT clear OCR settled state
        final settledBefore = Set<int>.of(
          scheduler.debugSettledAutoPreloadRawIndices,
        );
        expect(settledBefore, containsAll([0, 1]));
        appdata.settings['preloadImageCount'] = 0;
        await tester.pump();
        appdata.settings['preloadImageCount'] = 2;
        await tester.pump();
        await _pumpUntilCondition(
          tester,
          () => !state.debugHasPendingPreloadWork,
          label: 'preload re-sync',
        );
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        expect(decodedOrder, [0, 1]);

        p2Gate.complete();
        await _unmountReader(tester);
      },
    );

    testWidgets(
      'visibleOnly ignores preloaded cached pages while switching to visibleAndPreload picks up disk-cached pages and ignores failed preload downloads',
      (tester) async {
        const sourceKey = 's2c_mode_switch_src';
        const cid = 's2c_mode_switch';
        appdata.settings['preloadImageCount'] = 2;
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleOnly,
        );

        final chUrls = <String>[
          'https://img.test/ms_p0.png',
          'https://img.test/ms_p1_cached.png',
          'https://img.test/ms_p2_fail.png',
        ];
        // Pre-seed p1 in disk cache and fail p2 network requests
        final p1CacheKey = ImageDownloader.comicImageCacheKey(
          chUrls[1],
          sourceKey,
          cid,
          'ep1',
        );
        await tester.runAsync(
          () => CacheManager().writeCache(p1CacheKey, _kTinyPng),
        );

        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter(
              onFetch: (options, _) async {
                if (options.uri.toString().contains('ms_p2_fail')) {
                  throw StateError('failed preload download');
                }
                return ResponseBody(
                  Stream<Uint8List>.value(_kTinyPng),
                  200,
                  headers: const {
                    Headers.contentTypeHeader: <String>['image/png'],
                  },
                );
              },
            );

        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(chUrls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final decodedOrder = <int>[];
        final fakeEngine = _FakeOcrEngine();
        final readerKey = GlobalKey<ReaderState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                key: readerKey,
                type: ComicType.fromKey(sourceKey),
                cid: cid,
                name: 'Mode Switch Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async {
                  decodedOrder.add(task.identity.rawIndex);
                  return _fakePayload(task);
                },
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        final scheduler = state.debugOcrScheduler!;
        await _pumpUntilCondition(
          tester,
          () => !state.debugHasPendingPreloadWork,
          label: 'initial preload idle',
        );
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        // In visibleOnly, only page 0 runs even though p1 is cached on disk
        expect(decodedOrder, [0]);

        // Switch mode to visibleAndPreload: disk-cached p1 triggers OCR; failed p2 does NOT trigger OCR
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );
        await tester.pump();
        await _pumpUntilCondition(
          tester,
          () => decodedOrder.contains(1) && !state.debugHasPendingPreloadWork,
          label: 'p1 OCR after switching to visibleAndPreload',
        );
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        expect(decodedOrder, [0, 1]);

        await _unmountReader(tester);
      },
    );

    testWidgets(
      'Local file:// pages trigger autoPreload only when file exists and non-empty',
      (tester) async {
        await app_io.overrideIO(() async {
          const sourceKey = 's2c_e2e_file_src';
          const cid = 's2c_e2e_file';
          appdata.settings['preloadImageCount'] = 2;
          appdata.settings.setOcrAutoRecognizeMode(
            OcrAutoRecognizeMode.visibleAndPreload,
          );

          final fileDir = Directory(p.join(tempDir.path, 'local_pages'));
          fileDir.createSync(recursive: true);
          final f0 = File(p.join(fileDir.path, '0.png'))
            ..writeAsBytesSync(_kTinyPng);
          final f1 = File(p.join(fileDir.path, '1.png'))
            ..writeAsBytesSync(_kTinyPng);
          final f2Empty = File(p.join(fileDir.path, '2.png'))
            ..writeAsBytesSync(const <int>[]);
          final f3Missing = File(p.join(fileDir.path, '3.png'));
          if (f3Missing.existsSync()) f3Missing.deleteSync();

          final urls = <String>[
            'file://${f0.path}',
            'file://${f1.path}',
            'file://${f2Empty.path}',
            'file://${f3Missing.path}',
          ];

          final source = _makeTestSource(
            key: sourceKey,
            loadPages: (_, _) async => Res(urls),
          );
          ComicSourceManager().add(source);
          addTearDown(() => ComicSourceManager().remove(sourceKey));

          final decodedOrder = <int>[];
          final fakeEngine = _FakeOcrEngine();
          final readerKey = GlobalKey<ReaderState>();

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) =>
                  WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: Reader(
                  key: readerKey,
                  type: ComicType.fromKey(sourceKey),
                  cid: cid,
                  name: 'S2C Local Comic',
                  chapters: const ComicChapters(<String, String>{
                    'ep1': 'Ep 1',
                  }),
                  history: _makeHistory(sourceKey, cid),
                  initialChapter: 1,
                  initialPage: 1,
                  author: 'Author',
                  tags: const [],
                  debugOcrEngine: fakeEngine,
                  debugOcrPageDecoder: (task) async {
                    decodedOrder.add(task.identity.rawIndex);
                    return _fakePayload(task);
                  },
                ),
              ),
            ),
          );

          await tester.pump();
          await tester.pump();
          await tester.pump();

          final state = readerKey.currentState!;
          final scheduler = state.debugOcrScheduler!;
          await _pumpUntilCondition(
            tester,
            () => decodedOrder.contains(1),
            label: 'local file preload OCR for p1',
          );
          await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
          // p0 (visible) and p1 (valid file) ran; p2 (empty file) did NOT run!
          expect(decodedOrder, [0, 1]);

          await _unmountReader(tester);
        });
      },
    );

    testWidgets(
      '_OcrManualBatchState.matchesTask ignores in-flight auto tasks so manualForce and manualNormal wait accurately without hanging or premature toast',
      (tester) async {
        const sourceKey = 's2c_batch_src';
        const cid = 's2c_batch';
        appdata.settings['preloadImageCount'] = 2;
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );
        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter();

        final urls = <String>[
          'https://img.test/b_p0.png',
          'https://img.test/b_p1.png',
          'https://img.test/b_p2.png',
        ];
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final gates = <Completer<OcrPageResult>>[];
        final gateSignals = <Completer<void>>[];
        var drainRemaining = false;
        final fakeEngine = _FakeOcrEngine(
          onRecognize: (_, _) async {
            if (drainRemaining) {
              return const OcrPageResult(
                imageWidth: 100,
                imageHeight: 140,
                elapsedMs: 1,
                lines: <OcrLine>[],
                ocrRevision: '3',
              );
            }
            final c = Completer<OcrPageResult>();
            final s = Completer<void>();
            gates.add(c);
            gateSignals.add(s);
            s.complete();
            return c.future;
          },
        );
        final readerKey = GlobalKey<ReaderState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                key: readerKey,
                type: ComicType.fromKey(sourceKey),
                cid: cid,
                name: 'Batch Isolation Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async => _fakePayload(task),
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();
        final state = readerKey.currentState!;

        // 1. Wait for autoVisible(0) to enter engine
        await _pumpUntilCondition(
          tester,
          () => gates.isNotEmpty,
          label: 'autoVisible(0) gate',
        );

        // Submit manualNormal(0) while autoVisible(0) is in-flight
        var manualNormalDone = false;
        unawaited(
          state.recognizeCurrentVisiblePages(force: false).then((_) {
            manualNormalDone = true;
          }),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));

        // Completing autoVisible(0) must NOT prematurely resolve manualNormal(0) before manualNormal checks cache!
        gates[0].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 9,
            lines: <OcrLine>[
              OcrLine(
                text: 'AUTO_FIRST',
                confidence: 0.99,
                bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
                quad: <List<double>>[
                  <double>[0.1, 0.1],
                  <double>[0.5, 0.1],
                  <double>[0.5, 0.2],
                  <double>[0.1, 0.2],
                ],
              ),
            ],
            ocrRevision: '3',
          ),
        );
        await _pumpUntilCondition(
          tester,
          () => manualNormalDone,
          label: 'manualNormal resolves via cache hit callback',
        );
        expect(recordedMessages.last, '当前页已有对应参数 OCR 缓存');

        // 2. Flip to page 2 (rawIndex 1), catch auto in-flight and submit manualForce(1)
        recordedMessages.clear();
        final beforeForceGateCount = gates.length;
        state.toNextPage();
        await tester.pump();
        await _pumpUntilCondition(
          tester,
          () => gates.length > beforeForceGateCount,
          label: 'in-flight gate for page 2',
        );
        final autoGateIdx = gates.length - 1;

        var manualForceDone = false;
        unawaited(
          state.recognizeCurrentVisiblePages(force: true).then((_) {
            manualForceDone = true;
          }),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));

        // Finish auto task: manualForce batch MUST still wait!
        gates[autoGateIdx].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 5,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(manualForceDone, isFalse);
        expect(recordedMessages, isEmpty);

        // Wait for manualForce engine invocation & complete it
        await _pumpUntilCondition(
          tester,
          () => gates.length > autoGateIdx + 1,
          label: 'manualForce gate',
        );
        gates[autoGateIdx + 1].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 33,
            lines: <OcrLine>[
              OcrLine(
                text: 'FORCE_WIN',
                confidence: 0.99,
                bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
                quad: <List<double>>[
                  <double>[0.1, 0.1],
                  <double>[0.5, 0.1],
                  <double>[0.5, 0.2],
                  <double>[0.1, 0.2],
                ],
              ),
            ],
            ocrRevision: '3',
          ),
        );
        await _pumpUntilCondition(
          tester,
          () => manualForceDone,
          label: 'manualForce batch done',
        );
        expect(recordedMessages.single, contains('1 行，33 ms'));

        // Drain any remaining background gates before unmount
        drainRemaining = true;
        for (final g in gates) {
          if (!g.isCompleted) {
            g.complete(
              const OcrPageResult(
                imageWidth: 100,
                imageHeight: 140,
                elapsedMs: 1,
                lines: <OcrLine>[],
                ocrRevision: '3',
              ),
            );
          }
        }
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        await _unmountReader(tester);
      },
    );
  });

  group('5. Review Closure Deterministic Regressions', () {
    testWidgets(
      'Empty visible pages still schedules ready autoPreload tasks and clears stale pending auto tasks when preload window empties',
      (tester) async {
        const sourceKey = 's2c_empty_vis_src';
        const cid = 's2c_empty_vis';
        appdata.settings['preloadImageCount'] = 2;
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );

        final urls = <String>[
          'https://img.test/ev_p0.png',
          'https://img.test/ev_p1.png',
          'https://img.test/ev_p2.png',
        ];
        for (var i = 0; i < urls.length; i++) {
          final key = ImageDownloader.comicImageCacheKey(
            urls[i],
            sourceKey,
            cid,
            'ep1',
          );
          await tester.runAsync(
            () => CacheManager().writeCache(key, _kTinyPng),
          );
        }

        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final p0Entered = Completer<void>();
        final releaseP0 = Completer<void>();
        final decodedOrder = <int>[];
        final fakeEngine = _FakeOcrEngine(
          onRecognize: (bytes, options) async {
            if (!p0Entered.isCompleted) {
              p0Entered.complete();
              await releaseP0.future;
            }
            return const OcrPageResult(
              imageWidth: 100,
              imageHeight: 140,
              elapsedMs: 7,
              lines: <OcrLine>[
                OcrLine(
                  text: 'EMPTY_VIS_PRELOAD',
                  confidence: 0.99,
                  bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.6, bottom: 0.2),
                  quad: <List<double>>[
                    <double>[0.1, 0.1],
                    <double>[0.6, 0.1],
                    <double>[0.6, 0.2],
                    <double>[0.1, 0.2],
                  ],
                ),
              ],
              ocrRevision: '3',
            );
          },
        );
        debugForceEmptyVisibleRawIndicesForOcr = true;
        final readerKey = GlobalKey<ReaderState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                key: readerKey,
                type: ComicType.fromKey(sourceKey),
                cid: cid,
                name: 'Empty Visible Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async {
                  decodedOrder.add(task.identity.rawIndex);
                  return _fakePayload(task);
                },
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        final scheduler = state.debugOcrScheduler!;

        // Visible rawIndices is forced empty (simulating pre-layout / empty viewport),
        // while L3-ready preload pages [1, 2] enter OcrTaskScheduler as autoPreload.
        await _pumpUntilCondition(
          tester,
          () =>
              p0Entered.isCompleted &&
              scheduler.pendingTasks.any(
                (t) =>
                    t.identity.rawIndex == 2 &&
                    t.priority == OcrTaskPriority.autoPreload,
              ),
          label: 'autoPreload(1) running and autoPreload(2) queued while visible is empty',
        );
        expect(decodedOrder, [1]);
        expect(
          scheduler.pendingTasks,
          everyElement(
            predicate<OcrScheduledTask>(
              (t) => t.priority == OcrTaskPriority.autoPreload,
            ),
          ),
        );

        // Clearing preload while visible remains empty must reconcile & prune pending auto tasks.
        appdata.settings['preloadImageCount'] = 0;
        await tester.pump();
        expect(
          scheduler.pendingTasks.where(
            (t) =>
                t.priority == OcrTaskPriority.autoVisible ||
                t.priority == OcrTaskPriority.autoPreload,
          ),
          isEmpty,
        );

        releaseP0.complete();
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        expect(decodedOrder, [1]);
        expect(fakeEngine.recognizeCount, 1);

        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        final cached1 = await tester.runAsync(
          () => OcrStorage.hasExactCachedPage(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            rawIndex: 1,
          ),
        );
        expect(cached1, isTrue);

        debugForceEmptyVisibleRawIndicesForOcr = false;
        await _unmountReader(tester);
      },
    );

    testWidgets(
      'Bounded deterministic disk-cache recheck recovers once without page flip and terminates cleanly on max retries, chapter change, window exit, and dispose',
      (tester) async {
        Future<void> runRecheckScenario(
          String suffix,
          Future<void> Function(
            ReaderState state,
            OcrTaskScheduler scheduler,
            List<int> decodedOrder,
            Map<int, int> readyCounts,
            List<
              ({
                Duration delay,
                VoidCallback callback,
                ValueNotifier<bool> cancelled,
              })
            >
            rechecks,
            List<String> ch1Urls,
            String p1CacheKey,
          )
          verify, {
          int pageCount = 2,
        }) async {
          final sourceKey = 's2c_recheck_$suffix';
          final cid = 'cid_recheck_$suffix';
          appdata.settings['preloadImageCount'] = 1;
          appdata.settings.setOcrAutoRecognizeMode(
            OcrAutoRecognizeMode.visibleAndPreload,
          );

          final rechecks =
              <
                ({
                  Duration delay,
                  VoidCallback callback,
                  ValueNotifier<bool> cancelled,
                })
              >[];
          debugPreloadDiskCacheRecheckScheduler = (delay, callback) {
            final cancelled = ValueNotifier<bool>(false);
            rechecks.add((
              delay: delay,
              callback: callback,
              cancelled: cancelled,
            ));
            return () => cancelled.value = true;
          };

          final readyCounts = <int, int>{};
          debugOnPreloadRawPageReadyForOcr = (rawIndex, chapter, eid) {
            if (chapter == 1 && eid == 'ep1') {
              readyCounts[rawIndex] = (readyCounts[rawIndex] ?? 0) + 1;
            }
          };

          AppDio.testHttpClientAdapterFactory = () =>
              _ControllableImageHttpAdapter();

          final ch1Urls = List<String>.generate(
            pageCount,
            (i) => 'https://img.test/rc_${suffix}_ch1_p$i.png',
          );
          final ch2Urls = <String>[
            'https://img.test/rc_${suffix}_ch2_p0.png',
            'https://img.test/rc_${suffix}_ch2_p1.png',
          ];

          final source = _makeTestSource(
            key: sourceKey,
            loadPages: (_, eid) async => Res(eid == 'ep2' ? ch2Urls : ch1Urls),
          );
          ComicSourceManager().add(source);
          addTearDown(() => ComicSourceManager().remove(sourceKey));

          final p1CacheKey = ImageDownloader.comicImageCacheKey(
            ch1Urls[1],
            sourceKey,
            cid,
            'ep1',
          );
          CacheManager().lockKey(p1CacheKey);
          addTearDown(() => CacheManager().unlockKey(p1CacheKey));

          final decodedOrder = <int>[];
          final fakeEngine = _FakeOcrEngine();
          final readerKey = GlobalKey<ReaderState>();

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) =>
                  WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: Reader(
                  key: readerKey,
                  type: ComicType.fromKey(sourceKey),
                  cid: cid,
                  name: 'Recheck $suffix',
                  chapters: const ComicChapters(<String, String>{
                    'ep1': 'Ep 1',
                    'ep2': 'Ep 2',
                  }),
                  history: _makeHistory(sourceKey, cid),
                  initialChapter: 1,
                  initialPage: 1,
                  author: 'Author',
                  tags: const [],
                  debugOcrEngine: fakeEngine,
                  debugOcrPageDecoder: (task) async {
                    decodedOrder.add(task.identity.rawIndex);
                    return _fakePayload(task);
                  },
                ),
              ),
            ),
          );

          await tester.pump();
          await tester.pump();
          await tester.pump();

          final state = readerKey.currentState!;
          final scheduler = state.debugOcrScheduler!;
          await _pumpUntilCondition(
            tester,
            () => rechecks.length == 1,
            label: '$suffix initial recheck scheduled',
          );
          await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
          expect(decodedOrder, [0]);
          expect(state.debugHasPendingPreloadWork, isTrue);

          try {
            await verify(
              state,
              scheduler,
              decodedOrder,
              readyCounts,
              rechecks,
              ch1Urls,
              p1CacheKey,
            );
          } finally {
            debugPreloadDiskCacheRecheckScheduler = null;
            debugOnPreloadRawPageReadyForOcr = null;
            await _unmountReader(tester);
          }
        }

        // A. Recovery without page flip + at-most-once ready notification
        await runRecheckScenario('recover', (
          state,
          scheduler,
          decodedOrder,
          readyCounts,
          rechecks,
          ch1Urls,
          p1CacheKey,
        ) async {
          // Attempt 1 still unreadable -> schedules attempt 2
          rechecks[0].callback();
          await _pumpUntilCondition(
            tester,
            () => rechecks.length == 2,
            label: 'attempt 2 scheduled',
          );
          expect(decodedOrder, [0]);

          // Cache becomes readable on disk without any page flip or schedulePreload()
          CacheManager().unlockKey(p1CacheKey);
          await tester.runAsync(
            () => CacheManager().writeCache(p1CacheKey, _kTinyPng),
          );
          rechecks[1].callback();

          await _pumpUntilCondition(
            tester,
            () => decodedOrder.contains(1) && !state.debugHasPendingPreloadWork,
            label: 'p1 recovered by deterministic recheck',
          );
          await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
          expect(decodedOrder, [0, 1]);
          expect(rechecks.length, 2);
          expect(readyCounts[1], 1);

          // Additional sync must not emit a duplicate ready notification
          state.schedulePreload();
          await tester.pump();
          await _pumpUntilCondition(
            tester,
            () => !state.debugHasPendingPreloadWork,
            label: 'post-recovery sync idle',
          );
          expect(readyCounts[1], 1);
          expect(decodedOrder, [0, 1]);
        });

        // B. Termination path 1: max retries (3) stops rechecking
        await runRecheckScenario('max_retries', (
          state,
          scheduler,
          decodedOrder,
          readyCounts,
          rechecks,
          ch1Urls,
          p1CacheKey,
        ) async {
          rechecks[0].callback();
          await _pumpUntilCondition(
            tester,
            () => rechecks.length == 2,
            label: 'max_retries attempt 2',
          );
          rechecks[1].callback();
          await _pumpUntilCondition(
            tester,
            () => rechecks.length == 3,
            label: 'max_retries attempt 3',
          );
          rechecks[2].callback();
          await _pumpUntilCondition(
            tester,
            () => !state.debugHasPendingPreloadWork,
            label: 'max_retries stops after 3 attempts',
          );
          expect(rechecks.length, 3);
          expect(decodedOrder, [0]);
          expect(readyCounts[1], isNull);
        });

        // C. Termination path 2: chapter change cancels recheck immediately
        await runRecheckScenario('chapter_change', (
          state,
          scheduler,
          decodedOrder,
          readyCounts,
          rechecks,
          ch1Urls,
          p1CacheKey,
        ) async {
          expect(rechecks[0].cancelled.value, isFalse);
          state.toChapter(2);
          await tester.pump();
          expect(rechecks[0].cancelled.value, isTrue);

          await _pumpUntilCondition(
            tester,
            () => !state.debugHasPendingPreloadWork,
            label: 'chapter 2 idle',
          );
          await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());

          // Unlocking & invoking stale callback must not reschedule or notify ch1_p1
          CacheManager().unlockKey(p1CacheKey);
          await tester.runAsync(
            () => CacheManager().writeCache(p1CacheKey, _kTinyPng),
          );
          final countBefore = rechecks.length;
          rechecks[0].callback();
          await tester.pump();
          expect(rechecks.length, countBefore);
          expect(readyCounts[1], isNull);
        });

        // D. Termination path 3: moving out of preload window cancels recheck
        await runRecheckScenario('window_exit', (
          state,
          scheduler,
          decodedOrder,
          readyCounts,
          rechecks,
          ch1Urls,
          p1CacheKey,
        ) async {
          expect(rechecks[0].cancelled.value, isFalse);
          state.toPage(4);
          await tester.pump();
          await _pumpUntilCondition(
            tester,
            () => rechecks[0].cancelled.value,
            label: 'recheck cancelled on window exit',
          );
          await _pumpUntilCondition(
            tester,
            () => !state.debugHasPendingPreloadWork,
            label: 'window_exit preload idle',
          );

          CacheManager().unlockKey(p1CacheKey);
          await tester.runAsync(
            () => CacheManager().writeCache(p1CacheKey, _kTinyPng),
          );
          final countBefore = rechecks.length;
          rechecks[0].callback();
          await tester.pump();
          expect(rechecks.length, countBefore);
          expect(readyCounts[1], isNull);
        }, pageCount: 5);

        // E. Termination path 4: Reader dispose cancels recheck
        await runRecheckScenario('dispose', (
          state,
          scheduler,
          decodedOrder,
          readyCounts,
          rechecks,
          ch1Urls,
          p1CacheKey,
        ) async {
          expect(rechecks[0].cancelled.value, isFalse);
          await _unmountReader(tester);
          expect(rechecks[0].cancelled.value, isTrue);
          final countBefore = rechecks.length;
          rechecks[0].callback();
          await tester.pump();
          expect(rechecks.length, countBefore);
        });
      },
    );

    testWidgets(
      'Stale cacheKey watcher for the same rawIndex does not mark a replaced imageKey target as ready',
      (tester) async {
        const sourceKey = 's2c_id_iso_src';
        const cid = 's2c_id_iso';
        appdata.settings['preloadImageCount'] = 1;
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );

        const url0 = 'https://img.test/iso_p0.png';
        const url1Old = 'https://img.test/iso_p1_old.png';
        const url1New = 'https://img.test/iso_p1_new.png';

        final oldGate = Completer<void>();
        final newGate = Completer<void>();
        final adapter = _ControllableImageHttpAdapter(
          onFetch: (options, _) async {
            final uri = options.uri.toString();
            if (uri == url1Old) {
              await oldGate.future;
            } else if (uri == url1New) {
              await newGate.future;
            }
            return ResponseBody(
              Stream<Uint8List>.value(_kTinyPng),
              200,
              headers: const {
                Headers.contentTypeHeader: <String>['image/png'],
              },
            );
          },
        );
        AppDio.testHttpClientAdapterFactory = () => adapter;

        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => const Res(<String>[url0, url1Old]),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final readyCounts = <int, int>{};
        debugOnPreloadRawPageReadyForOcr = (rawIndex, _, _) {
          readyCounts[rawIndex] = (readyCounts[rawIndex] ?? 0) + 1;
        };

        // Keep an independent foreground consumer on url1Old so url1Old remains in-flight
        // in ImageDownloader and resolves true even after preload switches rawIndex 1 to url1New.
        final fgOldFuture = ImageDownloader.consumeComicImage(
          imageKey: url1Old,
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
          kind: ImageConsumerKind.foreground,
        );
        final oldCacheKey = ImageDownloader.comicImageCacheKey(
          url1Old,
          sourceKey,
          cid,
          'ep1',
        );
        final newCacheKey = ImageDownloader.comicImageCacheKey(
          url1New,
          sourceKey,
          cid,
          'ep1',
        );
        await _pumpUntilCondition(
          tester,
          () => ImageDownloader.watchInFlightCompletion(oldCacheKey) != null,
          label: 'oldCacheKey in-flight',
        );

        final decodedOrder = <int>[];
        final fakeEngine = _FakeOcrEngine();
        final readerKey = GlobalKey<ReaderState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                key: readerKey,
                type: ComicType.fromKey(sourceKey),
                cid: cid,
                name: 'Identity Isolation Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async {
                  decodedOrder.add(task.identity.rawIndex);
                  return _fakePayload(task);
                },
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        final scheduler = state.debugOcrScheduler!;
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        expect(decodedOrder, [0]);

        // Replace rawIndex 1 with url1New in the same chapter/generation.
        state.setChapterImagesIfCurrent(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
          chapter: 1,
          data: const <String>[url0, url1New],
        );
        state.schedulePreload();
        await _pumpUntilCondition(
          tester,
          () => ImageDownloader.watchInFlightCompletion(newCacheKey) != null,
          label: 'newCacheKey in-flight',
        );

        // Complete old url1Old download: stale watcher must NOT mark rawIndex 1 ready!
        oldGate.complete();
        expect(await _pumpFutureWithTestLoop(tester, fgOldFuture), _kTinyPng);
        await tester.pump();
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        expect(readyCounts[1], isNull);
        expect(decodedOrder, [0]);

        // Now complete new url1New download: rawIndex 1 becomes ready and completes OCR once.
        newGate.complete();
        await _pumpUntilCondition(
          tester,
          () => decodedOrder.contains(1) && !state.debugHasPendingPreloadWork,
          label: 'newCacheKey triggers OCR for rawIndex 1',
        );
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        expect(readyCounts[1], 1);
        expect(decodedOrder, [0, 1]);

        await _unmountReader(tester);
      },
    );

    testWidgets(
      'Concurrent manualNormal and manualForce batches and priority upgrade settle each batch accurately without premature completion or hanging',
      (tester) async {
        const sourceKey = 's2c_conc_batch_src';
        const cid = 's2c_conc_batch';
        appdata.settings['preloadImageCount'] = 1;
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );
        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter();

        final urls = <String>[
          'https://img.test/cb_p0.png',
          'https://img.test/cb_p1.png',
          'https://img.test/cb_p2.png',
          'https://img.test/cb_p3.png',
        ];
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final recognizeGates = <Completer<OcrPageResult>>[];
        final fakeEngine = _FakeOcrEngine(
          onRecognize: (_, _) {
            final c = Completer<OcrPageResult>();
            recognizeGates.add(c);
            return c.future;
          },
        );
        final readerKey = GlobalKey<ReaderState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                key: readerKey,
                type: ComicType.fromKey(sourceKey),
                cid: cid,
                name: 'Concurrent Batch Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async => _fakePayload(task),
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        final scheduler = state.debugOcrScheduler!;

        // 1. Finish autoVisible(0), then catch autoPreload(1) in-flight.
        await _pumpUntilCondition(
          tester,
          () => recognizeGates.isNotEmpty,
          label: 'autoVisible(0) gate',
        );
        recognizeGates[0].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 5,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await _pumpUntilCondition(
          tester,
          () => recognizeGates.length >= 2,
          label: 'autoPreload(1) gate',
        );

        // Flip to page 2 (rawIndex 1), submit manualNormal(1) then manualForce(1) while autoPreload(1) is in-flight.
        // manualNormal(1) in pending queue upgrades to manualForce(1).
        state.toNextPage();
        await tester.pump();
        recordedMessages.clear();

        var normalUpgradeDone = false;
        var forceUpgradeDone = false;
        unawaited(
          state.recognizeCurrentVisiblePages(force: false).then((_) {
            normalUpgradeDone = true;
          }),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));

        unawaited(
          state.recognizeCurrentVisiblePages(force: true).then((_) {
            forceUpgradeDone = true;
          }),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));

        expect(
          scheduler.pendingTasks
              .where((t) => t.identity.rawIndex == 1)
              .single
              .priority,
          OcrTaskPriority.manualForce,
        );

        // Completing autoPreload(1) must not complete either manual batch.
        recognizeGates[1].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 6,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        expect(normalUpgradeDone, isFalse);
        expect(forceUpgradeDone, isFalse);
        expect(recordedMessages, isEmpty);

        // Upgraded manualForce(1) completes both manualNormal and manualForce batches accurately.
        await _pumpUntilCondition(
          tester,
          () => recognizeGates.length >= 3,
          label: 'upgraded manualForce(1) gate',
        );
        recognizeGates[2].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 42,
            lines: <OcrLine>[
              OcrLine(
                text: 'UPGRADED_FORCE',
                confidence: 0.99,
                bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
                quad: <List<double>>[
                  <double>[0.1, 0.1],
                  <double>[0.5, 0.1],
                  <double>[0.5, 0.2],
                  <double>[0.1, 0.2],
                ],
              ),
            ],
            ocrRevision: '3',
          ),
        );
        await _pumpUntilCondition(
          tester,
          () => normalUpgradeDone && forceUpgradeDone,
          label: 'upgraded manualNormal & manualForce both complete',
        );
        expect(recordedMessages.length, 2);
        expect(recordedMessages, everyElement(contains('1 行，42 ms')));

        // 2. Concurrent manualNormal(2) in-flight + manualForce(2) pending:
        // manualNormal finishes first -> normal2Done=true, force2Done stays false until manualForce(2) completes.
        appdata.settings.setOcrAutoRecognizeMode(OcrAutoRecognizeMode.off);
        await tester.pump();
        state.toNextPage();
        await tester.pump();
        recordedMessages.clear();

        var normal2Done = false;
        var force2Done = false;
        unawaited(
          state.recognizeCurrentVisiblePages(force: false).then((_) {
            normal2Done = true;
          }),
        );
        await _pumpUntilCondition(
          tester,
          () => recognizeGates.length >= 4,
          label: 'manualNormal(2) gate',
        );

        unawaited(
          state.recognizeCurrentVisiblePages(force: true).then((_) {
            force2Done = true;
          }),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));

        recognizeGates[3].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 15,
            lines: <OcrLine>[
              OcrLine(
                text: 'NORMAL_2',
                confidence: 0.99,
                bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
                quad: <List<double>>[
                  <double>[0.1, 0.1],
                  <double>[0.5, 0.1],
                  <double>[0.5, 0.2],
                  <double>[0.1, 0.2],
                ],
              ),
            ],
            ocrRevision: '3',
          ),
        );
        await _pumpUntilCondition(
          tester,
          () => normal2Done,
          label: 'manualNormal(2) finishes',
        );
        expect(force2Done, isFalse);
        expect(recordedMessages.single, contains('1 行，15 ms'));

        await _pumpUntilCondition(
          tester,
          () => recognizeGates.length >= 5,
          label: 'manualForce(2) gate',
        );
        recognizeGates[4].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 27,
            lines: <OcrLine>[
              OcrLine(
                text: 'FORCE_2',
                confidence: 0.99,
                bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
                quad: <List<double>>[
                  <double>[0.1, 0.1],
                  <double>[0.5, 0.1],
                  <double>[0.5, 0.2],
                  <double>[0.1, 0.2],
                ],
              ),
            ],
            ocrRevision: '3',
          ),
        );
        await _pumpUntilCondition(
          tester,
          () => force2Done,
          label: 'manualForce(2) finishes',
        );
        expect(recordedMessages.last, contains('1 行，27 ms'));

        // 3. Cross-page concurrent manualNormal(3) pending behind in-flight manualForce(2) + manualForce(1) priority preemption:
        recordedMessages.clear();
        var crossNormalDone = false;
        var crossForceDone = false;
        unawaited(
          state.recognizeCurrentVisiblePages(force: true).then((_) {
            // Keep page 2 busy in engine while queuing uncached page 3 (normal) and page 1 (force)
          }),
        );
        await _pumpUntilCondition(
          tester,
          () => recognizeGates.length >= 6,
          label: 'blocker gate for cross-page batch test',
        );

        state.toPage(4); // rawIndex 3 (uncached)
        await tester.pump();
        unawaited(
          state.recognizeCurrentVisiblePages(force: false).then((_) {
            crossNormalDone = true;
          }),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));

        state.toPage(2); // rawIndex 1
        await tester.pump();
        unawaited(
          state.recognizeCurrentVisiblePages(force: true).then((_) {
            crossForceDone = true;
          }),
        );
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));

        // Release blocker -> manualForce(1) runs before manualNormal(3)
        recognizeGates[5].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 3,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await _pumpUntilCondition(
          tester,
          () => recognizeGates.length >= 7,
          label: 'cross-page manualForce(1) gate',
        );
        recognizeGates[6].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 19,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await _pumpUntilCondition(
          tester,
          () => crossForceDone,
          label: 'cross-page manualForce(1) completes first',
        );
        expect(crossNormalDone, isFalse);

        await _pumpUntilCondition(
          tester,
          () => recognizeGates.length >= 8,
          label: 'cross-page manualNormal(0) gate',
        );
        recognizeGates[7].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 21,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await _pumpUntilCondition(
          tester,
          () => crossNormalDone,
          label: 'cross-page manualNormal(0) completes second',
        );

        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        await _unmountReader(tester);
      },
    );
  });
}
