import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/network/images.dart';
import 'package:venera/pages/history_page.dart';
import 'package:venera/pages/reader/reader.dart';

/// Minimal valid 67-byte 1x1 RGBA PNG.
final _kTest1x1Png = Uint8List.fromList([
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
       cover = 'https://example.com/cover.png',
       historyType = ComicType.fromKey(sourceKey);
}

class _FakeHttpAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromBytes(_kTest1x1Png, 200);
  }
}

class _SurvivingHistoryListener extends StatefulWidget {
  const _SurvivingHistoryListener({
    required this.cid,
    required this.comicType,
    this.onNotify,
  });

  final String cid;
  final ComicType comicType;
  final void Function(SchedulerPhase phase)? onNotify;

  @override
  State<_SurvivingHistoryListener> createState() =>
      _SurvivingHistoryListenerState();
}

class _SurvivingHistoryListenerState extends State<_SurvivingHistoryListener> {
  History? _latest;

  @override
  void initState() {
    super.initState();
    _latest = HistoryManager().find(widget.cid, widget.comicType);
    HistoryManager().addListener(_handleHistoryChanged);
  }

  @override
  void dispose() {
    HistoryManager().removeListener(_handleHistoryChanged);
    super.dispose();
  }

  void _handleHistoryChanged() {
    widget.onNotify?.call(SchedulerBinding.instance.schedulerPhase);
    if (!mounted) return;
    setState(() {
      _latest = HistoryManager().find(widget.cid, widget.comicType);
    });
  }

  @override
  Widget build(BuildContext context) {
    final h = _latest;
    final label = h == null ? 'none' : 'ep=${h.ep},page=${h.page}';
    return Text(label, textDirection: TextDirection.ltr);
  }
}

class _DisposeHistoryWriter extends StatefulWidget {
  const _DisposeHistoryWriter({required this.onDisposeWrite});

  final VoidCallback onDisposeWrite;

  @override
  State<_DisposeHistoryWriter> createState() => _DisposeHistoryWriterState();
}

class _DisposeHistoryWriterState extends State<_DisposeHistoryWriter> {
  @override
  void dispose() {
    widget.onDisposeWrite();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

Map<String, Object?>? _readSqliteHistoryRow(String dataPath, String cid, int type) {
  final db = sqlite3.open(p.join(dataPath, 'history.db'));
  try {
    final rows = db.select(
      'SELECT id, type, ep, page, max_page FROM history WHERE id = ? AND type = ?;',
      [cid, type],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return {
      'id': row['id'],
      'type': row['type'],
      'ep': row['ep'],
      'page': row['page'],
      'max_page': row['max_page'],
    };
  } finally {
    db.dispose();
  }
}

Future<void> _drainAsync(WidgetTester tester, [int steps = 6]) async {
  for (int i = 0; i < steps; i++) {
    await tester.pump();
  }
}

Future<void> _drainReader(WidgetTester tester, ReaderState readerState) async {
  int stableIdleCount = 0;
  for (int i = 0; i < 60; i++) {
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

void main() {
  // Test 6 runs inside a fresh Isolate where NO Flutter Binding (neither
  // WidgetsBinding nor TestWidgetsFlutterBinding) has been initialized,
  // proving BindingBase.debugBindingType() == null works end-to-end.
  test(
    '6. pure Dart environment without Flutter Binding writes SQLite and notifies synchronously',
    () async {
      final pureDartDir = await Directory.systemTemp.createTemp(
        'history_pure_dart_test_',
      );
      addTearDown(() async {
        if (pureDartDir.existsSync()) {
          pureDartDir.deleteSync(recursive: true);
        }
      });

      final dirPath = pureDartDir.path;
      final result = await Isolate.run(() async {
        final bindingBefore = BindingBase.debugBindingType();

        App.dataPath = dirPath;
        App.isInitialized = true;
        HistoryManager.cache = null;

        final manager = HistoryManager();
        await manager.init();

        int notifyCount = 0;
        void onChange() {
          notifyCount++;
        }

        manager.addListener(onChange);

        const sourceKey = 'pure_dart_src';
        final comicType = ComicType.fromKey(sourceKey);
        final h = History.fromModel(
          model: _TestHistoryModel(
            id: 'pure_comic_1',
            title: 'Pure Dart Comic',
            sourceKey: sourceKey,
          ),
          ep: 3,
          page: 7,
        );

        manager.addHistory(h);
        manager.removeListener(onChange);

        final bindingAfter = BindingBase.debugBindingType();
        final cached = manager.find('pure_comic_1', comicType);
        final sqliteRow = _readSqliteHistoryRow(
          dirPath,
          'pure_comic_1',
          comicType.value,
        );

        return (
          bindingBeforeIsNull: bindingBefore == null,
          bindingAfterIsNull: bindingAfter == null,
          notifyCount: notifyCount,
          cachedEp: cached?.ep,
          cachedPage: cached?.page,
          sqliteEp: sqliteRow?['ep'] as int?,
          sqlitePage: sqliteRow?['page'] as int?,
        );
      });

      expect(result.bindingBeforeIsNull, isTrue);
      expect(result.bindingAfterIsNull, isTrue);
      expect(result.notifyCount, 1);
      expect(result.cachedEp, 3);
      expect(result.cachedPage, 7);
      expect(result.sqliteEp, 3);
      expect(result.sqlitePage, 7);
    },
  );

  group('HistoryManager frame-safe notifications with Flutter Binding', () {
    late Directory tempRoot;
    late String dataPath;
    late String cachePath;
    late String localPath;
    late _FakeHttpAdapter fakeHttp;

    ComicSource registerSource({
      required String key,
      required Future<Res<List<String>>> Function(String cid, String? ep)
          onLoadPages,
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

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();

      tempRoot = await Directory.systemTemp.createTemp(
        'history_dispose_notify_test_',
      );
      dataPath = p.join(tempRoot.path, 'data');
      cachePath = p.join(tempRoot.path, 'cache');
      localPath = p.join(dataPath, 'local');
      Directory(dataPath).createSync(recursive: true);
      Directory(cachePath).createSync(recursive: true);
      Directory(localPath).createSync(recursive: true);

      App.dataPath = dataPath;
      App.cachePath = cachePath;
      App.isInitialized = true;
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
      HistoryManager.cache = null;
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

    setUp(() {
      fakeHttp = _FakeHttpAdapter();
      AppDio.testHttpClientAdapterFactory = () => fakeHttp;
      ImageDownloader.cancelAllLoadingImages();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();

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

      LocalManager().db.execute('DELETE FROM comics;');
      HistoryManager().clearHistory();

      appdata.settings['preloadImageCount'] = 0;
      appdata.settings['readerMode'] = 'galleryLeftToRight';
    });

    testWidgets(
      '1. Reader unmount within history debounce window flushes SQLite and in-memory cache immediately before deferred notification runs',
      (tester) async {
        const sourceKey = 'hist_test_flush';
        const cid = 'comic_flush_1';
        final comicType = ComicType.fromKey(sourceKey);
        registerSource(
          key: sourceKey,
          onLoadPages: (c, ep) async {
            if (ep == 'ep1') {
              return const Res([
                'https://example.com/1/1.png',
                'https://example.com/1/2.png',
                'https://example.com/1/3.png',
              ]);
            }
            return const Res([
              'https://example.com/2/1.png',
              'https://example.com/2/2.png',
              'https://example.com/2/3.png',
            ]);
          },
        );

        final initialHistory = History.fromModel(
          model: _TestHistoryModel(
            id: cid,
            title: 'Flush Comic',
            sourceKey: sourceKey,
          ),
          ep: 1,
          page: 1,
        );
        HistoryManager().addHistory(initialHistory);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: GlobalKey<NavigatorState>(),
            builder: (context, c) => WindowFrame(c ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                type: comicType,
                cid: cid,
                name: 'Flush Comic',
                chapters: ComicChapters.fromJson(const {
                  'ep1': 'Ep 1',
                  'ep2': 'Ep 2',
                }),
                history: initialHistory,
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
              ),
            ),
          ),
        );
        await _drainAsync(tester, 4);
        final readerState = tester.state<ReaderState>(find.byType(Reader));
        await _drainReader(tester, readerState);

        // Move to chapter 2, page 3 and trigger updateHistory() (1s debounce timer, not yet fired).
        readerState.chapter = 2;
        readerState.page = 3;
        readerState.updateHistory();

        // Still inside the 1s debounce window: SQLite still holds the initial row.
        final preDisposeSqlite = _readSqliteHistoryRow(
          dataPath,
          cid,
          comicType.value,
        );
        expect(preDisposeSqlite!['ep'], 1);
        expect(preDisposeSqlite['page'], 1);

        int notifyCountDuringDispose = 0;
        final observedPhases = <SchedulerPhase>[];
        void listener() {
          notifyCountDuringDispose++;
          observedPhases.add(SchedulerBinding.instance.schedulerPhase);
        }

        HistoryManager().addListener(listener);
        addTearDown(() => HistoryManager().removeListener(listener));

        bool preCallbackRan = false;
        int notifyCountBeforeDeferredCallback = -1;
        History? cacheAtFlushInstant;
        Map<String, Object?>? sqliteAtFlushInstant;

        // Register a post-frame callback BEFORE pumpWidget so it executes BEFORE
        // the callback that ReaderState.dispose() -> HistoryManager.addHistory()
        // schedules during persistentCallbacks.
        SchedulerBinding.instance.addPostFrameCallback((_) {
          preCallbackRan = true;
          notifyCountBeforeDeferredCallback = notifyCountDuringDispose;
          cacheAtFlushInstant = HistoryManager().find(cid, comicType);
          sqliteAtFlushInstant = _readSqliteHistoryRow(
            dataPath,
            cid,
            comicType.value,
          );
        });

        // Unmount Reader: ReaderState.dispose() calls flushHistory().
        await tester.pumpWidget(const SizedBox());

        expect(tester.takeException(), isNull);
        expect(preCallbackRan, isTrue);
        // At the moment right after dispose() returned (before HistoryManager's
        // deferred post-frame callback ran), notification had NOT fired yet,
        // while both in-memory cache AND SQLite were already updated synchronously.
        expect(notifyCountBeforeDeferredCallback, 0);
        expect(cacheAtFlushInstant, isNotNull);
        expect(cacheAtFlushInstant!.ep, 2);
        expect(cacheAtFlushInstant!.page, 3);
        expect(sqliteAtFlushInstant, isNotNull);
        expect(sqliteAtFlushInstant!['ep'], 2);
        expect(sqliteAtFlushInstant!['page'], 3);

        // Deferred notification completed after persistentCallbacks exited.
        expect(notifyCountDuringDispose, 1);
        expect(
          observedPhases,
          everyElement(isNot(SchedulerPhase.persistentCallbacks)),
        );

        // Drain internal Reader / DataSync debounce timers before test teardown.
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      '2. notifying during dispose phase (persistentCallbacks) does not throw widget tree locked and rebuilds surviving listener on next pump',
      (tester) async {
        const sourceKey = 'hist_test_surviving';
        const cid = 'comic_surviving_1';
        final comicType = ComicType.fromKey(sourceKey);
        registerSource(
          key: sourceKey,
          onLoadPages: (c, ep) async => const Res([
            'https://example.com/1/1.png',
            'https://example.com/1/2.png',
          ]),
        );

        final initialHistory = History.fromModel(
          model: _TestHistoryModel(
            id: cid,
            title: 'Surviving Listener Comic',
            sourceKey: sourceKey,
          ),
          ep: 1,
          page: 1,
        );
        HistoryManager().addHistory(initialHistory);

        final phases = <SchedulerPhase>[];
        Widget buildTree({required bool showReader}) {
          return MaterialApp(
            navigatorKey: GlobalKey<NavigatorState>(),
            builder: (context, c) => WindowFrame(c ?? const SizedBox()),
            home: Scaffold(
              body: Column(
                children: [
                  _SurvivingHistoryListener(
                    cid: cid,
                    comicType: comicType,
                    onNotify: phases.add,
                  ),
                  if (showReader)
                    Expanded(
                      child: Reader(
                        type: comicType,
                        cid: cid,
                        name: 'Surviving Listener Comic',
                        chapters: ComicChapters.fromJson(const {
                          'ep1': 'Ep 1',
                          'ep2': 'Ep 2',
                        }),
                        history: initialHistory,
                        initialChapter: 1,
                        initialPage: 1,
                        author: 'Author',
                        tags: const [],
                      ),
                    ),
                ],
              ),
            ),
          );
        }

        await tester.pumpWidget(buildTree(showReader: true));
        await _drainAsync(tester, 4);
        final readerState = tester.state<ReaderState>(find.byType(Reader));
        await _drainReader(tester, readerState);

        expect(find.text('ep=1,page=1'), findsOneWidget);

        // Mutate reading progress inside debounce window, then unmount Reader while
        // _SurvivingHistoryListener remains in the widget tree.
        readerState.chapter = 2;
        readerState.page = 2;
        readerState.updateHistory();
        phases.clear();

        await tester.pumpWidget(buildTree(showReader: false));

        // No FlutterError ("widget tree locked" / "setState() called during build").
        expect(tester.takeException(), isNull);
        expect(phases, hasLength(1));
        expect(phases.single, SchedulerPhase.postFrameCallbacks);

        // Pump next frame so setState scheduled in postFrameCallbacks rebuilds UI.
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('ep=2,page=2'), findsOneWidget);

        final row = _readSqliteHistoryRow(dataPath, cid, comicType.value);
        expect(row!['ep'], 2);
        expect(row['page'], 2);

        // Drain internal Reader / DataSync timers before test teardown.
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      '3. calling addHistory synchronously during build() defers listener notification until post-frame without setState during build',
      (tester) async {
        const sourceKey = 'hist_test_build';
        const cid = 'comic_build_1';
        final comicType = ComicType.fromKey(sourceKey);

        final initialHistory = History.fromModel(
          model: _TestHistoryModel(
            id: cid,
            title: 'Build Comic',
            sourceKey: sourceKey,
          ),
          ep: 1,
          page: 1,
        );
        HistoryManager().addHistory(initialHistory);

        final phases = <SchedulerPhase>[];
        bool triggerWriteInBuild = false;

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setOuterState) {
                return Column(
                  children: [
                    _SurvivingHistoryListener(
                      cid: cid,
                      comicType: comicType,
                      onNotify: phases.add,
                    ),
                    Builder(
                      builder: (_) {
                        if (triggerWriteInBuild) {
                          triggerWriteInBuild = false;
                          final updated = History.fromModel(
                            model: _TestHistoryModel(
                              id: cid,
                              title: 'Build Comic',
                              sourceKey: sourceKey,
                            ),
                            ep: 4,
                            page: 8,
                          );
                          HistoryManager().addHistory(updated);
                        }
                        return TextButton(
                          onPressed: () {
                            triggerWriteInBuild = true;
                            setOuterState(() {});
                          },
                          child: const Text('trigger'),
                        );
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        );

        expect(find.text('ep=1,page=1'), findsOneWidget);

        await tester.tap(find.text('trigger'));
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(phases, hasLength(1));
        expect(phases.single, SchedulerPhase.postFrameCallbacks);

        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('ep=4,page=8'), findsOneWidget);

        final cached = HistoryManager().find(cid, comicType);
        expect(cached?.ep, 4);
        expect(cached?.page, 8);
        final row = _readSqliteHistoryRow(dataPath, cid, comicType.value);
        expect(row!['ep'], 4);
        expect(row['page'], 8);
      },
    );

    testWidgets(
      '4. idle phase keeps synchronous notifications and multiple locked-phase calls coalesce into a single notification with latest state (including re-entrancy)',
      (tester) async {
        const sourceKey = 'hist_test_coalesce';
        const cid = 'comic_coalesce_1';
        final comicType = ComicType.fromKey(sourceKey);

        int notifyCount = 0;
        final notifiedPages = <int?>[];
        bool triggerReentrantWrite = false;
        void listener() {
          notifyCount++;
          notifiedPages.add(HistoryManager().find(cid, comicType)?.page);
          if (triggerReentrantWrite) {
            triggerReentrantWrite = false;
            HistoryManager().addHistory(
              History.fromModel(
                model: _TestHistoryModel(
                  id: cid,
                  title: 'Coalesce Comic',
                  sourceKey: sourceKey,
                ),
                ep: 1,
                page: 12,
              ),
            );
          }
        }

        HistoryManager().addListener(listener);
        addTearDown(() => HistoryManager().removeListener(listener));

        // 4a. Idle phase: immediate synchronous notification.
        expect(SchedulerBinding.instance.schedulerPhase, SchedulerPhase.idle);
        HistoryManager().addHistory(
          History.fromModel(
            model: _TestHistoryModel(
              id: cid,
              title: 'Coalesce Comic',
              sourceKey: sourceKey,
            ),
            ep: 1,
            page: 2,
          ),
        );
        expect(notifyCount, 1);
        expect(notifiedPages, [2]);

        // 4b. Locked phase (persistentCallbacks): 3 updates coalesce into 1 notification.
        notifyCount = 0;
        notifiedPages.clear();
        int countDuringBuild = -1;

        await tester.pumpWidget(
          Builder(
            builder: (_) {
              for (final p in [5, 7, 9]) {
                HistoryManager().addHistory(
                  History.fromModel(
                    model: _TestHistoryModel(
                      id: cid,
                      title: 'Coalesce Comic',
                      sourceKey: sourceKey,
                    ),
                    ep: 2,
                    page: p,
                  ),
                );
              }
              countDuringBuild = notifyCount;
              return const SizedBox();
            },
          ),
        );

        expect(tester.takeException(), isNull);
        expect(countDuringBuild, 0);
        expect(notifyCount, 1);
        expect(notifiedPages, [9]);

        final row = _readSqliteHistoryRow(dataPath, cid, comicType.value);
        expect(row!['ep'], 2);
        expect(row['page'], 9);

        // 4c. Re-entrancy check: resetting flag BEFORE super.notifyListeners()
        // ensures a nested addHistory during post-frame notification is not dropped.
        notifyCount = 0;
        notifiedPages.clear();
        triggerReentrantWrite = true;

        await tester.pumpWidget(
          Builder(
            builder: (_) {
              HistoryManager().addHistory(
                History.fromModel(
                  model: _TestHistoryModel(
                    id: cid,
                    title: 'Coalesce Comic',
                    sourceKey: sourceKey,
                  ),
                  ep: 3,
                  page: 11,
                ),
              );
              return const SizedBox();
            },
          ),
        );

        expect(tester.takeException(), isNull);
        expect(notifyCount, 2);
        expect(notifiedPages, [11, 12]);
      },
    );

    testWidgets(
      '5. unmounting listener (including HistoryPage) before deferred post-frame callback runs does not throw or setState on disposed widget',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        const sourceKey = 'h5';
        const cid = 'c5';
        final comicType = ComicType.fromKey(sourceKey);
        registerSource(
          key: sourceKey,
          onLoadPages: (c, ep) async => const Res([]),
        );

        final initialHistory = History.fromModel(
          model: _TestHistoryModel(
            id: cid,
            title: 'C',
            sourceKey: sourceKey,
          ),
          ep: 1,
          page: 1,
        );
        HistoryManager().addHistory(initialHistory);

        // Mount real HistoryPage alongside _DisposeHistoryWriter so both dispose
        // in the same persistentCallbacks finalizeTree pass.
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: GlobalKey<NavigatorState>(),
            builder: (context, c) => WindowFrame(c ?? const SizedBox()),
            home: Column(
              children: [
                const Expanded(child: HistoryPage()),
                _DisposeHistoryWriter(
                  onDisposeWrite: () {
                    HistoryManager().addHistory(
                      History.fromModel(
                        model: _TestHistoryModel(
                          id: cid,
                          title: 'C',
                          sourceKey: sourceKey,
                        ),
                        ep: 5,
                        page: 15,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        final dynamic historyPageState = tester.state(find.byType(HistoryPage));
        bool staleCallbackGuarded = false;
        void lateListener() {
          if (!historyPageState.mounted) {
            historyPageState.onUpdate();
            staleCallbackGuarded = true;
          }
        }

        HistoryManager().addListener(lateListener);
        addTearDown(() => HistoryManager().removeListener(lateListener));

        // Unmount both in the same frame: _DisposeHistoryWriter triggers deferred
        // post-frame notify during finalizeTree, and HistoryPage also disposes
        // before the post-frame callback runs.
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        for (int i = 0; i < 5; i++) {
          await tester.pump(const Duration(seconds: 4));
        }

        expect(tester.takeException(), isNull);
        expect(historyPageState.mounted, isFalse);
        expect(staleCallbackGuarded, isTrue);
        final cached = HistoryManager().find(cid, comicType);
        expect(cached?.ep, 5);
        expect(cached?.page, 15);
        final row = _readSqliteHistoryRow(dataPath, cid, comicType.value);
        expect(row!['ep'], 5);
        expect(row['page'], 15);
      },
    );
  });
}
