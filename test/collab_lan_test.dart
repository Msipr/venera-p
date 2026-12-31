import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/collab/collab_client.dart';
import 'package:venera/foundation/collab/collab_protocol.dart';
import 'package:venera/foundation/collab/collab_server.dart';
import 'package:venera/foundation/image_processing/image_codec.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processed_image_cache.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';

Future<Uint8List> _makeTestPng(int width, int height) async {
  final rgba = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final p = (y * width + x) * 4;
      final v = ((x / (width - 1)) * 255).round().clamp(0, 255);
      rgba[p] = v;
      rgba[p + 1] = v ~/ 2 + 40;
      rgba[p + 2] = 200;
      rgba[p + 3] = 255;
    }
  }
  return const FlutterImageCodecAdapter().encodeRgbaToPng(
    ImageRgbaData(rgba: rgba, width: width, height: height),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? prevHttpOverrides;

  setUpAll(() {
    prevHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDownAll(() {
    HttpOverrides.global = prevHttpOverrides;
  });

  group('CollabProtocol', () {
    test('frame codec encodes/decodes envelope + binary payload cleanly', () {
      final bin = Uint8List.fromList([1, 2, 3, 4, 5]);
      final env = CollabEnvelope(
        type: CollabMessageType.processPage,
        requestId: 'req_1',
        epoch: 7,
        timestampMs: 12345,
        payload: {'hello': 'world'},
      );
      final encoded = CollabFrameCodec.encode(env, bin);
      final decoded = CollabFrameCodec.decode(encoded);
      expect(decoded.envelope.type, CollabMessageType.processPage);
      expect(decoded.envelope.requestId, 'req_1');
      expect(decoded.envelope.epoch, 7);
      expect(decoded.envelope.payload['hello'], 'world');
      expect(decoded.binaryPayload, equals(bin));
    });

    test('reserves OpenComic, OpenChapter, NavigatePage, SyncReadingState contracts', () {
      final openComic = OpenComicCommand.fromJson(
        const OpenComicCommand(
          sourceKey: 'local',
          comicId: 'c42',
          initialChapter: 2,
          initialPage: 5,
        ).toJson(),
      );
      expect(openComic.comicId, 'c42');
      expect(openComic.initialPage, 5);

      final openChapter = OpenChapterCommand.fromJson(
        const OpenChapterCommand(
          chapterIndex: 3,
          chapterEid: 'ep3',
          toLastPage: true,
        ).toJson(),
      );
      expect(openChapter.chapterIndex, 3);
      expect(openChapter.toLastPage, isTrue);

      final navPage = NavigatePageCommand.fromJson(
        const NavigatePageCommand(
          displayPage1Based: 9,
          logicalPageId: 'lp9',
        ).toJson(),
      );
      expect(navPage.displayPage1Based, 9);
      expect(navPage.logicalPageId, 'lp9');

      final syncState = SyncReadingStatePayload.fromJson(
        const SyncReadingStatePayload(
          sourceKey: 'local',
          comicId: 'c42',
          chapterIndex: 2,
          chapterEid: 'ep2',
          displayPage1Based: 4,
          totalScreens: 20,
        ).toJson(),
      );
      expect(syncState.totalScreens, 20);
      expect(CollabMessageType.navigatePage.isControlReserved, isTrue);
    });
  });

  group('LAN CollabServer & CollabClient end-to-end', () {
    late CollabServer server;
    late CollabClient client;
    late ImageProcessingEngine clientEngine;

    setUp(() {
      final serverEngine = ImageProcessingEngine(cache: ProcessedImageCache());
      server = CollabServer(engine: serverEngine, maxConcurrent: 2);
      client = CollabClient(cooldownDuration: Duration.zero);
      clientEngine = ImageProcessingEngine(
        cache: ProcessedImageCache(),
        remoteProcessor: client,
      );
    });

    tearDown(() async {
      await server.stop();
    });

    test('connects, syncs profile, processes logical cropped page remotely', () async {
      await server.start(
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        pairingToken: 'secret123',
        initialRecipe: ImageProcessingRecipe.presetEinkCrispBw,
      );
      client.configure(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        pairingToken: 'secret123',
        timeoutMs: 5000,
      );

      final health = await client.testConnection();
      expect(health['ok'], isTrue);
      expect(health['role'], CollabRole.processingServer.wireName);

      final profile = await client.fetchDesktopProfile();
      expect(profile.recipe, equals(ImageProcessingRecipe.presetEinkCrispBw));

      // Verify pushProfile overrides any previously bound reader cleanly.
      server.bindRecipeReader(() => ImageProcessingRecipe.passthrough);
      final pushed = await client.pushProfile(
        ImageProcessingRecipe.presetMangaHighContrast,
      );
      expect(pushed.recipe, equals(ImageProcessingRecipe.presetMangaHighContrast));
      final fetchedAfterPush = await client.fetchDesktopProfile();
      expect(
        fetchedAfterPush.recipe,
        equals(ImageProcessingRecipe.presetMangaHighContrast),
      );

      final samplePng = await _makeTestPng(32, 24);
      const page = LogicalPageRef(
        sourceKey: 'local',
        comicId: 'comic1',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'p1.png',
        subPageIndex: 1,
        cropRect: NormalizedCropRect(
          left: 0.5,
          top: 0.0,
          right: 1.0,
          bottom: 1.0,
        ),
        displayPage1Based: 2,
      );

      final result = await clientEngine.processLogicalPage(
        page: page,
        recipe: profile.recipe,
        loadRawBytes: () async => samplePng,
        mode: ProcessingExecutionMode.remoteAssisted,
        priority: LogicalPagePriority.currentPage,
        epoch: 1,
      );

      expect(result.fromRemote, isTrue);
      expect(result.fallbackUsed, isFalse);
      expect(result.isCropped, isTrue);
      expect(result.width, 16);
      expect(result.height, 24);
      expect(server.status.processedCount, 1);
      expect(client.status.remoteSuccessCount, 1);
    });

    test('automatically falls back locally when server stops or rejects token', () async {
      await server.start(
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        pairingToken: 'correct',
      );
      final port = server.port;
      await server.stop();

      client.configure(
        host: InternetAddress.loopbackIPv4.address,
        port: port,
        pairingToken: 'wrong',
        timeoutMs: 1500,
      );

      final samplePng = await _makeTestPng(20, 20);
      const page = LogicalPageRef(
        sourceKey: 'local',
        comicId: 'comic2',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'p2.png',
      );

      final res = await clientEngine.processLogicalPage(
        page: page,
        recipe: ImageProcessingRecipe.presetMangaHighContrast,
        loadRawBytes: () async => samplePng,
        mode: ProcessingExecutionMode.remoteAssisted,
      );

      expect(res.fromRemote, isFalse);
      expect(res.fallbackUsed, isTrue);
      expect(res.bytes, isNotEmpty);
      expect(client.status.fallbackCount, greaterThanOrEqualTo(1));
    });

    test('cancels remote request immediately when cancelToken triggers on page jump', () async {
      await server.start(
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      client.configure(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        timeoutMs: 5000,
      );

      final samplePng = await _makeTestPng(20, 20);
      const page = LogicalPageRef(
        sourceKey: 'local',
        comicId: 'comic3',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 3,
        rawPage1Based: 4,
        imageKey: 'p4.png',
      );
      final cancelToken = ProcessingCancelToken();

      final future = clientEngine.processLogicalPage(
        page: page,
        recipe: ImageProcessingRecipe.presetEinkGray16,
        loadRawBytes: () async {
          await Future.delayed(const Duration(milliseconds: 50));
          return samplePng;
        },
        mode: ProcessingExecutionMode.remoteAssisted,
        priority: LogicalPagePriority.preload,
        epoch: 1,
        cancelToken: cancelToken,
      );
      final expectation = expectLater(
        future,
        throwsA(isA<ProcessingCancelledException>()),
      );
      cancelToken.cancel();
      await expectation;
    });

    test('WebSocket channel handles SyncProfile and marks reserved NavigatePage non-applied', () async {
      await server.start(
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        initialRecipe: ImageProcessingRecipe.presetEinkCrispBw,
      );
      final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}/ws');
      addTearDown(ws.close);

      final replies = <Map<String, dynamic>>[];
      ws.listen((event) {
        if (event is String) {
          replies.add(Map<String, dynamic>.from(jsonDecode(event) as Map));
        }
      });

      ws.add(
        jsonEncode(
          const CollabEnvelope(
            type: CollabMessageType.syncProfile,
            requestId: 'ws_1',
          ).toJson(),
        ),
      );
      ws.add(
        jsonEncode(
          CollabEnvelope(
            type: CollabMessageType.navigatePage,
            requestId: 'ws_2',
            payload: const NavigatePageCommand(displayPage1Based: 5).toJson(),
          ).toJson(),
        ),
      );

      await Future.delayed(const Duration(milliseconds: 150));
      expect(
        replies.any((m) => m['requestId'] == 'ws_1' && m['type'] == 'SyncProfile'),
        isTrue,
      );
      final navAck = replies.firstWhere((m) => m['requestId'] == 'ws_2');
      expect(navAck['payload']['reserved'], isTrue);
      expect(navAck['payload']['applied'], isFalse);
    });
  });
}
