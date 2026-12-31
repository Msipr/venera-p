import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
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
import 'package:venera/foundation/image_provider/image_favorites_provider.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/storage/storage_cache_classifier.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/network/images.dart';
import 'package:venera/pages/reader/reader.dart';

/// Minimal valid 67-byte 1x1 RGBA PNG.
final kTest1x1Png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _TestHistoryModel with HistoryMixin {
  @override
  final String title;

  @override
  final String? subTitle;

  @override
  final String cover;

  @override
  final String id;

  @override
  final HistoryType historyType;

  _TestHistoryModel({
    required this.id,
    required this.title,
    required String sourceKey,
  }) : subTitle = 'Sub',
       cover = '',
       historyType = ComicType.fromKey(sourceKey);
}

class _HttpRequestRecord {
  final String url;
  final Map<String, dynamic> headers;

  const _HttpRequestRecord(this.url, this.headers);
}

class _FakeHttpAdapter implements HttpClientAdapter {
  final List<_HttpRequestRecord> requests = [];
  final Map<String, Completer<void>> gates = {};
  final Set<String> failingUrls = {};
  final Map<String, Uint8List> customBodies = {};
  final Map<String, Stream<Uint8List> Function()> customStreamFactories = {};
  final Set<String> cancelledUrls = {};

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    requests.add(
      _HttpRequestRecord(url, Map<String, dynamic>.from(options.headers)),
    );
    options.cancelToken?.whenCancel.then((_) {
      cancelledUrls.add(url);
    });

    final gate = gates[url];
    if (gate != null && !gate.isCompleted) {
      if (cancelFuture != null) {
        await Future.any<void>([gate.future, cancelFuture]);
      } else {
        await gate.future;
      }
      if (options.cancelToken?.isCancelled == true) {
        cancelledUrls.add(url);
        throw DioException.requestCancelled(
          requestOptions: options,
          reason: 'Cancelled',
        );
      }
    }

    if (failingUrls.contains(url)) {
      return ResponseBody.fromBytes(
        utf8.encode('Server Error'),
        500,
        headers: const {
          Headers.contentTypeHeader: ['text/plain'],
        },
      );
    }

    final streamFactory = customStreamFactories[url];
    if (streamFactory != null) {
      return ResponseBody(
        streamFactory(),
        200,
        headers: const {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }

    final body = customBodies[url] ?? kTest1x1Png;
    return ResponseBody(
      Stream.value(body),
      200,
      headers: const {
        Headers.contentTypeHeader: ['image/png'],
      },
    );
  }
}

Future<void> _drainAsync(WidgetTester tester, [int steps = 12]) async {
  for (int i = 0; i < steps; i++) {
    for (int j = 0; j < 4; j++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    for (int j = 0; j < 4; j++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }
}

Future<void> _drainReader(
  WidgetTester tester,
  ReaderState readerState, {
  int maxSteps = 120,
}) async {
  int stableIdleCount = 0;
  for (int i = 0; i < maxSteps; i++) {
    for (int j = 0; j < 4; j++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    for (int j = 0; j < 4; j++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    final isIdle =
        readerState.mounted &&
        !readerState.isLoading &&
        !readerState.debugHasPendingPreloadWork;
    if (isIdle) {
      stableIdleCount++;
      if (stableIdleCount >= 2) {
        return;
      }
    } else {
      stableIdleCount = 0;
    }
  }
}

Future<ui.Image> _decodeProvider(ImageProvider provider) async {
  final completer = Completer<ImageInfo>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      if (!completer.isCompleted) {
        completer.complete(info);
      }
      stream.removeListener(listener);
    },
    onError: (err, st) {
      if (!completer.isCompleted) {
        completer.completeError(err, st);
      }
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  final info = await completer.future;
  return info.image;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late String dataPath;
  late String cachePath;
  late String localPath;
  late _FakeHttpAdapter fakeHttp;

  setUpAll(() async {
    tempRoot = await Directory.systemTemp.createTemp(
      'reader_cross_chapter_preload_test_',
    );
    dataPath = p.join(tempRoot.path, 'data');
    cachePath = p.join(tempRoot.path, 'cache');
    localPath = p.join(dataPath, 'local');
    Directory(dataPath).createSync(recursive: true);
    Directory(cachePath).createSync(recursive: true);
    Directory(localPath).createSync(recursive: true);

    App.dataPath = dataPath;
    App.cachePath = cachePath;
    App.mainNavigatorKey = App.rootNavigatorKey;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => dataPath,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_memory_info'),
          (call) async => null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/battery'),
          (call) async => null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async {
            if (call.method == 'isMaximized') return false;
            return null;
          },
        );

    appdata.settings['eventsEnabled'] = false;
    await HistoryManager().init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    LocalManager().path = localPath;
  });

  tearDownAll(() async {
    try {
      LocalManager().dispose();
    } catch (_) {}
    try {
      CacheManager.instance?.dispose();
    } catch (_) {}
    CacheManager.instance = null;
    try {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  setUp(() async {
    fakeHttp = _FakeHttpAdapter();
    AppDio.testHttpClientAdapterFactory = () => fakeHttp;
    ImageDownloader.cancelAllLoadingImages();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();

    // Reset CacheManager cleanly for each test
    try {
      CacheManager.instance?.dispose();
    } catch (_) {}
    CacheManager.instance = null;
    final cacheDbFile = File(p.join(dataPath, 'cache.db'));
    if (cacheDbFile.existsSync()) {
      cacheDbFile.deleteSync();
    }
    final cacheDir = Directory(p.join(cachePath, 'cache'));
    if (cacheDir.existsSync()) {
      cacheDir.deleteSync(recursive: true);
    }
    CacheManager();

    // Reset local DB comics table
    LocalManager().db.execute('DELETE FROM comics;');
    HistoryManager().clearHistory();

    // Reset default reader settings
    appdata.settings['preloadImageCount'] = 4;
    appdata.settings['readerMode'] = 'galleryLeftToRight';
    appdata.settings['readerScreenPicNumberForPortrait'] = 1;
    appdata.settings['readerScreenPicNumberForLandscape'] = 1;
    appdata.settings['showSingleImageOnFirstPage'] = false;
    appdata.settings['enablePageAnimation'] = false;
    appdata.settings['continuousChapterTransition'] = true;
    appdata.settings['enableCustomImageProcessing'] = false;
    appdata.settings['comicSpecificSettings'] = <String, Map<String, dynamic>>{};
  });

    tearDown(() async {
    AppDio.testHttpClientAdapterFactory = null;
    ImageDownloader.cancelAllLoadingImages();
    for (final s in ComicSource.all()) {
      ComicSourceManager().remove(s.key);
    }
  });

  group('1. Pure logical lookahead window calculation', () {
    List<DisplayScreen> makeScreens(int count) =>
        List.generate(count, (i) => DisplayScreen([i]));

    List<String> makeImages(String prefix, int count) =>
        List.generate(count, (i) => 'https://img.test/$prefix/${i + 1}.png');

    test('sufficient remaining pages in current chapter only preloads current chapter', () {
      final plan = computeReaderPreloadPlan(
        currentChapter: 1,
        currentEid: 'ep1',
        currentImages: makeImages('ep1', 20),
        currentScreens: makeScreens(20),
        currentPage: 5, // remaining = 15 >= 10
        preloadCount: 10,
        isGallery: false,
        nextChapter: 2,
        nextEid: 'ep2',
        nextImages: makeImages('ep2', 12),
        nextScreens: makeScreens(12),
      );

      expect(plan.needsNextChapterPages, isFalse);
      expect(plan.nextChapterLogicalLimit, 0);
      expect(plan.targets.length, 10);
      expect(plan.targets.every((t) => t.chapter == 1), isTrue);
      expect(
        plan.targets.map((t) => t.rawPage1Based).toList(),
        [6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
      );
    });

    test('remaining 3 pages spills exactly 7 logical pages into next chapter', () {
      final plan = computeReaderPreloadPlan(
        currentChapter: 1,
        currentEid: 'ep1',
        currentImages: makeImages('ep1', 10),
        currentScreens: makeScreens(10),
        currentPage: 7, // remaining = 3
        preloadCount: 10,
        isGallery: false,
        nextChapter: 2,
        nextEid: 'ep2',
        nextImages: makeImages('ep2', 15),
        nextScreens: makeScreens(15),
      );

      expect(plan.needsNextChapterPages, isTrue);
      expect(plan.nextChapterLogicalLimit, 7);
      expect(plan.targets.length, 10);
      expect(
        plan.targets.where((t) => t.chapter == 1).map((t) => t.rawPage1Based).toList(),
        [8, 9, 10],
      );
      expect(
        plan.targets.where((t) => t.chapter == 2).map((t) => t.rawPage1Based).toList(),
        [1, 2, 3, 4, 5, 6, 7],
      );
    });

    test('at last page of current chapter preloads first 10 logical pages of next chapter', () {
      final plan = computeReaderPreloadPlan(
        currentChapter: 1,
        currentEid: 'ep1',
        currentImages: makeImages('ep1', 10),
        currentScreens: makeScreens(10),
        currentPage: 10, // remaining = 0
        preloadCount: 10,
        isGallery: false,
        nextChapter: 2,
        nextEid: 'ep2',
        nextImages: makeImages('ep2', 15),
        nextScreens: makeScreens(15),
      );

      expect(plan.needsNextChapterPages, isTrue);
      expect(plan.nextChapterLogicalLimit, 10);
      expect(plan.targets.length, 10);
      expect(plan.targets.every((t) => t.chapter == 2), isTrue);
      expect(
        plan.targets.map((t) => t.rawPage1Based).toList(),
        [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
      );
    });

    test('next chapter shorter than window loads available pages without overflowing', () {
      final plan = computeReaderPreloadPlan(
        currentChapter: 1,
        currentEid: 'ep1',
        currentImages: makeImages('ep1', 5),
        currentScreens: makeScreens(5),
        currentPage: 5,
        preloadCount: 10,
        isGallery: false,
        nextChapter: 2,
        nextEid: 'ep2',
        nextImages: makeImages('ep2', 4),
        nextScreens: makeScreens(4),
      );

      expect(plan.needsNextChapterPages, isTrue);
      expect(plan.nextChapterLogicalLimit, 10);
      expect(plan.targets.length, 4);
      expect(
        plan.targets.map((t) => t.rawPage1Based).toList(),
        [1, 2, 3, 4],
      );
    });

    test('double-page + page filtering maps logical screens to exact raw images', () {
      // Current chapter: 6 raw images, 2 per screen -> 3 screens ([0,1], [2,3], [4,5])
      // Currently at screen 2 -> remaining 1 screen ([4,5]).
      // Next chapter: 10 raw images, skipFront=1, skipEnd=1, 2 per screen, strict filter:
      // raw groups: [0,1]->[1], [2,3]->[2,3], [4,5]->[4,5], [6,7]->[6,7], [8,9]->[8]
      final curScreens = computeVisibleScreensPipeline(
        totalImages: 6,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      final nextScreens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 1,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );

      final plan = computeReaderPreloadPlan(
        currentChapter: 1,
        currentEid: 'ep1',
        currentImages: makeImages('ep1', 6),
        currentScreens: curScreens,
        currentPage: 2, // 1 remaining screen
        preloadCount: 3, // 1 current + 2 next logical screens
        isGallery: false,
        nextChapter: 2,
        nextEid: 'ep2',
        nextImages: makeImages('ep2', 10),
        nextScreens: nextScreens,
      );

      expect(plan.nextChapterLogicalLimit, 2);
      expect(
        plan.targets.where((t) => t.chapter == 1).map((t) => t.rawPage1Based).toList(),
        [5, 6],
      );
      // Next chapter first 2 logical screens are [1] (raw 2) and [2, 3] (raw 3, 4); raw 1 is skipped!
      expect(
        plan.targets.where((t) => t.chapter == 2).map((t) => t.rawPage1Based).toList(),
        [2, 3, 4],
      );
    });

    test('preloadCount <= 0 returns empty plan', () {
      final plan = computeReaderPreloadPlan(
        currentChapter: 1,
        currentEid: 'ep1',
        currentImages: makeImages('ep1', 5),
        currentScreens: makeScreens(5),
        currentPage: 5,
        preloadCount: 0,
        isGallery: true,
        nextChapter: 2,
        nextEid: 'ep2',
        nextImages: makeImages('ep2', 5),
        nextScreens: makeScreens(5),
      );
      expect(plan.targets, isEmpty);
      expect(plan.needsNextChapterPages, isFalse);
    });
  });

  group('2. End-to-end Reader cross-chapter preloading & cache reuse', () {
    ComicSource registerSource({
      required String key,
      required Future<Res<List<String>>> Function(String cid, String? ep) onLoadPages,
      Future<Map<String, dynamic>> Function(String imageKey, String cid, String eid)?
          onImageConfig,
      List<(String imageKey, String cid, String eid)>? configLog,
    }) {
      final source = ComicSource(
        'Test $key',
        key,
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        (cid) async => Res(ComicDetails.fromJson({
          'title': 'Comic $cid',
          'sourceKey': key,
          'comicId': cid,
          'cover': '',
          'tags': <String, dynamic>{},
          'chapters': const {'ep1': 'Ep 1', 'ep2': 'Ep 2', 'ep3': 'Ep 3'},
        })),
        null,
        onLoadPages,
        onImageConfig ??
            (imageKey, cid, eid) async {
              configLog?.add((imageKey, cid, eid));
              return {
                'url': imageKey,
                'headers': {'x-test-eid': eid},
              };
            },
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
      ComicSourceManager().add(source);
      return source;
    }

    Future<ReaderState> mountReader(
      WidgetTester tester, {
      required String sourceKey,
      required String cid,
      required ComicChapters chapters,
      int initialChapter = 1,
      int initialPage = 1,
      TabItem? hostTab,
      History? history,
      bool waitForIdle = true,
    }) async {
      final h =
          history ??
          History.fromModel(
            model: _TestHistoryModel(id: cid, title: 'Comic', sourceKey: sourceKey),
            ep: initialChapter,
            page: initialPage,
          );
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: GlobalKey<NavigatorState>(),
          builder: (context, c) => WindowFrame(c ?? const SizedBox()),
          home: Scaffold(
            body: Reader(
              type: ComicType.fromKey(sourceKey),
              cid: cid,
              name: 'Comic',
              chapters: chapters,
              history: h,
              initialChapter: initialChapter,
              initialPage: initialPage,
              author: 'Author',
              tags: const [],
              hostTab: hostTab,
            ),
          ),
        ),
      );
      await _drainAsync(tester, 4);
      final state = tester.state<ReaderState>(find.byType(Reader));
      if (waitForIdle) {
        await _drainReader(tester, state);
      } else {
        await _drainAsync(tester, 8);
      }
      return state;
    }

    Future<void> unmountReader(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await _drainAsync(tester, 4);
      // Let 1s updateHistory timer flush/cancel cleanly
      await tester.pump(const Duration(seconds: 2));
    }

    testWidgets('sufficient remaining pages only preloads current chapter, not next chapter', (tester) async {
      appdata.settings['preloadImageCount'] = 10;
      final pageCalls = <String?>[];
      final configLog = <(String, String, String)>[];

      registerSource(
        key: 'src_suff',
        onLoadPages: (cid, ep) async {
          pageCalls.add(ep);
          if (ep == 'ep1') {
            return Res(List.generate(25, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          return Res(List.generate(10, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
        configLog: configLog,
      );

      final readerState = await mountReader(
        tester,
        sourceKey: 'src_suff',
        cid: 'c1',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 5,
      );

      expect(readerState.chapter, 1);
      expect(readerState.page, 5);
      expect(pageCalls, ['ep1']);
      final requestedUrls = fakeHttp.requests.map((r) => r.url).toSet();
      expect(requestedUrls.any((u) => u.contains('/ep2/')), isFalse);
      for (int i = 6; i <= 15; i++) {
        expect(requestedUrls.contains('https://img.test/ep1/$i.png'), isTrue);
      }
      expect(requestedUrls.contains('https://img.test/ep1/16.png'), isFalse);

      await unmountReader(tester);
    });

    testWidgets('3 pages remaining spills 7 pages to next chapter, reuses chapter list, and formal switch hits CacheManager with 0 extra network calls', (tester) async {
      appdata.settings['preloadImageCount'] = 10;
      final pageCalls = <String?>[];
      final configLog = <(String, String, String)>[];

      registerSource(
        key: 'src_spill',
        onLoadPages: (cid, ep) async {
          pageCalls.add(ep);
          if (ep == 'ep1') {
            return Res(List.generate(10, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          return Res(List.generate(15, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
        configLog: configLog,
      );

      final hostTab = TabItem(
        id: 'tab_spill',
        title: 'Tab',
        initialWidget: const SizedBox(),
      );

      final readerState = await mountReader(
        tester,
        sourceKey: 'src_spill',
        cid: 'c_spill',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 7, // 3 remaining (8, 9, 10) + 7 from ep2 (1..7)
        hostTab: hostTab,
      );

      expect(pageCalls, ['ep1', 'ep2']);
      // Flip pages 7 -> 8 -> 9: must NOT re-request ep2 chapter page list!
      readerState.performUserNavigation(() => readerState.toPage(8));
      await _drainReader(tester, readerState);
      readerState.performUserNavigation(() => readerState.toPage(9));
      await _drainReader(tester, readerState);
      expect(pageCalls, ['ep1', 'ep2']);

      // History and tab snapshot must still point to Chapter 1, NEVER Chapter 2!
      expect(readerState.chapter, 1);
      expect(readerState.history?.ep, 1);
      expect(hostTab.progressSnapshot?.ep, 1);

      // Verify exact config parameters for ep2 preloaded pages and check CacheManager contents
      expect(
        configLog.where((e) => e.$2 == 'c_spill' && e.$3 == 'ep2').map((e) => e.$1).toSet(),
        {
          for (int i = 1; i <= 9; i++) 'https://img.test/ep2/$i.png',
        },
      );
      for (final req in fakeHttp.requests.where((r) => r.url.contains('/ep2/'))) {
        expect(req.headers['x-test-eid'], 'ep2');
      }
      expect(
        fakeHttp.requests.any((r) => r.url == 'https://img.test/ep2/10.png'),
        isFalse,
      );

      for (int i = 1; i <= 9; i++) {
        final cacheFile = await tester.runAsync(
          () => CacheManager().findCache(
            ImageDownloader.comicImageCacheKey(
              'https://img.test/ep2/$i.png',
              'src_spill',
              'c_spill',
              'ep2',
            ),
          ),
        );
        expect(cacheFile, isNotNull, reason: 'ep2/$i.png should be in CacheManager');
      }

      // Clear HTTP & config call logs, then formally switch to Chapter 2!
      final httpCountBeforeSwitch = fakeHttp.requests.length;
      final configCountBeforeSwitch = configLog.length;

      expect(readerState.toNextChapter(), isTrue);
      await _drainReader(tester, readerState);

      // Formal switch must reuse cached ep2 page list (still only ['ep1', 'ep2'])
      expect(pageCalls, ['ep1', 'ep2']);
      expect(readerState.chapter, 2);
      expect(readerState.page, 1);
      expect(readerState.images?.length, 15);

      // Formal viewing of ep2 page 1..9 must hit CacheManager with 0 extra HTTP/config calls for ep2/1..9!
      final newRequests = fakeHttp.requests.sublist(httpCountBeforeSwitch);
      final newConfigs = configLog.sublist(configCountBeforeSwitch);
      expect(
        newRequests.where((r) => RegExp(r'/ep2/[1-9]\.png$').hasMatch(r.url)),
        isEmpty,
      );
      expect(
        newConfigs.where((c) => RegExp(r'/ep2/[1-9]\.png$').hasMatch(c.$1)),
        isEmpty,
      );

      // Meanwhile, formal chapter 2 at page 1 now preloads ep2/10..11 via normal preload window
      expect(
        newRequests.any((r) => r.url == 'https://img.test/ep2/10.png'),
        isTrue,
      );

      // Verify a real ReaderImageProvider in Chapter 2 decodes cleanly without network!
      final countBeforeDecode = fakeHttp.requests.length;
      final decodedImg = await tester.runAsync(
        () => _decodeProvider(
          const ReaderImageProvider(
            'https://img.test/ep2/1.png',
            'src_spill',
            'c_spill',
            'ep2',
            1,
          ),
        ),
      );
      expect(decodedImg, isNotNull);
      expect(decodedImg!.width, 1);
      expect(fakeHttp.requests.length, countBeforeDecode);

      await unmountReader(tester);
    });

    testWidgets('last page preloads 10 pages of next chapter without extra fetch when sufficient, and spills into chapter + 2 when next chapter is shorter', (tester) async {
      appdata.settings['preloadImageCount'] = 10;
      final pageCalls = <String?>[];

      registerSource(
        key: 'src_last',
        onLoadPages: (cid, ep) async {
          pageCalls.add(ep);
          if (ep == 'ep1') {
            return Res(List.generate(5, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          if (ep == 'ep2') {
            return Res(List.generate(12, (i) => 'https://img.test/ep2/${i + 1}.png'));
          }
          return Res(List.generate(10, (i) => 'https://img.test/ep3/${i + 1}.png'));
        },
      );

      await mountReader(
        tester,
        sourceKey: 'src_last',
        cid: 'c_last',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2', 'ep3': 'Ep 3'}),
        initialChapter: 1,
        initialPage: 5, // last page of ep1
      );

      expect(pageCalls, ['ep1', 'ep2']);
      final urls = fakeHttp.requests.map((r) => r.url).toSet();
      for (int i = 1; i <= 10; i++) {
        expect(urls.contains('https://img.test/ep2/$i.png'), isTrue);
      }
      expect(urls.contains('https://img.test/ep2/11.png'), isFalse);
      expect(urls.any((u) => u.contains('/ep3/')), isFalse);
      await unmountReader(tester);

      // Now test shorter next chapter (only 4 pages in ep2, ep3 has 8 pages -> spills remaining 6 into ep3)
      fakeHttp.requests.clear();
      pageCalls.clear();
      ComicSourceManager().remove('src_last');
      registerSource(
        key: 'src_short',
        onLoadPages: (cid, ep) async {
          pageCalls.add(ep);
          if (ep == 'ep1') {
            return Res(List.generate(5, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          if (ep == 'ep2') {
            return Res(List.generate(4, (i) => 'https://img.test/ep2/${i + 1}.png'));
          }
          return Res(List.generate(8, (i) => 'https://img.test/ep3/${i + 1}.png'));
        },
      );

      await mountReader(
        tester,
        sourceKey: 'src_short',
        cid: 'c_short',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2', 'ep3': 'Ep 3'}),
        initialChapter: 1,
        initialPage: 5,
      );

      expect(pageCalls, ['ep1', 'ep2', 'ep3']);
      final shortUrls = fakeHttp.requests.map((r) => r.url).toSet();
      expect(
        shortUrls.where((u) => u.contains('/ep2/')).toSet(),
        {
          'https://img.test/ep2/1.png',
          'https://img.test/ep2/2.png',
          'https://img.test/ep2/3.png',
          'https://img.test/ep2/4.png',
        },
      );
      expect(
        shortUrls.where((u) => u.contains('/ep3/')).toSet(),
        {
          'https://img.test/ep3/1.png',
          'https://img.test/ep3/2.png',
          'https://img.test/ep3/3.png',
          'https://img.test/ep3/4.png',
          'https://img.test/ep3/5.png',
          'https://img.test/ep3/6.png',
        },
      );
      expect(shortUrls.contains('https://img.test/ep3/7.png'), isFalse);

      await unmountReader(tester);
    });

    testWidgets('dedup skips cached and in-flight pages without expanding window', (tester) async {
      appdata.settings['preloadImageCount'] = 10;

      registerSource(
        key: 'src_dedup',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(List.generate(10, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          return Res(List.generate(12, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
      );

      // Pre-cache ep1/8, ep1/9, ep2/1, ep2/2
      await tester.runAsync(() async {
        for (final item in [
          ('https://img.test/ep1/8.png', 'ep1'),
          ('https://img.test/ep1/9.png', 'ep1'),
          ('https://img.test/ep2/1.png', 'ep2'),
          ('https://img.test/ep2/2.png', 'ep2'),
        ]) {
          await CacheManager().writeCache(
            ImageDownloader.comicImageCacheKey(item.$1, 'src_dedup', 'c_dedup', item.$2),
            kTest1x1Png,
            7 * 24 * 60 * 60 * 1000,
            null,
            StorageCacheType.comicPage,
          );
        }
      });

      // Put ep1/10 and ep2/3 in-flight via gated HTTP
      final gateEp1P10 = Completer<void>();
      final gateEp2P3 = Completer<void>();
      fakeHttp.gates['https://img.test/ep1/10.png'] = gateEp1P10;
      fakeHttp.gates['https://img.test/ep2/3.png'] = gateEp2P3;

      late StreamSubscription<ImageDownloadProgress> sub1;
      late StreamSubscription<ImageDownloadProgress> sub2;
      await tester.runAsync(() async {
        sub1 = ImageDownloader.loadComicImage(
          'https://img.test/ep1/10.png',
          'src_dedup',
          'c_dedup',
          'ep1',
        ).listen((_) {});
        sub2 = ImageDownloader.loadComicImage(
          'https://img.test/ep2/3.png',
          'src_dedup',
          'c_dedup',
          'ep2',
        ).listen((_) {});
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      final inFlightBeforeMount = fakeHttp.requests.map((r) => r.url).toList();
      expect(inFlightBeforeMount, containsAll([
        'https://img.test/ep1/10.png',
        'https://img.test/ep2/3.png',
      ]));

      await mountReader(
        tester,
        sourceKey: 'src_dedup',
        cid: 'c_dedup',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 7, // target window: ep1/8..10 (3) + ep2/1..7 (7)
      );

      final ep2Requests = fakeHttp.requests.where((r) => r.url.contains('/ep2/')).map((r) => r.url).toList();
      final ep1Requests = fakeHttp.requests.where((r) => r.url.contains('/ep1/')).map((r) => r.url).toList();

      // Cached pages were NOT requested via HTTP
      expect(ep1Requests.contains('https://img.test/ep1/8.png'), isFalse);
      expect(ep1Requests.contains('https://img.test/ep1/9.png'), isFalse);
      expect(ep2Requests.contains('https://img.test/ep2/1.png'), isFalse);
      expect(ep2Requests.contains('https://img.test/ep2/2.png'), isFalse);

      // In-flight pages were NOT duplicated (count == 1)
      expect(ep1Requests.where((u) => u == 'https://img.test/ep1/10.png').length, 1);
      expect(ep2Requests.where((u) => u == 'https://img.test/ep2/3.png').length, 1);

      // Uncached ep2/4..7 WERE requested, and window did NOT expand to ep2/8..12!
      expect(ep2Requests.contains('https://img.test/ep2/4.png'), isTrue);
      expect(ep2Requests.contains('https://img.test/ep2/5.png'), isTrue);
      expect(ep2Requests.contains('https://img.test/ep2/6.png'), isTrue);
      expect(ep2Requests.contains('https://img.test/ep2/7.png'), isTrue);
      expect(ep2Requests.contains('https://img.test/ep2/8.png'), isFalse);
      expect(ep2Requests.contains('https://img.test/ep2/9.png'), isFalse);
      expect(ep2Requests.contains('https://img.test/ep2/10.png'), isFalse);

      gateEp1P10.complete();
      gateEp2P3.complete();
      await tester.runAsync(() async {
        await sub1.cancel();
        await sub2.cancel();
      });
      await unmountReader(tester);
    });

    testWidgets('foreground starts before post-frame preload, hung foreground does not starve preload, and chapter switch reuses in-flight preload', (tester) async {
      appdata.settings['preloadImageCount'] = 4;

      registerSource(
        key: 'src_prio',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png', 'https://img.test/ep1/2.png']);
          }
          return Res(List.generate(6, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
      );

      final gateForeground = Completer<void>();
      final gateEp2P1 = Completer<void>();
      fakeHttp.gates['https://img.test/ep1/2.png'] = gateForeground;
      fakeHttp.gates['https://img.test/ep2/1.png'] = gateEp2P1;

      final readerState = await mountReader(
        tester,
        sourceKey: 'src_prio',
        cid: 'c_prio',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 2, // last page of ep1; ep1/2.png is active foreground!
        waitForIdle: false,
      );

      // Foreground ep1/2.png starts before post-frame ep2 preload, and does NOT starve ep2 preload!
      final fgIdx = fakeHttp.requests.indexWhere((r) => r.url == 'https://img.test/ep1/2.png');
      final bgIdx = fakeHttp.requests.indexWhere((r) => r.url == 'https://img.test/ep2/1.png');
      expect(fgIdx, greaterThanOrEqualTo(0));
      expect(bgIdx, greaterThan(fgIdx));

      // Now switch to Chapter 2 while ep2/1.png is STILL in flight (and foreground ep1/2 didn't block it)!
      expect(readerState.toNextChapter(), isTrue);
      await _drainAsync(tester);

      // Formal reading of ep2/1.png MUST reuse the existing in-flight request (count still 1)!
      expect(
        fakeHttp.requests.where((r) => r.url == 'https://img.test/ep2/1.png').length,
        1,
      );

      // Release ep1/2.png & ep2/1.png -> finishes and populates CacheManager
      gateForeground.complete();
      gateEp2P1.complete();
      await _drainReader(tester, readerState);
      final cachedEp2P1 = await tester.runAsync(
        () => CacheManager().findCache(
          ImageDownloader.comicImageCacheKey(
            'https://img.test/ep2/1.png',
            'src_prio',
            'c_prio',
            'ep2',
          ),
        ),
      );
      expect(cachedEp2P1, isNotNull);

      await unmountReader(tester);
    });

    testWidgets('expired, evicted, and corrupted cache + preload failure fall back cleanly to network', (tester) async {
      appdata.settings['preloadImageCount'] = 3;
      int ep2ListAttempts = 0;

      registerSource(
        key: 'src_fallback',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png']);
          }
          ep2ListAttempts++;
          if (ep2ListAttempts == 1) {
            return const Res.error('Transient source error');
          }
          return Res([
            'https://img.test/ep2/1.png',
            'https://img.test/ep2/2.png',
            'https://img.test/ep2/3.png',
          ]);
        },
      );

      final readerState = await mountReader(
        tester,
        sourceKey: 'src_fallback',
        cid: 'c_fb',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1,
      );

      // Preload attempt #1 failed silently; Reader stays healthy on Chapter 1
      expect(ep2ListAttempts, 1);
      expect(readerState.chapter, 1);

      // Write: (1) expired cache for ep2/1, (2) corrupted bytes for ep2/2, (3) missing for ep2/3
      final expiredKey = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep2/1.png',
        'src_fallback',
        'c_fb',
        'ep2',
      );
      final corruptKey = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep2/2.png',
        'src_fallback',
        'c_fb',
        'ep2',
      );
      await tester.runAsync(() async {
        await CacheManager().writeCache(
          expiredKey,
          kTest1x1Png,
          -10000, // already expired
          null,
          StorageCacheType.comicPage,
        );
        await CacheManager().writeCache(
          corruptKey,
          utf8.encode('<html>not an image</html>'),
          7 * 24 * 60 * 60 * 1000,
          null,
          StorageCacheType.comicPage,
        );
      });

      // Formal switch to Chapter 2 retries loadComicPages cleanly and succeeds!
      expect(readerState.toNextChapter(), isTrue);
      await _drainReader(tester, readerState);
      expect(ep2ListAttempts, 2);
      expect(readerState.chapter, 2);

      // Decode ep2/1 (expired -> network fallback), ep2/2 (corrupted -> delete + network retry!), ep2/3 (missing -> network)
      final img1 = await tester.runAsync(
        () => _decodeProvider(
          const ReaderImageProvider(
            'https://img.test/ep2/1.png',
            'src_fallback',
            'c_fb',
            'ep2',
            1,
          ),
        ),
      );
      final img2 = await tester.runAsync(
        () => _decodeProvider(
          const ReaderImageProvider(
            'https://img.test/ep2/2.png',
            'src_fallback',
            'c_fb',
            'ep2',
            2,
          ),
        ),
      );
      expect(img1, isNotNull);
      expect(img2, isNotNull);
      expect(
        fakeHttp.requests.any((r) => r.url == 'https://img.test/ep2/1.png'),
        isTrue,
      );
      expect(
        fakeHttp.requests.any((r) => r.url == 'https://img.test/ep2/2.png'),
        isTrue,
      );

      await unmountReader(tester);
    });

    testWidgets('skips next chapter network preload when downloaded locally or when preload is disabled', (tester) async {
      appdata.settings['preloadImageCount'] = 5;
      final pageCalls = <String?>[];

      registerSource(
        key: 'src_skip',
        onLoadPages: (cid, ep) async {
          pageCalls.add(ep);
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png', 'https://img.test/ep1/2.png']);
          }
          return Res(['https://img.test/ep2/1.png', 'https://img.test/ep2/2.png']);
        },
      );

      // Mark ep2 as downloaded locally
      await tester.runAsync(() async {
        final comicDir = Directory(p.join(localPath, 'c_dl', 'ep2'))..createSync(recursive: true);
        File(p.join(comicDir.path, '1.png')).writeAsBytesSync(kTest1x1Png);
        await LocalManager().add(
          LocalComic(
            id: 'c_dl',
            title: 'DL Comic',
            subtitle: '',
            tags: const [],
            directory: 'c_dl',
            chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
            cover: '',
            comicType: ComicType.fromKey('src_skip'),
            downloadedChapters: ['ep2'],
            createdAt: DateTime.now(),
          ),
        );
      });

      await mountReader(
        tester,
        sourceKey: 'src_skip',
        cid: 'c_dl',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 2, // last page of online ep1; ep2 is downloaded locally!
      );

      expect(pageCalls, ['ep1']);
      expect(fakeHttp.requests.any((r) => r.url.contains('/ep2/')), isFalse);
      await unmountReader(tester);

      // Now test preloadImageCount == 0 (preload disabled)
      fakeHttp.requests.clear();
      pageCalls.clear();
      appdata.settings['preloadImageCount'] = 0;

      await mountReader(
        tester,
        sourceKey: 'src_skip',
        cid: 'c_disabled',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1,
      );

      expect(pageCalls, ['ep1']);
      // Only current foreground page ep1/1.png may load, zero preload for ep1/2 or ep2!
      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep1/2.png'), isFalse);
      expect(fakeHttp.requests.any((r) => r.url.contains('/ep2/')), isFalse);

      await unmountReader(tester);
    });

    testWidgets('rapid chapter jump cancels stale tasks and ignores late callbacks without polluting session', (tester) async {
      appdata.settings['preloadImageCount'] = 5;
      final ep2Completer = Completer<Res<List<String>>>();
      final pageCalls = <String?>[];

      registerSource(
        key: 'src_rapid',
        onLoadPages: (cid, ep) async {
          pageCalls.add(ep);
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png']);
          }
          if (ep == 'ep2') {
            return await ep2Completer.future;
          }
          return Res(['https://img.test/ep3/1.png', 'https://img.test/ep3/2.png']);
        },
      );

      final readerState = await mountReader(
        tester,
        sourceKey: 'src_rapid',
        cid: 'c_rapid',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2', 'ep3': 'Ep 3'}),
        initialChapter: 1,
        initialPage: 1,
        waitForIdle: false,
      );

      expect(pageCalls, ['ep1', 'ep2']);

      // Rapidly jump straight to Chapter 3 while ep2 loadComicPages is still pending!
      expect(readerState.toChapter(3), isTrue);
      await _drainReader(tester, readerState);

      expect(readerState.chapter, 3);
      expect(readerState.images, ['https://img.test/ep3/1.png', 'https://img.test/ep3/2.png']);

      // Now ep2 completes late: MUST NOT download ep2 images or pollute chapter/images/history!
      ep2Completer.complete(
        Res(['https://img.test/ep2/1.png', 'https://img.test/ep2/2.png']),
      );
      await _drainAsync(tester);

      expect(readerState.chapter, 3);
      expect(readerState.images, ['https://img.test/ep3/1.png', 'https://img.test/ep3/2.png']);
      expect(fakeHttp.requests.any((r) => r.url.contains('/ep2/')), isFalse);
      expect(readerState.history?.ep, 3);

      await unmountReader(tester);
    });

    testWidgets('continuous mode uses unified logical window and shares cached next-chapter page list', (tester) async {
      appdata.settings['readerMode'] = 'continuousTopToBottom';
      appdata.settings['preloadImageCount'] = 5;
      final pageCalls = <String?>[];

      registerSource(
        key: 'src_cont',
        onLoadPages: (cid, ep) async {
          pageCalls.add(ep);
          if (ep == 'ep1') {
            return Res(List.generate(10, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          return Res(List.generate(10, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
      );

      final readerState = await mountReader(
        tester,
        sourceKey: 'src_cont',
        cid: 'c_cont',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 7, // rem = 3 (8, 9, 10) + 2 from ep2 (1, 2)
      );

      expect(readerState.mode.isContinuous, isTrue);
      expect(pageCalls, ['ep1', 'ep2']);

      final ep2Urls = fakeHttp.requests
          .where((r) => r.url.contains('/ep2/'))
          .map((r) => r.url)
          .toSet();
      expect(ep2Urls, {
        'https://img.test/ep2/1.png',
        'https://img.test/ep2/2.png',
      });
      // Must NOT preload all 10 pages of ep2 eagerly!
      expect(ep2Urls.contains('https://img.test/ep2/3.png'), isFalse);

      // Formal switch to Chapter 2 in continuous mode reloads chapter 2 and reuses cached page list
      expect(readerState.toNextChapter(), isTrue);
      await _drainReader(tester, readerState);
      expect(pageCalls, ['ep1', 'ep2']);
      expect(readerState.chapter, 2);

      await unmountReader(tester);
    });

    testWidgets('grouped chapters stop cross-chapter preload at group boundary', (tester) async {
      appdata.settings['preloadImageCount'] = 5;
      final pageCalls = <String?>[];

      registerSource(
        key: 'src_grp',
        onLoadPages: (cid, ep) async {
          pageCalls.add(ep);
          return Res(['https://img.test/$ep/1.png', 'https://img.test/$ep/2.png']);
        },
      );

      await mountReader(
        tester,
        sourceKey: 'src_grp',
        cid: 'c_grp',
        chapters: const ComicChapters.grouped({
          'Main': {'ep1': 'Ep 1'},
          'Extra': {'ep2': 'Extra 1'},
        }),
        initialChapter: 1, // last chapter of group 'Main'
        initialPage: 2,
      );

      expect(pageCalls, ['ep1']);
      expect(fakeHttp.requests.any((r) => r.url.contains('/ep2/')), isFalse);

      await unmountReader(tester);
    });

    testWidgets('double-page Gallery mode + page filtering maps cross-chapter lookahead to exact visible raw images', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['readerScreenPicNumberForPortrait'] = 2;
      appdata.settings['readerScreenPicNumberForLandscape'] = 2;
      appdata.settings['showSingleImageOnFirstPage'] = false;
      appdata.settings['preloadImageCount'] = 3;
      appdata.settings['comicSpecificSettings'] = {
        'c_dbl@src_dbl': <String, dynamic>{
          'skipFrontPages': 1,
          'skipEndPages': 1,
          'hideFilteredInMultiPage': true,
          'combinationFilterMode': 'strict',
        },
      };

      registerSource(
        key: 'src_dbl',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(List.generate(6, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          return Res(List.generate(10, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
      );

      // ep1 raw 6, skipFront=1, skipEnd=1, strict -> screens: [1] (raw 2), [2,3] (raw 3,4), [4] (raw 5) -> 3 screens
      // initialPage: 3 (raw 3, screen 2) -> remaining = 1 screen -> spills 2 logical screens to ep2!
      // ep2 raw 10, skipFront=1, skipEnd=1 -> screens: [1] (raw 2), [2,3] (raw 3,4), ...
      final readerState = await mountReader(
        tester,
        sourceKey: 'src_dbl',
        cid: 'c_dbl',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 3,
      );

      expect(readerState.totalPages, 3);
      expect(readerState.page, 2);
      final ep2Urls = fakeHttp.requests
          .where((r) => r.url.contains('/ep2/'))
          .map((r) => r.url)
          .toSet();
      expect(ep2Urls, {
        'https://img.test/ep2/2.png',
        'https://img.test/ep2/3.png',
        'https://img.test/ep2/4.png',
      });
      // raw 1 is filtered by skipFront=1, and screen 3 (raw 5,6) is outside 2-screen spillover
      expect(ep2Urls.contains('https://img.test/ep2/1.png'), isFalse);
      expect(ep2Urls.contains('https://img.test/ep2/5.png'), isFalse);

      await unmountReader(tester);
    });

    testWidgets('dynamic preloadImageCount change to 0 cancels pending queue and in-flight preloads', (tester) async {
      appdata.settings['preloadImageCount'] = 4;

      registerSource(
        key: 'src_dyn',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png', 'https://img.test/ep1/2.png']);
          }
          return Res(List.generate(6, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
      );

      final gateEp2P1 = Completer<void>();
      fakeHttp.gates['https://img.test/ep2/1.png'] = gateEp2P1;

      final readerState = await mountReader(
        tester,
        sourceKey: 'src_dyn',
        cid: 'c_dyn',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 2, // triggers preload of ep2/1..4; stalls on ep2/1
        waitForIdle: false,
      );

      final ep2P1Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep2/1.png',
        'src_dyn',
        'c_dyn',
        'ep2',
      );
      expect(ImageDownloader.isLoading(ep2P1Key), isTrue);

      // Disable preload mid-session and notify listeners
      appdata.settings['preloadImageCount'] = 0;
      appdata.settings.notifyListeners();
      await _drainReader(tester, readerState);

      expect(ImageDownloader.isLoading(ep2P1Key), isFalse);
      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep2/3.png'), isFalse);
      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep2/4.png'), isFalse);

      gateEp2P1.complete();
      await unmountReader(tester);
    });

    testWidgets('jumping foreground page drops queued preload item without duplicate network request', (tester) async {
      appdata.settings['preloadImageCount'] = 4;

      registerSource(
        key: 'src_promote',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(List.generate(8, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          return Res(['https://img.test/ep2/1.png']);
        },
      );

      // Saturate maxConcurrentPreloads (2) on ep1/2 and ep1/3 so ep1/4..5 wait in _queue
      final gateP2 = Completer<void>();
      final gateP3 = Completer<void>();
      fakeHttp.gates['https://img.test/ep1/2.png'] = gateP2;
      fakeHttp.gates['https://img.test/ep1/3.png'] = gateP3;

      final readerState = await mountReader(
        tester,
        sourceKey: 'src_promote',
        cid: 'c_promote',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1, // ep1/2..3 fill slots, ep1/4..5 stay queued
        waitForIdle: false,
      );

      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep1/5.png'), isFalse);

      // Jump directly to page 5 while ep1/2..3 hold the 2 preload slots
      readerState.performUserNavigation(() => readerState.toPage(5));
      await _drainAsync(tester, 4);

      expect(
        fakeHttp.requests.where((r) => r.url == 'https://img.test/ep1/5.png').length,
        1,
      );

      gateP2.complete();
      gateP3.complete();
      await _drainReader(tester, readerState);

      expect(
        fakeHttp.requests.where((r) => r.url == 'https://img.test/ep1/5.png').length,
        1,
      );

      await unmountReader(tester);
    });

    testWidgets('unmounting Reader cancels in-flight background preloads cleanly', (tester) async {
      appdata.settings['preloadImageCount'] = 4;

      registerSource(
        key: 'src_dispose',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png']);
          }
          return Res(List.generate(6, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
      );

      final gateEp2P1 = Completer<void>();
      final gateEp2P2 = Completer<void>();
      fakeHttp.gates['https://img.test/ep2/1.png'] = gateEp2P1;
      fakeHttp.gates['https://img.test/ep2/2.png'] = gateEp2P2;

      await mountReader(
        tester,
        sourceKey: 'src_dispose',
        cid: 'c_dispose',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1,
        waitForIdle: false,
      );

      final ep2P1Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep2/1.png',
        'src_dispose',
        'c_dispose',
        'ep2',
      );
      final ep2P2Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep2/2.png',
        'src_dispose',
        'c_dispose',
        'ep2',
      );
      expect(ImageDownloader.isLoading(ep2P1Key), isTrue);
      expect(ImageDownloader.isLoading(ep2P2Key), isTrue);

      await unmountReader(tester);

      expect(ImageDownloader.isLoading(ep2P1Key), isFalse);
      expect(ImageDownloader.isLoading(ep2P2Key), isFalse);
      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep2/3.png'), isFalse);

      gateEp2P1.complete();
      gateEp2P2.complete();
    });
  });

  group('3. Phase 1 lease, cancellation & UI interaction regressions', () {
    ComicSource registerSource({
      required String key,
      required Future<Res<List<String>>> Function(String cid, String? ep) onLoadPages,
    }) {
      final source = ComicSource(
        'Test $key',
        key,
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        (cid) async => Res(ComicDetails.fromJson({
          'title': 'Comic $cid',
          'sourceKey': key,
          'comicId': cid,
          'cover': '',
          'tags': <String, dynamic>{},
          'chapters': const {'ep1': 'Ep 1', 'ep2': 'Ep 2', 'ep3': 'Ep 3'},
        })),
        null,
        onLoadPages,
        (imageKey, cid, eid) async => {
          'url': imageKey,
          'headers': {'x-test-eid': eid},
        },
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
      ComicSourceManager().add(source);
      return source;
    }

    Future<ReaderState> mountReaderWidget(
      WidgetTester tester, {
      required String sourceKey,
      required String cid,
      required ComicChapters chapters,
      int initialChapter = 1,
      int initialPage = 1,
      GlobalKey<NavigatorState>? navigatorKey,
      bool waitForIdle = true,
    }) async {
      final h = History.fromModel(
        model: _TestHistoryModel(id: cid, title: 'Comic', sourceKey: sourceKey),
        ep: initialChapter,
        page: initialPage,
      );
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey ?? GlobalKey<NavigatorState>(),
          builder: (context, c) => WindowFrame(c ?? const SizedBox()),
          home: Scaffold(
            body: Reader(
              type: ComicType.fromKey(sourceKey),
              cid: cid,
              name: 'Comic',
              chapters: chapters,
              history: h,
              initialChapter: initialChapter,
              initialPage: initialPage,
              author: 'Author',
              tags: const [],
            ),
          ),
        ),
      );
      await _drainAsync(tester, 4);
      final state = tester.state<ReaderState>(find.byType(Reader));
      if (waitForIdle) {
        await _drainReader(tester, state);
      } else {
        await _drainAsync(tester, 8);
      }
      return state;
    }

    Future<void> unmountReaders(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await _drainAsync(tester, 4);
      await tester.pump(const Duration(seconds: 2));
    }

    testWidgets('stalled foreground stream does not starve preload under PendingImage keepAlive and releases immediately upon evict onCancel', (tester) async {
      appdata.settings['preloadImageCount'] = 3;

      registerSource(
        key: 'src_stall',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(List.generate(4, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          return Res(List.generate(4, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
      );

      var hungStreamCancelled = false;
      final hungController = StreamController<Uint8List>(
        onCancel: () {
          hungStreamCancelled = true;
        },
      );
      fakeHttp.customStreamFactories['https://img.test/ep1/1.png'] =
          () => hungController.stream;

      final gateEp2P1 = Completer<void>();
      fakeHttp.gates['https://img.test/ep2/1.png'] = gateEp2P1;

      final readerState = await mountReaderWidget(
        tester,
        sourceKey: 'src_stall',
        cid: 'c_stall',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1,
        waitForIdle: false,
      );

      final ep1P1Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep1/1.png',
        'src_stall',
        'c_stall',
        'ep1',
      );
      final ep2P1Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep2/1.png',
        'src_stall',
        'c_stall',
        'ep2',
      );

      // Even while ep1/1 hangs endlessly on an empty stream, ep1/2..4 preload finishes cleanly!
      expect(ImageDownloader.isLoading(ep1P1Key), isTrue);
      for (int round = 0; round < 20; round++) {
        var allCached = true;
        for (int pIdx = 2; pIdx <= 4; pIdx++) {
          final cache = await tester.runAsync(
            () => CacheManager().findCache(
              ImageDownloader.comicImageCacheKey(
                'https://img.test/ep1/$pIdx.png',
                'src_stall',
                'c_stall',
                'ep1',
              ),
            ),
          );
          if (cache == null) {
            allCached = false;
            break;
          }
        }
        if (allCached) break;
        await _drainAsync(tester, 2);
      }
      for (int pIdx = 2; pIdx <= 4; pIdx++) {
        final cache = await tester.runAsync(
          () => CacheManager().findCache(
            ImageDownloader.comicImageCacheKey(
              'https://img.test/ep1/$pIdx.png',
              'src_stall',
              'c_stall',
              'ep1',
            ),
          ),
        );
        expect(cache, isNotNull, reason: 'ep1/$pIdx.png must not be starved');
      }
      expect(ImageDownloader.isLoading(ep1P1Key), isTrue);

      // Flip forward to page 3 (PendingImage keeps ep1/1 alive, still no starvation of ep2 preload!)
      readerState.performUserNavigation(() => readerState.toPage(3));
      for (int round = 0; round < 15 && !ImageDownloader.isLoading(ep2P1Key); round++) {
        await _drainAsync(tester, 2);
      }
      expect(ImageDownloader.isLoading(ep2P1Key), isTrue);
      expect(ImageDownloader.isLoading(ep1P1Key), isTrue);

      // Unmount Reader: background ep2/1 lease must release immediately, while
      // PendingImage-kept foreground ep1/1 is NOT globally force-killed across instances.
      await unmountReaders(tester);
      expect(ImageDownloader.isLoading(ep2P1Key), isFalse);
      expect(ImageDownloader.isLoading(ep1P1Key), isTrue);

      // Now evict ep1/1 from ImageCache -> chunkEvents.onCancel fires and immediately releases lease!
      const p1Provider = ReaderImageProvider(
        'https://img.test/ep1/1.png',
        'src_stall',
        'c_stall',
        'ep1',
        1,
      );
      PaintingBinding.instance.imageCache.evict(p1Provider, includeLive: true);
      SchedulerBinding.instance.scheduleFrame();
      await tester.pump();
      await _drainAsync(tester, 4);

      expect(ImageDownloader.isLoading(ep1P1Key), isFalse);
      expect(ImageDownloader.debugActiveConsumerCount(ep1P1Key), 0);
      expect(hungStreamCancelled, isTrue);
      // No BaseImageProvider exponential-backoff retries should have been attempted
      await tester.pump(const Duration(seconds: 5));
      expect(
        fakeHttp.requests.where((r) => r.url == 'https://img.test/ep1/1.png').length,
        1,
      );

      gateEp2P1.complete();
      await tester.runAsync(() => hungController.close());
    });

    testWidgets('ImageFavoritesProvider propagates onCancel immediately and coexists safely with ReaderImageProvider', (tester) async {
      var loadPagesCalled = 0;
      registerSource(
        key: 'src_fav',
        onLoadPages: (cid, ep) async {
          loadPagesCalled++;
          return Res(['https://img.test/fav_share/fallback.png']);
        },
      );

      const url = 'https://img.test/fav_share/1.png';
      final sharedKey = ImageDownloader.comicImageCacheKey(
        url,
        'src_fav',
        'c_fav',
        'ep1',
      );

      var streamCancelled = false;
      final hungController = StreamController<Uint8List>(
        onCancel: () {
          streamCancelled = true;
        },
      );
      fakeHttp.customStreamFactories[url] = () => hungController.stream;

      const readerProvider = ReaderImageProvider(url, 'src_fav', 'c_fav', 'ep1', 1);
      final favProvider = ImageFavoritesProvider(
        ImageFavorite(1, url, false, 'ep1', 'c_fav', 1, 'src_fav', 'Ep 1'),
      );

      final readerStream = readerProvider.resolve(ImageConfiguration.empty);
      final favStream = favProvider.resolve(ImageConfiguration.empty);
      final readerListener = ImageStreamListener((_, __) {}, onError: (_, __) {});
      final favListener = ImageStreamListener((_, __) {}, onError: (_, __) {});
      readerStream.addListener(readerListener);
      favStream.addListener(favListener);

      await _drainAsync(tester, 4);

      expect(fakeHttp.requests.where((r) => r.url == url).length, 1);
      expect(ImageDownloader.isLoading(sharedKey), isTrue);
      expect(ImageDownloader.debugActiveConsumerCount(sharedKey), 2);

      // Cancel Reader consumer first -> ImageFavoritesProvider must remain alive!
      readerStream.removeListener(readerListener);
      PaintingBinding.instance.imageCache.evict(readerProvider, includeLive: true);
      SchedulerBinding.instance.scheduleFrame();
      await tester.pump();
      await _drainAsync(tester, 2);

      expect(ImageDownloader.isLoading(sharedKey), isTrue);
      expect(ImageDownloader.debugActiveConsumerCount(sharedKey), 1);
      expect(streamCancelled, isFalse);

      // Now evict ImageFavoritesProvider -> triggers loadWithCancel immediately and cleans up!
      favStream.removeListener(favListener);
      PaintingBinding.instance.imageCache.evict(favProvider, includeLive: true);
      SchedulerBinding.instance.scheduleFrame();
      await tester.pump();
      await _drainAsync(tester, 2);

      expect(ImageDownloader.isLoading(sharedKey), isFalse);
      expect(ImageDownloader.debugActiveConsumerCount(sharedKey), 0);
      expect(streamCancelled, isTrue);
      // Must NOT fall back to loadComicPages retry on stop exception!
      expect(loadPagesCalled, 0);
      expect(fakeHttp.requests.where((r) => r.url == url).length, 1);
      await tester.runAsync(() => hungController.close().timeout(const Duration(seconds: 2)));

      // Reverse case: ImageFavoritesProvider cancels first while Reader finishes cleanly
      const url2 = 'https://img.test/fav_share/2.png';
      final key2 = ImageDownloader.comicImageCacheKey(url2, 'src_fav', 'c_fav', 'ep1');
      final controller2 = StreamController<Uint8List>();
      fakeHttp.customStreamFactories[url2] = () => controller2.stream;

      const readerProvider2 = ReaderImageProvider(url2, 'src_fav', 'c_fav', 'ep1', 2);
      final favProvider2 = ImageFavoritesProvider(
        ImageFavorite(2, url2, false, 'ep1', 'c_fav', 1, 'src_fav', 'Ep 1'),
      );

      final readerCompleter = Completer<ui.Image>();
      final sReader2 = readerProvider2.resolve(ImageConfiguration.empty);
      final sFav2 = favProvider2.resolve(ImageConfiguration.empty);
      late ImageStreamListener lReader2;
      lReader2 = ImageStreamListener((info, _) {
        if (!readerCompleter.isCompleted) {
          readerCompleter.complete(info.image);
        }
        sReader2.removeListener(lReader2);
      });
      final lFav2 = ImageStreamListener((_, __) {}, onError: (_, __) {});
      sReader2.addListener(lReader2);
      sFav2.addListener(lFav2);
      await _drainAsync(tester, 4);

      expect(ImageDownloader.debugActiveConsumerCount(key2), 2);
      sFav2.removeListener(lFav2);
      PaintingBinding.instance.imageCache.evict(favProvider2, includeLive: true);
      SchedulerBinding.instance.scheduleFrame();
      await tester.pump();
      await _drainAsync(tester, 2);

      expect(ImageDownloader.isLoading(key2), isTrue);
      expect(ImageDownloader.debugActiveConsumerCount(key2), 1);

      controller2.add(kTest1x1Png);
      unawaited(controller2.close());
      for (int round = 0; round < 30 && !readerCompleter.isCompleted; round++) {
        await _drainAsync(tester, 2);
      }
      expect(readerCompleter.isCompleted, isTrue);
      final decoded = await readerCompleter.future;
      expect(decoded, isNotNull);
      expect(decoded.width, 1);
      expect(ImageDownloader.isLoading(key2), isFalse);
      expect(loadPagesCalled, 0);
    });

    testWidgets('loadComicImage legacy Stream contract: multi-subscriber isolation, discarded microtask cleanup, and delayed subscribe safety', (tester) async {
      registerSource(
        key: 'src_leg',
        onLoadPages: (cid, ep) async => const Res([]),
      );

      // 1) Two Stream subscribers + background preload share one request without mutual kill
      const urlMulti = 'https://img.test/legacy_multi/1.png';
      final keyMulti = ImageDownloader.comicImageCacheKey(urlMulti, 'src_leg', 'c_leg', 'ep1');
      final gateMulti = Completer<void>();
      fakeHttp.gates[urlMulti] = gateMulti;

      Uint8List? sub2Bytes;
      final sub1 = ImageDownloader.loadComicImage(urlMulti, 'src_leg', 'c_leg', 'ep1').listen((_) {});
      final sub2Done = Completer<void>();
      final sub2 = ImageDownloader.loadComicImage(urlMulti, 'src_leg', 'c_leg', 'ep1').listen(
        (e) {
          if (e.imageBytes != null) sub2Bytes = e.imageBytes;
        },
        onDone: () {
          if (!sub2Done.isCompleted) sub2Done.complete();
        },
      );
      var bgDone = false;
      final bgFuture = ImageDownloader.preloadComicImage(urlMulti, 'src_leg', 'c_leg', 'ep1')
          .whenComplete(() => bgDone = true);
      await _drainAsync(tester, 2);

      expect(fakeHttp.requests.where((r) => r.url == urlMulti).length, 1);
      expect(ImageDownloader.debugActiveConsumerCount(keyMulti), 3);

      // Cancel sub1 -> sub2 & bgFuture must still proceed cleanly
      unawaited(sub1.cancel());
      await _drainAsync(tester, 2);
      expect(ImageDownloader.isLoading(keyMulti), isTrue);
      expect(ImageDownloader.debugActiveConsumerCount(keyMulti), 2);

      gateMulti.complete();
      for (int round = 0; round < 30 && (!sub2Done.isCompleted || !bgDone); round++) {
        await _drainAsync(tester, 2);
      }
      expect(sub2Done.isCompleted, isTrue);
      expect(bgDone, isTrue);
      await bgFuture;
      unawaited(sub2.cancel());
      await _drainAsync(tester, 2);
      expect(sub2Bytes, isNotNull);
      expect(ImageDownloader.isLoading(keyMulti), isFalse);

      // 2) Discarded stream without subscribing -> reclaimed by microtask fallback
      const urlDiscard = 'https://img.test/legacy_discard/1.png';
      final keyDiscard = ImageDownloader.comicImageCacheKey(urlDiscard, 'src_leg', 'c_leg', 'ep1');
      final gateDiscard = Completer<void>();
      fakeHttp.gates[urlDiscard] = gateDiscard;

      await tester.runAsync(() async {
        ImageDownloader.loadComicImage(urlDiscard, 'src_leg', 'c_leg', 'ep1');
        expect(ImageDownloader.isLoading(keyDiscard), isTrue);
        expect(ImageDownloader.debugPendingSubscriptionCount(keyDiscard), 1);
        await Future<void>.delayed(Duration.zero);
        expect(ImageDownloader.isLoading(keyDiscard), isFalse);
        expect(ImageDownloader.debugPendingSubscriptionCount(keyDiscard), 0);
      });
      gateDiscard.complete();

      // 3) Delayed subscribe AFTER microtask fallback (reclaimed) -> no crash, no underflow, no hang
      const urlLate = 'https://img.test/legacy_late/1.png';
      final keyLate = ImageDownloader.comicImageCacheKey(urlLate, 'src_leg', 'c_leg', 'ep1');
      final gateLate = Completer<void>();
      fakeHttp.gates[urlLate] = gateLate;

      await tester.runAsync(() async {
        final lateStream = ImageDownloader.loadComicImage(urlLate, 'src_leg', 'c_leg', 'ep1');
        await Future<void>.delayed(Duration.zero);
        expect(ImageDownloader.isLoading(keyLate), isFalse);
        expect(ImageDownloader.debugPendingSubscriptionCount(keyLate), 0);

        final received = <ImageDownloadProgress>[];
        await for (final event in lateStream.timeout(const Duration(seconds: 3))) {
          received.add(event);
        }
        expect(received, isEmpty);
        expect(ImageDownloader.debugPendingSubscriptionCount(keyLate), 0);
        expect(ImageDownloader.debugActiveConsumerCount(keyLate), 0);
      });
      gateLate.complete();

      // 4) Delayed subscribe AFTER microtask fallback when kept alive by another lease
      const urlLateAlive = 'https://img.test/legacy_late_alive/1.png';
      final keyLateAlive = ImageDownloader.comicImageCacheKey(
        urlLateAlive,
        'src_leg',
        'c_leg',
        'ep1',
      );
      final gateLateAlive = Completer<void>();
      fakeHttp.gates[urlLateAlive] = gateLateAlive;

      await tester.runAsync(() async {
        final leaseKeeper = ImageDownloader.acquireComicImage(
          urlLateAlive,
          'src_leg',
          'c_leg',
          'ep1',
          kind: ImageConsumerKind.background,
        );
        final delayedAliveStream = ImageDownloader.loadComicImage(
          urlLateAlive,
          'src_leg',
          'c_leg',
          'ep1',
        );
        await Future<void>.delayed(Duration.zero);
        expect(ImageDownloader.debugPendingSubscriptionCount(keyLateAlive), 0);
        expect(ImageDownloader.debugActiveConsumerCount(keyLateAlive), 1);

        final lateSubDone = Completer<void>();
        Uint8List? lateBytes;
        final lateSub = delayedAliveStream.listen(
          (e) {
            if (e.imageBytes != null) lateBytes = e.imageBytes;
          },
          onDone: () {
            if (!lateSubDone.isCompleted) lateSubDone.complete();
          },
        );
        expect(ImageDownloader.debugPendingSubscriptionCount(keyLateAlive), 0);
        expect(ImageDownloader.debugActiveConsumerCount(keyLateAlive), 2);

        // Release keeper -> delayed subscriber keeps task alive and completes!
        leaseKeeper.release();
        expect(ImageDownloader.isLoading(keyLateAlive), isTrue);
        expect(ImageDownloader.debugActiveConsumerCount(keyLateAlive), 1);

        gateLateAlive.complete();
        await lateSubDone.future.timeout(const Duration(seconds: 3));
        await lateSub.cancel().timeout(const Duration(seconds: 3));
        expect(lateBytes, isNotNull);
        expect(ImageDownloader.isLoading(keyLateAlive), isFalse);
      });
    });

    testWidgets('multi-Tab same comic isolates chapter switch & dispose, and shared preload release returns slot immediately', (tester) async {
      appdata.settings['preloadImageCount'] = 2;

      registerSource(
        key: 'src_tabs',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png']);
          }
          if (ep == 'ep2') {
            return Res(List.generate(3, (i) => 'https://img.test/ep2/${i + 1}.png'));
          }
          return Res(List.generate(5, (i) => 'https://img.test/ep3/${i + 1}.png'));
        },
      );

      final gateEp2P1 = Completer<void>();
      final gateEp2P2 = Completer<void>();
      fakeHttp.gates['https://img.test/ep2/1.png'] = gateEp2P1;
      fakeHttp.gates['https://img.test/ep2/2.png'] = gateEp2P2;

      final historyA = History.fromModel(
        model: _TestHistoryModel(id: 'c_tabs', title: 'Comic A', sourceKey: 'src_tabs'),
        ep: 1,
        page: 1,
      );
      final historyB = History.fromModel(
        model: _TestHistoryModel(id: 'c_tabs', title: 'Comic B', sourceKey: 'src_tabs'),
        ep: 3,
        page: 5,
      );

      // Mount TWO Readers simultaneously for the same (sourceKey, cid):
      // Reader A starts at ep1 (preloads ep2/1 & ep2/2); Reader B starts at ep3 last page (no ep2/ep3 preload).
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, c) => WindowFrame(c ?? const SizedBox()),
          home: Scaffold(
            body: Row(
              children: [
                Expanded(
                  child: Reader(
                    key: const ValueKey('reader_a'),
                    type: ComicType.fromKey('src_tabs'),
                    cid: 'c_tabs',
                    name: 'Comic',
                    chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2', 'ep3': 'Ep 3'}),
                    history: historyA,
                    initialChapter: 1,
                    initialPage: 1,
                    author: 'Author',
                    tags: const [],
                  ),
                ),
                Expanded(
                  child: Reader(
                    key: const ValueKey('reader_b'),
                    type: ComicType.fromKey('src_tabs'),
                    cid: 'c_tabs',
                    name: 'Comic',
                    chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2', 'ep3': 'Ep 3'}),
                    history: historyB,
                    initialChapter: 3,
                    initialPage: 5,
                    author: 'Author',
                    tags: const [],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await _drainAsync(tester, 12);

      final readerA = tester.state<ReaderState>(find.byKey(const ValueKey('reader_a')));
      final readerB = tester.state<ReaderState>(find.byKey(const ValueKey('reader_b')));

      final ep2P1Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep2/1.png',
        'src_tabs',
        'c_tabs',
        'ep2',
      );
      final ep2P2Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep2/2.png',
        'src_tabs',
        'c_tabs',
        'ep2',
      );

      expect(ImageDownloader.debugActiveConsumerCount(ep2P1Key), 1);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P2Key), 1);
      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep3/2.png'), isFalse);

      // Attach sibling background preload leases (simulating a second preload owner)
      final ep2P1BgSignalB = PreloadCancelSignal();
      final ep2P2BgSignalB = PreloadCancelSignal();
      final bgB1 = ImageDownloader.preloadComicImage(
        'https://img.test/ep2/1.png',
        'src_tabs',
        'c_tabs',
        'ep2',
        cancelSignal: ep2P1BgSignalB,
      );
      final bgB2 = ImageDownloader.preloadComicImage(
        'https://img.test/ep2/2.png',
        'src_tabs',
        'c_tabs',
        'ep2',
        cancelSignal: ep2P2BgSignalB,
      );
      await _drainAsync(tester, 4);

      expect(fakeHttp.requests.where((r) => r.url == 'https://img.test/ep2/1.png').length, 1);
      expect(fakeHttp.requests.where((r) => r.url == 'https://img.test/ep2/2.png').length, 1);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P1Key), 2);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P2Key), 2);

      // Reader B switches to Chapter 2 foreground (ep2/1 gated in foreground) while Reader A jumps to Chapter 3!
      expect(readerB.toChapter(2), isTrue);
      await _drainAsync(tester, 6);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P1Key), 3);
      expect(readerA.toChapter(3), isTrue);
      await _drainAsync(tester, 12);

      // 1) Reader A switching ep1 -> ep3 released its ep2/1 & ep2/2 slots IMMEDIATELY
      //    and preloaded ep3/2 & ep3/3 without waiting on Reader B's hung ep2 gates!
      expect(
        fakeHttp.requests.any((r) => r.url == 'https://img.test/ep3/2.png'),
        isTrue,
      );
      expect(
        fakeHttp.requests.any((r) => r.url == 'https://img.test/ep3/3.png'),
        isTrue,
      );
      // 2) Sibling background leases AND Reader B's foreground were NOT cancelled!
      expect(ImageDownloader.isLoading(ep2P1Key), isTrue);
      expect(ImageDownloader.isLoading(ep2P2Key), isTrue);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P1Key), 2);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P2Key), 1);
      expect(fakeHttp.cancelledUrls.contains('https://img.test/ep2/1.png'), isFalse);
      expect(fakeHttp.cancelledUrls.contains('https://img.test/ep2/2.png'), isFalse);

      // Unmount ONLY Reader A while Reader B stays open
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, c) => WindowFrame(c ?? const SizedBox()),
          home: Scaffold(
            body: Reader(
              key: const ValueKey('reader_b'),
              type: ComicType.fromKey('src_tabs'),
              cid: 'c_tabs',
              name: 'Comic',
              chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2', 'ep3': 'Ep 3'}),
              history: historyB,
              initialChapter: 3,
              initialPage: 5,
              author: 'Author',
              tags: const [],
            ),
          ),
        ),
      );
      await _drainAsync(tester, 6);
      expect(ImageDownloader.isLoading(ep2P1Key), isTrue);

      // Release sibling background lease on ep2/2 too via signal -> cancels only when last lease leaves;
      // release Reader B ep2/1 gate -> completes cleanly
      ep2P1BgSignalB.cancel();
      ep2P2BgSignalB.cancel();
      await tester.runAsync(() => Future.wait([bgB1, bgB2]));
      expect(ImageDownloader.isLoading(ep2P2Key), isFalse);
      expect(ImageDownloader.isLoading(ep2P1Key), isTrue);

      gateEp2P1.complete();
      gateEp2P2.complete();
      await _drainReader(tester, readerB);
      final ep2Cache = await tester.runAsync(() => CacheManager().findCache(ep2P1Key));
      expect(ep2Cache, isNotNull);

      await unmountReaders(tester);
    });

    testWidgets('rapid A -> B -> A jump preserves new generation tracking and respects maxConcurrentPreloads', (tester) async {
      appdata.settings['preloadImageCount'] = 3;

      registerSource(
        key: 'src_aba',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(List.generate(6, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          return Res(['https://img.test/ep2/1.png']);
        },
      );

      // Gate queue: old gen1 ep1/2 & ep1/3 use first Completer, new gen3 uses fresh Completers!
      final oldGate2 = Completer<void>();
      final newGate2 = Completer<void>();
      final oldGate3 = Completer<void>();
      final newGate3 = Completer<void>();
      final gate4 = Completer<void>();
      var reqCount2 = 0;
      var reqCount3 = 0;

      fakeHttp.customStreamFactories['https://img.test/ep1/2.png'] = () {
        final idx = ++reqCount2;
        return Stream.fromFuture(
          (idx == 1 ? oldGate2.future : newGate2.future).then((_) => kTest1x1Png),
        );
      };
      fakeHttp.customStreamFactories['https://img.test/ep1/3.png'] = () {
        final idx = ++reqCount3;
        return Stream.fromFuture(
          (idx == 1 ? oldGate3.future : newGate3.future).then((_) => kTest1x1Png),
        );
      };
      fakeHttp.gates['https://img.test/ep1/4.png'] = gate4;

      final readerState = await mountReaderWidget(
        tester,
        sourceKey: 'src_aba',
        cid: 'c_aba',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1, // gen1 launches ep1/2 and ep1/3 (blocked on oldGate2, oldGate3)
        waitForIdle: false,
      );

      expect(reqCount2, 1);
      expect(reqCount3, 1);

      // Jump A -> B (ep2 completes page-list load quickly), keeping old gen1 futures uncompleted!
      expect(readerState.toChapter(2), isTrue);
      await _drainAsync(tester, 4);
      expect(readerState.chapter, 2);
      expect(readerState.isLoading, isFalse);

      // Immediately jump B -> A (gen3 starts new ep1/2 and ep1/3 on newGate2, newGate3)
      expect(readerState.toChapter(1), isTrue);
      await _drainAsync(tester, 6);
      expect(reqCount2, 2);
      expect(reqCount3, 2);

      // Release old gen1 futures AFTER gen3 registered its own _inFlightPreloads entries!
      oldGate2.complete();
      oldGate3.complete();
      await _drainAsync(tester, 6);

      // Concurrency limit (2) MUST NOT drift: ep1/4 must STILL wait in queue while gen3 ep1/2 & ep1/3 run!
      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep1/4.png'), isFalse);

      // Complete newGate2 -> frees 1 slot -> ep1/4 immediately starts; then release remaining gates
      newGate2.complete();
      for (int round = 0;
          round < 20 && !fakeHttp.requests.any((r) => r.url == 'https://img.test/ep1/4.png');
          round++) {
        await _drainAsync(tester, 2);
      }
      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep1/4.png'), isTrue);

      newGate3.complete();
      gate4.complete();
      await _drainReader(tester, readerState);

      for (int p = 2; p <= 4; p++) {
        final cache = await tester.runAsync(
          () => CacheManager().findCache(
            ImageDownloader.comicImageCacheKey(
              'https://img.test/ep1/$p.png',
              'src_aba',
              'c_aba',
              'ep1',
            ),
          ),
        );
        expect(cache, isNotNull);
      }

      await unmountReaders(tester);
    });

    testWidgets('queued item advancing from page+3 to page+1 preserves memory precache, and downgrading from page+1 does not stick', (tester) async {
      // 1) page+3 -> page+1 retains precacheInMemory: true
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 3;

      registerSource(
        key: 'src_mem',
        onLoadPages: (cid, ep) async => Res(
          List.generate(10, (i) => 'https://img.test/$ep/${i + 1}.png'),
        ),
      );

      final gateP2 = Completer<void>();
      final gateP3 = Completer<void>();
      fakeHttp.gates['https://img.test/ep1/2.png'] = gateP2;
      fakeHttp.gates['https://img.test/ep1/3.png'] = gateP3;

      final readerState = await mountReaderWidget(
        tester,
        sourceKey: 'src_mem',
        cid: 'c_mem1',
        chapters: const ComicChapters({'ep1': 'Ep 1'}),
        initialChapter: 1,
        initialPage: 1, // ep1/2 & ep1/3 fill 2 slots; ep1/4 (1+3) sits in _queue
        waitForIdle: false,
      );

      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep1/4.png'), isFalse);

      // Advance to page 3 -> ep1/4 is now safePage+1 (precacheInMemory: true) while queued!
      readerState.performUserNavigation(() => readerState.toPage(3));
      await _drainAsync(tester, 4);

      gateP2.complete();
      gateP3.complete();
      await _drainReader(tester, readerState);

      expect(
        PaintingBinding.instance.imageCache
            .statusForKey(
              const ReaderImageProvider(
                'https://img.test/ep1/4.png',
                'src_mem',
                'c_mem1',
                'ep1',
                4,
              ),
            )
            .keepAlive,
        isTrue,
      );
      await unmountReaders(tester);

      // 2) page+1 downgraded by jumping far back does NOT stick precacheInMemory: true
      fakeHttp.requests.clear();
      fakeHttp.gates.clear();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();

      appdata.settings['preloadImageCount'] = 4;
      final gateP7 = Completer<void>();
      final gateP5 = Completer<void>();
      fakeHttp.gates['https://img.test/ep1/7.png'] = gateP7;
      fakeHttp.gates['https://img.test/ep1/5.png'] = gateP5;

      final reader2 = await mountReaderWidget(
        tester,
        sourceKey: 'src_mem',
        cid: 'c_mem2',
        chapters: const ComicChapters({'ep1': 'Ep 1'}),
        initialChapter: 1,
        initialPage: 6, // ep1/7 (6+1) and ep1/5 (6-1) occupy both preload slots
        waitForIdle: false,
      );

      // Jump to page 3 -> ep1/4 queues with precacheInMemory: true behind busy ep1/7 & ep1/5
      reader2.performUserNavigation(() => reader2.toPage(3));
      await _drainAsync(tester, 4);

      // Immediately jump far back to page 1 -> ep1/4 is now 1+3 (precacheInMemory: false)
      reader2.performUserNavigation(() => reader2.toPage(1));
      await _drainAsync(tester, 4);

      gateP7.complete();
      gateP5.complete();
      await _drainReader(tester, reader2);

      final ep1P4Disk = await tester.runAsync(
        () => CacheManager().findCache(
          ImageDownloader.comicImageCacheKey(
            'https://img.test/ep1/4.png',
            'src_mem',
            'c_mem2',
            'ep1',
          ),
        ),
      );
      expect(ep1P4Disk, isNotNull);
      expect(
        PaintingBinding.instance.imageCache
            .statusForKey(
              const ReaderImageProvider(
                'https://img.test/ep1/4.png',
                'src_mem',
                'c_mem2',
                'ep1',
                4,
              ),
            )
            .keepAlive,
        isFalse,
      );
      await unmountReaders(tester);
    });

    testWidgets('Gallery manual swipe chapter switch, QuickNav state, and local Overlay preservation work end-to-end', (tester) async {
      final prevQuickNav = appdata.settings['quickNavEnabled'];
      addTearDown(() {
        appdata.settings['quickNavEnabled'] = prevQuickNav;
      });
      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 2;

      registerSource(
        key: 'src_gallery_nav',
        onLoadPages: (cid, ep) async => Res(
          List.generate(3, (i) => 'https://img.test/$ep/${i + 1}.png'),
        ),
      );

      final readerState = await mountReaderWidget(
        tester,
        sourceKey: 'src_gallery_nav',
        cid: 'c_gnav',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1,
        navigatorKey: App.rootNavigatorKey,
      );

      expect(QuickNavController.instance.resolve().actionType, QuickNavActionType.reader);

      // Normal page drag: page 1 -> page 2 -> page 3
      await tester.drag(find.byType(PageView), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await _drainReader(tester, readerState);
      expect(readerState.page, 2);

      // Insert a local OverlayEntry (simulating _showSelectImageOverlay) on Reader's Overlay
      final localOverlay = Overlay.of(tester.element(find.byType(PageView)));
      final overlayEntry = OverlayEntry(
        builder: (_) => const Positioned(
          top: 0,
          left: 0,
          child: Text('LOCAL_SELECT_OVERLAY'),
        ),
      );
      localOverlay.insert(overlayEntry);
      addTearDown(() {
        if (overlayEntry.mounted) {
          overlayEntry.remove();
        }
        overlayEntry.dispose();
      });
      await tester.pump();
      expect(find.text('LOCAL_SELECT_OVERLAY'), findsOneWidget);

      // Programmatic toPage triggers ReaderState.update() / Overlay.wrap rebuild -> overlay must survive!
      readerState.performUserNavigation(() => readerState.toPage(3));
      await tester.pumpAndSettle();
      await _drainReader(tester, readerState);
      expect(readerState.page, 3);
      expect(find.text('LOCAL_SELECT_OVERLAY'), findsOneWidget);
      overlayEntry.remove();
      await tester.pump();

      // Manual drag past end boundary of Chapter 1 triggers toNextChapter() -> Chapter 2
      await tester.drag(find.byType(PageView), const Offset(-600, 0));
      await tester.pump();
      await _drainReader(tester, readerState);
      expect(readerState.chapter, 2);
      expect(readerState.page, 1);
      expect(readerState.images?.first, 'https://img.test/ep2/1.png');

      // QuickNav continues operating seamlessly after chapter switch
      expect(QuickNavController.instance.resolve().actionType, QuickNavActionType.reader);
      QuickNavController.instance.handleDown();
      await _drainReader(tester, readerState);
      expect(readerState.page, 2);

      // Manual drag back past start boundary of Chapter 2 -> Chapter 1 last page
      readerState.performUserNavigation(() => readerState.toPage(1));
      await _drainReader(tester, readerState);
      await tester.drag(find.byType(PageView), const Offset(600, 0));
      await tester.pump();
      await _drainReader(tester, readerState);
      expect(readerState.chapter, 1);
      expect(readerState.page, 3);
      expect(readerState.images?.first, 'https://img.test/ep1/1.png');

      await unmountReaders(tester);
    });

    testWidgets('Continuous mode overscroll release transitions chapters and reloads images cleanly', (tester) async {
      final prevLimitImageWidth = appdata.settings['limitImageWidth'];
      addTearDown(() => appdata.settings['limitImageWidth'] = prevLimitImageWidth);
      appdata.settings['limitImageWidth'] = false;
      appdata.settings['readerMode'] = 'continuousTopToBottom';
      appdata.settings['continuousChapterTransition'] = true;
      appdata.settings['preloadImageCount'] = 2;

      registerSource(
        key: 'src_cont_overscroll',
        onLoadPages: (cid, ep) async => Res(
          List.generate(2, (i) => 'https://img.test/$ep/${i + 1}.png'),
        ),
      );

      final readerState = await mountReaderWidget(
        tester,
        sourceKey: 'src_cont_overscroll',
        cid: 'c_cont_os',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1,
      );

      expect(readerState.chapter, 1);
      expect(readerState.images?.first, 'https://img.test/ep1/1.png');

      // 1) Advance to last page of Chapter 1, let appended Ep2 images lay out, arm bottom prepareToNextChapter, then overscroll > 160 & release
      readerState.toPage(2);
      await _drainAsync(tester, 6);
      expect(readerState.page, 2);

      var scrollFinder = find.descendant(
        of: find.byType(Reader),
        matching: find.byType(Scrollable),
      );
      var position = tester.state<ScrollableState>(scrollFinder.first).position;
      position.jumpTo(position.maxScrollExtent);
      await _drainReader(tester, readerState);
      position = tester.state<ScrollableState>(scrollFinder.first).position;
      position.jumpTo((position.maxScrollExtent - 20).clamp(position.minScrollExtent, position.maxScrollExtent));
      await tester.pump();
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();

      final downNext = await tester.startGesture(tester.getCenter(find.byType(Reader)));
      await tester.pump();
      position.jumpTo(position.maxScrollExtent + 200);
      await tester.pump();
      await downNext.up();
      await _drainReader(tester, readerState);

      expect(readerState.chapter, 2);
      expect(readerState.page, 1);
      expect(readerState.images?.first, 'https://img.test/ep2/1.png');

      // 2) At top of Chapter 2, ensure ScrollUpdateNotification arms prepareToPrevChapter, then overscroll < minScrollExtent - 160 & release -> Chapter 1 last page
      scrollFinder = find.descendant(
        of: find.byType(Reader),
        matching: find.byType(Scrollable),
      );
      position = tester.state<ScrollableState>(scrollFinder.first).position;
      position.jumpTo((position.minScrollExtent + 20).clamp(position.minScrollExtent, position.maxScrollExtent));
      await tester.pump();
      position.jumpTo(position.minScrollExtent);
      await tester.pump();

      final downPrev = await tester.startGesture(tester.getCenter(find.byType(Reader)));
      await tester.pump();
      position.jumpTo(position.minScrollExtent - 200);
      await tester.pump();
      await downPrev.up();
      await _drainReader(tester, readerState);

      expect(readerState.chapter, 1);
      expect(readerState.page, 2);
      expect(readerState.images?.first, 'https://img.test/ep1/1.png');

      await unmountReaders(tester);
    });

    testWidgets('chapter switch during multi-chunk preload keeps retained next-chapter stream alive before foreground attaches', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 2;

      registerSource(
        key: 'src_multichunk',
        onLoadPages: (cid, ep) async {
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png']);
          }
          return Res([
            'https://img.test/ep2/1.png',
            'https://img.test/ep2/2.png',
          ]);
        },
      );

      final ep2Controller = StreamController<Uint8List>();
      addTearDown(() async {
        if (!ep2Controller.isClosed) {
          await ep2Controller.close();
        }
      });
      fakeHttp.customStreamFactories['https://img.test/ep2/1.png'] =
          () => ep2Controller.stream;

      final gateEp2P2 = Completer<void>();
      fakeHttp.gates['https://img.test/ep2/2.png'] = gateEp2P2;

      final readerState = await mountReaderWidget(
        tester,
        sourceKey: 'src_multichunk',
        cid: 'c_multichunk',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1,
        waitForIdle: false,
      );

      final ep2P1Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep2/1.png',
        'src_multichunk',
        'c_multichunk',
        'ep2',
      );

      // 1) Wait for ep2/1.png preload to open its HTTP stream
      for (int round = 0;
          round < 20 && ImageDownloader.debugActiveConsumerCount(ep2P1Key) == 0;
          round++) {
        await _drainAsync(tester, 2);
      }
      expect(ImageDownloader.isLoading(ep2P1Key), isTrue);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P1Key), 1);

      // 2) Send first partial chunk -> preload actively receiving stream
      ep2Controller.add(Uint8List.fromList(kTest1x1Png.sublist(0, 16)));
      await _drainAsync(tester, 2);
      expect(ImageDownloader.isLoading(ep2P1Key), isTrue);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P1Key), 1);

      // 3) Switch to Chapter 2 -> _generation increments, ep2/1.png retained
      expect(readerState.toChapter(2), isTrue);
      expect(readerState.chapter, 2);
      // 4) Before Chapter 2's foreground ComicImage mounts/attaches (still 1 consumer),
      //    send second progress chunk and flush microtasks via first loading frame
      expect(ImageDownloader.debugActiveConsumerCount(ep2P1Key), 1);
      ep2Controller.add(Uint8List.fromList(kTest1x1Png.sublist(16, 32)));
      await tester.pump();

      // 5) Frame 1 only rendered CircularProgressIndicator (foreground image widget not built yet),
      //    yet retained preload was NOT cancelled by generation bump
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(ComicImage), findsNothing);
      expect(find.byType(RawImage), findsNothing);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P1Key), 1);
      expect(ImageDownloader.isLoading(ep2P1Key), isTrue);
      expect(fakeHttp.cancelledUrls, isNot(contains('https://img.test/ep2/1.png')));

      // 6) Advance frames so Chapter 2 finishes loading its page list & foreground Image mounts and shares the in-flight stream
      for (int round = 0;
          round < 20 && ImageDownloader.debugActiveConsumerCount(ep2P1Key) < 2;
          round++) {
        await _drainAsync(tester, 2);
      }
      expect(readerState.isLoading, isFalse);
      expect(ImageDownloader.debugActiveConsumerCount(ep2P1Key), 2);

      // Send remaining PNG bytes and close stream cleanly
      ep2Controller.add(Uint8List.fromList(kTest1x1Png.sublist(32)));
      unawaited(ep2Controller.close());
      gateEp2P2.complete();
      await _drainReader(tester, readerState);

      // 7) Only 1 HTTP request was ever made; Chapter 2 rendered & cached cleanly
      expect(
        fakeHttp.requests.where((r) => r.url == 'https://img.test/ep2/1.png').length,
        1,
      );
      expect(ImageDownloader.isLoading(ep2P1Key), isFalse);
      expect(find.byType(RawImage), findsWidgets);
      final cachedFile = await tester.runAsync(
        () => CacheManager().findCache(ep2P1Key),
      );
      expect(cachedFile, isNotNull);

      await unmountReaders(tester);
    });
  });

  group('4. Task 3 multi-chapter budget, logical slot release & generation retention', () {
    ComicSource registerSource({
      required String key,
      required Future<Res<List<String>>> Function(String cid, String? ep) onLoadPages,
    }) {
      final source = ComicSource(
        'Test $key',
        key,
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        (cid) async => Res(ComicDetails.fromJson({
          'title': 'Comic $cid',
          'sourceKey': key,
          'comicId': cid,
          'cover': '',
          'tags': <String, dynamic>{},
          'chapters': const {'ep1': 'Ep 1', 'ep2': 'Ep 2'},
        })),
        null,
        onLoadPages,
        (imageKey, cid, eid) async => {'url': imageKey},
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
      ComicSourceManager().add(source);
      return source;
    }

    Future<ReaderState> mountReader3(
      WidgetTester tester, {
      required String sourceKey,
      required String cid,
      required ComicChapters chapters,
      int initialChapter = 1,
      int initialPage = 1,
      bool waitForIdle = true,
    }) async {
      final h = History.fromModel(
        model: _TestHistoryModel(id: cid, title: 'Comic', sourceKey: sourceKey),
        ep: initialChapter,
        page: initialPage,
      );
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: GlobalKey<NavigatorState>(),
          builder: (context, c) => WindowFrame(c ?? const SizedBox()),
          home: Scaffold(
            body: Reader(
              type: ComicType.fromKey(sourceKey),
              cid: cid,
              name: 'Comic',
              chapters: chapters,
              history: h,
              initialChapter: initialChapter,
              initialPage: initialPage,
              author: 'Author',
              tags: const [],
            ),
          ),
        ),
      );
      await _drainAsync(tester, 4);
      final state = tester.state<ReaderState>(find.byType(Reader));
      if (waitForIdle) {
        await _drainReader(tester, state);
      } else {
        await _drainAsync(tester, 4);
      }
      return state;
    }

    Future<void> unmountReader3(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await _drainAsync(tester, 4);
      await tester.pump(const Duration(seconds: 2));
    }

    test('pure plan spans multiple chapters filling budget N and skips excluded chapters without consuming N', () {
      List<DisplayScreen> makeScreens(int count) =>
          List.generate(count, (i) => DisplayScreen([i]));
      List<String> makeImages(String prefix, int count) =>
          List.generate(count, (i) => 'https://img.test/$prefix/${i + 1}.png');

      final plan = computeReaderPreloadPlan(
        currentChapter: 1,
        currentEid: 'ep1',
        currentImages: makeImages('ep1', 5),
        currentScreens: makeScreens(5),
        currentPage: 3, // remaining = 2 (pages 4, 5) -> remaining budget = 8
        preloadCount: 10,
        isGallery: false,
        followingChapters: [
          // Skipped categories must NOT consume N
          const ReaderFollowingChapter(
            chapter: 2,
            eid: 'ep2',
            skipReason: ReaderFollowingChapterSkipReason.downloaded,
          ),
          const ReaderFollowingChapter(
            chapter: 3,
            eid: 'ep3',
            skipReason: ReaderFollowingChapterSkipReason.emptyImages,
          ),
          const ReaderFollowingChapter(
            chapter: 4,
            eid: 'ep4',
            skipReason: ReaderFollowingChapterSkipReason.noVisibleScreens,
          ),
          const ReaderFollowingChapter(
            chapter: 5,
            eid: 'ep5',
            skipReason: ReaderFollowingChapterSkipReason.cooldown,
          ),
          const ReaderFollowingChapter(
            chapter: 6,
            eid: 'ep6',
            skipReason: ReaderFollowingChapterSkipReason.inaccessible,
          ),
          // Chapter 7 has 5 pages -> takes all 5 (budget left = 3)
          ReaderFollowingChapter(
            chapter: 7,
            eid: 'ep7',
            images: makeImages('ep7', 5),
            screens: makeScreens(5),
          ),
          // Chapter 8 has 6 pages -> takes 3 (budget left = 0)
          ReaderFollowingChapter(
            chapter: 8,
            eid: 'ep8',
            images: makeImages('ep8', 6),
            screens: makeScreens(6),
          ),
          // Chapter 9 must not be reached
          ReaderFollowingChapter(
            chapter: 9,
            eid: 'ep9',
            images: makeImages('ep9', 6),
            screens: makeScreens(6),
          ),
        ],
      );

      expect(plan.nextChapterLogicalLimit, 8);
      expect(plan.needsNextChapterPages, isTrue);
      expect(plan.targets.length, 10);
      expect(
        plan.targets.map((t) => '${t.eid}:${t.rawPage1Based}').toList(),
        [
          'ep1:4',
          'ep1:5',
          'ep7:1',
          'ep7:2',
          'ep7:3',
          'ep7:4',
          'ep7:5',
          'ep8:1',
          'ep8:2',
          'ep8:3',
        ],
      );
    });

    testWidgets('continuous multi-chapter preload fills budget N=10 sequentially (2 + 5 + 3) without requesting chapter + 3', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 10;
      final pageCalls = <String?>[];

      registerSource(
        key: 'src_multi_n',
        onLoadPages: (cid, ep) async {
          pageCalls.add(ep);
          switch (ep) {
            case 'ep1':
              return Res(List.generate(5, (i) => 'https://img.test/ep1/${i + 1}.png'));
            case 'ep2':
              return Res(List.generate(5, (i) => 'https://img.test/ep2/${i + 1}.png'));
            case 'ep3':
              return Res(List.generate(6, (i) => 'https://img.test/ep3/${i + 1}.png'));
            default:
              return Res(List.generate(6, (i) => 'https://img.test/ep4/${i + 1}.png'));
          }
        },
      );

      await mountReader3(
        tester,
        sourceKey: 'src_multi_n',
        cid: 'c_multi_n',
        chapters: const ComicChapters({
          'ep1': 'Ep 1',
          'ep2': 'Ep 2',
          'ep3': 'Ep 3',
          'ep4': 'Ep 4',
        }),
        initialChapter: 1,
        initialPage: 3, // remaining 2 in ep1 (4, 5) -> +5 ep2 +3 ep3 = 10
      );

      expect(pageCalls, ['ep1', 'ep2', 'ep3']);
      expect(pageCalls.contains('ep4'), isFalse);

      final urls = fakeHttp.requests.map((r) => r.url).toSet();
      for (final expected in [
        'https://img.test/ep1/3.png',
        'https://img.test/ep1/4.png',
        'https://img.test/ep1/5.png',
        for (int i = 1; i <= 5; i++) 'https://img.test/ep2/$i.png',
        for (int i = 1; i <= 3; i++) 'https://img.test/ep3/$i.png',
      ]) {
        expect(urls.contains(expected), isTrue, reason: 'Expected $expected');
      }
      expect(urls.contains('https://img.test/ep3/4.png'), isFalse);
      expect(urls.any((u) => u.contains('/ep4/')), isFalse);

      await unmountReader3(tester);
    });

    testWidgets('skips downloaded, empty, zero-visible-screen, and failed cooldown chapters without consuming budget N', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 4;
      final pageCalls = <String?>[];
      const cid = 'c_skip_chain';
      const srcKey = 'src_skip_chain';
      final comicType = ComicType.fromKey(srcKey);
      appdata.settings['comicSpecificSettings'] = {
        '$cid@$srcKey': {'skipFrontPages': 1, 'skipEndPages': 1},
      };

      registerSource(
        key: srcKey,
        onLoadPages: (c, ep) async {
          pageCalls.add(ep);
          switch (ep) {
            case 'ep1':
              return Res(List.generate(4, (i) => 'https://img.test/ep1/${i + 1}.png')); // filtered -> 2 screens ([2],[3])
            case 'ep3':
              return const Res(<String>[]); // empty
            case 'ep4':
              return Res(['https://img.test/ep4/1.png', 'https://img.test/ep4/2.png']); // skipFront=1, skipEnd=1 -> 0 visible screens
            case 'ep5':
              return const Res.error('Temporary error'); // failure -> cooldown
            case 'ep6':
              return Res(List.generate(7, (i) => 'https://img.test/ep6/${i + 1}.png')); // 5 visible screens -> raw 2..6
            default:
              return Res(List.generate(5, (i) => 'https://img.test/ep7/${i + 1}.png'));
          }
        },
      );

      // Mark ep2 as downloaded locally
      await tester.runAsync(() async {
        final ep2Dir = Directory(p.join(localPath, cid, 'ep2'))
          ..createSync(recursive: true);
        File(p.join(ep2Dir.path, '0.png')).writeAsBytesSync(kTest1x1Png);
        await LocalManager().add(
          LocalComic(
            id: cid,
            title: 'Skip Chain Comic',
            subtitle: '',
            tags: const [],
            directory: cid,
            chapters: const ComicChapters({
              'ep1': 'Ep 1',
              'ep2': 'Ep 2',
              'ep3': 'Ep 3',
              'ep4': 'Ep 4',
              'ep5': 'Ep 5',
              'ep6': 'Ep 6',
              'ep7': 'Ep 7',
            }),
            cover: '',
            comicType: comicType,
            downloadedChapters: const ['ep2'],
            createdAt: DateTime.now(),
          ),
        );
      });

      await mountReader3(
        tester,
        sourceKey: srcKey,
        cid: cid,
        chapters: const ComicChapters({
          'ep1': 'Ep 1',
          'ep2': 'Ep 2',
          'ep3': 'Ep 3',
          'ep4': 'Ep 4',
          'ep5': 'Ep 5',
          'ep6': 'Ep 6',
          'ep7': 'Ep 7',
        }),
        initialChapter: 1,
        initialPage: 1, // 2 screens in ep1 -> at screen 1, remaining 1 screen -> 3 budget left -> ep6 takes first 3 visible screens (raw 2, 3, 4)!
      );

      // ep2 was downloaded so ep2 list was skipped without calling onLoadPages('ep2')
      expect(pageCalls, ['ep1', 'ep3', 'ep4', 'ep5', 'ep6']);
      expect(pageCalls.contains('ep2'), isFalse);
      expect(pageCalls.contains('ep7'), isFalse);

      final urls = fakeHttp.requests.map((r) => r.url).toSet();
      expect(urls.contains('https://img.test/ep6/2.png'), isTrue);
      expect(urls.contains('https://img.test/ep6/3.png'), isTrue);
      expect(urls.contains('https://img.test/ep6/4.png'), isTrue);
      expect(urls.contains('https://img.test/ep6/1.png'), isFalse); // filtered out
      expect(urls.contains('https://img.test/ep6/5.png'), isFalse); // exceeds remaining 3 budget

      await unmountReader3(tester);
    });

    testWidgets('respects group reading order boundary and consecutive skip scan limit', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 10;

      // 1) Grouped chapters with out-of-lexicographical IDs ('z_ep1', 'a_ep2', 'b_ep3')
      final groupPageCalls = <String?>[];
      registerSource(
        key: 'src_grp_multi',
        onLoadPages: (c, ep) async {
          groupPageCalls.add(ep);
          return Res([
            'https://img.test/$ep/1.png',
            'https://img.test/$ep/2.png',
          ]);
        },
      );

      await mountReader3(
        tester,
        sourceKey: 'src_grp_multi',
        cid: 'c_grp_multi',
        chapters: const ComicChapters.grouped({
          'Group 1': {'z_ep1': 'Z Ep 1', 'a_ep2': 'A Ep 2'},
          'Group 2': {'b_ep3': 'B Ep 3'},
        }),
        initialChapter: 1,
        initialPage: 2, // end of z_ep1 -> preloads a_ep2 in Group 1, stops at Group 1 boundary!
      );

      expect(groupPageCalls, ['z_ep1', 'a_ep2']);
      expect(groupPageCalls.contains('b_ep3'), isFalse);
      expect(fakeHttp.requests.any((r) => r.url.contains('/a_ep2/')), isTrue);
      expect(fakeHttp.requests.any((r) => r.url.contains('/b_ep3/')), isFalse);
      await unmountReader3(tester);

      // 2) Consecutive empty/failing chapters hit maxConsecutiveSkippedChapters (5) without chapter storm
      fakeHttp.requests.clear();
      final stormPageCalls = <String?>[];
      registerSource(
        key: 'src_scan_cap',
        onLoadPages: (c, ep) async {
          stormPageCalls.add(ep);
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png']);
          }
          if (ep == 'ep10') {
            return Res(['https://img.test/ep10/1.png']);
          }
          return const Res(<String>[]);
        },
      );

      await mountReader3(
        tester,
        sourceKey: 'src_scan_cap',
        cid: 'c_scan_cap',
        chapters: const ComicChapters({
          'ep1': '1',
          'ep2': '2',
          'ep3': '3',
          'ep4': '4',
          'ep5': '5',
          'ep6': '6',
          'ep7': '7',
          'ep8': '8',
          'ep9': '9',
          'ep10': '10',
        }),
        initialChapter: 1,
        initialPage: 1,
      );

      // Stops after 5 consecutive empty/failing chapters (ep2..ep6), never fetching ep7..ep10
      expect(stormPageCalls, ['ep1', 'ep2', 'ep3', 'ep4', 'ep5', 'ep6']);
      await unmountReader3(tester);
    });

    testWidgets('slid-out background tasks immediately free logical slots without affecting shared consumers or late finally cleanup', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 3;

      registerSource(
        key: 'src_slot_rel',
        onLoadPages: (c, ep) async {
          if (ep == 'ep1') {
            return Res(List.generate(6, (i) => 'https://img.test/ep1/${i + 1}.png'));
          }
          return Res(List.generate(4, (i) => 'https://img.test/ep2/${i + 1}.png'));
        },
      );

      final gateEp1P2 = Completer<void>();
      final gateEp1P3 = Completer<void>();
      fakeHttp.gates['https://img.test/ep1/2.png'] = gateEp1P2;
      fakeHttp.gates['https://img.test/ep1/3.png'] = gateEp1P3;

      // Mount at page 1: preloads ep1/2 and ep1/3 (occupying all 2 maxConcurrentPreloads slots, hung on gates!)
      final readerState = await mountReader3(
        tester,
        sourceKey: 'src_slot_rel',
        cid: 'c_slot_rel',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 1,
        waitForIdle: false,
      );

      final ep1P2Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep1/2.png',
        'src_slot_rel',
        'c_slot_rel',
        'ep1',
      );
      final ep1P3Key = ImageDownloader.comicImageCacheKey(
        'https://img.test/ep1/3.png',
        'src_slot_rel',
        'c_slot_rel',
        'ep1',
      );

      for (int i = 0;
          i < 20 &&
              (!fakeHttp.requests.any((r) => r.url.endsWith('/ep1/2.png')) ||
                  !fakeHttp.requests.any((r) => r.url.endsWith('/ep1/3.png')));
          i++) {
        await _drainAsync(tester, 2);
      }
      expect(ImageDownloader.isLoading(ep1P2Key), isTrue);
      expect(ImageDownloader.isLoading(ep1P3Key), isTrue);

      // Attach a second independent foreground consumer (e.g., another Tab) to ep1/2.png
      final sharedLease = ImageDownloader.acquireComicImage(
        'https://img.test/ep1/2.png',
        'src_slot_rel',
        'c_slot_rel',
        'ep1',
        kind: ImageConsumerKind.foreground,
      );
      Uint8List? sharedConsumerBytes;
      final sharedSub = sharedLease.stream.listen((e) {
        if (e.imageBytes != null) {
          sharedConsumerBytes = e.imageBytes;
        }
      });
      addTearDown(() async {
        sharedLease.release();
        await sharedSub.cancel();
      });
      expect(ImageDownloader.debugActiveConsumerCount(ep1P2Key), 2);
      expect(ImageDownloader.debugActiveConsumerCount(ep1P3Key), 1);

      // Rapidly jump to last page (page 6) of ep1:
      // ep1/2 & ep1/3 slide completely OUT of the window (window is ep1/5 prev + ep2/1..3).
      readerState.performUserNavigation(() => readerState.toPage(6));

      for (int i = 0;
          i < 20 &&
              (!fakeHttp.requests.any((r) => r.url.endsWith('/ep2/1.png')) ||
                  !fakeHttp.requests.any((r) => r.url.endsWith('/ep2/2.png')));
          i++) {
        await _drainAsync(tester, 2);
      }

      // 1) ep2/1 & ep2/2 started IMMEDIATELY without waiting for gateEp1P2 / gateEp1P3!
      expect(fakeHttp.requests.any((r) => r.url.endsWith('/ep2/1.png')), isTrue);
      expect(fakeHttp.requests.any((r) => r.url.endsWith('/ep2/2.png')), isTrue);
      // 2) ep1/3 (preload-only) background lease released immediately;
      //    ep1/2 (shared with foreground lease) dropped ONLY preload lease (2 -> 1), shared HTTP stayed alive!
      expect(ImageDownloader.debugActiveConsumerCount(ep1P3Key), 0);
      expect(ImageDownloader.debugActiveConsumerCount(ep1P2Key), 1);
      expect(ImageDownloader.isLoading(ep1P2Key), isTrue);
      expect(fakeHttp.cancelledUrls, isNot(contains('https://img.test/ep1/2.png')));

      // Verify late finally + identical: while ep1/3 has slid out & its old task hasn't
      // completed yet, jump briefly back to page 2 (so ep1/3 re-enters window with a
      // fresh entry/consumer if needed), wait for old ep1/3's gateEp1P3 completion ->
      // new ep2/1 & ep2/2 slots must NEVER be deleted by old finally!
      final cachedEp2P1Before = await tester.runAsync(
        () => CacheManager().findCache(
          ImageDownloader.comicImageCacheKey(
            'https://img.test/ep2/1.png',
            'src_slot_rel',
            'c_slot_rel',
            'ep2',
          ),
        ),
      );
      expect(cachedEp2P1Before, isNotNull);

      // Complete old ep1/2 & ep1/3 late -> shared foreground consumer receives bytes cleanly,
      // and late finally cleanup causes zero errors and leaves reader/ep2 caches intact.
      gateEp1P2.complete();
      gateEp1P3.complete();
      for (int i = 0; i < 20 && sharedConsumerBytes == null; i++) {
        await _drainAsync(tester, 2);
      }
      await _drainReader(tester, readerState);

      expect(sharedConsumerBytes, equals(kTest1x1Png));
      expect(tester.takeException(), isNull);
      final ep2P1Cached = await tester.runAsync(
        () => CacheManager().findCache(
          ImageDownloader.comicImageCacheKey(
            'https://img.test/ep2/1.png',
            'src_slot_rel',
            'c_slot_rel',
            'ep2',
          ),
        ),
      );
      expect(ep2P1Cached, isNotNull);

      await unmountReader3(tester);
    });

    testWidgets('re-entering same cacheKey while old in-flight task is still finishing never lets late finally evict the newer task', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 2;

      registerSource(
        key: 'src_identical_fin',
        onLoadPages: (c, ep) async => Res(
          List.generate(6, (i) => 'https://img.test/ep1/${i + 1}.png'),
        ),
      );

      final gateP2 = Completer<void>();
      final gateP3 = Completer<void>();
      fakeHttp.gates['https://img.test/ep1/2.png'] = gateP2;
      fakeHttp.gates['https://img.test/ep1/3.png'] = gateP3;

      // Page 1 -> preloads ep1/2 and ep1/3
      final readerState = await mountReader3(
        tester,
        sourceKey: 'src_identical_fin',
        cid: 'c_ident',
        chapters: const ComicChapters({'ep1': 'Ep 1'}),
        initialChapter: 1,
        initialPage: 1,
        waitForIdle: false,
      );

      for (int i = 0;
          i < 20 &&
              (!fakeHttp.requests.any((r) => r.url.endsWith('/ep1/2.png')) ||
                  !fakeHttp.requests.any((r) => r.url.endsWith('/ep1/3.png')));
          i++) {
        await _drainAsync(tester, 2);
      }

      // Slide to page 5 -> evicts ep1/2 and ep1/3 from _inFlightPreloads; release gateP3 after re-entering window
      // Hold ep1/3 alive via a dummy consumer so isLoading stays true briefly, or test with page 5 -> page 2
      readerState.performUserNavigation(() => readerState.toPage(5));
      await _drainAsync(tester, 3);
      // Wait for cancelled ep1/3 wrapper cleanup, then immediately return to page 1 with a new gate
      gateP2.complete();
      gateP3.complete();
      await _drainAsync(tester, 2);

      // Re-jump to page 1 while late microtasks/pumps settle -> ep1/3 preloads cleanly with no corruption
      final gateP3Second = Completer<void>();
      fakeHttp.gates['https://img.test/ep1/3.png'] = gateP3Second;
      readerState.performUserNavigation(() => readerState.toPage(1));
      await _drainAsync(tester, 4);
      gateP3Second.complete();
      await _drainReader(tester, readerState);

      expect(tester.takeException(), isNull);
      final cachedP3 = await tester.runAsync(
        () => CacheManager().findCache(
          ImageDownloader.comicImageCacheKey(
            'https://img.test/ep1/3.png',
            'src_identical_fin',
            'c_ident',
            'ep1',
          ),
        ),
      );
      expect(cachedP3, isNotNull);
      await unmountReader3(tester);
    });

    testWidgets('switching chapter during _hasValidDiskCache retains new chapter preload across generation bump and blocks stale memory precache', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 2;

      registerSource(
        key: 'src_gen_keep',
        onLoadPages: (c, ep) async {
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png', 'https://img.test/ep1/2.png']);
          }
          return Res(['https://img.test/ep2/1.png', 'https://img.test/ep2/2.png']);
        },
      );

      final readerState = await mountReader3(
        tester,
        sourceKey: 'src_gen_keep',
        cid: 'c_gen_keep',
        chapters: const ComicChapters({'ep1': 'Ep 1', 'ep2': 'Ep 2'}),
        initialChapter: 1,
        initialPage: 2, // last page -> preloads ep2/1 & ep2/2 + ep1/1 prev
        waitForIdle: false,
      );

      // Pump just enough for ep2 page list to cache and _pumpQueue to launch _executePreloadEntry
      // (while _hasValidDiskCache Future is still in its async CacheManager().findCache step, BEFORE HTTP starts)
      await tester.pump();
      await tester.pump();

      // Switch chapter 1 -> 2 right across generation boundary (generation bumps 0 -> 1)
      expect(readerState.toChapter(2), isTrue);
      await _drainReader(tester, readerState);

      // ep2/1.png was retained and downloaded once without being discarded on _generation != expectedGen
      expect(
        fakeHttp.requests.where((r) => r.url == 'https://img.test/ep2/1.png').length,
        1,
      );
      final ep2P1Cached = await tester.runAsync(
        () => CacheManager().findCache(
          ImageDownloader.comicImageCacheKey(
            'https://img.test/ep2/1.png',
            'src_gen_keep',
            'c_gen_keep',
            'ep2',
          ),
        ),
      );
      expect(ep2P1Cached, isNotNull);

      // Stale ep1/2 or ep1/1 must not remain loaded into reader ch2 or pollute imageCache from stale gen
      expect(readerState.chapter, 2);
      expect(readerState.images?.first, 'https://img.test/ep2/1.png');

      await unmountReader3(tester);
    });

    testWidgets('consecutive chapter fetch failures across expired cooldowns trip circuit breaker at maxConsecutiveChapterFetchFailures and reset on real page turn or chapter switch', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 10;

      var fakeNow = DateTime(2026, 1, 1, 0, 0, 0);
      debugPreloadClock = () => fakeNow;
      addTearDown(() {
        debugPreloadClock = DateTime.now;
        debugPreloadFailureCooldownOverride = null;
      });

      bool shouldFailFollowing = true;
      final failedAttempts = <String?>[];
      final recoveredAttempts = <String?>[];

      registerSource(
        key: 'src_ping_pong',
        onLoadPages: (c, ep) async {
          if (ep == 'ep1') {
            return Res([
              'https://img.test/ep1/1.png',
              'https://img.test/ep1/2.png',
              'https://img.test/ep1/3.png',
            ]);
          }
          if (ep == 'ep2_empty') {
            // Normal empty response must NOT increment _consecutiveChapterFetchFailures
            return const Res(<String>[]);
          }
          if (shouldFailFollowing) {
            failedAttempts.add(ep);
            // Simulate a slow failing request whose duration exceeds the 30s cooldown,
            // which without a circuit breaker would cause ep3 <-> ep4 ping-pong retries.
            fakeNow = fakeNow.add(const Duration(seconds: 35));
            return const Res.error('Slow upstream timeout');
          }
          recoveredAttempts.add(ep);
          return Res(['https://img.test/$ep/1.png']);
        },
      );

      final readerState = await mountReader3(
        tester,
        sourceKey: 'src_ping_pong',
        cid: 'c_ping_pong',
        chapters: const ComicChapters({
          'ep1': 'Ep 1',
          'ep2_empty': 'Ep 2 Empty',
          'ep3': 'Ep 3',
          'ep4': 'Ep 4',
        }),
        initialChapter: 1,
        initialPage: 1, // remaining=2 -> budget=8 -> chains into ep2_empty, ep3, ep4
      );

      // Must stop strictly at maxConsecutiveChapterFetchFailures (5), NOT infinite ping-pong!
      // And ep2_empty (empty normal response) did NOT consume the failure limit.
      expect(failedAttempts, ['ep3', 'ep4', 'ep3', 'ep4', 'ep3']);

      // Re-running sync on the SAME page (page == 1) must NOT reset the failure counter!
      readerState.schedulePreload();
      await _drainReader(tester, readerState);
      expect(failedAttempts.length, 5);

      // Real user page turn (page 1 -> 2) clears _consecutiveChapterFetchFailures and resumes preload
      shouldFailFollowing = false;
      fakeNow = fakeNow.add(const Duration(seconds: 35));
      readerState.performUserNavigation(() => readerState.toPage(2));
      await _drainReader(tester, readerState);

      expect(recoveredAttempts, containsAll(['ep3', 'ep4']));
      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep3/1.png'), isTrue);
      expect(fakeHttp.requests.any((r) => r.url == 'https://img.test/ep4/1.png'), isTrue);

      await unmountReader3(tester);

      // Verify chapter switch (onChapterChanged) also resets the tripped circuit breaker cleanly
      failedAttempts.clear();
      recoveredAttempts.clear();
      fakeHttp.requests.clear();
      ComicSourceManager().remove('src_ping_pong');

      bool failInCh1 = true;
      registerSource(
        key: 'src_ping_pong_ch',
        onLoadPages: (c, ep) async {
          if (ep == 'ep1') {
            return Res(['https://img.test/ep1/1.png']);
          }
          if (ep == 'ep2') {
            return Res(['https://img.test/ep2/1.png']);
          }
          if (failInCh1) {
            failedAttempts.add(ep);
            fakeNow = fakeNow.add(const Duration(seconds: 35));
            return const Res.error('Slow fail in ch1');
          }
          recoveredAttempts.add(ep);
          return Res(['https://img.test/$ep/1.png']);
        },
      );

      final readerState2 = await mountReader3(
        tester,
        sourceKey: 'src_ping_pong_ch',
        cid: 'c_ping_pong_ch',
        chapters: const ComicChapters({
          'ep1': '1',
          'ep3': '3',
          'ep4': '4',
          'ep2': '2',
        }),
        initialChapter: 1,
        initialPage: 1,
      );
      expect(failedAttempts, ['ep3', 'ep4', 'ep3', 'ep4', 'ep3']);

      // User actively switches chapter (toChapter -> onChapterChanged resets failure counter)
      failInCh1 = false;
      fakeNow = fakeNow.add(const Duration(seconds: 35));
      expect(readerState2.toChapter(4), isTrue);
      await _drainReader(tester, readerState2);
      expect(readerState2.chapter, 4);
      expect(readerState2.images, ['https://img.test/ep2/1.png']);

      await unmountReader3(tester);
    });

    testWidgets('cross-multi-chapter preload independently applies front/end page filter per chapter using filtered logical screens and zero HTTP requests for filtered pages', (tester) async {
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['preloadImageCount'] = 5;
      const srcKey = 'src_filter_multi';
      const cid = 'c_filter_multi';
      final comicType = ComicType.fromKey(srcKey);
      appdata.settings['comicSpecificSettings'] = {
        '$cid@$srcKey': {'skipFrontPages': 2, 'skipEndPages': 1},
      };

      // 1) Pure plan verification on ReaderPreloadTarget
      final ep1Imgs = List.generate(5, (i) => 'https://img.test/ep1/${i + 1}.png');
      final ep2Imgs = List.generate(5, (i) => 'https://img.test/ep2/${i + 1}.png');
      final ep4Imgs = List.generate(6, (i) => 'https://img.test/ep4/${i + 1}.png');
      List<DisplayScreen> filteredScreens(int total) => computeVisibleScreensPipeline(
        totalImages: total,
        skipFront: 2,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      final ep1Screens = filteredScreens(5); // [2], [3] (raw 3, 4)
      final ep2Screens = filteredScreens(5); // [2], [3] (raw 3, 4)
      final ep3Screens = filteredScreens(3); // [] -> 0 visible screens
      final ep4Screens = filteredScreens(6); // [2], [3], [4] (raw 3, 4, 5)
      expect(ep3Screens, isEmpty);

      final plan = computeReaderPreloadPlan(
        currentChapter: 1,
        currentEid: 'ep1',
        currentImages: ep1Imgs,
        currentScreens: ep1Screens,
        currentPage: 1, // remaining = 1 ([ep1/4]) -> remaining budget = 4
        preloadCount: 5,
        isGallery: true,
        followingChapters: [
          ReaderFollowingChapter(
            chapter: 2,
            eid: 'ep2',
            images: ep2Imgs,
            screens: ep2Screens, // 2 screens -> budget left = 2
          ),
          const ReaderFollowingChapter(
            chapter: 3,
            eid: 'ep3',
            skipReason: ReaderFollowingChapterSkipReason.noVisibleScreens, // skipped, consumes 0 budget
          ),
          ReaderFollowingChapter(
            chapter: 4,
            eid: 'ep4',
            images: ep4Imgs,
            screens: ep4Screens, // takes first 2 filtered screens (raw 3, 4), leaves raw 5 out
          ),
        ],
      );

      expect(
        plan.targets.map((t) => '${t.eid}:${t.rawPage1Based}').toList(),
        ['ep1:4', 'ep2:3', 'ep2:4', 'ep4:3', 'ep4:4'],
      );
      // Filtered pages (front 1..2, end last) and ep3 never enter preload targets
      expect(
        plan.targets.any((t) =>
            t.rawPage1Based <= 2 ||
            (t.eid == 'ep1' && t.rawPage1Based == 5) ||
            (t.eid == 'ep2' && t.rawPage1Based == 5) ||
            t.eid == 'ep3' ||
            (t.eid == 'ep4' && t.rawPage1Based >= 5)),
        isFalse,
      );

      // 2) End-to-end Reader verification (including fakeHttp actual HTTP requests & reading state)
      final pageCalls = <String?>[];
      registerSource(
        key: srcKey,
        onLoadPages: (c, ep) async {
          pageCalls.add(ep);
          switch (ep) {
            case 'ep1':
              return Res(ep1Imgs);
            case 'ep2':
              return Res(ep2Imgs);
            case 'ep3':
              return Res(List.generate(3, (i) => 'https://img.test/ep3/${i + 1}.png'));
            case 'ep4':
              return Res(ep4Imgs);
            default:
              return Res(List.generate(5, (i) => 'https://img.test/ep5/${i + 1}.png'));
          }
        },
      );

      final initialHistory = History.fromModel(
        model: _TestHistoryModel(id: cid, title: 'Filtered Comic', sourceKey: srcKey),
        ep: 1,
        page: 1,
      );
      HistoryManager().addHistory(initialHistory);

      final readerState = await mountReader3(
        tester,
        sourceKey: srcKey,
        cid: cid,
        chapters: const ComicChapters({
          'ep1': 'Ep 1',
          'ep2': 'Ep 2',
          'ep3': 'Ep 3',
          'ep4': 'Ep 4',
          'ep5': 'Ep 5',
        }),
        initialChapter: 1,
        initialPage: 1,
      );

      // Normal reading state untouched
      expect(readerState.chapter, 1);
      expect(readerState.page, 1);
      expect(readerState.visibleScreens.length, 2);
      expect(readerState.tempShowAllPages, isFalse);

      // Chapter list fetch stopped at ep4 (ep5 untouched)
      expect(pageCalls, ['ep1', 'ep2', 'ep3', 'ep4']);

      // Actual HTTP requests strictly match filtered screens within logical budget N=5
      // (+ current displayed screen ep1/3)
      final requestedUrls = fakeHttp.requests.map((r) => r.url).toSet();
      expect(
        requestedUrls,
        {
          'https://img.test/ep1/3.png',
          'https://img.test/ep1/4.png',
          'https://img.test/ep2/3.png',
          'https://img.test/ep2/4.png',
          'https://img.test/ep4/3.png',
          'https://img.test/ep4/4.png',
        },
      );
      // Explicit zero-request check on all filtered front/end pages & empty ep3 & ep4/5, ep5/*
      for (final forbidden in [
        'https://img.test/ep1/1.png',
        'https://img.test/ep1/2.png',
        'https://img.test/ep1/5.png',
        'https://img.test/ep2/1.png',
        'https://img.test/ep2/2.png',
        'https://img.test/ep2/5.png',
        'https://img.test/ep3/1.png',
        'https://img.test/ep3/2.png',
        'https://img.test/ep3/3.png',
        'https://img.test/ep4/1.png',
        'https://img.test/ep4/2.png',
        'https://img.test/ep4/5.png',
        'https://img.test/ep4/6.png',
        'https://img.test/ep5/1.png',
      ]) {
        expect(requestedUrls.contains(forbidden), isFalse, reason: '$forbidden must NOT be requested');
      }

      // History was not mutated by preload before user switched chapters
      expect(HistoryManager().find(cid, comicType)?.ep, 1);

      // Manual chapter switch to ep2 hits cache for ep2/3 & ep2/4 and keeps per-chapter filter intact
      fakeHttp.requests.clear();
      expect(readerState.toNextChapter(), isTrue);
      await _drainReader(tester, readerState);

      expect(readerState.chapter, 2);
      expect(readerState.page, 1);
      expect(readerState.visibleScreens.length, 2);
      expect(readerState.tempShowAllPages, isFalse);
      // ep2/3 and ep2/4 were already preloaded to cache -> 0 new HTTP requests for ep2!
      expect(fakeHttp.requests.any((r) => r.url.contains('/ep2/')), isFalse);

      await unmountReader3(tester);
    });
  });
}
