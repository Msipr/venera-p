import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/collab/collab_runtime.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_processing/image_codec.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processed_image_cache.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/foundation/image_processing/reader_integration.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/reader/reader.dart';

Future<Uint8List> _makeSolidSamplePng(int width, int height, int shade) async {
  final rgba = Uint8List(width * height * 4);
  for (int i = 0; i < width * height; i++) {
    final p = i * 4;
    rgba[p] = shade;
    rgba[p + 1] = (shade ~/ 2).clamp(0, 255);
    rgba[p + 2] = 220;
    rgba[p + 3] = 255;
  }
  return const FlutterImageCodecAdapter().encodeRgbaToPng(
    ImageRgbaData(rgba: rgba, width: width, height: height),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dbTempDir;
  String? prevDataPath;
  String? prevCachePath;
  late bool prevAppInit;

  setUpAll(() async {
    prevAppInit = App.isInitialized;
    if (prevAppInit) {
      prevDataPath = App.dataPath;
      prevCachePath = App.cachePath;
    }
    dbTempDir = Directory.systemTemp.createTempSync('venera_reader_proc_db_');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => dbTempDir.path,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_memory_info'),
          (call) async => 1024 * 1024 * 1024,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => false,
        );

    App.dataPath = dbTempDir.path;
    App.cachePath = dbTempDir.path;
    App.isInitialized = true;
    appdata.settings['eventsEnabled'] = false;

    await HistoryManager().init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    LocalManager().path = dbTempDir.path;
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    try {
      HistoryManager().close();
    } catch (_) {}
    if (prevDataPath != null) {
      App.dataPath = prevDataPath!;
    }
    if (prevCachePath != null) {
      App.cachePath = prevCachePath!;
    }
    App.isInitialized = prevAppInit;
    if (dbTempDir.existsSync()) {
      dbTempDir.deleteSync(recursive: true);
    }
  });

  testWidgets('ComicImage renders LogicalPageImageProvider without double-cropping', (tester) async {
    final samplePng = (await tester.runAsync(() => _makeSolidSamplePng(40, 20, 120)))!;
    final engine = ImageProcessingEngine(cache: ProcessedImageCache());
    const page = LogicalPageRef(
      sourceKey: 'local',
      comicId: 'c_crop',
      chapterEid: '1',
      chapterIndex: 1,
      rawImageIndex: 0,
      rawPage1Based: 1,
      imageKey: 'spread.png',
      subPageIndex: 0,
      cropRect: NormalizedCropRect(left: 0.0, top: 0.0, right: 0.5, bottom: 1.0),
      displayPage1Based: 1,
    );

    final provider = LogicalPageImageProvider(
      page: page,
      recipe: ImageProcessingRecipe.presetEinkCrispBw,
      engine: engine,
      customRawLoader: () async => samplePng,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 200,
            child: ComicImage(
              image: provider,
              cropRect: const Rect.fromLTWH(0.0, 0.0, 0.5, 1.0),
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    );

    for (int i = 0; i < 10 && find.byType(RawImage).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }

    // Since LogicalPageImageProvider already cropped to 20x20 and marked
    // LogicalPageImageInfo(isCropped: true), ComicImage must render RawImage
    // rather than applying _CroppedComicImagePainter a second time.
    final rawImageFinder = find.byType(RawImage);
    expect(rawImageFinder, findsOneWidget);
    final rawWidget = tester.widget<RawImage>(rawImageFinder);
    expect(rawWidget.image?.width, 20);
    expect(rawWidget.image?.height, 20);
  });

  testWidgets('Reader autonomously turns pages with local/fallback image processing offline', (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('venera_reader_proc_');
    addTearDown(() {
      App.cachePath = dbTempDir.path;
      appdata.settings['imageProcessingRecipe'] =
          ImageProcessingRecipe.passthrough.toJson();
      appdata.settings['processingExecutionMode'] =
          ProcessingExecutionMode.localOnly.wireName;
      appdata.settings['collabServerHost'] = '';
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    App.cachePath = tempDir.path;

    final p1 = File('${tempDir.path}/1.png');
    final p2 = File('${tempDir.path}/2.png');
    final p3 = File('${tempDir.path}/3.png');
    await tester.runAsync(() async {
      await p1.writeAsBytes(await _makeSolidSamplePng(24, 32, 60));
      await p2.writeAsBytes(await _makeSolidSamplePng(24, 32, 120));
      await p3.writeAsBytes(await _makeSolidSamplePng(24, 32, 180));
    });

    appdata.settings['eventsEnabled'] = false;
    appdata.settings['imageProcessingRecipe'] =
        ImageProcessingRecipe.presetEinkCrispBw.toJson();
    // Configure unreachable remote host in remoteAssisted mode to verify
    // Reader never stalls and turns pages autonomously using local fallback.
    appdata.settings['processingExecutionMode'] =
        ProcessingExecutionMode.remoteAssisted.wireName;
    appdata.settings['collabServerHost'] = '127.0.0.1';
    appdata.settings['collabServerClientPort'] = 1;
    appdata.settings['collabTimeoutMs'] = 500;
    appdata.settings['enablePageAnimation'] = false;
    CollabRuntime.syncFromAppdata(startServerIfEnabled: false);

    final comicSource = ComicSource(
      'TestProcSource', // 1 name
      'test_proc_src', // 2 key
      null, // 3 account
      null, // 4 categoryData
      null, // 5 categoryComicsData
      null, // 6 favoriteData
      const [], // 7 explorePages
      null, // 8 searchPageData
      null, // 9 settings
      null, // 10 loadComicInfo
      null, // 11 loadComicThumbnail
      (cid, chapterId) async => Res([ // 12 loadComicPages
        'file://${p1.path}',
        'file://${p2.path}',
        'file://${p3.path}',
      ]),
      null, // 13 getImageLoadingConfig
      null, // 14 getThumbnailLoadingConfig
      'test_proc.js', // 15 filePath
      'https://example.com', // 16 url
      '1.0', // 17 version
      null, // 18 commentsLoader
      null, // 19 sendCommentFunc
      null, // 20 chapterCommentsLoader
      null, // 21 sendChapterCommentFunc
      null, // 22 likeOrUnlikeComic
      null, // 23 voteCommentFunc
      null, // 24 likeCommentFunc
      null, // 25 idMatcher
      null, // 26 translations
      null, // 27 handleClickTagEvent
      null, // 28 onTagSuggestionSelected
      null, // 29 linkHandler
      false, // 30 enableTagsSuggestions
      false, // 31 enableTagsTranslate
      null, // 32 starRatingFunc
      null, // 33 archiveDownloader
    );
    ComicSourceManager().add(comicSource);

    final history = History.fromMap({
      'type': ComicType.fromKey('test_proc_src').value,
      'time': DateTime.now().millisecondsSinceEpoch,
      'title': 'Test Comic',
      'subtitle': 'Sub',
      'cover': 'cover',
      'ep': 1,
      'page': 1,
      'id': 'c_local',
      'readEpisode': <String>[],
      'maxPage': 3,
    });

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, c) => WindowFrame(c ?? const SizedBox()),
        home: Scaffold(
          body: Reader(
            type: ComicType.fromKey('test_proc_src'),
            cid: 'c_local',
            name: 'Test Comic',
            chapters: const ComicChapters({'1': 'Ch 1'}),
            history: history,
            author: 'author',
            tags: const [],
          ),
        ),
      ),
    );

    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump();

    final readerState = tester.state<ReaderState>(find.byType(Reader));
    expect(readerState.images?.length, 3);
    expect(readerState.page, 1);
    expect(readerState.isImageProcessingActive, isTrue);

    // Autonomous page turn forward & jump works without stalling.
    expect(readerState.toNextPage(), isTrue);
    await tester.pump();
    expect(readerState.page, 2);

    expect(readerState.toPage(3), isTrue);
    await tester.pump();
    expect(readerState.page, 3);

    ComicSourceManager().remove('test_proc_src');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('Reader preload and display share targetWidth cache key in covered modes and keep null otherwise', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final tempDir = Directory.systemTemp.createTempSync('venera_preload_w_');
    addTearDown(() {
      App.cachePath = dbTempDir.path;
      appdata.settings['imageProcessingRecipe'] =
          ImageProcessingRecipe.passthrough.toJson();
      appdata.settings['processingExecutionMode'] =
          ProcessingExecutionMode.localOnly.wireName;
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    App.cachePath = tempDir.path;

    final p1 = File('${tempDir.path}/p1.png');
    final p2 = File('${tempDir.path}/p2.png');
    await tester.runAsync(() async {
      await p1.writeAsBytes(await _makeSolidSamplePng(1000, 1200, 80));
      await p2.writeAsBytes(await _makeSolidSamplePng(1000, 1200, 160));
    });

    appdata.settings['eventsEnabled'] = false;
    appdata.settings['readerMode'] = 'galleryLeftToRight';
    appdata.settings['imageProcessingRecipe'] =
        ImageProcessingRecipe.presetEinkCrispBw.toJson();
    appdata.settings['processingExecutionMode'] =
        ProcessingExecutionMode.localOnly.wireName;
    appdata.settings['enablePageAnimation'] = false;

    final comicSource = ComicSource(
      'TestPreloadWidthSrc', // 1 name
      'test_pw_src', // 2 key
      null, // 3 account
      null, // 4 categoryData
      null, // 5 categoryComicsData
      null, // 6 favoriteData
      const [], // 7 explorePages
      null, // 8 searchPageData
      null, // 9 settings
      null, // 10 loadComicInfo
      null, // 11 loadComicThumbnail
      (cid, chapterId) async => Res([ // 12 loadComicPages
        'file://${p1.path}',
        'file://${p2.path}',
      ]),
      null, // 13 getImageLoadingConfig
      null, // 14 getThumbnailLoadingConfig
      'test_pw.js', // 15 filePath
      'https://example.com', // 16 url
      '1.0', // 17 version
      null, // 18 commentsLoader
      null, // 19 sendCommentFunc
      null, // 20 chapterCommentsLoader
      null, // 21 sendChapterCommentFunc
      null, // 22 likeOrUnlikeComic
      null, // 23 voteCommentFunc
      null, // 24 likeCommentFunc
      null, // 25 idMatcher
      null, // 26 translations
      null, // 27 handleClickTagEvent
      null, // 28 onTagSuggestionSelected
      null, // 29 linkHandler
      false, // 30 enableTagsSuggestions
      false, // 31 enableTagsTranslate
      null, // 32 starRatingFunc
      null, // 33 archiveDownloader
    );
    ComicSourceManager().add(comicSource);
    addTearDown(() => ComicSourceManager().remove('test_pw_src'));

    final history = History.fromMap({
      'type': ComicType.fromKey('test_pw_src').value,
      'time': DateTime.now().millisecondsSinceEpoch,
      'title': 'Preload Width Test',
      'subtitle': 'Sub',
      'cover': 'cover',
      'ep': 1,
      'page': 1,
      'id': 'c_pw',
      'readEpisode': <String>[],
      'maxPage': 2,
    });

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, c) => WindowFrame(c ?? const SizedBox()),
        home: Scaffold(
          body: Reader(
            type: ComicType.fromKey('test_pw_src'),
            cid: 'c_pw',
            name: 'Preload Width Test',
            chapters: const ComicChapters({'1': 'Ch 1'}),
            history: history,
            author: 'author',
            tags: const [],
          ),
        ),
      ),
    );

    final readerState = tester.state<ReaderState>(find.byType(Reader));
    // Before first layout populates targetWidthTracker, preload must keep null.
    expect(readerState.targetWidthTracker.stableWidth, isNull);
    expect(
      readerState.currentStableTargetWidthForPreload(
        screen: null,
        isNextChapterTarget: false,
      ),
      isNull,
    );

    // Let chapter load & first screen layout execute.
    for (int i = 0;
        i < 15 && readerState.targetWidthTracker.stableWidth == null;
        i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }

    // Covered gallery single-page sets stableWidth = 800.
    expect(readerState.targetWidthTracker.stableWidth, 800);
    final preloadWidth = readerState.currentStableTargetWidthForPreload(
      screen: readerState.visibleScreens.length > 1
          ? readerState.visibleScreens[1]
          : null,
      isNextChapterTarget: false,
    );
    expect(preloadWidth, 800);

    // Uncovered cases must return null on both preload and display.
    expect(
      readerState.currentStableTargetWidthForPreload(
        screen: null,
        isNextChapterTarget: true,
      ),
      isNull,
    );
    expect(
      readerState.isTargetWidthSupportedForDisplay(
        screenImageCount: 2,
        isNextChapterPreview: false,
      ),
      isFalse,
    );
    readerState.mode = ReaderMode.continuousLeftToRight;
    expect(
      readerState.currentStableTargetWidthForPreload(
        screen: null,
        isNextChapterTarget: false,
      ),
      isNull,
    );
    expect(
      readerState.resolveTargetWidthForDisplay(
        readerState.context,
        screenImageCount: 1,
      ),
      isNull,
    );
    readerState.mode = ReaderMode.continuousTopToBottom;
    expect(
      readerState.currentStableTargetWidthForPreload(
        screen: null,
        isNextChapterTarget: false,
      ),
      800,
    );
    readerState.mode = ReaderMode.galleryLeftToRight;

    // Verify preload -> display hits the same processed cache without recomputing.
    final countingCodec = _CountingCodecAdapter();
    final isolatedEngine = ImageProcessingEngine(
      cache: ProcessedImageCache(),
      codec: countingCodec,
    );
    final rawPage2 = await tester.runAsync(() => p2.readAsBytes());
    final page2Ref = readerState.buildLogicalPageRef(
      rawImageIndex: 1,
      imageKey: 'file://${p2.path}',
      displayPage1Based: 2,
      targetWidth: preloadWidth,
    );
    final preloadRes = await tester.runAsync(
      () => isolatedEngine.processLogicalPage(
        page: page2Ref,
        recipe: readerState.imageProcessingRecipe,
        loadRawBytes: () async => rawPage2!,
        priority: LogicalPagePriority.preload,
        targetWidth: preloadWidth,
      ),
    );
    expect(preloadRes!.width, 800);
    expect(countingCodec.decodeCalls, 1);

    final displayWidth = readerState.resolveTargetWidthForDisplay(
      readerState.context,
      screenImageCount: 1,
    );
    expect(displayWidth, preloadWidth);
    final displayPage2Ref = readerState.buildLogicalPageRef(
      rawImageIndex: 1,
      imageKey: 'file://${p2.path}',
      displayPage1Based: 2,
      targetWidth: displayWidth,
    );
    final displayRes = await tester.runAsync(
      () => isolatedEngine.processLogicalPage(
        page: displayPage2Ref,
        recipe: readerState.imageProcessingRecipe,
        loadRawBytes: () async => rawPage2!,
        priority: LogicalPagePriority.currentPage,
        targetWidth: displayWidth,
      ),
    );
    expect(displayRes!.fromCache, isTrue);
    expect(displayRes.width, 800);
    expect(countingCodec.decodeCalls, 1);

    // Stage 2A.6-a: Dithered preset also establishes stableBox (792x1192 inside
    // 800x1200 WindowFrame) and shares the exact targetBox cache key between
    // preload and display while ignoring targetWidth on the provider.
    final preloadBox = readerState.currentStableTargetBoxForPreload(
      screen: readerState.visibleScreens.length > 1
          ? readerState.visibleScreens[1]
          : null,
      isNextChapterTarget: false,
    );
    final displayBox = readerState.resolveTargetBoxForDisplay(
      readerState.context,
      screenImageCount: 1,
    );
    expect(preloadBox, isNotNull);
    expect(displayBox, preloadBox);
    expect(preloadBox!.maxWidth, 792);
    expect(preloadBox.maxHeight, 1192);

    final preloadProvider = readerState.createLogicalImageProvider(
      imageKey: 'file://${p2.path}',
      rawImageIndex: 1,
      displayPage1Based: 2,
      isPreload: true,
      targetWidth: preloadWidth,
      targetBox: preloadBox,
    ) as LogicalPageImageProvider;
    final displayProvider = readerState.createLogicalImageProvider(
      imageKey: 'file://${p2.path}',
      rawImageIndex: 1,
      displayPage1Based: 2,
      targetWidth: displayWidth,
      targetBox: displayBox,
    ) as LogicalPageImageProvider;
    expect(preloadProvider.targetWidth, isNull);
    expect(displayProvider.targetWidth, isNull);
    expect(preloadProvider.targetBox, preloadBox);
    expect(displayProvider.targetBox, displayBox);
    expect(preloadProvider.identityKey, displayProvider.identityKey);
    expect(preloadProvider.identityKey, contains('box792x1192'));

    final boxEngine = ImageProcessingEngine(
      cache: ProcessedImageCache(),
      codec: countingCodec,
    );
    final beforeDecodeCalls = countingCodec.decodeCalls;
    final preloadBoxRes = await tester.runAsync(
      () => boxEngine.processLogicalPage(
        page: preloadProvider.page,
        recipe: readerState.imageProcessingRecipe,
        loadRawBytes: () async => rawPage2!,
        priority: LogicalPagePriority.preload,
        targetBox: preloadBox,
      ),
    );
    final displayBoxRes = await tester.runAsync(
      () => boxEngine.processLogicalPage(
        page: displayProvider.page,
        recipe: readerState.imageProcessingRecipe,
        loadRawBytes: () async => rawPage2!,
        priority: LogicalPagePriority.currentPage,
        targetBox: displayBox,
      ),
    );
    expect(preloadBoxRes!.fromCache, isFalse);
    expect(displayBoxRes!.fromCache, isTrue);
    expect(countingCodec.decodeCalls, beforeDecodeCalls + 1);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}

class _CountingCodecAdapter implements ImageCodecAdapter {
  final FlutterImageCodecAdapter _inner = const FlutterImageCodecAdapter();
  int decodeCalls = 0;

  @override
  Future<ImageRgbaData> decodeToRgba(Uint8List encodedBytes) {
    decodeCalls++;
    return _inner.decodeToRgba(encodedBytes);
  }

  @override
  Future<Uint8List> encodeRgbaToPng(ImageRgbaData rgba) {
    return _inner.encodeRgbaToPng(rgba);
  }
}
