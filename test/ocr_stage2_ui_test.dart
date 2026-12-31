import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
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
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/settings/settings_page.dart';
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

class _FakeImageHttpAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody(
      Stream.value(_kTinyPng),
      200,
      headers: const {
        Headers.contentTypeHeader: <String>['image/png'],
      },
    );
  }
}

class _SyncTestImageProvider extends ImageProvider<_SyncTestImageProvider> {
  const _SyncTestImageProvider(this.image);

  final ui.Image image;

  @override
  Future<_SyncTestImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_SyncTestImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _SyncTestImageProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture<ImageInfo>(ImageInfo(image: image.clone())),
  );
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
      elapsedMs: 12,
      lines: <OcrLine>[
        OcrLine(
          text: 'FAKE_OCR_LINE',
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

OcrDocument _makeOcrDoc({
  required String sourceKey,
  required String cid,
  required String eid,
  required int rawIndex,
  required String text,
  String sourceLanguage = 'en-US',
}) {
  return OcrDocument(
    sourceKey: sourceKey,
    cid: cid,
    title: 'Test Comic',
    sourceLanguage: sourceLanguage,
    ocrEngine: 'AppleVision',
    ocrRevision: '3',
    recognitionLevel: 'accurate',
    usesLanguageCorrection: true,
    recognitionLanguages: <String>[sourceLanguage],
    appVersion: '1.0.0',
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
                confidence: 0.98,
                bounds: const OcrBounds(
                  left: 0.1,
                  top: 0.1,
                  right: 0.9,
                  bottom: 0.25,
                ),
                quad: const <List<double>>[
                  <double>[0.1, 0.1],
                  <double>[0.9, 0.1],
                  <double>[0.9, 0.25],
                  <double>[0.1, 0.25],
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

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

void _resetReaderSettingsState() {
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

History _makeHistory(String sourceKey, String cid) {
  return History.fromMap(<String, dynamic>{
    'type': ComicType.fromKey(sourceKey).value,
    'time': DateTime.now().millisecondsSinceEpoch,
    'title': 'Test Comic $cid',
    'subtitle': 'Author',
    'cover': 'https://example.com/cover.png',
    'ep': 1,
    'page': 1,
    'id': cid,
    'readEpisode': <String>['1'],
    'max_page': 4,
  });
}

Future<void> _pumpUntilSchedulerIdle(
  WidgetTester tester,
  OcrTaskScheduler scheduler,
) {
  return _pumpFutureWithTestLoop(
    tester,
    scheduler.waitForIdle(),
    label: 'scheduler waitForIdle',
  );
}

Future<void> _pumpFutureWithTestLoop<T>(
  WidgetTester tester,
  Future<T> future, {
  Duration pumpDuration = Duration.zero,
  String label = 'future',
}) async {
  var done = false;
  Object? error;
  StackTrace? stack;
  unawaited(
    future.then<void>(
      (_) => done = true,
      onError: (Object e, StackTrace s) {
        error = e;
        stack = s;
        done = true;
      },
    ),
  );
  var guard = 0;
  while (!done) {
    guard++;
    if (guard > 200) {
      throw StateError('Timed out waiting for $label');
    }
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(pumpDuration);
  }
  if (error != null) {
    Error.throwWithStackTrace(error!, stack!);
  }
}

Future<void> _flushOcrStorageQueue(WidgetTester tester) async {
  Future<OcrMergeOutcome> enqueueBarrier() {
    return OcrStorage.commitRecognizedChapterDocument(
      sourceKey: '__flush__',
      cid: '__flush__',
      eid: '__flush__',
      paramHash: '__flush__',
      expectedGlobalEpoch: -1,
      expectedChapterEpoch: -1,
      newDocument: _makeOcrDoc(
        sourceKey: '__flush__',
        cid: '__flush__',
        eid: '__flush__',
        rawIndex: 0,
        text: 'FLUSH',
      ),
    );
  }

  await _pumpFutureWithTestLoop(
    tester,
    enqueueBarrier(),
    label: 'flush OcrStorage queue',
  );
  // Hand OcrStorage._storageQueueTail back to an outer-zone completed future
  // before exiting the FakeAsync test zone.
  await tester.runAsync(enqueueBarrier);
}

Future<void> _flushAppdataSave(WidgetTester tester) async {
  // Run inside the same FakeAsync test zone as widget callbacks so any
  // in-flight appdata.saveData() finishes cleanly without zone deadlock.
  await _pumpFutureWithTestLoop(
    tester,
    appdata.saveData(false),
    pumpDuration: const Duration(milliseconds: 20),
    label: 'flush appdata.saveData',
  );
}

Future<void> _unmountWidgetTree(
  WidgetTester tester, {
  bool drainReaderInitDelay = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: App.rootNavigatorKey,
      builder: (context, child) => WindowFrame(child ?? const SizedBox()),
      home: const Scaffold(body: SizedBox.shrink()),
    ),
  );
  // ReaderState.initState and _ReaderScaffoldState.initState schedule literal
  // 200ms FakeAsync timers (outside our 2-file scope); advance virtual clock
  // past them if Reader was mounted, plus one zero-tick pump for Duration.zero.
  if (drainReaderInitDelay) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await tester.pump();
  await _flushOcrStorageQueue(tester);
  await _flushAppdataSave(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late List<String> sampleFileUrls;
  late ui.Image syncTestImage;

  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 10, 10),
      Paint()..color = Colors.white,
    );
    syncTestImage = await recorder.endRecording().toImage(10, 10);
    tempDir = await Directory.systemTemp.createTemp('venera_ocr_s2_ui_');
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

    AppDio.testHttpClientAdapterFactory = () => _FakeImageHttpAdapter();
    sampleFileUrls = List<String>.generate(
      6,
      (i) => 'https://img.test/page_$i.png',
    );

    _resetReaderSettingsState();
    await HistoryManager().init();
    HistoryManager().clearHistory();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    DataSync();
  });

  tearDownAll(() async {
    AppDio.testHttpClientAdapterFactory = null;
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
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          null,
        );
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
    syncTestImage.dispose();
    App.isInitialized = false;
  });

  final recordedOcrMessages = <String>[];

  setUp(() async {
    _resetReaderSettingsState();
    recordedOcrMessages.clear();
    debugOnReaderOcrMessage = recordedOcrMessages.add;
    OcrStorage.debugSelectChapterReadCount = 0;
    final ocrRoot = Directory(p.join(App.dataPath, 'ocr'));
    if (ocrRoot.existsSync()) {
      ocrRoot.deleteSync(recursive: true);
    }
    await OcrStorage.clearAllCache();
  });

  tearDown(() {
    debugOnReaderOcrMessage = null;
  });

  group('P0: Core Reader OCR Integration & Lifecycle', () {
    testWidgets(
      'P0.1: ocrAutoRecognize disabled performs zero cache/decode/recognize calls and preserves page turning',
      (tester) async {
        const sourceKey = 'ocr_s2_p0_1_src';
        const cid = 'comic_p0_1';
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(sampleFileUrls.take(4).toList()),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        var cacheChecks = 0;
        var decodes = 0;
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
                name: 'P0.1 Comic',
                chapters: const ComicChapters(<String, String>{
                  'ep1': 'Chapter 1',
                  'ep2': 'Chapter 2',
                }),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrCacheChecker: (task) async {
                  cacheChecks++;
                  return false;
                },
                debugOcrPageDecoder: (task) async {
                  decodes++;
                  return OcrDecodedPagePayload(
                    imageKey: 'img_${task.identity.rawIndex}',
                    bytes: _kTinyPng,
                    sha256: 'sha_${task.identity.rawIndex}',
                    flutterWidth: 100,
                    flutterHeight: 140,
                  );
                },
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        expect(state.images?.length, 4);
        expect(state.page, 1);

        expect(state.toNextPage(), isTrue);
        await tester.pump();
        expect(state.page, 2);

        expect(state.toPage(4), isTrue);
        await tester.pump();
        expect(state.page, 4);

        expect(state.toPrevPage(), isTrue);
        await tester.pump();
        expect(state.page, 3);

        expect(state.toNextChapter(), isTrue);
        await tester.pump();
        await tester.pump();
        expect(state.chapter, 2);

        await tester.runAsync(
          () => state.debugOcrScheduler!.waitForIdle(),
        );

        expect(OcrStorage.debugSelectChapterReadCount, 0);
        expect(cacheChecks, 0);
        expect(decodes, 0);
        expect(fakeEngine.recognizeCount, 0);
        final ocrRoot = Directory(p.join(App.dataPath, 'ocr'));
        expect(ocrRoot.existsSync(), isFalse);

        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P0.2a: Gallery mode never guesses [0] before first layout and schedules true visible screen once ready',
      (tester) async {
        const sourceKey = 'ocr_s2_p0_2a_src';
        const cid = 'comic_p0_2a';
        appdata.settings['ocrAutoRecognize'] = true;
        await tester.runAsync(
          () => appdata.settings.setSkipFrontPages(cid, sourceKey, 1),
        );

        final loadCompleter = Completer<Res<List<String>>>();
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) => loadCompleter.future,
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final recognizedRawIndices = <int>[];
        var decodeCount = 0;
        final fakeEngine = _FakeOcrEngine(
          onRecognize: (bytes, options) async => const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 5,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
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
                name: 'P0.2a Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async {
                  decodeCount++;
                  recognizedRawIndices.add(task.identity.rawIndex);
                  return OcrDecodedPagePayload(
                    imageKey: 'img_${task.identity.rawIndex}',
                    bytes: _kTinyPng,
                    sha256: 'sha_${task.identity.rawIndex}',
                    flutterWidth: 100,
                    flutterHeight: 140,
                  );
                },
              ),
            ),
          ),
        );

        await tester.pump();
        // Still loading chapter images: must not guess [0].
        expect(decodeCount, 0);
        expect(fakeEngine.recognizeCount, 0);
        expect(readerKey.currentState!.debugOcrScheduler!.pendingCount, 0);

        // Complete chapter image load; visible screen 1 maps to rawIndex 1 (skipFront=1).
        loadCompleter.complete(Res(sampleFileUrls.take(4).toList()));
        await tester.pump();
        await tester.pump();
        await _pumpUntilSchedulerIdle(
          tester,
          readerKey.currentState!.debugOcrScheduler!,
        );
        await tester.pump();

        expect(recognizedRawIndices, equals(<int>[1]));
        expect(decodeCount, 1);
        expect(fakeEngine.recognizeCount, 1);

        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P0.2b: Continuous mode waits for real viewport itemPositions and never guesses [0]',
      (tester) async {
        const sourceKey = 'ocr_s2_p0_2b_src';
        const cid = 'comic_p0_2b';
        appdata.settings['readerMode'] = 'continuousTopToBottom';
        appdata.settings['ocrAutoRecognize'] = true;
        await tester.runAsync(
          () => appdata.settings.setSkipFrontPages(cid, sourceKey, 1),
        );

        final loadCompleter = Completer<Res<List<String>>>();
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) => loadCompleter.future,
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final scheduledRawIndices = <int>[];
        final fakeEngine = _FakeOcrEngine();
        final readerKey = GlobalKey<ReaderState>();

        tester.view.physicalSize = const Size(400, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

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
                name: 'P0.2b Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async {
                  scheduledRawIndices.add(task.identity.rawIndex);
                  return OcrDecodedPagePayload(
                    imageKey: 'img_${task.identity.rawIndex}',
                    bytes: _kTinyPng,
                    sha256: 'sha_${task.identity.rawIndex}',
                    flutterWidth: 100,
                    flutterHeight: 140,
                  );
                },
              ),
            ),
          ),
        );

        await tester.pump();
        expect(scheduledRawIndices, isEmpty);

        loadCompleter.complete(Res(sampleFileUrls.take(4).toList()));
        await tester.pump();
        await tester.pump();
        await tester.pump();
        await _pumpUntilSchedulerIdle(
          tester,
          readerKey.currentState!.debugOcrScheduler!,
        );
        await tester.pump();

        expect(scheduledRawIndices, isNotEmpty);
        expect(scheduledRawIndices, isNot(contains(0)));
        expect(scheduledRawIndices.first, 1);

        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P0.3: Chapter switch invalidates in-flight OCR so old chapter result never commits; dispose safely drops late work',
      (tester) async {
        const sourceKey = 'ocr_s2_p0_3_src';
        const cid = 'comic_p0_3';
        final ep2PagesLoaded = Completer<void>();
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, eid) async {
            if (eid == 'ep2' && !ep2PagesLoaded.isCompleted) {
              ep2PagesLoaded.complete();
            }
            return Res(sampleFileUrls.take(3).toList());
          },
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final ep1Started = Completer<void>();
        final ep2Started = Completer<void>();
        final ep1Gate = Completer<OcrPageResult>();
        final ep2Gate = Completer<OcrPageResult>();
        var callIndex = 0;
        final fakeEngine = _FakeOcrEngine(
          onRecognize: (bytes, options) {
            callIndex++;
            if (callIndex == 1) {
              if (!ep1Started.isCompleted) ep1Started.complete();
              return ep1Gate.future;
            }
            if (!ep2Started.isCompleted) ep2Started.complete();
            return ep2Gate.future;
          },
        );
        var commitCount = 0;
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
                name: 'P0.3 Comic',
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
                debugOcrPageDecoder: (task) async => OcrDecodedPagePayload(
                  imageKey: 'img_${task.identity.rawIndex}',
                  bytes: _kTinyPng,
                  sha256: 'sha_${task.identity.rawIndex}',
                  flutterWidth: 100,
                  flutterHeight: 140,
                ),
                debugOcrDocumentCommitter: (task, doc, shouldCommit) async {
                  commitCount++;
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
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        final manualFuture1 = state.recognizeCurrentVisiblePages();
        await _pumpFutureWithTestLoop(
          tester,
          ep1Started.future,
          label: 'ep1 recognize start',
        );
        expect(fakeEngine.recognizeCount, 1);

        // Switch to Chapter 2 while ep1 recognition is still in flight.
        expect(state.toChapter(2), isTrue);
        await tester.pump();
        await _pumpFutureWithTestLoop(
          tester,
          ep2PagesLoaded.future,
          label: 'ep2 chapter load',
        );
        await tester.pump();
        await tester.pump();
        expect(!state.isLoading && state.eid == 'ep2', isTrue);

        // Late ep1 result resolves AFTER switching to ep2.
        ep1Gate.complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 9,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await _pumpFutureWithTestLoop(tester, manualFuture1);
        await _pumpUntilSchedulerIdle(tester, state.debugOcrScheduler!);
        await tester.pump();

        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        expect(
          await tester.runAsync(
            () => OcrStorage.readExactPageDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              paramHash: paramHash,
            ),
          ),
          isNull,
        );
        expect(
          await tester.runAsync(
            () => OcrStorage.readExactPageDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep2',
              paramHash: paramHash,
            ),
          ),
          isNull,
        );
        expect(commitCount, 0);

        // Now start ep2 task and dispose Reader before ep2 completes.
        final manualFuture2 = state.recognizeCurrentVisiblePages();
        await _pumpFutureWithTestLoop(
          tester,
          ep2Started.future,
          label: 'ep2 recognize start',
        );
        expect(fakeEngine.recognizeCount, 2);

        final scheduler = state.debugOcrScheduler!;
        await _unmountWidgetTree(tester);
        expect(scheduler.isDisposed, isTrue);

        ep2Gate.complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 9,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await _pumpFutureWithTestLoop(tester, manualFuture2);
        await _pumpUntilSchedulerIdle(tester, scheduler);
        await tester.pump();

        expect(commitCount, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'P0.4: Toggling ocrAutoRecognize does not cancel running manual task; paramHash change and cache clear invalidate stale work',
      (tester) async {
        const sourceKey = 'ocr_s2_p0_4_src';
        const cid = 'comic_p0_4';
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(sampleFileUrls.take(3).toList()),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final gates = <Completer<OcrPageResult>>[];
        final gateCreatedSignals = <Completer<void>>[
          Completer<void>(),
          Completer<void>(),
          Completer<void>(),
        ];
        final fakeEngine = _FakeOcrEngine(
          onRecognize: (_, _) {
            final idx = gates.length;
            final c = Completer<OcrPageResult>();
            gates.add(c);
            if (idx < gateCreatedSignals.length &&
                !gateCreatedSignals[idx].isCompleted) {
              gateCreatedSignals[idx].complete();
            }
            return c.future;
          },
        );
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
                name: 'P0.4 Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async => OcrDecodedPagePayload(
                  imageKey: 'img_${task.identity.rawIndex}',
                  bytes: _kTinyPng,
                  sha256: 'sha_${task.identity.rawIndex}',
                  flutterWidth: 100,
                  flutterHeight: 140,
                ),
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        final genBefore = state.debugOcrScheduler!.generation;

        // 1. Start manual task and toggle ocrAutoRecognizeMode while running.
        final manualFuture1 = state.recognizeCurrentVisiblePages();
        await _pumpFutureWithTestLoop(
          tester,
          gateCreatedSignals[0].future,
          label: 'P0.4 gate 1',
        );
        expect(gates.length, 1);

        appdata.settings.setOcrAutoRecognizeMode(
          OcrAutoRecognizeMode.visibleAndPreload,
        );
        appdata.settings.setOcrAutoRecognizeMode(OcrAutoRecognizeMode.off);
        await tester.pump();
        expect(state.debugOcrScheduler!.generation, genBefore);

        gates[0].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 8,
            lines: <OcrLine>[
              OcrLine(
                text: 'MANUAL_SURVIVED',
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
        await _pumpFutureWithTestLoop(tester, manualFuture1);
        await _pumpUntilSchedulerIdle(tester, state.debugOcrScheduler!);
        await tester.pump();

        final hashEn = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        final savedEn = await tester.runAsync(
          () => OcrStorage.readExactPageDocument(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: hashEn,
          ),
        );
        expect(
          savedEn?.chapters.single.pages.single.lines.single.text,
          'MANUAL_SURVIVED',
        );

        // 2. paramHash change invalidates in-flight force task.
        final manualFuture2 = state.recognizeCurrentVisiblePages(force: true);
        await _pumpFutureWithTestLoop(
          tester,
          gateCreatedSignals[1].future,
          label: 'P0.4 gate 2',
        );
        expect(gates.length, 2);

        final genBeforeParamChange = state.debugOcrScheduler!.generation;
        appdata.settings['ocrSourceLanguage'] = 'ja-JP';
        await tester.pump();
        expect(
          state.debugOcrScheduler!.generation,
          greaterThan(genBeforeParamChange),
        );

        gates[1].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 8,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await _pumpFutureWithTestLoop(tester, manualFuture2);
        await _pumpUntilSchedulerIdle(tester, state.debugOcrScheduler!);

        final hashJa = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        expect(
          await tester.runAsync(
            () => OcrStorage.readExactPageDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              paramHash: hashJa,
            ),
          ),
          isNull,
        );

        // 3. Cache clear invalidates in-flight task.
        final manualFuture3 = state.recognizeCurrentVisiblePages(force: true);
        await _pumpFutureWithTestLoop(
          tester,
          gateCreatedSignals[2].future,
          label: 'P0.4 gate 3',
        );
        expect(gates.length, 3);

        await _pumpFutureWithTestLoop(
          tester,
          state.clearCurrentChapterOcrCache(),
        );
        gates[2].complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 8,
            lines: <OcrLine>[],
            ocrRevision: '3',
          ),
        );
        await _pumpFutureWithTestLoop(tester, manualFuture3);
        await _pumpUntilSchedulerIdle(tester, state.debugOcrScheduler!);

        expect(
          await tester.runAsync(
            () => OcrStorage.readExactPageDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              paramHash: hashJa,
            ),
          ),
          isNull,
        );

        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P0.5: ComicImage _loadOcrOverlay guards version/context/epoch and filters strictly by matching chapter eid',
      (tester) async {
        const sourceKey = 'ocr_s2_p0_5_src';
        const cid = 'comic_p0_5';
        appdata.settings['ocrOverlayMode'] = 1;
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(sampleFileUrls.take(2).toList()),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final selectGates = <Completer<OcrSelection?>>[];
        final requestedEids = <String>[];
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
                name: 'P0.5 Comic',
                chapters: const ComicChapters(<String, String>{
                  'ep1': 'Ep 1',
                  'ep2': 'Ep 2',
                }),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();

        // Inject ComicImage under _ReaderScaffold (inside ReaderState's tree)
        final state = readerKey.currentState!;
        final scaffoldCtx = tester
            .state(
              find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_ReaderScaffold',
              ),
            )
            .context;
        final overlayHostKey = GlobalKey();
        final entry = OverlayEntry(
          builder: (_) => SizedBox(
            key: overlayHostKey,
            width: 120,
            height: 160,
            child: ComicImage(
              image: _SyncTestImageProvider(syncTestImage),
              rawIndex: 0,
              debugOcrSelectChapter: ({
                required sourceKey,
                required cid,
                required eid,
                required paramHash,
              }) {
                requestedEids.add(eid);
                final c = Completer<OcrSelection?>();
                selectGates.add(c);
                return c.future;
              },
            ),
          ),
        );
        Overlay.of(scaffoldCtx).insert(entry);

        // Pump past Future.delayed(Duration.zero) inside _loadOcrOverlay
        await tester.pump();
        await tester.pump(Duration.zero);
        expect(requestedEids, equals(<String>['ep1']));
        expect(selectGates.length, 1);

        // Switch chapter to ep2 while ep1 selectChapter is still pending
        expect(state.toChapter(2), isTrue);
        await tester.pump();
        await tester.pump(Duration.zero);
        expect(requestedEids, equals(<String>['ep1', 'ep2']));
        expect(selectGates.length, 2);

        // Resolve ep2 with a multi-chapter doc containing BOTH ep1 (at rawIndex 0) and ep2 (at rawIndex 0)
        final multiDocEp2 = OcrDocument(
          sourceKey: sourceKey,
          cid: cid,
          title: 'Multi',
          sourceLanguage: 'en-US',
          ocrEngine: 'AppleVision',
          ocrRevision: '3',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
          appVersion: '1.0.0',
          chapters: <OcrChapter>[
            OcrChapter(
              eid: 'ep1',
              pages: <OcrPage>[
                _makeOcrDoc(
                  sourceKey: sourceKey,
                  cid: cid,
                  eid: 'ep1',
                  rawIndex: 0,
                  text: 'WRONG_EP1_LINE',
                ).chapters.single.pages.single,
              ],
            ),
            OcrChapter(
              eid: 'ep2',
              pages: <OcrPage>[
                _makeOcrDoc(
                  sourceKey: sourceKey,
                  cid: cid,
                  eid: 'ep2',
                  rawIndex: 0,
                  text: 'RIGHT_EP2_LINE',
                ).chapters.single.pages.single,
              ],
            ),
          ],
        );
        selectGates[1].complete(
          OcrSelection(
            document: multiDocEp2,
            file: File(p.join(tempDir.path, 'dummy.json')),
            paramHash: 'h',
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();

        // Now resolve stale ep1 request AFTER ep2 already settled
        selectGates[0].complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'STALE_EP1_LINE',
            ),
            file: File(p.join(tempDir.path, 'dummy1.json')),
            paramHash: 'h',
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();

        final painters = tester
            .widgetList<CustomPaint>(
              find.descendant(
                of: find.byKey(overlayHostKey),
                matching: find.byType(CustomPaint),
              ),
            )
            .map((w) => w.painter)
            .whereType<OcrOverlayPainter>()
            .toList();
        expect(painters.length, 1);
        expect(painters.single.page.lines.single.text, 'RIGHT_EP2_LINE');

        entry.remove();
        await tester.pump();
        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P0.6: _OcrResultsSheet clears old results immediately on context switch, coalesces notifications, guards stale loads, and is safe after dispose',
      (tester) async {
        const sourceKey = 'ocr_s2_p0_6_src';
        const cid = 'comic_p0_6';
        var currentCtx = const OcrSchedulerContext(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
          paramHash: 'hash_a',
        );
        final ctxNotifier = ValueNotifier<int>(0);
        addTearDown(ctxNotifier.dispose);

        final selectCalls = <String>[];
        final gates = <Completer<OcrSelection?>>[];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: buildTestOcrResultsSheet(
                readContext: () => currentCtx,
                contextListenable: ctxNotifier,
                readVisibleRawIndices: () => const <int>{0},
                selectChapter: ({
                  required sourceKey,
                  required cid,
                  required eid,
                  required paramHash,
                }) {
                  selectCalls.add('$eid@$paramHash');
                  final c = Completer<OcrSelection?>();
                  gates.add(c);
                  return c.future;
                },
              ),
            ),
          ),
        );

        await tester.pump();
        expect(selectCalls, equals(<String>['ep1@hash_a']));
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Complete initial ep1 load
        gates[0].complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'EP1_PANEL_TEXT',
            ),
            file: File(p.join(tempDir.path, 'p1.json')),
            paramHash: 'hash_a',
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();
        expect(find.text('EP1_PANEL_TEXT'), findsOneWidget);

        // Switch context to ep2 and fire BOTH contextListenable and ocrOverlayChangedNotifier synchronously.
        currentCtx = const OcrSchedulerContext(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep2',
          paramHash: 'hash_a',
        );
        ctxNotifier.value++;
        notifyOcrOverlayChanged();

        // Immediately clears old ep1 text and enters loading state; coalesces into 1 selectChapter call.
        await tester.pump();
        expect(find.text('EP1_PANEL_TEXT'), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(selectCalls, equals(<String>['ep1@hash_a', 'ep2@hash_a']));

        // Trigger a paramHash change while ep2@hash_a is still pending
        currentCtx = const OcrSchedulerContext(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep2',
          paramHash: 'hash_b',
        );
        ctxNotifier.value++;
        await tester.pump();
        expect(
          selectCalls,
          equals(<String>['ep1@hash_a', 'ep2@hash_a', 'ep2@hash_b']),
        );

        // Resolve newest request ep2@hash_b first
        gates[2].complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep2',
              rawIndex: 0,
              text: 'EP2_HASH_B_TEXT',
            ),
            file: File(p.join(tempDir.path, 'p2b.json')),
            paramHash: 'hash_b',
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();
        expect(find.text('EP2_HASH_B_TEXT'), findsOneWidget);

        // Resolve stale ep2@hash_a late -> must be dropped
        gates[1].complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep2',
              rawIndex: 0,
              text: 'STALE_EP2_HASH_A',
            ),
            file: File(p.join(tempDir.path, 'p2a.json')),
            paramHash: 'hash_a',
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();
        expect(find.text('EP2_HASH_B_TEXT'), findsOneWidget);
        expect(find.text('STALE_EP2_HASH_A'), findsNothing);

        // Trigger one more reload and dispose sheet before it resolves
        notifyOcrOverlayChanged();
        await tester.pump();
        expect(gates.length, 4);

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
        );
        await tester.pump();

        gates[3].complete(null);
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('P1: Ordering, Force, Isolation & Settings Scopes', () {
    test('P1.1a: extractOrderedUniqueRawIndicesFromScreens preserves order without sorting', () {
      final screens = <DisplayScreen>[
        const DisplayScreen(<int>[-1, 99]),
        DisplayScreen.fromFragments(const <DisplayScreenFragment>[
          DisplayScreenFragment(rawImageIndex: 3, subPageIndex: 0),
          DisplayScreenFragment(rawImageIndex: 1, subPageIndex: 0),
          DisplayScreenFragment(rawImageIndex: 3, subPageIndex: 1),
          DisplayScreenFragment(rawImageIndex: 2, subPageIndex: 0),
        ]),
      ];
      expect(
        extractOrderedUniqueRawIndicesFromScreens(screens, totalImages: 5),
        equals(<int>[3, 1, 2]),
      );
    });

    testWidgets(
      'P1.1b: Double-page RTL/LTR with preload does not mix preload pages into OCR',
      (tester) async {
        const sourceKey = 'ocr_s2_p1_1b_src';
        const cid = 'comic_p1_1b';
        appdata.settings['readerMode'] = 'galleryRightToLeft';
        appdata.settings['readerScreenPicNumberForPortrait'] = 2;
        appdata.settings['readerScreenPicNumberForLandscape'] = 2;
        appdata.settings['preloadImageCount'] = 3;
        appdata.settings['ocrAutoRecognize'] = true;

        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(sampleFileUrls.take(5).toList()),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final recognizedIndices = <int>[];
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
                name: 'P1.1b Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async {
                  recognizedIndices.add(task.identity.rawIndex);
                  return OcrDecodedPagePayload(
                    imageKey: 'img_${task.identity.rawIndex}',
                    bytes: _kTinyPng,
                    sha256: 'sha_${task.identity.rawIndex}',
                    flutterWidth: 100,
                    flutterHeight: 140,
                  );
                },
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();
        await _pumpUntilSchedulerIdle(
          tester,
          readerKey.currentState!.debugOcrScheduler!,
        );
        await tester.pump();

        // Screen 1 has raw indices [0, 1]; preload pages 2, 3, 4 must NOT be recognized.
        expect(recognizedIndices, equals(<int>[0, 1]));

        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P1.2: Manual recognize precheck prevents race on chapter/param change and force=true re-runs only visible pages while preserving other pages',
      (tester) async {
        const sourceKey = 'ocr_s2_p1_2_src';
        const cid = 'comic_p1_2';
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(sampleFileUrls.take(3).toList()),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        // Pre-seed cache with page 0 and page 1 in ep1
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            document: OcrDocument(
              sourceKey: sourceKey,
              cid: cid,
              title: 'P1.2',
              sourceLanguage: 'en-US',
              ocrEngine: 'AppleVision',
              ocrRevision: '3',
              recognitionLevel: 'accurate',
              usesLanguageCorrection: true,
              recognitionLanguages: const <String>['en-US'],
              appVersion: '1.0.0',
              chapters: <OcrChapter>[
                OcrChapter(
                  eid: 'ep1',
                  pages: <OcrPage>[
                    _makeOcrDoc(
                      sourceKey: sourceKey,
                      cid: cid,
                      eid: 'ep1',
                      rawIndex: 0,
                      text: 'OLD_PAGE_0',
                    ).chapters.single.pages.single,
                    _makeOcrDoc(
                      sourceKey: sourceKey,
                      cid: cid,
                      eid: 'ep1',
                      rawIndex: 1,
                      text: 'KEEP_PAGE_1',
                    ).chapters.single.pages.single,
                  ],
                ),
              ],
            ),
          ),
        );

        final fakeEngine = _FakeOcrEngine(
          onRecognize: (_, _) async => const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 7,
            lines: <OcrLine>[
              OcrLine(
                text: 'FORCED_PAGE_0',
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
          ),
        );
        Completer<bool>? precheckGate;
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
                name: 'P1.2 Comic',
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
                debugOcrPageDecoder: (task) async => OcrDecodedPagePayload(
                  imageKey: 'img_${task.identity.rawIndex}',
                  bytes: _kTinyPng,
                  sha256: 'sha_${task.identity.rawIndex}',
                  flutterWidth: 100,
                  flutterHeight: 140,
                ),
                debugOcrCacheChecker: (task) {
                  final gate = precheckGate;
                  if (gate != null) {
                    return gate.future;
                  }
                  return OcrStorage.hasExactCachedPage(
                    sourceKey: task.identity.sourceKey,
                    cid: task.identity.cid,
                    eid: task.identity.eid,
                    paramHash: task.identity.paramHash,
                    rawIndex: task.identity.rawIndex,
                  );
                },
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;

        // 1. force=false hits exact cache -> zero Vision calls
        await _pumpFutureWithTestLoop(
          tester,
          state.recognizeCurrentVisiblePages(),
        );
        expect(fakeEngine.recognizeCount, 0);

        // 2. force=true bypasses cache only for page 0, preserving page 1
        await _pumpFutureWithTestLoop(
          tester,
          state.recognizeCurrentVisiblePages(force: true),
        );
        expect(fakeEngine.recognizeCount, 1);

        final updatedDoc = await tester.runAsync(
          () => OcrStorage.readExactPageDocument(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
          ),
        );
        final pages = updatedDoc!.chapters.single.pages;
        expect(
          pages.firstWhere((p) => p.rawIndex == 0).lines.single.text,
          'FORCED_PAGE_0',
        );
        expect(
          pages.firstWhere((p) => p.rawIndex == 1).lines.single.text,
          'KEEP_PAGE_1',
        );

        // 3. Precheck race: switch chapter while precheck is awaiting -> must not schedule
        final raceGate = Completer<bool>();
        precheckGate = raceGate;
        final racedFuture = state.recognizeCurrentVisiblePages();
        await tester.pump();
        expect(state.toChapter(2), isTrue);
        await tester.pump();
        raceGate.complete(false);
        precheckGate = null;
        await _pumpFutureWithTestLoop(tester, racedFuture);
        await _pumpUntilSchedulerIdle(tester, state.debugOcrScheduler!);

        expect(fakeEngine.recognizeCount, 1);
        expect(state.debugOcrScheduler!.pendingCount, 0);

        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P1.3: Clearing OCR cache never touches TranslationStorage or translationOverlayChangedNotifier',
      (tester) async {
        const sourceKey = 'ocr_s2_p1_3_src';
        const cid = 'comic_p1_3';
        final source = _makeTestSource(
          key: sourceKey,
          loadPages: (_, _) async => Res(sampleFileUrls.take(2).toList()),
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'OCR_TO_CLEAR',
            ),
          ),
        );
        await tester.runAsync(
          () => TranslationStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            ocrParamHash: paramHash,
            document: const TranslationDocument(
              schemaVersion: 1,
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              ocrParamHash: 'placeholder',
              pages: <TranslationPage>[],
            ).letCopyWithHash(paramHash),
          ),
        );

        var translationNotifies = 0;
        void onTrans() => translationNotifies++;
        translationOverlayChangedNotifier.addListener(onTrans);
        addTearDown(
          () => translationOverlayChangedNotifier.removeListener(onTrans),
        );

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
                name: 'P1.3 Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        await tester.runAsync(
          () => readerKey.currentState!.clearCurrentChapterOcrCache(),
        );
        expect(
          await tester.runAsync(
            () => OcrStorage.readExactPageDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              paramHash: paramHash,
            ),
          ),
          isNull,
        );
        final intactTrans1 = await tester.runAsync(
          () => TranslationStorage.readDocument(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            ocrParamHash: paramHash,
          ),
        );
        expect(intactTrans1, isNotNull);
        expect(translationNotifies, 0);

        // Global OCR clear also preserves translation
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'OCR_GLOBAL_CLEAR',
            ),
          ),
        );
        await tester.runAsync(() => OcrStorage.clearAllCache());
        expect(
          await tester.runAsync(
            () => OcrStorage.readExactPageDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              paramHash: paramHash,
            ),
          ),
          isNull,
        );
        final intactTrans2 = await tester.runAsync(
          () => TranslationStorage.readDocument(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            ocrParamHash: paramHash,
          ),
        );
        expect(intactTrans2, isNotNull);
        expect(translationNotifies, 0);

        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P1.4: ReaderSettings ocrAutoRecognizeMode selector aligns with global, device, and comic-specific scopes without writing legacy key',
      (tester) async {
        appdata.settings['preloadImageCount'] = 4;
        const comicId = 'scope_comic';
        const sourceKey = 'scope_src';

        Finder findAutoOcrTile() => find.widgetWithText(
          ListTile,
          'Auto-recognize OCR on page view',
        );

        Future<void> selectAutoOcrOption(String optionLabel) async {
          await tester.scrollUntilVisible(
            findAutoOcrTile(),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(findAutoOcrTile());
          await tester.pumpAndSettle();
          await tester.tap(findAutoOcrTile());
          await tester.pumpAndSettle();
          await tester.tap(find.text(optionLabel).last);
          await tester.pumpAndSettle();
          await _flushAppdataSave(tester);
        }

        // 1. Global scope
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: ReaderSettings())),
        );
        await tester.pumpAndSettle();
        await selectAutoOcrOption('Current visible + preloaded pages');
        expect(
          appdata.settings.getOcrAutoRecognizeMode(),
          OcrAutoRecognizeMode.visibleAndPreload,
        );
        expect(appdata.settings['ocrAutoRecognize'], isFalse);

        // 2. Device-specific scope
        appdata.settings.setEnabledDeviceSpecificSettings(true);
        appdata.settings.setDeviceReaderSetting(
          'ocrAutoRecognizeMode',
          OcrAutoRecognizeMode.off.wireName,
        );
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: ReaderSettings())),
        );
        await tester.pumpAndSettle();
        await selectAutoOcrOption('Current visible pages');
        expect(
          appdata.settings.getDeviceOcrAutoRecognizeMode(),
          OcrAutoRecognizeMode.visibleOnly,
        );
        // Changing global via direct raw assignment does not override device scope.
        appdata.settings['ocrAutoRecognizeMode'] =
            OcrAutoRecognizeMode.off.wireName;
        expect(
          appdata.settings.getDeviceOcrAutoRecognizeMode(),
          OcrAutoRecognizeMode.visibleOnly,
        );

        // 3. Comic-specific scope
        appdata.settings.setEnabledComicSpecificSettings(
          comicId,
          sourceKey,
          true,
        );
        appdata.settings.setReaderSetting(
          comicId,
          sourceKey,
          'ocrAutoRecognizeMode',
          OcrAutoRecognizeMode.off.wireName,
        );
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: ReaderSettings(comicId: comicId, comicSource: sourceKey),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await selectAutoOcrOption('Current visible + preloaded pages');
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: comicId,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.visibleAndPreload,
        );

        // Turning comic-specific back to off does not overwrite device scope
        await selectAutoOcrOption('Off (Manual only)');
        expect(
          appdata.settings.getOcrAutoRecognizeMode(
            comicId: comicId,
            sourceKey: sourceKey,
          ),
          OcrAutoRecognizeMode.off,
        );
        expect(
          appdata.settings.getDeviceOcrAutoRecognizeMode(),
          OcrAutoRecognizeMode.visibleOnly,
        );
        await _unmountWidgetTree(tester, drainReaderInitDelay: false);
      },
    );
  });

  group('P2: Results Sheet Cache Invalidation, Correlation & Error Handling', () {
    testWidgets(
      'P2.1: Clear start/during/completion invalidates panel immediately, blocks stale resurrection, avoids duplicate selectChapter, and isolates unrelated manual OCR',
      (tester) async {
        const sourceKeyA = 'ocr_s2_p2_1_src_a';
        const cidA = 'comic_p2_1_a';
        const sourceKeyB = 'ocr_s2_p2_1_src_b';
        const cidB = 'comic_p2_1_b';

        ComicSourceManager().add(
          _makeTestSource(
            key: sourceKeyA,
            loadPages: (_, _) async => Res(sampleFileUrls.take(3).toList()),
          ),
        );
        ComicSourceManager().add(
          _makeTestSource(
            key: sourceKeyB,
            loadPages: (_, _) async => Res(sampleFileUrls.take(2).toList()),
          ),
        );
        addTearDown(() {
          ComicSourceManager().remove(sourceKeyA);
          ComicSourceManager().remove(sourceKeyB);
        });

        final paramHashA = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cidA, sourceKey: sourceKeyA),
        );
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKeyA,
            cid: cidA,
            eid: 'ep1',
            paramHash: paramHashA,
            document: _makeOcrDoc(
              sourceKey: sourceKeyA,
              cid: cidA,
              eid: 'ep1',
              rawIndex: 0,
              text: 'OLD_EP1_TEXT',
            ),
          ),
        );

        final manualBStarted = Completer<void>();
        final manualBGate = Completer<OcrPageResult>();
        final engineB = _FakeOcrEngine(
          onRecognize: (_, _) {
            if (!manualBStarted.isCompleted) manualBStarted.complete();
            return manualBGate.future;
          },
        );

        final readerKeyA = GlobalKey<ReaderState>();
        final readerKeyB = GlobalKey<ReaderState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) =>
                WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: Reader(
                      key: readerKeyA,
                      type: ComicType.fromKey(sourceKeyA),
                      cid: cidA,
                      name: 'P2.1 Comic A',
                      chapters: const ComicChapters(<String, String>{
                        'ep1': 'Ep 1',
                      }),
                      history: _makeHistory(sourceKeyA, cidA),
                      initialChapter: 1,
                      initialPage: 1,
                      author: 'Author',
                      tags: const [],
                    ),
                  ),
                  Expanded(
                    child: Reader(
                      key: readerKeyB,
                      type: ComicType.fromKey(sourceKeyB),
                      cid: cidB,
                      name: 'P2.1 Comic B',
                      chapters: const ComicChapters(<String, String>{
                        'ep_b': 'Ep B',
                      }),
                      history: _makeHistory(sourceKeyB, cidB),
                      initialChapter: 1,
                      initialPage: 1,
                      author: 'Author',
                      tags: const [],
                      debugOcrEngine: engineB,
                      debugOcrPageDecoder: (task) async => OcrDecodedPagePayload(
                        imageKey: 'img_${task.identity.rawIndex}',
                        bytes: _kTinyPng,
                        sha256: 'sha_${task.identity.rawIndex}',
                        flutterWidth: 100,
                        flutterHeight: 140,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();

        final stateA = readerKeyA.currentState!;
        final stateB = readerKeyB.currentState!;

        // Start an unrelated manual OCR batch on Reader B and pause at recognize.
        final manualFutureB = stateB.recognizeCurrentVisiblePages();
        await _pumpFutureWithTestLoop(
          tester,
          manualBStarted.future,
          label: 'Reader B manual OCR start',
        );

        final selectCalls = <String>[];
        Completer<OcrSelection?>? interceptNextSelect;
        final initialLoadDone = Completer<void>();
        unawaited(
          stateA.openOcrResultsPanel(
            debugSelectChapter: ({
              required sourceKey,
              required cid,
              required eid,
              required paramHash,
            }) {
              selectCalls.add('$eid#$paramHash');
              final gate = interceptNextSelect;
              if (gate != null) {
                interceptNextSelect = null;
                return gate.future;
              }
              final future = OcrStorage.selectChapter(
                sourceKey: sourceKey,
                cid: cid,
                eid: eid,
                paramHash: paramHash,
              );
              if (!initialLoadDone.isCompleted) {
                future.whenComplete(() {
                  if (!initialLoadDone.isCompleted) {
                    initialLoadDone.complete();
                  }
                });
              }
              return future;
            },
          ),
        );
        await tester.pump();
        await _pumpFutureWithTestLoop(
          tester,
          initialLoadDone.future,
          label: 'P2.1 initial panel selectChapter',
        );
        await tester.pump();
        expect(find.text('OLD_EP1_TEXT'), findsOneWidget);
        expect(selectCalls.length, 1);

        // Start a pre-clear selectChapter request that will resolve late DURING clear.
        final latePreClearGate = Completer<OcrSelection?>();
        interceptNextSelect = latePreClearGate;
        notifyOcrOverlayChanged();
        await tester.pump();
        expect(selectCalls.length, 2);

        // Pause OcrStorage FIFO queue so clearCurrentChapterOcrCache stays in-flight.
        final queueEntered = Completer<void>();
        final queueGate = Completer<void>();
        final gateFuture = OcrStorage.commitRecognizedChapterDocument(
          sourceKey: '__queue_gate__',
          cid: '__gate__',
          eid: '__gate__',
          paramHash: 'p',
          expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
          expectedChapterEpoch: 0,
          newDocument: _makeOcrDoc(
            sourceKey: '__queue_gate__',
            cid: '__gate__',
            eid: '__gate__',
            rawIndex: 0,
            text: 'GATE',
          ),
          debugProceedRename: () {
            if (!queueEntered.isCompleted) queueEntered.complete();
            return queueGate.future;
          },
        );
        await _pumpFutureWithTestLoop(
          tester,
          queueEntered.future,
          label: 'queue gate entered',
        );

        final ctxBeforeClear = stateA.ocrContextChangedNotifier.value;
        var ctxNotifyCount = 0;
        void onCtxChanged() => ctxNotifyCount++;
        stateA.ocrContextChangedNotifier.addListener(onCtxChanged);

        final selectCountBeforeClear = selectCalls.length;
        final clearFuture = stateA.clearCurrentChapterOcrCache();

        // 1. Clear start: old results vanish immediately and bridge notified once.
        await tester.pump();
        expect(find.text('OLD_EP1_TEXT'), findsNothing);
        expect(
          OcrStorage.hasPendingClearFor(sourceKeyA, cidA, 'ep1'),
          isTrue,
        );
        expect(stateA.ocrContextChangedNotifier.value, ctxBeforeClear + 1);
        expect(ctxNotifyCount, 1);

        // 2. During clear: late pre-clear selectChapter resolves with old data -> must NOT resurrect.
        latePreClearGate.complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKeyA,
              cid: cidA,
              eid: 'ep1',
              rawIndex: 0,
              text: 'OLD_EP1_TEXT',
            ),
            file: File(p.join(tempDir.path, 'stale_p2_1.json')),
            paramHash: paramHashA,
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();
        expect(find.text('OLD_EP1_TEXT'), findsNothing);

        // 3. Clear completion: release queue gate -> clear finishes, no duplicate selectChapter, no double ctx notify.
        queueGate.complete();
        await _pumpFutureWithTestLoop(tester, gateFuture, label: 'gateFuture');
        await _pumpFutureWithTestLoop(tester, clearFuture, label: 'clearFuture');
        await _flushOcrStorageQueue(tester);
        await tester.pump();

        stateA.ocrContextChangedNotifier.removeListener(onCtxChanged);
        expect(ctxNotifyCount, 1);
        expect(selectCalls.length - selectCountBeforeClear, 1);
        expect(find.text('OLD_EP1_TEXT'), findsNothing);
        expect(find.text('未找到当前章节的 OCR 结果'), findsOneWidget);

        // 4. Unrelated manual OCR on Reader B survives and commits normally.
        manualBGate.complete(
          const OcrPageResult(
            imageWidth: 100,
            imageHeight: 140,
            elapsedMs: 11,
            lines: <OcrLine>[
              OcrLine(
                text: 'READER_B_MANUAL_LINE',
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
          ),
        );
        await _pumpFutureWithTestLoop(
          tester,
          manualFutureB,
          label: 'Reader B manual OCR future',
        );
        await _pumpUntilSchedulerIdle(tester, stateB.debugOcrScheduler!);
        final paramHashB = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cidB, sourceKey: sourceKeyB),
        );
        final savedB = await tester.runAsync(
          () => OcrStorage.readExactPageDocument(
            sourceKey: sourceKeyB,
            cid: cidB,
            eid: 'ep_b',
            paramHash: paramHashB,
          ),
        );
        expect(
          savedB?.chapters.single.pages.single.lines.single.text,
          'READER_B_MANUAL_LINE',
        );

        Navigator.of(App.rootNavigatorKey.currentContext!).pop();
        await tester.pump();
        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P2.2: Normal OCR overlay updates after cache clear still refresh panel even with unchanged epochs',
      (tester) async {
        const sourceKey = 'ocr_s2_p2_2_src';
        const cid = 'comic_p2_2';
        ComicSourceManager().add(
          _makeTestSource(
            key: sourceKey,
            loadPages: (_, _) async => Res(sampleFileUrls.take(2).toList()),
          ),
        );
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'PRE_CLEAR_LINE',
            ),
          ),
        );

        final recognitionResults = <String>['NORMAL_OCR_V1', 'NORMAL_OCR_V2'];
        var recognizeIdx = 0;
        final fakeEngine = _FakeOcrEngine(
          onRecognize: (_, _) async {
            final text = recognitionResults[recognizeIdx++];
            return OcrPageResult(
              imageWidth: 100,
              imageHeight: 140,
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
              ocrRevision: '3',
            );
          },
        );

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
                name: 'P2.2 Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                debugOcrEngine: fakeEngine,
                debugOcrPageDecoder: (task) async => OcrDecodedPagePayload(
                  imageKey: 'img_${task.identity.rawIndex}',
                  bytes: _kTinyPng,
                  sha256: 'sha_${task.identity.rawIndex}',
                  flutterWidth: 100,
                  flutterHeight: 140,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        var selectCount = 0;
        Future<OcrSelection?>? lastSelectFuture;
        final initialLoadDone = Completer<void>();
        unawaited(
          state.openOcrResultsPanel(
            debugSelectChapter: ({
              required sourceKey,
              required cid,
              required eid,
              required paramHash,
            }) {
              selectCount++;
              final future = OcrStorage.selectChapter(
                sourceKey: sourceKey,
                cid: cid,
                eid: eid,
                paramHash: paramHash,
              );
              lastSelectFuture = future;
              if (!initialLoadDone.isCompleted) {
                future.whenComplete(() {
                  if (!initialLoadDone.isCompleted) {
                    initialLoadDone.complete();
                  }
                });
              }
              return future;
            },
          ),
        );
        await tester.pump();
        await _pumpFutureWithTestLoop(
          tester,
          initialLoadDone.future,
          label: 'P2.2 initial panel selectChapter',
        );
        await tester.pump();
        expect(find.text('PRE_CLEAR_LINE'), findsOneWidget);

        // Clear cache and wait for completion.
        await _pumpFutureWithTestLoop(
          tester,
          state.clearCurrentChapterOcrCache(),
          label: 'clearCurrentChapterOcrCache',
        );
        await _flushOcrStorageQueue(tester);
        await _pumpFutureWithTestLoop(
          tester,
          lastSelectFuture!,
          label: 'P2.2 post-clear selectChapter',
        );
        await tester.pump();
        expect(find.text('未找到当前章节的 OCR 结果'), findsOneWidget);

        final selectCountAfterClear = selectCount;
        final globalEpochBeforeOcr = OcrStorage.globalCacheEpoch;
        final chapterEpochBeforeOcr = OcrStorage.chapterEpochFor(
          sourceKey,
          cid,
          'ep1',
        );

        // First normal OCR recognition after clear -> panel must refresh and show NORMAL_OCR_V1.
        await _pumpFutureWithTestLoop(
          tester,
          state.recognizeCurrentVisiblePages(),
          label: 'first normal OCR after clear',
        );
        await _pumpUntilSchedulerIdle(tester, state.debugOcrScheduler!);
        await tester.pump();
        expect(selectCount, greaterThan(selectCountAfterClear));
        await _pumpFutureWithTestLoop(
          tester,
          lastSelectFuture!,
          label: 'P2.2 v1 selectChapter',
        );
        await tester.pump();

        expect(OcrStorage.globalCacheEpoch, globalEpochBeforeOcr);
        expect(
          OcrStorage.chapterEpochFor(sourceKey, cid, 'ep1'),
          chapterEpochBeforeOcr,
        );
        expect(find.text('NORMAL_OCR_V1'), findsOneWidget);

        // Second normal OCR update at the exact same (ctx, globalEpoch, chapterEpoch) -> must STILL refresh.
        final selectCountAfterV1 = selectCount;
        await _pumpFutureWithTestLoop(
          tester,
          state.recognizeCurrentVisiblePages(force: true),
          label: 'second normal OCR after clear',
        );
        await _pumpUntilSchedulerIdle(tester, state.debugOcrScheduler!);
        await tester.pump();
        expect(selectCount, greaterThan(selectCountAfterV1));
        await _pumpFutureWithTestLoop(
          tester,
          lastSelectFuture!,
          label: 'P2.2 v2 selectChapter',
        );
        await tester.pump();

        expect(find.text('NORMAL_OCR_V2'), findsOneWidget);

        Navigator.of(App.rootNavigatorKey.currentContext!).pop();
        await tester.pump();
        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P2.3: Overlapping clears track independent pending-clear tokens without premature consumption or blocking post-clear OCR refresh',
      (tester) async {
        const sourceKey = 'ocr_s2_p2_3_src';
        const cid = 'comic_p2_3';
        ComicSourceManager().add(
          _makeTestSource(
            key: sourceKey,
            loadPages: (_, _) async => Res(sampleFileUrls.take(2).toList()),
          ),
        );
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'OVERLAP_INITIAL_TEXT',
            ),
          ),
        );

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
                name: 'P2.3 Comic',
                chapters: const ComicChapters(<String, String>{'ep1': 'Ep 1'}),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        var selectCount = 0;
        Future<OcrSelection?>? lastSelectFuture;
        final initialLoadDone = Completer<void>();
        unawaited(
          state.openOcrResultsPanel(
            debugSelectChapter: ({
              required sourceKey,
              required cid,
              required eid,
              required paramHash,
            }) {
              selectCount++;
              final future = OcrStorage.selectChapter(
                sourceKey: sourceKey,
                cid: cid,
                eid: eid,
                paramHash: paramHash,
              );
              lastSelectFuture = future;
              if (!initialLoadDone.isCompleted) {
                future.whenComplete(() {
                  if (!initialLoadDone.isCompleted) {
                    initialLoadDone.complete();
                  }
                });
              }
              return future;
            },
          ),
        );
        await tester.pump();
        await _pumpFutureWithTestLoop(
          tester,
          initialLoadDone.future,
          label: 'P2.3 initial panel selectChapter',
        );
        await tester.pump();
        expect(find.text('OVERLAP_INITIAL_TEXT'), findsOneWidget);

        // Part A: Two overlapping chapter clears separated deterministically by queue gates.
        final gate1Entered = Completer<void>();
        final gate1Release = Completer<void>();
        final gate1Future = OcrStorage.commitRecognizedChapterDocument(
          sourceKey: '__overlap_gate_1__',
          cid: '__g1__',
          eid: '__g1__',
          paramHash: 'p',
          expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
          expectedChapterEpoch: 0,
          newDocument: _makeOcrDoc(
            sourceKey: '__overlap_gate_1__',
            cid: '__g1__',
            eid: '__g1__',
            rawIndex: 0,
            text: 'G1',
          ),
          debugProceedRename: () {
            if (!gate1Entered.isCompleted) gate1Entered.complete();
            return gate1Release.future;
          },
        );
        await _pumpFutureWithTestLoop(
          tester,
          gate1Entered.future,
          label: 'overlap gate 1 entered',
        );

        final selectBeforeOverlapA = selectCount;
        final clearChapter1 = OcrStorage.clearChapterCache(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
        );

        // Enqueue gate 2 between clearChapter1 and clearChapter2 on OcrStorage FIFO queue.
        final gate2Entered = Completer<void>();
        final gate2Release = Completer<void>();
        final gate2Future = OcrStorage.commitRecognizedChapterDocument(
          sourceKey: '__overlap_gate_2__',
          cid: '__g2__',
          eid: '__g2__',
          paramHash: 'p',
          expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
          expectedChapterEpoch: 0,
          newDocument: _makeOcrDoc(
            sourceKey: '__overlap_gate_2__',
            cid: '__g2__',
            eid: '__g2__',
            rawIndex: 0,
            text: 'G2',
          ),
          debugProceedRename: () {
            if (!gate2Entered.isCompleted) gate2Entered.complete();
            return gate2Release.future;
          },
        );

        final clearChapter2 = OcrStorage.clearChapterCache(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
        );

        // Both clears have started and coalesced; old text is immediately gone.
        await tester.pump();
        expect(find.text('OVERLAP_INITIAL_TEXT'), findsNothing);
        expect(OcrStorage.hasPendingClearFor(sourceKey, cid, 'ep1'), isTrue);

        // Finish clearChapter1 while clearChapter2 is still blocked behind gate 2.
        gate1Release.complete();
        await _pumpFutureWithTestLoop(
          tester,
          gate1Future,
          label: 'overlap gate 1 done',
        );
        await _pumpFutureWithTestLoop(
          tester,
          clearChapter1,
          label: 'clearChapter1 done',
        );
        await _pumpFutureWithTestLoop(
          tester,
          gate2Entered.future,
          label: 'overlap gate 2 entered',
        );
        await tester.pump();

        // clearChapter1 completion must NOT consume clearChapter2's token or trigger a spurious reload.
        expect(OcrStorage.hasPendingClearFor(sourceKey, cid, 'ep1'), isTrue);
        final selectWhileClear2Pending = selectCount;
        expect(selectWhileClear2Pending - selectBeforeOverlapA, lessThanOrEqualTo(1));

        // Now finish clearChapter2.
        gate2Release.complete();
        await _pumpFutureWithTestLoop(
          tester,
          gate2Future,
          label: 'overlap gate 2 done',
        );
        await _pumpFutureWithTestLoop(
          tester,
          clearChapter2,
          label: 'clearChapter2 done',
        );
        await _flushOcrStorageQueue(tester);
        await tester.pump();

        expect(OcrStorage.hasPendingClearFor(sourceKey, cid, 'ep1'), isFalse);
        // clearChapter2's completion notification must be consumed (no extra selectChapter).
        expect(selectCount, selectWhileClear2Pending);

        // Part B: Overlapping chapter clear + global clear on the same Reader.
        final gate3Entered = Completer<void>();
        final gate3Release = Completer<void>();
        final gate3Future = OcrStorage.commitRecognizedChapterDocument(
          sourceKey: '__overlap_gate_3__',
          cid: '__g3__',
          eid: '__g3__',
          paramHash: 'p',
          expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
          expectedChapterEpoch: 0,
          newDocument: _makeOcrDoc(
            sourceKey: '__overlap_gate_3__',
            cid: '__g3__',
            eid: '__g3__',
            rawIndex: 0,
            text: 'G3',
          ),
          debugProceedRename: () {
            if (!gate3Entered.isCompleted) gate3Entered.complete();
            return gate3Release.future;
          },
        );
        await _pumpFutureWithTestLoop(
          tester,
          gate3Entered.future,
          label: 'overlap gate 3 entered',
        );

        final overlayObservedStates = <({bool pending, int selectCount})>[];
        void recordOverlay() {
          overlayObservedStates.add((
            pending: OcrStorage.hasPendingClearFor(sourceKey, cid, 'ep1'),
            selectCount: selectCount,
          ));
        }
        ocrOverlayChangedNotifier.addListener(recordOverlay);

        final selectBeforeOverlapB = selectCount;
        final chapterClearB = OcrStorage.clearChapterCache(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
        );
        final globalClearB = OcrStorage.clearAllCache();
        await tester.pump();
        expect(OcrStorage.hasPendingClearFor(sourceKey, cid, 'ep1'), isTrue);

        gate3Release.complete();
        await _pumpFutureWithTestLoop(tester, gate3Future, label: 'gate3 done');
        await _pumpFutureWithTestLoop(
          tester,
          chapterClearB,
          label: 'chapterClearB done',
        );
        await _pumpFutureWithTestLoop(
          tester,
          globalClearB,
          label: 'globalClearB done',
        );
        ocrOverlayChangedNotifier.removeListener(recordOverlay);
        await _flushOcrStorageQueue(tester);
        await tester.pump();

        expect(overlayObservedStates.length, 2);
        expect(overlayObservedStates[0].pending, isTrue);
        expect(overlayObservedStates[1].pending, isFalse);
        expect(selectCount - selectBeforeOverlapB, lessThanOrEqualTo(1));

        // After all overlapping clears complete, a normal OCR write + notify MUST refresh the panel.
        final selectBeforeNormalWrite = selectCount;
        await _pumpFutureWithTestLoop(
          tester,
          OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'POST_OVERLAP_OCR_TEXT',
            ),
          ),
          label: 'write post-overlap OCR doc',
        );
        notifyOcrOverlayChanged();
        await tester.pump();
        expect(selectCount, greaterThan(selectBeforeNormalWrite));
        await _pumpFutureWithTestLoop(
          tester,
          lastSelectFuture!,
          label: 'P2.3 post-overlap selectChapter',
        );
        await tester.pump();

        expect(find.text('POST_OVERLAP_OCR_TEXT'), findsOneWidget);

        Navigator.of(App.rootNavigatorKey.currentContext!).pop();
        await tester.pump();
        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'P2.4: Selector async error exits CircularProgressIndicator into explicit error state distinct from empty state',
      (tester) async {
        const sourceKey = 'ocr_s2_p2_4_src';
        const cid = 'comic_p2_4';
        const ctx = OcrSchedulerContext(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
          paramHash: 'hash_err',
        );
        final gates = <Completer<OcrSelection?>>[];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: buildTestOcrResultsSheet(
                readContext: () => ctx,
                readVisibleRawIndices: () => const <int>{0},
                selectChapter: ({
                  required sourceKey,
                  required cid,
                  required eid,
                  required paramHash,
                }) {
                  final c = Completer<OcrSelection?>();
                  gates.add(c);
                  return c.future;
                },
              ),
            ),
          ),
        );

        await tester.pump();
        expect(gates.length, 1);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        gates[0].completeError(StateError('disk read failed'));
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('未找到当前章节的 OCR 结果'), findsNothing);
        expect(find.byIcon(Icons.error_outline), findsOneWidget);
        expect(find.textContaining('读取 OCR 结果失败'), findsOneWidget);
        expect(find.textContaining('disk read failed'), findsOneWidget);

        // Subsequent normal overlay refresh recovers cleanly.
        notifyOcrOverlayChanged();
        await tester.pump();
        expect(gates.length, 2);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        gates[1].complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'RECOVERED_OCR_TEXT',
            ),
            file: File(p.join(tempDir.path, 'recovered_p2_4.json')),
            paramHash: 'hash_err',
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();

        expect(find.byIcon(Icons.error_outline), findsNothing);
        expect(find.text('RECOVERED_OCR_TEXT'), findsOneWidget);
      },
    );

    testWidgets(
      'P2.5: Late error from stale context selector never overwrites newer context loading or success result',
      (tester) async {
        const sourceKey = 'ocr_s2_p2_5_src';
        const cid = 'comic_p2_5';
        var currentCtx = const OcrSchedulerContext(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
          paramHash: 'hash_a',
        );
        final ctxNotifier = ValueNotifier<int>(0);
        addTearDown(ctxNotifier.dispose);

        final gates = <Completer<OcrSelection?>>[];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: buildTestOcrResultsSheet(
                readContext: () => currentCtx,
                contextListenable: ctxNotifier,
                readVisibleRawIndices: () => const <int>{0},
                selectChapter: ({
                  required sourceKey,
                  required cid,
                  required eid,
                  required paramHash,
                }) {
                  final c = Completer<OcrSelection?>();
                  gates.add(c);
                  return c.future;
                },
              ),
            ),
          ),
        );

        await tester.pump();
        expect(gates.length, 1);

        // Switch to ep2 while ep1 is still pending.
        currentCtx = const OcrSchedulerContext(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep2',
          paramHash: 'hash_a',
        );
        ctxNotifier.value++;
        await tester.pump();
        expect(gates.length, 2);

        // Resolve ep2 successfully first.
        gates[1].complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep2',
              rawIndex: 0,
              text: 'EP2_SUCCESS_TEXT',
            ),
            file: File(p.join(tempDir.path, 'ep2_p2_5.json')),
            paramHash: 'hash_a',
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();
        expect(find.text('EP2_SUCCESS_TEXT'), findsOneWidget);

        // Late error from ep1 must be dropped without overwriting ep2's result.
        gates[0].completeError(StateError('stale ep1 failure'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('EP2_SUCCESS_TEXT'), findsOneWidget);
        expect(find.byIcon(Icons.error_outline), findsNothing);

        // Also test late error arriving while a newer context (ep3) is still loading.
        notifyOcrOverlayChanged();
        await tester.pump();
        expect(gates.length, 3); // ep2 reload in-flight

        currentCtx = const OcrSchedulerContext(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep3',
          paramHash: 'hash_a',
        );
        ctxNotifier.value++;
        await tester.pump();
        expect(gates.length, 4);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        gates[2].completeError(StateError('stale ep2 failure'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.byIcon(Icons.error_outline), findsNothing);

        gates[3].complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep3',
              rawIndex: 0,
              text: 'EP3_SUCCESS_TEXT',
            ),
            file: File(p.join(tempDir.path, 'ep3_p2_5.json')),
            paramHash: 'hash_a',
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();
        expect(find.text('EP3_SUCCESS_TEXT'), findsOneWidget);
      },
    );

    testWidgets(
      'P2.6: Selector async error or late completion after dispose never calls setState or throws',
      (tester) async {
        const sourceKey = 'ocr_s2_p2_6_src';
        const cid = 'comic_p2_6';
        const ctx = OcrSchedulerContext(
          sourceKey: sourceKey,
          cid: cid,
          eid: 'ep1',
          paramHash: 'hash_dispose',
        );

        final errorGate = Completer<OcrSelection?>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: buildTestOcrResultsSheet(
                readContext: () => ctx,
                selectChapter: ({
                  required sourceKey,
                  required cid,
                  required eid,
                  required paramHash,
                }) => errorGate.future,
              ),
            ),
          ),
        );
        await tester.pump();

        // Dispose sheet before selector completes with error.
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
        );
        await tester.pump();

        errorGate.completeError(StateError('post-dispose error'));
        await tester.pump();
        expect(tester.takeException(), isNull);

        // Repeat for late successful completion after dispose.
        final successGate = Completer<OcrSelection?>();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: buildTestOcrResultsSheet(
                readContext: () => ctx,
                selectChapter: ({
                  required sourceKey,
                  required cid,
                  required eid,
                  required paramHash,
                }) => successGate.future,
              ),
            ),
          ),
        );
        await tester.pump();

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
        );
        await tester.pump();

        successGate.complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'POST_DISPOSE_TEXT',
            ),
            file: File(p.join(tempDir.path, 'dispose_p2_6.json')),
            paramHash: 'hash_dispose',
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  
  testWidgets(
    'P2.7: Ordinary notifyOcrOverlayChanged during pending clear preserves Pending-Clear Token behavior and post-clear normal OCR still refreshes',
    (tester) async {
      const sourceKey = 'ocr_s2_p2_7_src';
      const cid = 'comic_p2_7';
      const eid = 'ep1';
      final initialDoc = _makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        rawIndex: 0,
        text: 'INITIAL_BEFORE_CLEAR',
      );
      final paramHash = buildOcrParamHashFromDocument(initialDoc);
      final ctx = OcrSchedulerContext(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
      );

      await tester.runAsync(
        () => OcrStorage.writeDocumentAtomic(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: paramHash,
          document: initialDoc,
        ),
      );

      var selectCalls = 0;
      Future<OcrSelection?>? lastSelectFuture;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: buildTestOcrResultsSheet(
              readContext: () => ctx,
              readVisibleRawIndices: () => const <int>{0},
              selectChapter: ({
                required sourceKey,
                required cid,
                required eid,
                required paramHash,
              }) {
                selectCalls++;
                final future = OcrStorage.selectChapter(
                  sourceKey: sourceKey,
                  cid: cid,
                  eid: eid,
                  paramHash: paramHash,
                );
                lastSelectFuture = future;
                return future;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      if (lastSelectFuture != null) {
        await _pumpFutureWithTestLoop(
          tester,
          lastSelectFuture!,
          label: 'P2.7 initial panel selectChapter',
        );
      }
      await tester.pump();
      expect(selectCalls, 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('INITIAL_BEFORE_CLEAR'), findsOneWidget);

      Completer<void>? tempWritten;
      Completer<void>? releaseQueue;
      Future<OcrMergeOutcome>? blockerFuture;
      Future<int>? clearFuture;
      try {
        await tester.runAsync(() async {
          final localTempWritten = Completer<void>();
          final localReleaseQueue = Completer<void>();
          tempWritten = localTempWritten;
          releaseQueue = localReleaseQueue;
          blockerFuture = OcrStorage.commitRecognizedChapterDocument(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep_queue_blocker',
            paramHash: paramHash,
            expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
            expectedChapterEpoch: OcrStorage.chapterEpochFor(
              sourceKey,
              cid,
              'ep_queue_blocker',
            ),
            newDocument: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep_queue_blocker',
              rawIndex: 0,
              text: 'BLOCKER_DOC',
            ),
            debugOnTempWritten: () async {
              if (!localTempWritten.isCompleted) localTempWritten.complete();
            },
            debugProceedRename: () => localReleaseQueue.future,
          );
          await Future.any<Object?>(<Future<Object?>>[
            localTempWritten.future,
            blockerFuture!,
          ]);
          expect(tempWritten?.isCompleted, isTrue);
          clearFuture = OcrStorage.clearChapterCache(
            sourceKey: sourceKey,
            cid: cid,
            eid: eid,
          );
        });

        expect(OcrStorage.hasPendingClearFor(sourceKey, cid, eid), isTrue);
        await tester.pump();
        await tester.runAsync(() => Future<void>.value());
        await tester.pump();
        expect(find.text('INITIAL_BEFORE_CLEAR'), findsNothing);
        expect(selectCalls, 2);

        notifyOcrOverlayChanged();
        await tester.pump();
        await tester.runAsync(() => Future<void>.value());
        await tester.pump();
        expect(selectCalls, 2);
        expect(find.text('INITIAL_BEFORE_CLEAR'), findsNothing);

        await tester.runAsync(() async {
          final rq = releaseQueue;
          if (rq != null && !rq.isCompleted) rq.complete();
          final pending = <Future<Object?>>[];
          if (blockerFuture != null) pending.add(blockerFuture!);
          if (clearFuture != null) pending.add(clearFuture!);
          if (pending.isNotEmpty) await Future.wait<Object?>(pending);
        });
        expect(OcrStorage.hasPendingClearFor(sourceKey, cid, eid), isFalse);
        await tester.pump();
        if (lastSelectFuture != null) {
          await _pumpFutureWithTestLoop(
            tester,
            lastSelectFuture!,
            label: 'P2.7 clear selectChapter',
          );
        }
        await tester.pump();
        expect(selectCalls, 2);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('未找到当前章节的 OCR 结果'), findsOneWidget);

        final postClearDoc = _makeOcrDoc(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          rawIndex: 0,
          text: 'AFTER_CLEAR_NORMAL_OCR',
        );
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: eid,
            paramHash: paramHash,
            document: postClearDoc,
          ),
        );
        notifyOcrOverlayChanged();
        await tester.pump();
        if (lastSelectFuture != null) {
          await _pumpFutureWithTestLoop(
            tester,
            lastSelectFuture!,
            label: 'P2.7 final post-clear selectChapter',
          );
        }
        await tester.pump();
        expect(selectCalls, 3);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('未找到当前章节的 OCR 结果'), findsNothing);
        expect(find.text('AFTER_CLEAR_NORMAL_OCR'), findsOneWidget);
      } finally {
        await tester.runAsync(() async {
          final rq = releaseQueue;
          if (rq != null && !rq.isCompleted) rq.complete();
          final pending = <Future<Object?>>[];
          if (blockerFuture != null) pending.add(blockerFuture!);
          if (clearFuture != null) pending.add(clearFuture!);
          if (pending.isNotEmpty) await Future.wait<Object?>(pending);
        });
      }
    },
  );

    testWidgets(
      'ComicImage clears OCR overlay immediately during pending chapter clear',
      (tester) async {
        const sourceKey = 'ocr_s2_comic_image_pending_clear_src';
        const cid = 'comic_p2_8';
        ComicSourceManager().add(
          _makeTestSource(
            key: sourceKey,
            loadPages: (_, _) async => Res(sampleFileUrls.take(2).toList()),
          ),
        );
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        appdata.settings['ocrOverlayMode'] = 1;
        final paramHash = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
        );

        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep1',
            paramHash: paramHash,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'INITIAL_EP1_OVERLAY',
            ),
          ),
        );
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: 'ep2',
            paramHash: paramHash,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep2',
              rawIndex: 0,
              text: 'EP2_INTACT_OVERLAY',
            ),
          ),
        );

        final readerKeyEp1 = GlobalKey<ReaderState>();
        final readerKeyEp2 = GlobalKey<ReaderState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) =>
                WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: Reader(
                      key: readerKeyEp1,
                      type: ComicType.fromKey(sourceKey),
                      cid: cid,
                      name: 'Pending Clear Comic Ep1',
                      chapters: const ComicChapters(<String, String>{
                        'ep1': 'Ep 1',
                        'ep2': 'Ep 2',
                      }),
                      history: _makeHistory(sourceKey, cid),
                      initialChapter: 1,
                      initialPage: 1,
                      author: 'Author',
                      tags: const [],
                    ),
                  ),
                  Expanded(
                    child: Reader(
                      key: readerKeyEp2,
                      type: ComicType.fromKey(sourceKey),
                      cid: cid,
                      name: 'Pending Clear Comic Ep2',
                      chapters: const ComicChapters(<String, String>{
                        'ep1': 'Ep 1',
                        'ep2': 'Ep 2',
                      }),
                      history: _makeHistory(sourceKey, cid),
                      initialChapter: 2,
                      initialPage: 1,
                      author: 'Author',
                      tags: const [],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        List<OcrOverlayPainter> paintersFor(GlobalKey<ReaderState> key) {
          return tester
              .widgetList<CustomPaint>(
                find.descendant(
                  of: find.byKey(key),
                  matching: find.byType(CustomPaint),
                ),
              )
              .map((w) => w.painter)
              .whereType<OcrOverlayPainter>()
              .toList();
        }

        Future<void> pumpUntilOverlaysReady(
          bool Function() predicate, {
          required String label,
        }) async {
          for (var i = 0; i < 200; i++) {
            if (predicate()) return;
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump(Duration.zero);
          }
          throw StateError('Timed out waiting for $label');
        }

        await tester.pump();
        await tester.pump();
        await pumpUntilOverlaysReady(
          () =>
              paintersFor(readerKeyEp1).isNotEmpty &&
              paintersFor(readerKeyEp2).isNotEmpty,
          label: 'initial ep1 and ep2 OCR overlays',
        );

        expect(
          paintersFor(readerKeyEp1).single.page.lines.single.text,
          'INITIAL_EP1_OVERLAY',
        );
        expect(
          paintersFor(readerKeyEp2).single.page.lines.single.text,
          'EP2_INTACT_OVERLAY',
        );

        final stateEp1 = readerKeyEp1.currentState!;
        Completer<void>? tempWritten;
        Completer<void>? releaseQueue;
        Future<OcrMergeOutcome>? blockerFuture;
        Future<void>? clearFuture;
        var clearCompleted = false;

        try {
          await tester.runAsync(() async {
            final localTempWritten = Completer<void>();
            final localReleaseQueue = Completer<void>();
            tempWritten = localTempWritten;
            releaseQueue = localReleaseQueue;
            blockerFuture = OcrStorage.commitRecognizedChapterDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep_queue_blocker',
              paramHash: paramHash,
              expectedGlobalEpoch: OcrStorage.globalCacheEpoch,
              expectedChapterEpoch: OcrStorage.chapterEpochFor(
                sourceKey,
                cid,
                'ep_queue_blocker',
              ),
              newDocument: _makeOcrDoc(
                sourceKey: sourceKey,
                cid: cid,
                eid: 'ep_queue_blocker',
                rawIndex: 0,
                text: 'BLOCKER_DOC',
              ),
              debugOnTempWritten: () async {
                if (!localTempWritten.isCompleted) localTempWritten.complete();
              },
              debugProceedRename: () => localReleaseQueue.future,
            );
            await Future.any<Object?>(<Future<Object?>>[
              localTempWritten.future,
              blockerFuture!,
            ]);
            expect(tempWritten?.isCompleted, isTrue);

            clearFuture = stateEp1.clearCurrentChapterOcrCache().whenComplete(
              () => clearCompleted = true,
            );
          });

          await tester.pump();

          expect(OcrStorage.hasPendingClearFor(sourceKey, cid, 'ep1'), isTrue);
          expect(clearCompleted, isFalse);
          expect(paintersFor(readerKeyEp1), isEmpty);
          expect(
            paintersFor(readerKeyEp2).single.page.lines.single.text,
            'EP2_INTACT_OVERLAY',
          );

          // An ordinary overlay notify during pending clear must not resurrect ep1.
          notifyOcrOverlayChanged();
          await tester.pump();
          await tester.pump(Duration.zero);
          expect(OcrStorage.hasPendingClearFor(sourceKey, cid, 'ep1'), isTrue);
          expect(clearCompleted, isFalse);
          expect(paintersFor(readerKeyEp1), isEmpty);
          expect(
            paintersFor(readerKeyEp2).single.page.lines.single.text,
            'EP2_INTACT_OVERLAY',
          );

          await tester.runAsync(() async {
            final rq = releaseQueue;
            if (rq != null && !rq.isCompleted) rq.complete();
            final pending = <Future<Object?>>[];
            if (blockerFuture != null) pending.add(blockerFuture!);
            if (clearFuture != null) pending.add(clearFuture!);
            if (pending.isNotEmpty) await Future.wait<Object?>(pending);
          });

          expect(clearCompleted, isTrue);
          expect(OcrStorage.hasPendingClearFor(sourceKey, cid, 'ep1'), isFalse);

          for (var i = 0; i < 10; i++) {
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump(Duration.zero);
          }

          expect(paintersFor(readerKeyEp1), isEmpty);
          expect(
            paintersFor(readerKeyEp2).single.page.lines.single.text,
            'EP2_INTACT_OVERLAY',
          );

          await tester.runAsync(
            () => OcrStorage.writeDocumentAtomic(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              paramHash: paramHash,
              document: _makeOcrDoc(
                sourceKey: sourceKey,
                cid: cid,
                eid: 'ep1',
                rawIndex: 0,
                text: 'RECOGNIZED_AFTER_CLEAR_EP1',
              ),
            ),
          );
          notifyOcrOverlayChanged();
          await tester.pump();
          await pumpUntilOverlaysReady(
            () => paintersFor(readerKeyEp1).isNotEmpty,
            label: 'post-clear ep1 OCR overlay reload',
          );

          expect(
            paintersFor(readerKeyEp1).single.page.lines.single.text,
            'RECOGNIZED_AFTER_CLEAR_EP1',
          );
          expect(
            paintersFor(readerKeyEp2).single.page.lines.single.text,
            'EP2_INTACT_OVERLAY',
          );
        } finally {
          await tester.runAsync(() async {
            final rq = releaseQueue;
            if (rq != null && !rq.isCompleted) rq.complete();
            final pending = <Future<Object?>>[];
            if (blockerFuture != null) pending.add(blockerFuture!);
            if (clearFuture != null) pending.add(clearFuture!);
            if (pending.isNotEmpty) await Future.wait<Object?>(pending);
          });
        }

        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'ReaderState.didUpdateWidget clears local OCR overlay before frame N paint and defers cross-tree notifications safely',
      (tester) async {
        const sourceKey = 'ocr_s2_did_update_first_frame_src';
        const cidA1 = 'comic_did_update_a1';
        const cidA2 = 'comic_did_update_a2';
        const cidB = 'comic_did_update_b';

        ComicSourceManager().add(
          _makeTestSource(
            key: sourceKey,
            loadPages: (_, _) async => Res(sampleFileUrls.take(2).toList()),
          ),
        );
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        appdata.settings['ocrOverlayMode'] = 1;
        final paramHashA1 = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cidA1, sourceKey: sourceKey),
        );
        final paramHashA2 = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cidA2, sourceKey: sourceKey),
        );
        final paramHashB = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cidB, sourceKey: sourceKey),
        );

        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cidA1,
            eid: 'ep1',
            paramHash: paramHashA1,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cidA1,
              eid: 'ep1',
              rawIndex: 0,
              text: 'COMIC_A1_OCR',
            ),
          ),
        );
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cidA2,
            eid: 'ep1',
            paramHash: paramHashA2,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cidA2,
              eid: 'ep1',
              rawIndex: 0,
              text: 'COMIC_A2_OCR',
            ),
          ),
        );
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cidB,
            eid: 'ep_b',
            paramHash: paramHashB,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cidB,
              eid: 'ep_b',
              rawIndex: 0,
              text: 'COMIC_B_INTACT_OCR',
            ),
          ),
        );

        final readerKeyA = GlobalKey<ReaderState>();
        final readerKeyB = GlobalKey<ReaderState>();
        var currentCidA = cidA1;
        var currentNameA = 'Comic A1';
        var armPostFrameProbe = false;
        var frameProbeToken = 0;
        var frameProbePaintedCount = 0;
        final paintedOcrTexts = <String>[];
        OcrOverlayPainter.debugOnPaintOcrPage = (page) {
          paintedOcrTexts.add(page.lines.map((l) => l.text).join('|'));
        };
        addTearDown(() => OcrOverlayPainter.debugOnPaintOcrPage = null);

        int? postFrameContextSeq;
        int? postFrameOverlaySeq;
        int? postFramePainterCountA;
        bool? postFrameHadOldSheetText;
        late StateSetter hostSetState;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) =>
                WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  hostSetState = setState;
                  return Column(
                    children: [
                      Expanded(
                        child: Reader(
                          key: readerKeyA,
                          type: ComicType.fromKey(sourceKey),
                          cid: currentCidA,
                          name: currentNameA,
                          chapters: const ComicChapters(<String, String>{
                            'ep1': 'Ep 1',
                          }),
                          history: _makeHistory(sourceKey, currentCidA),
                          initialChapter: 1,
                          initialPage: 1,
                          author: 'Author',
                          tags: const [],
                        ),
                      ),
                      Expanded(
                        child: Reader(
                          key: readerKeyB,
                          type: ComicType.fromKey(sourceKey),
                          cid: cidB,
                          name: 'Comic B',
                          chapters: const ComicChapters(<String, String>{
                            'ep_b': 'Ep B',
                          }),
                          history: _makeHistory(sourceKey, cidB),
                          initialChapter: 1,
                          initialPage: 1,
                          author: 'Author',
                          tags: const [],
                        ),
                      ),
                      Builder(
                        builder: (_) {
                          if (armPostFrameProbe) {
                            armPostFrameProbe = false;
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              postFrameContextSeq = readerKeyA
                                  .currentState
                                  ?.ocrContextChangedNotifier
                                  .value;
                              postFrameOverlaySeq =
                                  ocrOverlayChangedNotifier.value;
                              postFramePainterCountA = tester
                                  .widgetList<CustomPaint>(
                                    find.descendant(
                                      of: find.byKey(readerKeyA),
                                      matching: find.byType(CustomPaint),
                                    ),
                                  )
                                  .map((w) => w.painter)
                                  .whereType<OcrOverlayPainter>()
                                  .length;
                              postFrameHadOldSheetText = find
                                  .text('COMIC_A1_OCR')
                                  .evaluate()
                                  .isNotEmpty;
                            });
                          }
                          return SizedBox(
                            width: 4,
                            height: 4,
                            child: CustomPaint(
                              painter: _FramePaintProbePainter(
                                token: frameProbeToken,
                                onPaint: () => frameProbePaintedCount++,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );

        List<OcrOverlayPainter> paintersFor(GlobalKey<ReaderState> key) {
          return tester
              .widgetList<CustomPaint>(
                find.descendant(
                  of: find.byKey(key),
                  matching: find.byType(CustomPaint),
                ),
              )
              .map((w) => w.painter)
              .whereType<OcrOverlayPainter>()
              .toList();
        }

        Future<void> pumpUntilReady(
          bool Function() predicate, {
          required String label,
          String Function()? describe,
        }) async {
          for (var i = 0; i < 200; i++) {
            if (predicate()) return;
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump(Duration.zero);
          }
          final extra = describe == null ? '' : ' ${describe()}';
          throw StateError('Timed out waiting for $label$extra');
        }

        await tester.pump();
        await tester.pump();
        await pumpUntilReady(
          () =>
              paintersFor(readerKeyA).isNotEmpty &&
              paintersFor(readerKeyB).isNotEmpty,
          label: 'initial Reader A and Reader B OCR overlays',
        );
        expect(
          paintersFor(readerKeyA).single.page.lines.single.text,
          'COMIC_A1_OCR',
        );
        expect(
          paintersFor(readerKeyB).single.page.lines.single.text,
          'COMIC_B_INTACT_OCR',
        );

        // Open _OcrResultsSheet in Navigator Overlay while Reader B is also mounted.
        unawaited(readerKeyA.currentState!.openOcrResultsPanel());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await pumpUntilReady(
          () => find.text('COMIC_A1_OCR').evaluate().isNotEmpty,
          label: 'initial _OcrResultsSheet COMIC_A1_OCR',
        );

        final ctxSeqBefore =
            readerKeyA.currentState!.ocrContextChangedNotifier.value;
        final overlaySeqBefore = ocrOverlayChangedNotifier.value;
        paintedOcrTexts.clear();
        frameProbePaintedCount = 0;

        hostSetState(() {
          currentCidA = cidA2;
          currentNameA = 'Comic A2';
          armPostFrameProbe = true;
          frameProbeToken++;
        });
        tester
            .renderObject<RenderBox>(
              find.descendant(
                of: find.byKey(readerKeyB),
                matching: find.byWidgetPredicate(
                  (w) => w is CustomPaint && w.painter is OcrOverlayPainter,
                ),
              ),
            )
            .markNeedsPaint();

        // Single pump executes frame N (build -> layout -> paint -> postFrameCallbacks -> microtasks).
        await tester.pump();
        expect(tester.takeException(), isNull);

        // 1) Frame N paint phase actually ran, painted Reader B, and NEVER painted COMIC_A1_OCR.
        expect(frameProbePaintedCount, 1);
        expect(paintedOcrTexts, equals(<String>['COMIC_B_INTACT_OCR']));
        expect(
          paintedOcrTexts.where((text) => text.contains('COMIC_A1_OCR')),
          isEmpty,
        );
        expect(paintersFor(readerKeyA), isEmpty);

        // 2) Post-frame callback fired in the same pump after frame N paint.
        expect(postFrameContextSeq, ctxSeqBefore + 1);
        expect(postFrameOverlaySeq, overlaySeqBefore + 1);
        expect(postFramePainterCountA, 0);
        expect(postFrameHadOldSheetText, isNotNull);

        // Pump frame N+1 + async reloads for Reader A and _OcrResultsSheet.
        await pumpUntilReady(
          () =>
              paintersFor(readerKeyA).isNotEmpty &&
              find.text('当前页没有 OCR 行').evaluate().isNotEmpty &&
              find.textContaining('本章已有数据：P1').evaluate().isNotEmpty,
          label: 'Reader A and _OcrResultsSheet COMIC_A2_OCR reload',
          describe: () =>
              '(paintersA=${paintersFor(readerKeyA).length}, '
              'paintersAText=${paintersFor(readerKeyA).map((p) => p.page.lines.map((l) => l.text).join(",")).toList()}, '
              'hasA1Text=${find.text('COMIC_A1_OCR').evaluate().isNotEmpty}, '
              'loading=${find.byType(CircularProgressIndicator).evaluate().length}, '
              'notFound=${find.text('未找到当前章节的 OCR 结果').evaluate().length}, '
              'cidA=${readerKeyA.currentState?.cid})',
        );
        expect(tester.takeException(), isNull);
        expect(find.text('COMIC_A1_OCR'), findsNothing);
        await tester.tap(find.text('原始 JSON'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('COMIC_A2_OCR'), findsOneWidget);
        expect(find.textContaining('COMIC_A1_OCR'), findsNothing);
        expect(
          paintersFor(readerKeyA).single.page.lines.single.text,
          'COMIC_A2_OCR',
        );
        expect(
          paintersFor(readerKeyB).single.page.lines.single.text,
          'COMIC_B_INTACT_OCR',
        );

        Navigator.of(readerKeyA.currentContext!).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'invalidateOcrContext coalesces deferred and interleaved sync notifications and deduplicates global overlay reloads',
      (tester) async {
        // Note: ComicImage inside _ReaderScaffold's OverlayEntry has no _ReaderState
        // ancestor, so this test verifies invalidateOcrContext notification coalescing
        // and global ocrOverlayChangedNotifier reload deduplication (not ocrLocalOverlayResetNotifier).
        const sourceKey = 'ocr_s2_coalesce_interleave_src';
        const cid = 'comic_coalesce';
        ComicSourceManager().add(
          _makeTestSource(
            key: sourceKey,
            loadPages: (_, _) async => Res(sampleFileUrls.take(2).toList()),
          ),
        );
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        appdata.settings['ocrOverlayMode'] = 1;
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
                name: 'Coalesce Comic',
                chapters: const ComicChapters(<String, String>{
                  'ep1': 'Ep 1',
                }),
                history: _makeHistory(sourceKey, cid),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        final state = readerKey.currentState!;
        final scaffoldCtx = tester
            .state(
              find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_ReaderScaffold',
              ),
            )
            .context;

        final selectGates = <Completer<OcrSelection?>>[];
        final overlayEntry = OverlayEntry(
          builder: (_) => SizedBox(
            width: 120,
            height: 160,
            child: ComicImage(
              image: _SyncTestImageProvider(syncTestImage),
              rawIndex: 0,
              debugOcrSelectChapter: ({
                required sourceKey,
                required cid,
                required eid,
                required paramHash,
              }) {
                final c = Completer<OcrSelection?>();
                selectGates.add(c);
                return c.future;
              },
            ),
          ),
        );
        Overlay.of(scaffoldCtx).insert(overlayEntry);
        addTearDown(() {
          if (overlayEntry.mounted) overlayEntry.remove();
        });

        // Start initial in-flight selectChapter while _ocrPage is still null.
        await tester.pump();
        await tester.pump(Duration.zero);
        expect(selectGates.length, 1);

        var ctxCount = 0;
        var overlayCount = 0;
        void onCtx() => ctxCount++;
        void onOverlay() => overlayCount++;
        state.ocrContextChangedNotifier.addListener(onCtx);
        ocrOverlayChangedNotifier.addListener(onOverlay);
        addTearDown(() {
          state.ocrContextChangedNotifier.removeListener(onCtx);
          ocrOverlayChangedNotifier.removeListener(onOverlay);
        });

        // 1) Multiple deferred calls in SchedulerPhase.idle: first true, second false -> OR coalesced, 1 emit total.
        expect(SchedulerBinding.instance.schedulerPhase, SchedulerPhase.idle);
        state.invalidateOcrContext(
          notifyOverlay: true,
          deferNotifications: true,
        );
        state.invalidateOcrContext(
          notifyOverlay: false,
          deferNotifications: true,
        );
        expect(ctxCount, 0);
        expect(overlayCount, 0);

        await tester.pump();
        await tester.pump(Duration.zero);
        expect(ctxCount, 1);
        expect(overlayCount, 1);
        expect(selectGates.length, 2);

        // Stale request #0 completes late -> must be dropped (not written back).
        selectGates[0].complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'STALE_BEFORE_LOCAL_RESET',
            ),
            file: File(p.join(tempDir.path, 'stale_local.json')),
            paramHash: buildOcrParamHashFromOptions(
              readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
            ),
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(
          tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((w) => w.painter)
              .whereType<OcrOverlayPainter>(),
          isEmpty,
        );

        // 2) Deferred notifyOverlay: true interleaved with synchronous notifyOverlay: false
        //    must emit BOTH once synchronously and suppress the queued post-frame callback.
        ctxCount = 0;
        overlayCount = 0;
        state.invalidateOcrContext(
          notifyOverlay: true,
          deferNotifications: true,
        );
        state.invalidateOcrContext(
          notifyOverlay: false,
          deferNotifications: false,
        );
        expect(ctxCount, 1);
        expect(overlayCount, 1);

        await tester.pump();
        await tester.pump(Duration.zero);
        expect(ctxCount, 1);
        expect(overlayCount, 1);
        expect(selectGates.length, 3);

        // Resolve latest request #2 -> renders cleanly.
        selectGates[2].complete(
          OcrSelection(
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid,
              eid: 'ep1',
              rawIndex: 0,
              text: 'LATEST_COALESCED_OCR',
            ),
            file: File(p.join(tempDir.path, 'latest_coalesced.json')),
            paramHash: buildOcrParamHashFromOptions(
              readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
            ),
            matchesCurrentParameters: true,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(
          tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((w) => w.painter)
              .whereType<OcrOverlayPainter>()
              .single
              .page
              .lines
              .single
              .text,
          'LATEST_COALESCED_OCR',
        );

        overlayEntry.remove();
        await tester.pump();
        await _unmountWidgetTree(tester);
      },
    );

    testWidgets(
      'Disposing Reader before queued didUpdateWidget postFrameCallback runs does not touch disposed notifiers',
      (tester) async {
        const sourceKey = 'ocr_s2_dispose_before_postframe_src';
        const cid1 = 'comic_dispose_1';
        const cid2 = 'comic_dispose_2';
        ComicSourceManager().add(
          _makeTestSource(
            key: sourceKey,
            loadPages: (_, _) async => Res(sampleFileUrls.take(2).toList()),
          ),
        );
        addTearDown(() => ComicSourceManager().remove(sourceKey));

        appdata.settings['ocrOverlayMode'] = 1;
        final paramHash1 = buildOcrParamHashFromOptions(
          readReaderOcrOptions(cid: cid1, sourceKey: sourceKey),
        );
        await tester.runAsync(
          () => OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid1,
            eid: 'ep1',
            paramHash: paramHash1,
            document: _makeOcrDoc(
              sourceKey: sourceKey,
              cid: cid1,
              eid: 'ep1',
              rawIndex: 0,
              text: 'DISPOSE_TEST_OCR_1',
            ),
          ),
        );

        var currentCid = cid1;
        late StateSetter hostSetState;
        final readerKey = GlobalKey<ReaderState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) =>
                WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  hostSetState = setState;
                  return Reader(
                    key: readerKey,
                    type: ComicType.fromKey(sourceKey),
                    cid: currentCid,
                    name: 'Dispose Before PostFrame',
                    chapters: const ComicChapters(<String, String>{
                      'ep1': 'Ep 1',
                    }),
                    history: _makeHistory(sourceKey, currentCid),
                    initialChapter: 1,
                    initialPage: 1,
                    author: 'Author',
                    tags: const [],
                  );
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        final overlayBefore = ocrOverlayChangedNotifier.value;

        // Run buildScope to execute ReaderState.didUpdateWidget (queuing postFrameCallback),
        // then unmount Reader in the next drawFrame so finalizeTree disposes notifiers before
        // that postFrameCallback executes.
        hostSetState(() {
          currentCid = cid2;
        });
        tester.binding.buildOwner!.buildScope(tester.binding.rootElement!);

        await _unmountWidgetTree(tester);
        expect(tester.takeException(), isNull);
        expect(ocrOverlayChangedNotifier.value, overlayBefore);

        // Remounting a fresh Reader afterwards remains clean and functional.
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) =>
                WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                type: ComicType.fromKey(sourceKey),
                cid: cid1,
                name: 'Fresh Reader After Dispose',
                chapters: const ComicChapters(<String, String>{
                  'ep1': 'Ep 1',
                }),
                history: _makeHistory(sourceKey, cid1),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        for (var i = 0; i < 40; i++) {
          final painters = tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((w) => w.painter)
              .whereType<OcrOverlayPainter>()
              .toList();
          if (painters.isNotEmpty) break;
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(Duration.zero);
        }
        expect(
          tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((w) => w.painter)
              .whereType<OcrOverlayPainter>()
              .single
              .page
              .lines
              .single
              .text,
          'DISPOSE_TEST_OCR_1',
        );
        expect(tester.takeException(), isNull);

        await _unmountWidgetTree(tester);
      },
    );
});
}

class _FramePaintProbePainter extends CustomPainter {
  const _FramePaintProbePainter({
    required this.token,
    required this.onPaint,
  });

  final int token;
  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) {
    onPaint();
  }

  @override
  bool shouldRepaint(covariant _FramePaintProbePainter oldDelegate) =>
      oldDelegate.token != token;
}

extension on TranslationDocument {
  TranslationDocument letCopyWithHash(String hash) => TranslationDocument(
    schemaVersion: schemaVersion,
    sourceKey: sourceKey,
    cid: cid,
    eid: eid,
    ocrParamHash: hash,
    pages: pages,
  );
}
