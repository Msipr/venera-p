import 'dart:async';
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
          text: 'STAGE2D_LINE',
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

OcrDocument _buildOcrDoc({
  required String sourceKey,
  required String cid,
  required String eid,
  required List<int> rawIndices,
  String sourceLanguage = 'en-US',
  String textPrefix = 'CACHED',
}) {
  return OcrDocument(
    sourceKey: sourceKey,
    cid: cid,
    title: 'comic-$cid',
    sourceLanguage: sourceLanguage,
    ocrEngine: 'AppleVision',
    ocrRevision: '3',
    recognitionLevel: 'accurate',
    usesLanguageCorrection: true,
    recognitionLanguages: <String>[sourceLanguage],
    appVersion: 'test',
    chapters: <OcrChapter>[
      OcrChapter(
        eid: eid,
        pages: rawIndices
            .map(
              (rawIndex) => OcrPage(
                rawIndex: rawIndex,
                pageNumber: rawIndex + 1,
                imageKey: 'img_$rawIndex',
                imageWidth: 100,
                imageHeight: 140,
                sha256: 'sha_$rawIndex',
                elapsedMs: 10,
                lines: <OcrLine>[
                  OcrLine(
                    text: '${textPrefix}_$rawIndex',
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
            )
            .toList(),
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

OcrPageResult _pageResult(String label) => OcrPageResult(
  imageWidth: 100,
  imageHeight: 140,
  elapsedMs: 12,
  lines: <OcrLine>[
    OcrLine(
      text: label,
      confidence: 0.99,
      bounds: const OcrBounds(left: 0.1, top: 0.1, right: 0.8, bottom: 0.2),
      quad: const <List<double>>[
        <double>[0.1, 0.1],
        <double>[0.8, 0.1],
        <double>[0.8, 0.2],
        <double>[0.1, 0.2],
      ],
    ),
  ],
  ocrRevision: '3',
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
  int maxSteps = 200,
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
  int maxSteps = 200,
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

Future<ReaderState> _pumpReader(
  WidgetTester tester, {
  required String sourceKey,
  required String cid,
  required ComicChapters chapters,
  int initialChapter = 1,
  int initialPage = 1,
  OcrEngine? engine,
  OcrPageDecoder? decodePage,
  OcrTaskCacheChecker? checkCached,
  OcrDocumentCommitter? commitDocument,
}) async {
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
          name: 'Stage 2D Comic $cid',
          chapters: chapters,
          history: _makeHistory(sourceKey, cid),
          initialChapter: initialChapter,
          initialPage: initialPage,
          author: 'Author',
          tags: const [],
          debugOcrEngine: engine,
          debugOcrPageDecoder: decodePage,
          debugOcrCacheChecker: checkCached,
          debugOcrDocumentCommitter: commitDocument,
        ),
      ),
    ),
  );
  await _pumpUntilCondition(
    tester,
    () {
      final state = readerKey.currentState;
      return state != null &&
          !state.isLoading &&
          state.images != null &&
          state.images!.isNotEmpty;
    },
    label: 'reader images loaded',
  );
  await tester.pump();
  return readerKey.currentState!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final recordedMessages = <String>[];

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('venera_ocr_s2d_');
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
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async => false);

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

  setUp(() async {
    AppDio.testHttpClientAdapterFactory = null;
    ImageDownloader.cancelAllLoadingImages();
    _resetSettings();
    recordedMessages.clear();
    debugOnReaderOcrMessage = recordedMessages.add;
    debugOnPreloadRawPageReadyForOcr = null;
    debugForceEmptyVisibleRawIndicesForOcr = false;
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
  });

  group('Stage 2D Chapter Batch OCR', () {
    testWidgets(
      '1-3. Enumerates all physical pages with immutable snapshot, isolates paramHash caches, and completes immediately when all pages are cached',
      (tester) async {
        const sourceKey = 's2d_enum_src';
        const cid = 's2d_enum_c1';
        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter();

        // Set page filter so display screens skip first/last, while batch MUST enumerate all 4 physical pages.
        await tester.runAsync(
          () => appdata.settings.saveComicFilterConfig(
            comicId: cid,
            sourceKey: sourceKey,
            skipFront: 1,
            skipEnd: 1,
            hideFilteredInMultiPage: false,
            combinationFilterMode: 'strict',
          ),
        );

        final urls = <String>[
          'https://img.test/s2d_0.png',
          'https://img.test/s2d_1.png',
          'https://img.test/s2d_2.png',
          'https://img.test/s2d_3.png',
        ];
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final currentParamHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        final oldOptions = const OcrOptions(
          sourceLanguage: 'ja-JP',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
        );
        final oldParamHash = buildOcrParamHashFromOptions(oldOptions);
        expect(oldParamHash, isNot(currentParamHash));

        // Page 1 cached under current paramHash; Page 2 cached ONLY under old paramHash!
        await tester.runAsync(() async {
          await OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: currentParamHash,
            document: _buildOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndices: const [1],
              sourceLanguage: 'en-US',
            ),
          );
          await OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: oldParamHash,
            document: _buildOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndices: const [2],
              sourceLanguage: 'ja-JP',
            ),
          );
        });

        final decodedIndices = <int>[];
        final engine = _FakeOcrEngine();
        final state = await _pumpReader(
          tester,
          sourceKey: sourceKey,
          cid: cid,
          chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
          engine: engine,
          decodePage: (task) async {
            decodedIndices.add(task.identity.rawIndex);
            return _fakePayload(task);
          },
        );

        final batch = state.chapterBatchController;
        await _pumpFutureWithTestLoop(tester, batch.start());

        // Snapshot covers all 4 physical pages despite page filter.
        expect(batch.snapshot, isNotNull);
        expect(batch.snapshot!.totalRawPages, 4);
        expect(batch.snapshot!.imageKeys, urls);
        expect(batch.snapshot!.paramHash, currentParamHash);

        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        await tester.pump();

        expect(batch.status, OcrChapterBatchStatus.completed);
        expect(batch.progress, 1.0);
        expect(batch.totalCount, 4);
        expect(batch.cachedSkippedCount, 1);
        expect(batch.succeededCount, 3);
        expect(batch.failedCount, 0);
        expect(batch.pageStateAt(1)?.status, OcrChapterBatchPageStatus.cachedSkipped);
        // Page 2 had only old paramHash cache -> must be recognized under current paramHash!
        expect(decodedIndices, [0, 2, 3]);
        expect(engine.recognizeCount, 3);

        // Now all 4 pages are cached under current paramHash -> next batch run completes immediately without OCR.
        decodedIndices.clear();
        final prevRecognizeCount = engine.recognizeCount;
        await _pumpFutureWithTestLoop(tester, batch.start());
        expect(batch.status, OcrChapterBatchStatus.completed);
        expect(batch.cachedSkippedCount, 4);
        expect(batch.succeededCount, 0);
        expect(batch.failedCount, 0);
        expect(batch.progress, 1.0);
        expect(decodedIndices, isEmpty);
        expect(engine.recognizeCount, prevRecognizeCount);
        expect(state.debugOcrScheduler!.pendingTasks, isEmpty);

        await _unmountReader(tester);
      },
    );

    testWidgets(
      '4-6. Enforces priority ordering, preserves batchRunId across upgrades & auto-demotion, and isolates independent manual failure',
      (tester) async {
        const sourceKey = 's2d_prio_src';
        const cid = 's2d_prio_c1';
        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter();

        final urls = List<String>.generate(
          6,
          (i) => 'https://img.test/prio_$i.png',
        );
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        var controllerErrorCalls = 0;
        final wiredExecuted = <OcrScheduledTask>[];
        final wiredGates = <Completer<OcrPageResult>>[];
        final failSequenceNums = <int>{};
        late final OcrTaskScheduler wiredScheduler;
        late final OcrChapterBatchController wiredBatch;

        wiredScheduler = OcrTaskScheduler(
          readContext: () => const OcrSchedulerContext(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: 'hash_prio',
          ),
          isAutoRecognizeEnabled: () => true,
          isAutoPreloadEnabled: () => true,
          currentVisibleRawIndices: () => const {0},
          checkCached: (_) async => false,
          decodePage: (task) async => _fakePayload(task),
          recognizePage: (task, decoded) async {
            wiredExecuted.add(task);
            final c = Completer<OcrPageResult>();
            wiredGates.add(c);
            final res = await c.future;
            if (failSequenceNums.contains(task.sequence)) {
              throw PlatformException(code: 'ERR', message: 'forced fail');
            }
            return _buildOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndices: [task.identity.rawIndex],
              textPrefix: res.lines.first.text,
            );
          },
          commitDocument: (task, doc, shouldCommit) async {
            if (!shouldCommit()) return const OcrMergeOutcome.failure('aborted');
            return OcrMergeOutcome.success(doc);
          },
          onTaskStarted: (t) => wiredBatch.handleTaskStarted(t),
          onTaskPausedRequeued: (t) => wiredBatch.handleTaskPausedRequeued(t),
          onOverlayRefresh: (t, doc) => wiredBatch.handleTaskSucceeded(t, doc),
          onTaskSkippedCached: (t) => wiredBatch.handleTaskSkippedCached(t),
          onTaskFailure: (t, msg) {
            controllerErrorCalls++;
            wiredBatch.handleTaskFailed(t, msg);
          },
          onTaskError: (t, err, st) {
            controllerErrorCalls++;
            wiredBatch.handleTaskFailed(t, '$err');
          },
          canExecuteBatchTask: (t) => wiredBatch.canExecuteTask(t),
        );
        addTearDown(wiredScheduler.dispose);

        wiredBatch = OcrChapterBatchController(
          scheduler: wiredScheduler,
          readContext: () => const OcrSchedulerContext(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: 'hash_prio',
          ),
          readImages: () => urls,
          readChapterImagesVersion: () => 1,
          isChapterReady: () => true,
          isEngineAvailable: () => true,
          readCachedRawIndices: ({
            required ctx,
            required imageKeys,
            required generation,
            required globalEpoch,
            required chapterEpoch,
          }) async => const <int>{},
        );
        addTearDown(wiredBatch.dispose);

        // Pre-enqueue an independent manualNormal(5) BEFORE batch starts -> must NOT get batchRunId!
        wiredScheduler.scheduleManualPages([5], force: false);
        await _pumpUntilCondition(
          tester,
          () => wiredGates.length == 1,
          label: 'independent manualNormal(5) in flight',
        );
        expect(wiredExecuted[0].batchRunId, isNull);
        failSequenceNums.add(wiredExecuted[0].sequence);

        // Start batch for pages 0..5 while manualNormal(5) is in-flight.
        await _pumpFutureWithTestLoop(tester, wiredBatch.start());
        final runId = wiredBatch.batchRunId!;
        expect(runId, isNotEmpty);

        // Independent manualNormal(5) fails -> batch page 5 must NOT be marked failed!
        wiredGates[0].complete(_pageResult('FAIL'));
        await _pumpUntilCondition(
          tester,
          () => wiredGates.length == 2,
          label: 'batch page 0 starts after independent manual failure',
        );
        expect(controllerErrorCalls, 1);
        expect(wiredBatch.failedCount, 0);
        expect(wiredBatch.pageStateAt(5)?.status, OcrChapterBatchPageStatus.pending);

        // While page 0 (chapterBatch) is in-flight, trigger:
        // - autoVisible on page 1 (upgrades pending page 1)
        // - autoPreload on page 4 (upgrades pending page 4)
        // - manualNormal on page 2 (upgrades pending page 2)
        // - manualForce on page 3 (upgrades pending page 3)
        // - independent manualForce on page 0 (in-flight -> creates new independent task with batchRunId == null!)
        wiredScheduler.reconcileAutoTasks(
          visibleRawIndices: const [1],
          preloadRawIndices: const [4],
        );
        wiredScheduler.scheduleManualPages([0], force: true);
        wiredScheduler.scheduleManualPages([2], force: false);
        wiredScheduler.scheduleManualPages([3], force: true);

        final pendingMap = {
          for (final t in wiredScheduler.pendingTasks)
            '${t.identity.rawIndex}:${t.batchRunId ?? 'none'}': t,
        };
        expect(pendingMap['1:$runId']?.priority, OcrTaskPriority.autoVisible);
        expect(pendingMap['4:$runId']?.priority, OcrTaskPriority.autoPreload);
        expect(pendingMap['2:$runId']?.priority, OcrTaskPriority.manualNormal);
        expect(pendingMap['3:$runId']?.priority, OcrTaskPriority.manualForce);
        expect(pendingMap['0:none']?.priority, OcrTaskPriority.manualForce);
        expect(pendingMap['0:none']?.batchRunId, isNull);

        // Demote autoVisible(1) and autoPreload(4) via reconcileAutoTasks when user leaves page ->
        // must revert to chapterBatch retaining runId (NOT dropped!).
        wiredScheduler.reconcileAutoTasks(
          visibleRawIndices: const [],
          preloadRawIndices: const [],
        );
        final demoted1 = wiredScheduler.pendingTasks.firstWhere(
          (t) => t.identity.rawIndex == 1 && t.batchRunId == runId,
        );
        final demoted4 = wiredScheduler.pendingTasks.firstWhere(
          (t) => t.identity.rawIndex == 4 && t.batchRunId == runId,
        );
        expect(demoted1.priority, OcrTaskPriority.chapterBatch);
        expect(demoted4.priority, OcrTaskPriority.chapterBatch);

        // Re-upgrade page 1 to autoVisible so we also verify upgraded autoVisible completion belongs to runId.
        wiredScheduler.reconcileAutoTasks(
          visibleRawIndices: const [1],
          preloadRawIndices: const [],
        );

        // Make independent manualForce(0) fail -> must NOT mark batch page 0 failed!
        final indepManual0 = wiredScheduler.pendingTasks.firstWhere(
          (t) => t.identity.rawIndex == 0 && t.batchRunId == null,
        );
        failSequenceNums.add(indepManual0.sequence);

        // Complete in-flight chapterBatch(0) -> succeeded.
        wiredGates[1].complete(_pageResult('P0'));
        await _pumpUntilCondition(
          tester,
          () => wiredGates.length == 3,
          label: 'manualForce(0) starts first',
        );
        // Expected priority execution order after chapterBatch(0):
        // manualForce(0, null) -> manualForce(3, B1) -> manualNormal(2, B1) -> autoVisible(1, B1) -> chapterBatch(4, B1) -> chapterBatch(5, B1)
        expect(wiredExecuted[2].identity.rawIndex, 0);
        expect(wiredExecuted[2].priority, OcrTaskPriority.manualForce);
        expect(wiredExecuted[2].batchRunId, isNull);
        wiredGates[2].complete(_pageResult('INDEP_FAIL'));

        for (var idx = 3; idx < 8; idx++) {
          await _pumpUntilCondition(
            tester,
            () => wiredGates.length > idx,
            label: 'task $idx starts',
          );
          wiredGates[idx].complete(_pageResult('OK_$idx'));
        }

        await _pumpFutureWithTestLoop(tester, wiredScheduler.waitForIdle());

        final tailExecuted = wiredExecuted
            .skip(2)
            .map(
              (t) =>
                  '${t.identity.rawIndex}:${t.priority.name}:${t.batchRunId ?? 'null'}',
            )
            .toList();
        expect(tailExecuted.take(4).toList(), [
          '0:manualForce:null',
          '3:manualForce:$runId',
          '2:manualNormal:$runId',
          '1:autoVisible:$runId',
        ]);
        expect(tailExecuted.skip(4).toSet(), {
          '4:chapterBatch:$runId',
          '5:chapterBatch:$runId',
        });
        expect(wiredBatch.status, OcrChapterBatchStatus.completed);
        expect(wiredBatch.succeededCount, 6);
        expect(wiredBatch.failedCount, 0);
      },
    );

    testWidgets(
      '7-9. Pause releases batch image download lease without cancelling shared consumer, allows manual/auto tasks to run, and lets in-flight native OCR finish safely',
      (tester) async {
        const sourceKey = 's2d_pause_src';
        const cid = 's2d_pause_c1';
        final gate0 = Completer<void>();
        final gate1 = Completer<void>();

        AppDio.testHttpClientAdapterFactory = () => _ControllableImageHttpAdapter(
          onFetch: (options, _) async {
            final uri = options.uri.toString();
            if (uri.endsWith('/p0.png')) {
              await gate0.future;
            } else if (uri.endsWith('/p1.png')) {
              await gate1.future;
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

        final urls = <String>[
          'https://img.test/p0.png',
          'https://img.test/p1.png',
          'https://img.test/p2.png',
          'https://img.test/p3.png',
        ];
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final ocrGates = <int, Completer<OcrPageResult>>{};
        final recognizedPages = <int>[];
        final engine = _FakeOcrEngine(
          onRecognize: (bytes, options) async {
            final idx = recognizedPages.length;
            recognizedPages.add(idx);
            final c = Completer<OcrPageResult>();
            ocrGates[idx] = c;
            return c.future;
          },
        );

        final state = await _pumpReader(
          tester,
          sourceKey: sourceKey,
          cid: cid,
          chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
          engine: engine,
        );
        // Complete p0 image load so Reader's own display ComicImage finishes with p0,
        // while p1 stays gated for batch + shared consumer test.
        gate0.complete();
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));

        // Pre-cache p0 OCR so batch skips p0 and starts downloading p1 immediately.
        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        await tester.runAsync(() async {
          await OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            document: _buildOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndices: const [0],
            ),
          );
        });

        // Attach a sibling foreground consumer sharing p1 download!
        final siblingFuture = ImageDownloader.consumeComicImage(
          imageKey: urls[1],
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
          kind: ImageConsumerKind.foreground,
        );
        final p1CacheKey = ImageDownloader.comicImageCacheKey(
          urls[1],
          sourceKey,
          cid,
          'ep1',
        );
        await _pumpUntilCondition(
          tester,
          () => ImageDownloader.debugActiveConsumerCount(p1CacheKey) == 1,
          label: 'sibling foreground lease active on p1',
        );

        final batch = state.chapterBatchController;
        await _pumpFutureWithTestLoop(tester, batch.start());

        // Wait for batch to acquire its own lease on p1 (count becomes 2).
        await _pumpUntilCondition(
          tester,
          () => ImageDownloader.debugActiveConsumerCount(p1CacheKey) == 2,
          label: 'batch lease acquired on p1',
        );
        expect(batch.pageStateAt(1)?.status, OcrChapterBatchPageStatus.running);

        // Pause during download phase -> MUST release batch lease immediately (2 -> 1), keep sibling alive,
        // and return page 1 to pending (NOT failed)!
        batch.pause();
        expect(batch.status, OcrChapterBatchStatus.paused);
        expect(ImageDownloader.debugActiveConsumerCount(p1CacheKey), 1);

        await _pumpUntilCondition(
          tester,
          () => batch.pageStateAt(1)?.status == OcrChapterBatchPageStatus.pending,
          label: 'paused download page returns to pending',
        );
        expect(batch.failedCount, 0);

        // While paused, manual/auto tasks MUST still run without being blocked by paused batch!
        final scheduler = state.debugOcrScheduler!;
        scheduler.scheduleManualPages([2], force: false);
        await _pumpUntilCondition(
          tester,
          () => ocrGates.containsKey(0),
          label: 'manual task runs while batch is paused',
        );
        ocrGates[0]!.complete(_pageResult('MANUAL_2'));
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());

        // Sibling foreground download completes cleanly when gate1 opens.
        gate1.complete();
        expect(await _pumpFutureWithTestLoop(tester, siblingFuture), _kTinyPng);

        // Resume batch: p1 downloads & enters native OCR (ocrGates[1]).
        // Pause during native OCR -> p1 MUST finish and persist, while p3 does NOT start!
        batch.resume();
        await _pumpUntilCondition(
          tester,
          () => ocrGates.containsKey(1),
          label: 'p1 enters native OCR after resume',
        );
        batch.pause();
        expect(batch.status, OcrChapterBatchStatus.paused);

        ocrGates[1]!.complete(_pageResult('BATCH_1'));
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());
        expect(batch.pageStateAt(1)?.status, OcrChapterBatchPageStatus.succeeded);
        expect(batch.pageStateAt(2)?.status, OcrChapterBatchPageStatus.pending);
        expect(batch.pageStateAt(3)?.status, OcrChapterBatchPageStatus.pending);
        expect(ocrGates.containsKey(2), isFalse);

        // Confirm p1 persisted on disk:
        final p1Persisted = await tester.runAsync(
          () => OcrStorage.hasExactCachedPage(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            rawIndex: 1,
          ),
        );
        expect(p1Persisted, isTrue);

        // Resume -> p2 skipped via cache (since manual task wrote p2 while paused!), p3 runs and completes!
        batch.resume();
        await _pumpUntilCondition(
          tester,
          () => ocrGates.containsKey(2),
          label: 'p3 enters native OCR after p2 cache skip',
        );
        expect(
          batch.pageStateAt(2)?.status,
          OcrChapterBatchPageStatus.cachedSkipped,
        );
        ocrGates[2]!.complete(_pageResult('BATCH_3'));
        await _pumpFutureWithTestLoop(tester, scheduler.waitForIdle());

        expect(batch.status, OcrChapterBatchStatus.completed);
        expect(batch.succeededCount, 2); // p1, p3
        expect(batch.cachedSkippedCount, 2); // p0, p2
        expect(batch.failedCount, 0);

        await _unmountReader(tester);
      },
    );

    testWidgets(
      '10. Cancel blocks in-flight native OCR result from committing while preserving previously committed pages',
      (tester) async {
        const sourceKey = 's2d_cancel_src';
        const cid = 's2d_cancel_c1';
        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter();

        final urls = <String>[
          'https://img.test/c0.png',
          'https://img.test/c1.png',
          'https://img.test/c2.png',
        ];
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final ocrGates = <Completer<OcrPageResult>>[];
        final engine = _FakeOcrEngine(
          onRecognize: (_, _) {
            final c = Completer<OcrPageResult>();
            ocrGates.add(c);
            return c.future;
          },
        );

        final state = await _pumpReader(
          tester,
          sourceKey: sourceKey,
          cid: cid,
          chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
          engine: engine,
          decodePage: (task) async => _fakePayload(task),
        );
        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );

        final batch = state.chapterBatchController;
        await _pumpFutureWithTestLoop(tester, batch.start());

        // Complete page 0 so it commits to disk.
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 1,
          label: 'p0 in OCR',
        );
        ocrGates[0].complete(_pageResult('COMMITTED_P0'));
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 2,
          label: 'p1 in OCR',
        );

        // Cancel while p1 is inside native OCR!
        batch.cancel();
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        expect(state.debugOcrScheduler!.pendingTasks, isEmpty);

        // Native OCR for p1 returns after cancellation -> MUST NOT commit!
        ocrGates[1].complete(_pageResult('SHOULD_NOT_COMMIT_P1'));
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );

        final p0Cached = await tester.runAsync(
          () => OcrStorage.hasExactCachedPage(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            rawIndex: 0,
          ),
        );
        final p1Cached = await tester.runAsync(
          () => OcrStorage.hasExactCachedPage(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            rawIndex: 1,
          ),
        );
        expect(p0Cached, isTrue);
        expect(p1Cached, isFalse);
        expect(ocrGates.length, 2); // p2 never started
        expect(batch.succeededCount, 1);

        await _unmountReader(tester);
      },
    );

    testWidgets(
      '11-13. Single-page failure continues chapter, retries only failed pages, and skips pages cached by other tasks',
      (tester) async {
        const sourceKey = 's2d_retry_src';
        const cid = 's2d_retry_c1';
        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter();

        final urls = List<String>.generate(
          4,
          (i) => 'https://img.test/r_$i.png',
        );
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final failPages = <int>{1, 2};
        final decodedCalls = <int>[];
        final recognizeCalls = <int>[];
        var currentDecodingPage = -1;

        final engine = _FakeOcrEngine(
          onRecognize: (bytes, options) async {
            final idx = currentDecodingPage;
            recognizeCalls.add(idx);
            if (failPages.contains(idx)) {
              throw PlatformException(
                code: 'VISION_FAIL',
                message: 'bad page $idx',
              );
            }
            return _pageResult('OK_$idx');
          },
        );

        final state = await _pumpReader(
          tester,
          sourceKey: sourceKey,
          cid: cid,
          chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
          engine: engine,
          decodePage: (task) async {
            currentDecodingPage = task.identity.rawIndex;
            decodedCalls.add(task.identity.rawIndex);
            return _fakePayload(task);
          },
        );
        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );

        final batch = state.chapterBatchController;
        await _pumpFutureWithTestLoop(tester, batch.start());
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        await tester.pump();

        expect(batch.status, OcrChapterBatchStatus.completedWithErrors);
        expect(batch.progress, 1.0);
        expect(batch.settledCount, 4);
        expect(batch.succeededCount, 2); // 0, 3
        expect(batch.failedCount, 2); // 1, 2
        expect(batch.failedPages.map((p) => p.rawIndex).toList(), [1, 2]);
        expect(batch.pageStateAt(1)?.errorMessage, contains('bad page 1'));
        expect(decodedCalls, [0, 1, 2, 3]);

        // Externally write page 1 cache BEFORE retrying failed pages -> retry must skip page 1 as cachedSkipped,
        // and NEVER re-run already-succeeded pages 0 and 3!
        await tester.runAsync(() async {
          await OcrStorage.commitRecognizedChapterDocument(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
            expectedChapterEpoch: OcrStorage.chapterEpochFor(
              sourceKey,
              cid,
              'ep1',
            ),
            newDocument: _buildOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndices: const [1],
              textPrefix: 'EXTERNAL',
            ),
          );
        });

        failPages.clear();
        decodedCalls.clear();
        recognizeCalls.clear();

        await _pumpFutureWithTestLoop(tester, batch.retryFailedPages());
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        await tester.pump();

        expect(batch.status, OcrChapterBatchStatus.completed);
        expect(batch.succeededCount, 3); // 0, 2, 3
        expect(batch.cachedSkippedCount, 1); // 1
        expect(batch.failedCount, 0);
        expect(decodedCalls, [2]);
        expect(recognizeCalls, [2]);

        await _unmountReader(tester);
      },
    );

    testWidgets(
      '14-16. Invalidates old batch on chapter change, comic change, param change, cache clear, dispose, and image list refresh without miscommitting or leaking callbacks',
      (tester) async {
        const sourceKey = 's2d_inv_src';
        const cid1 = 's2d_inv_c1';
        const cid2 = 's2d_inv_c2';
        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter();

        final ch1Urls = ['https://img.test/ch1_0.png', 'https://img.test/ch1_1.png'];
        final ch1Refreshed = ['https://img.test/ch1_0_v2.png', 'https://img.test/ch1_1.png'];
        final ch2Urls = ['https://img.test/ch2_0.png', 'https://img.test/ch2_1.png'];

        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (cid, eid) async {
            if (eid == 'ep2') return Res(ch2Urls);
            return Res(ch1Urls);
          },
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final ocrGates = <Completer<OcrPageResult>>[];
        final engine = _FakeOcrEngine(
          onRecognize: (_, _) {
            final c = Completer<OcrPageResult>();
            ocrGates.add(c);
            return c.future;
          },
        );

        final readerKey = GlobalKey<ReaderState>();
        Future<void> pumpComic({
          required String cid,
          int chapter = 1,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: Reader(
                  key: readerKey,
                  type: ComicType.fromKey(sourceKey),
                  cid: cid,
                  name: 'Inv Comic $cid',
                  chapters: const ComicChapters(<String, String>{
                    'ep1': 'Ep 1',
                    'ep2': 'Ep 2',
                  }),
                  history: _makeHistory(sourceKey, cid),
                  initialChapter: chapter,
                  initialPage: 1,
                  author: 'Author',
                  tags: const [],
                  debugOcrEngine: engine,
                  debugOcrPageDecoder: (task) async => _fakePayload(task),
                ),
              ),
            ),
          );
          await _pumpUntilCondition(
            tester,
            () =>
                readerKey.currentState != null &&
                !readerKey.currentState!.isLoading &&
                (readerKey.currentState!.images?.isNotEmpty ?? false),
            label: 'reader ready for $cid ch$chapter',
          );
          await tester.pump();
        }

        await pumpComic(cid: cid1, chapter: 1);
        final state = readerKey.currentState!;
        final batch = state.chapterBatchController;
        final paramHash1 = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid1, sourceKey: sourceKey),
        );

        // (a) Chapter switch invalidates batch & blocks in-flight OCR commit:
        await _pumpFutureWithTestLoop(tester, batch.start());
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 1,
          label: 'ch1 batch in OCR',
        );
        expect(state.toNextChapter(), isTrue);
        await tester.pump();
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        ocrGates[0].complete(_pageResult('STALE_CH1'));
        await tester.pump();
        await _pumpUntilCondition(
          tester,
          () =>
              !state.isLoading &&
              state.eid == 'ep2' &&
              state.images != null &&
              state.images!.isNotEmpty &&
              state.images!.first == ch2Urls.first,
          label: 'ch2 loaded',
        );
        final ep1CachedAfterChSwitch = await tester.runAsync(
          () => OcrStorage.hasExactCachedPage(
            sourceKey: sourceKey,
            cid: cid1,
            eid: 'ep1',
            paramHash: paramHash1,
            rawIndex: 0,
          ),
        );
        expect(ep1CachedAfterChSwitch, isFalse);

        // (b) Same-chapter image list refresh (same count, changed imageKey) invalidates batch & blocks commit:
        expect(state.toPrevChapter(), isTrue);
        await tester.pump();
        await _pumpUntilCondition(
          tester,
          () =>
              !state.isLoading &&
              state.eid == 'ep1' &&
              state.images != null &&
              state.images!.isNotEmpty &&
              state.images!.first == ch1Urls.first,
          label: 'back to ep1',
        );
        await _pumpFutureWithTestLoop(tester, batch.start());
        final runIdBeforeRefresh = batch.batchRunId!;
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 2,
          label: 'ep1 batch in OCR before refresh',
        );
        state.setChapterImagesIfCurrent(
          sourceKey: sourceKey,
          cid: cid1,
          eid: 'ep1',
          chapter: 1,
          data: ch1Refreshed,
        );
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        ocrGates[1].complete(_pageResult('STALE_IMAGE_REFRESH'));
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        final cachedAfterImgRefresh = await tester.runAsync(
          () => OcrStorage.hasExactCachedPage(
            sourceKey: sourceKey,
            cid: cid1,
            eid: 'ep1',
            paramHash: paramHash1,
            rawIndex: 0,
          ),
        );
        expect(cachedAfterImgRefresh, isFalse);

        // (c) Parameter change invalidates batch and does NOT auto-restart:
        await _pumpFutureWithTestLoop(tester, batch.start());
        final runIdBeforeParam = batch.batchRunId!;
        expect(runIdBeforeParam, isNot(runIdBeforeRefresh));
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 3,
          label: 'batch in OCR before param change',
        );
        appdata.settings['ocrSourceLanguage'] = 'ja-JP';
        state.onOcrSettingChangedFromUi('ocrSourceLanguage');
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        ocrGates[2].complete(_pageResult('STALE_PARAM'));
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        expect(batch.status, OcrChapterBatchStatus.cancelled);

        // (d) Chapter cache clear & Global cache clear invalidate batch:
        await _pumpFutureWithTestLoop(tester, batch.start());
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 4,
          label: 'batch in OCR before chapter clear',
        );
        await _pumpFutureWithTestLoop(
          tester,
          OcrStorage.clearChapterCache(sourceKey: sourceKey, cid: cid1, eid: 'ep1'),
        );
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        ocrGates[3].complete(_pageResult('STALE_CH_CLEAR'));

        await _pumpFutureWithTestLoop(tester, batch.start());
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 5,
          label: 'batch in OCR before global clear',
        );
        await _pumpFutureWithTestLoop(tester, OcrStorage.clearAllCache());
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        ocrGates[4].complete(_pageResult('STALE_GLOBAL_CLEAR'));

        // (e) Old batchRunId late callbacks must not pollute new batch:
        await _pumpFutureWithTestLoop(tester, batch.start());
        final newRunId = batch.batchRunId!;
        expect(newRunId, isNot(runIdBeforeParam));
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 6,
          label: 'new batch running',
        );
        final staleTask = OcrScheduledTask(
          identity: OcrTaskIdentity(
            sourceKey: sourceKey,
            cid: cid1,
            eid: 'ep1',
            rawIndex: 0,
            paramHash: buildOcrParamHashFromOptions(
              readReaderOcrOptions(cid: cid1, sourceKey: sourceKey),
            ),
            generation: state.debugOcrScheduler!.generation,
          ),
          priority: OcrTaskPriority.chapterBatch,
          bypassCache: false,
          globalCacheEpoch: OcrStorage.globalCacheEpoch,
          chapterEpoch: OcrStorage.chapterEpochFor(sourceKey, cid1, 'ep1'),
          sequence: 999,
          batchRunId: runIdBeforeParam,
        );
        batch.handleTaskFailed(staleTask, 'stale error');
        batch.handleTaskSkippedCached(staleTask);
        expect(batch.failedCount, 0);
        expect(batch.cachedSkippedCount, 0);

        // (f) Comic switch via didUpdateWidget invalidates batch safely without setState-during-build:
        await pumpComic(cid: cid2, chapter: 1);
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        ocrGates[5].complete(_pageResult('STALE_COMIC_SWITCH'));
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );

        // (g) Dispose while batch is running invalidates cleanly:
        state.setChapterImagesIfCurrent(
          sourceKey: sourceKey,
          cid: cid2,
          eid: 'ep1',
          chapter: 1,
          data: ch1Urls,
        );
        await tester.pump();
        await _pumpFutureWithTestLoop(tester, batch.start());
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 7,
          label: 'batch running before dispose',
        );
        await _unmountReader(tester);
        expect(batch.isDisposed, isTrue);
        ocrGates[6].complete(_pageResult('STALE_DISPOSE'));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      },
    );

    testWidgets(
      '17. Reader OCR menu triggers non-blocking batch UI, allows page turning, scrolling, overlay switching, and opens progress details sheet',
      (tester) async {
        const sourceKey = 's2d_ui_src';
        const cid = 's2d_ui_c1';
        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter();

        final urls = <String>[
          'https://img.test/ui_0.png',
          'https://img.test/ui_1.png',
          'https://img.test/ui_2.png',
        ];
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final ocrGates = <Completer<OcrPageResult>>[];
        final engine = _FakeOcrEngine(
          onRecognize: (_, _) {
            final c = Completer<OcrPageResult>();
            ocrGates.add(c);
            return c.future;
          },
        );

        final state = await _pumpReader(
          tester,
          sourceKey: sourceKey,
          cid: cid,
          chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
          engine: engine,
          decodePage: (task) async => _fakePayload(task),
        );

        // Open toolbar, then reader settings OCR advanced area:
        final scaffoldState = tester.state(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_ReaderScaffold',
          ),
        ) as dynamic;
        scaffoldState.openOrClose();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // OCR actions live in reader settings bottom advanced area.
        appdata.settings['preloadImageCount'] = 1;
        scaffoldState.openSetting();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('reader_ocr_expand_toggle')),
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(
          find.byKey(const ValueKey('reader_ocr_expand_toggle')),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('reader_ocr_action_chapter_batch')),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('整章批量 OCR'), findsOneWidget);
        expect(find.text('批量任务进度 / 详情'), findsOneWidget);

        // Tap batch -> non-blocking! Starts batch and shows status pill.
        await tester.tap(
          find.byKey(const ValueKey('reader_ocr_action_chapter_batch')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 1,
          label: 'UI batch p0 started',
        );
        await tester.pump();
        // Dismiss settings sidebar to reveal the batch status bar.
        await tester.tapAt(const Offset(10, 300));
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(const ValueKey('ocr_batch_status_bar')), findsOneWidget);
        expect(find.textContaining('批量 OCR 0/3'), findsOneWidget);

        // Close toolbar, then verify status bar pause/resume buttons and page turning work without blocking:
        scaffoldState.openOrClose();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.byKey(const ValueKey('ocr_batch_pause_button')));
        await tester.pump();
        expect(state.chapterBatchController.status, OcrChapterBatchStatus.paused);
        expect(find.byKey(const ValueKey('ocr_batch_resume_button')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('ocr_batch_resume_button')));
        await tester.pump();
        expect(state.chapterBatchController.status, OcrChapterBatchStatus.running);

        // While batch is running, user can still flip pages & switch OCR overlay mode!
        expect(state.page, 1);
        expect(state.toNextPage(), isTrue);
        await tester.pump();
        expect(state.page, 2);

        await _pumpFutureWithTestLoop(tester, state.setOcrOverlayMode(1));
        expect(readEffectiveOcrOverlayMode(cid, sourceKey), 1);
        expect(state.chapterBatchController.isActive, isTrue);

        // Complete p0, fail p1, complete p2:
        ocrGates[0].complete(_pageResult('UI_P0'));
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 2,
          label: 'UI batch p1 started',
        );
        await tester.pump();
        expect(find.textContaining('批量 OCR 1/3'), findsOneWidget);

        ocrGates[1].completeError(
          PlatformException(code: 'E_P1', message: 'ui p1 error'),
        );
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 3,
          label: 'UI batch p2 started',
        );
        ocrGates[2].complete(_pageResult('UI_P2'));
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        await tester.pump();

        expect(find.textContaining('失败 1'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('ocr_batch_retry_button')),
          findsOneWidget,
        );

        // Open Progress / Details BottomSheet by tapping status bar:
        await tester.tap(find.byKey(const ValueKey('ocr_batch_status_bar')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(
          find.byKey(const ValueKey('ocr_batch_details_sheet')),
          findsOneWidget,
        );
        expect(find.textContaining('总进度：3 / 3 页'), findsOneWidget);
        expect(find.text('成功识别：2'), findsOneWidget);
        expect(find.text('缓存跳过：0'), findsOneWidget);
        expect(find.text('失败：1'), findsOneWidget);
        expect(find.text('待处理：0'), findsOneWidget);
        expect(find.textContaining('ui p1 error'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('ocr_batch_sheet_retry_button')),
          findsOneWidget,
        );

        // Tap '仅重试失败页面' inside BottomSheet -> retries ONLY page 1 and transitions to completed!
        await tester.tap(
          find.byKey(const ValueKey('ocr_batch_sheet_retry_button')),
        );
        await tester.pump();
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 4,
          label: 'UI retry p1 started',
        );
        ocrGates[3].complete(_pageResult('UI_P1_RETRY_OK'));
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        await tester.pump();

        expect(find.text('已完成'), findsOneWidget);
        expect(find.text('成功识别：3'), findsOneWidget);
        expect(find.text('失败：0'), findsOneWidget);

        // Close sheet, switch to continuous mode and verify scrolling & cancel work while batch runs:
        Navigator.of(App.rootNavigatorKey.currentContext!).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await _pumpFutureWithTestLoop(tester, OcrStorage.clearAllCache());
        appdata.settings['readerMode'] = 'continuousTopToBottom';
        state.mode = ReaderMode.continuousTopToBottom;
        state.update();
        await tester.pump();
        await _pumpUntilCondition(
          tester,
          () => !state.isLoading && (state.images?.isNotEmpty ?? false),
          label: 'continuous mode loaded',
        );

        unawaited(state.chapterBatchController.start());
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length == 5,
          label: 'continuous mode batch running',
        );
        await tester.pump();
        expect(state.toNextPage(), isTrue);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('ocr_batch_cancel_button')));
        await tester.pump();
        expect(
          state.chapterBatchController.status,
          OcrChapterBatchStatus.cancelled,
        );
        ocrGates[4].complete(_pageResult('CANCELLED_CONT'));
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );

        await _unmountReader(tester);
      },
    );

    testWidgets(
      '18. Pause during decode checkpoint and cancel during commitDocument shouldCommit guard protect against stale writes',
      (tester) async {
        const sourceKey = 's2d_chk_src';
        const cid = 's2d_chk_c1';
        AppDio.testHttpClientAdapterFactory = () =>
            _ControllableImageHttpAdapter();

        final urls = <String>[
          'https://img.test/chk_0.png',
          'https://img.test/chk_1.png',
        ];
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final decodeGate = Completer<void>();
        final commitEnterGate = Completer<void>();
        final commitProceedGate = Completer<void>();
        var decodeCalls = 0;
        var recognizeCalls = 0;
        var commitCalls = 0;
        var shouldCommitInsideCommitter = true;

        final state = await _pumpReader(
          tester,
          sourceKey: sourceKey,
          cid: cid,
          chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
          engine: _FakeOcrEngine(
            onRecognize: (_, _) async {
              recognizeCalls++;
              return _pageResult('CHK_OK');
            },
          ),
          decodePage: (task) async {
            decodeCalls++;
            if (decodeCalls == 1) {
              await decodeGate.future;
            }
            return _fakePayload(task);
          },
          commitDocument: (task, doc, shouldCommit) async {
            commitCalls++;
            if (!commitEnterGate.isCompleted) {
              commitEnterGate.complete();
            }
            await commitProceedGate.future;
            shouldCommitInsideCommitter = shouldCommit();
            if (!shouldCommitInsideCommitter) {
              return const OcrMergeOutcome.failure('cancelled during commit');
            }
            return OcrMergeOutcome.success(doc);
          },
        );

        final batch = state.chapterBatchController;
        await _pumpFutureWithTestLoop(tester, batch.start());

        // Pause WHILE page 0 is in decodePage -> when decodeGate resolves, decode checkpoint must
        // return page 0 to pending WITHOUT calling recognizePage!
        await _pumpUntilCondition(
          tester,
          () => decodeCalls == 1,
          label: 'p0 in decodePage',
        );
        batch.pause();
        decodeGate.complete();
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        expect(recognizeCalls, 0);
        expect(batch.status, OcrChapterBatchStatus.paused);
        expect(batch.pageStateAt(0)?.status, OcrChapterBatchPageStatus.pending);
        expect(batch.failedCount, 0);

        // Resume -> page 0 enters commitDocument; cancel RIGHT INSIDE commitDocument -> shouldCommit() returns false!
        batch.resume();
        await _pumpFutureWithTestLoop(tester, commitEnterGate.future);
        batch.cancel();
        commitProceedGate.complete();
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        expect(commitCalls, 1);
        expect(shouldCommitInsideCommitter, isFalse);
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        expect(batch.succeededCount, 0);

        await _unmountReader(tester);
      },
    );

    testWidgets(
      '19. Coexists with Stage 2C visibleAndPreload, cancels download lease cleanly without touching shared consumer, and rejects length-shrunk image refresh',
      (tester) async {
        const sourceKey = 's2d_s2c_mix_src';
        const cid = 's2d_s2c_mix_c1';
        appdata.settings['preloadImageCount'] = 1;
        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );

        final gate0 = Completer<void>();
        final gate2 = Completer<void>();
        AppDio.testHttpClientAdapterFactory = () => _ControllableImageHttpAdapter(
          onFetch: (options, _) async {
            final uri = options.uri.toString();
            if (uri.endsWith('/m0.png')) {
              await gate0.future;
            } else if (uri.endsWith('/m2.png')) {
              await gate2.future;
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

        final urls = <String>[
          'https://img.test/m0.png',
          'https://img.test/m1.png',
          'https://img.test/m2.png',
          'https://img.test/m3.png',
        ];
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(urls),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final ocrGates = <Completer<OcrPageResult>>[];
        final engine = _FakeOcrEngine(
          onRecognize: (_, _) {
            final c = Completer<OcrPageResult>();
            ocrGates.add(c);
            return c.future;
          },
        );

        final state = await _pumpReader(
          tester,
          sourceKey: sourceKey,
          cid: cid,
          chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
          engine: engine,
        );
        gate0.complete();
        await _pumpUntilCondition(
          tester,
          () => ocrGates.isNotEmpty,
          label: 'autoVisible(0) in OCR',
        );
        ocrGates[0].complete(_pageResult('AUTO_0'));
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length >= 2,
          label: 'autoPreload(1) in OCR',
        );
        ocrGates[1].complete(_pageResult('PRELOAD_1'));
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );

        // Attach sibling foreground consumer on m2.png, then start chapter batch:
        final siblingM2 = ImageDownloader.consumeComicImage(
          imageKey: urls[2],
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
          kind: ImageConsumerKind.foreground,
        );
        final m2CacheKey = ImageDownloader.comicImageCacheKey(
          urls[2],
          sourceKey,
          cid,
          'ep1',
        );
        await _pumpUntilCondition(
          tester,
          () => ImageDownloader.debugActiveConsumerCount(m2CacheKey) == 1,
          label: 'sibling m2 lease active',
        );

        final batch = state.chapterBatchController;
        await _pumpFutureWithTestLoop(tester, batch.start());

        // m0 and m1 were already cached by Stage 2C autoVisible/autoPreload!
        expect(batch.cachedSkippedCount, 2);

        // Wait for batch to acquire lease on m2 (active consumers == 2):
        await _pumpUntilCondition(
          tester,
          () => ImageDownloader.debugActiveConsumerCount(m2CacheKey) == 2,
          label: 'batch lease on m2 active',
        );

        // reconcileAutoTasks runs while batch is active -> MUST preserve remaining batch task(s):
        state.debugOcrScheduler!.reconcileAutoTasks(
          visibleRawIndices: const [0],
          preloadRawIndices: const [1],
        );
        expect(
          state.debugOcrScheduler!.pendingTasks.any(
            (t) =>
                t.priority == OcrTaskPriority.chapterBatch &&
                t.batchRunId == batch.batchRunId &&
                t.identity.rawIndex == 3,
          ),
          isTrue,
        );

        // Cancel during download -> immediately releases batch lease (2 -> 1), sibling finishes when gate2 opens,
        // and Stage 2C autoVisible task stays intact while batch tasks are cleared!
        batch.cancel();
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        expect(ImageDownloader.debugActiveConsumerCount(m2CacheKey), 1);
        expect(
          state.debugOcrScheduler!.pendingTasks.where(
            (t) => t.batchRunId == batch.batchRunId,
          ),
          isEmpty,
        );
        expect(
          state.debugOcrScheduler!.pendingTasks.any(
            (t) =>
                t.priority == OcrTaskPriority.autoVisible &&
                t.identity.rawIndex == 0,
          ),
          isTrue,
        );

        gate2.complete();
        expect(await _pumpFutureWithTestLoop(tester, siblingM2), _kTinyPng);

        // Verify length-shrunk image refresh invalidates a fresh batch cleanly:
        await _pumpFutureWithTestLoop(tester, batch.start());
        await _pumpUntilCondition(
          tester,
          () => ocrGates.length >= 3,
          label: 'batch m2 in OCR before shrink',
        );
        state.setChapterImagesIfCurrent(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
          chapter: 1,
          data: urls.take(1).toList(),
        );
        expect(batch.status, OcrChapterBatchStatus.cancelled);
        ocrGates[2].complete(_pageResult('SHRUNK_STALE'));
        await _pumpFutureWithTestLoop(
          tester,
          state.debugOcrScheduler!.waitForIdle(),
        );
        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        final m2Persisted = await tester.runAsync(
          () => OcrStorage.hasExactCachedPage(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            rawIndex: 2,
          ),
        );
        expect(m2Persisted, isFalse);

        await _unmountReader(tester);
      },
    );
  });
}
