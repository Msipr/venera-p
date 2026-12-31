import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

class _TrackingObserver extends NavigatorObserver {
  final List<Route<dynamic>> pushedRoutes = [];
  final List<Route<dynamic>> poppedRoutes = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushedRoutes.add(route);
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    poppedRoutes.add(route);
    super.didPop(route, previousRoute);
  }
}

Widget _buildRealWorldWindow({
  required Widget child,
  Size size = const Size(1200, 800),
  GlobalKey<NavigatorState>? contentNavKey,
  _TrackingObserver? rootObserver,
  _TrackingObserver? contentObserver,
}) {
  return MaterialApp(
    navigatorKey: App.rootNavigatorKey,
    navigatorObservers: [if (rootObserver != null) rootObserver],
    home: Scaffold(
      body: SizedBox(
        width: size.width,
        height: size.height,
        child: NaviPane(
          paneItems: [
            PaneItemEntry(
              label: 'Home',
              icon: Icons.home_outlined,
              activeIcon: Icons.home,
            ),
          ],
          paneActions: const [],
          pageBuilder: (_) => Column(
            children: [
              // 60px tab bar ensuring offset from (0,0)
              Container(
                height: 60,
                color: Colors.blueGrey.shade100,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: const Text('Top Tab Bar (60px)'),
              ),
              Expanded(child: child),
            ],
          ),
          observer: NaviObserver(),
          navigatorKey: contentNavKey ?? App.contentNavigatorKey!,
          navPosition: 'left',
          navBehavior: 'labeled',
        ),
      ),
    ),
  );
}

class _TestComicDetailWidget extends StatefulWidget {
  final String comicId;
  final String sourceKey;
  final QuickNavPane pane;
  final bool initialCanRead;
  final bool initialHasHistory;
  final VoidCallback? onReadEndCallback;

  const _TestComicDetailWidget({
    super.key,
    required this.comicId,
    required this.sourceKey,
    required this.pane,
    this.initialCanRead = true,
    this.initialHasHistory = false,
    this.onReadEndCallback,
  });

  @override
  State<_TestComicDetailWidget> createState() => _TestComicDetailWidgetState();
}

class _TestComicDetailWidgetState extends State<_TestComicDetailWidget> {
  late bool canReadState;
  late bool hasHistoryState;
  bool readCalledWithSidebar = false;
  bool readCalledFull = false;

  @override
  void initState() {
    super.initState();
    canReadState = widget.initialCanRead;
    hasHistoryState = widget.initialHasHistory;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      QuickNavController.instance.registerComicDetail(
        QuickNavComicDetailTarget(
          token: this,
          pane: widget.pane,
          context: context,
          canRead: () {
            if (!mounted) return false;
            if (!canReadState) return false;
            final isPanelReading = TabletDualPaneController.isPanelReaderActive(
              widget.comicId,
              widget.sourceKey,
            );
            return !isPanelReading;
          },
          hasHistory: () => mounted && hasHistoryState,
          read: ({required bool keepSidebar}) {
            if (!mounted) return;
            if (keepSidebar) {
              readCalledWithSidebar = true;
              final nav = App.contentNavigatorKey?.currentState ??
                  App.mainNavigatorKey?.currentState;
              nav?.push(
                AppPageRoute(
                  builder: (ctx) => _MinimalReaderStandin(
                    onExit: () {
                      widget.onReadEndCallback?.call();
                    },
                  ),
                ),
              );
            } else {
              readCalledFull = true;
              App.rootContext.to(
                () => _MinimalReaderStandin(
                  onExit: () {
                    widget.onReadEndCallback?.call();
                  },
                ),
              );
            }
          },
        ),
      );
    });
  }

  @override
  void didUpdateWidget(covariant _TestComicDetailWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    canReadState = widget.initialCanRead;
    hasHistoryState = widget.initialHasHistory;
    QuickNavController.instance.notifyListenersPostFrame();
  }

  void triggerOriginalReadButton() {
    // Original details button always pushes to rootContext with no sidebar
    App.rootContext.to(
      () => _MinimalReaderStandin(
        onExit: () {
          widget.onReadEndCallback?.call();
        },
      ),
    );
  }

  @override
  void dispose() {
    QuickNavController.instance.unregisterComicDetail(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Comic: ${widget.comicId}'),
          ElevatedButton(
            key: ValueKey('original-read-btn-${widget.comicId}'),
            onPressed: triggerOriginalReadButton,
            child: const Text('Original Read Button'),
          ),
        ],
      ),
    );
  }
}

class _MinimalReaderStandin extends StatefulWidget {
  final VoidCallback? onExit;

  const _MinimalReaderStandin({super.key, this.onExit});

  @override
  State<_MinimalReaderStandin> createState() => _MinimalReaderStandinState();
}

class _MinimalReaderStandinState extends State<_MinimalReaderStandin> {
  int currentPage = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pane = PaneScope.maybeOf(context);
      final nav = Navigator.of(context);
      final isFullContent = (App.contentNavigatorKey?.currentState != null &&
              nav == App.contentNavigatorKey!.currentState) ||
          (App.mainNavigatorKey?.currentState != null &&
              nav == App.mainNavigatorKey!.currentState &&
              pane == null);
      if (pane != null || isFullContent) {
        QuickNavController.instance.registerReader(
          this,
          pane ?? QuickNavPane.single,
          context,
          toNextPage: () {
            if (mounted) setState(() => currentPage++);
          },
          toPrevPage: () {
            if (mounted && currentPage > 1) setState(() => currentPage--);
          },
          exit: () {
            if (mounted) Navigator.of(context).maybePop();
          },
          fullContent: isFullContent,
        );
      }
    });
  }

  @override
  void dispose() {
    widget.onExit?.call();
    QuickNavController.instance.unregisterReader(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Text('Reader Page $currentPage'),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('quick_nav_read_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        return tempDir.path;
      },
    );

    await appdata.init();
    HistoryManager.cache = null;
    await HistoryManager().init();
    LocalFavoritesManager.cache = null;
    await LocalFavoritesManager().init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    HistoryManager.cache = null;
    LocalFavoritesManager.cache = null;
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  setUp(() {
    appdata.settings['quickNavEnabled'] = true;
    appdata.settings['quickNavReaderPagingEnabled'] = true;
    appdata.settings['quickNavReadKeepSidebar'] = true;
    appdata.settings['tabletDualPaneEnabled'] = false;
    TabletDualPaneController.activePanelReaderKeys.value = {};
    QuickNavController.instance.resetForTest();
  });

  group('2B QuickNav Read Button Tests', () {
    testWidgets('1. Single Pane: foreground detail registers, read button enabled, pushes reader to contentNavigatorKey with sidebar preserved', (tester) async {
      final contentNavKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = contentNavKey;
      App.mainNavigatorKey = contentNavKey;
      final rootObserver = _TrackingObserver();

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          rootObserver: rootObserver,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const _TestComicDetailWidget(
              comicId: 'comic_single_1',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
              initialCanRead: true,
              initialHasHistory: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sidebar exists and is not at (0,0)
      final sidebarBtnFinder = find.byKey(const ValueKey('quick-nav-read'));
      expect(sidebarBtnFinder, findsOneWidget);
      final btnTopLeft = tester.getTopLeft(sidebarBtnFinder);
      expect(btnTopLeft.dx, greaterThanOrEqualTo(0));
      expect(btnTopLeft.dy, greaterThan(60)); // Offset by layout

      // Read button is enabled with "Read"
      final res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isTrue);
      expect(res.readLabel, equals('Read'.tl));

      // Click read button
      await tester.tap(sidebarBtnFinder);
      await tester.pumpAndSettle();

      // Assert pushed to contentNavKey, NOT rootNavigatorKey
      expect(rootObserver.pushedRoutes.length, equals(1)); // Only the home scaffold route
      expect(contentNavKey.currentState!.canPop(), isTrue);
      expect(find.text('Reader Page 1'), findsOneWidget);

      // Assert sidebar and quick nav buttons still exist!
      expect(find.byKey(const ValueKey('quick-nav-read')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-nav-up')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-nav-down')), findsOneWidget);
    });

    testWidgets('2. Dual Pane: Left only, Right only, Both (reads Right), Neither (disabled)', (tester) async {
      final contentNavKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = contentNavKey;
      QuickNavController.instance.setDualPaneActive(true);

      // Case A: Left only
      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: Row(
            children: [
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.left,
                  child: const _TestComicDetailWidget(
                    comicId: 'left_comic',
                    sourceKey: 'test_src',
                    pane: QuickNavPane.left,
                  ),
                ),
              ),
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.right,
                  child: const Text('Right Placeholder'),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      var res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isTrue);
      expect(res.comicTarget?.pane, equals(QuickNavPane.left));

      // Case B: Right only
      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: Row(
            children: [
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.left,
                  child: const Text('Left List'),
                ),
              ),
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.right,
                  child: const _TestComicDetailWidget(
                    comicId: 'right_comic',
                    sourceKey: 'test_src',
                    pane: QuickNavPane.right,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isTrue);
      expect(res.comicTarget?.pane, equals(QuickNavPane.right));

      // Case C: Both (must pick Right)
      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: Row(
            children: [
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.left,
                  child: const _TestComicDetailWidget(
                    comicId: 'left_comic',
                    sourceKey: 'test_src',
                    pane: QuickNavPane.left,
                  ),
                ),
              ),
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.right,
                  child: const _TestComicDetailWidget(
                    comicId: 'right_comic',
                    sourceKey: 'test_src',
                    pane: QuickNavPane.right,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isTrue);
      expect(res.comicTarget?.pane, equals(QuickNavPane.right));

      // Case D: Neither (disabled)
      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: Row(
            children: [
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.left,
                  child: const Text('Left Other Page'),
                ),
              ),
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.right,
                  child: const Text('Right Other Page'),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isFalse);
      expect(res.comicTarget, isNull);
    });

    testWidgets('3. Suspended Tab ignored, Panel Reading disables read button, Loading disables read button', (tester) async {
      final contentNavKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = contentNavKey;

      // Suspended tab (TickerMode disabled)
      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: TickerMode(
              enabled: false,
              child: const _TestComicDetailWidget(
                key: ValueKey('detail-suspended_comic'),
                comicId: 'suspended_comic',
                sourceKey: 'test_src',
                pane: QuickNavPane.single,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      var res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isFalse);
      expect(res.comicTarget, isNull);

      // Loading state (initialCanRead = false)
      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const _TestComicDetailWidget(
              key: ValueKey('detail-loading_comic'),
              comicId: 'loading_comic',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
              initialCanRead: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isFalse);

      // Panel reading active for this comic
      TabletDualPaneController.registerPanelReader('reading_panel_comic', 'test_src');
      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const _TestComicDetailWidget(
              key: ValueKey('detail-reading_panel_comic'),
              comicId: 'reading_panel_comic',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
              initialCanRead: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isFalse);

      // Unregister panel reader -> immediately enabled
      TabletDualPaneController.unregisterPanelReader('reading_panel_comic', 'test_src');
      await tester.pumpAndSettle();

      res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isTrue);
    });

    testWidgets('4. Reader on main Navigator: Up/Down turns page, Read button exits, onReadEnd triggered', (tester) async {
      final contentNavKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = contentNavKey;
      App.mainNavigatorKey = contentNavKey;

      bool onReadEndCalled = false;

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: _TestComicDetailWidget(
              comicId: 'comic_read_test',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
              initialCanRead: true,
              onReadEndCallback: () {
                onReadEndCalled = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open reader via sidebar read button
      final readBtnFinder = find.byKey(const ValueKey('quick-nav-read'));
      await tester.tap(readBtnFinder);
      await tester.pumpAndSettle();

      expect(find.text('Reader Page 1'), findsOneWidget);

      // Check resolved state in reading mode
      var res = QuickNavController.instance.resolve();
      expect(res.actionType, equals(QuickNavActionType.reader));
      expect(res.readerTarget?.fullContent, isTrue);

      // Up / Down turns page
      final downBtnFinder = find.byKey(const ValueKey('quick-nav-down'));
      final upBtnFinder = find.byKey(const ValueKey('quick-nav-up'));

      await tester.tap(downBtnFinder);
      await tester.pumpAndSettle();
      expect(find.text('Reader Page 2'), findsOneWidget);

      await tester.tap(upBtnFinder);
      await tester.pumpAndSettle();
      expect(find.text('Reader Page 1'), findsOneWidget);

      // Tap exit reading button
      await tester.tap(readBtnFinder);
      await tester.pumpAndSettle();

      // Reader closed, onReadEnd triggered
      expect(find.text('Reader Page 1'), findsNothing);
      expect(onReadEndCalled, isTrue);

      // Buttons return to browse mode
      res = QuickNavController.instance.resolve();
      expect(res.actionType, isNot(equals(QuickNavActionType.reader)));
      expect(res.canReadComic, isTrue);
    });

    testWidgets('5. Esc and Pop: Reader closed first when open; without reader behavior unchanged', (tester) async {
      final contentNavKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = contentNavKey;
      App.mainNavigatorKey = contentNavKey;

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const _TestComicDetailWidget(
              comicId: 'esc_test',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open reader
      await tester.tap(find.byKey(const ValueKey('quick-nav-read')));
      await tester.pumpAndSettle();
      expect(find.text('Reader Page 1'), findsOneWidget);

      // Esc pops reader first
      App.pop();
      await tester.pumpAndSettle();
      expect(find.text('Reader Page 1'), findsNothing);
      expect(contentNavKey.currentState!.canPop(), isFalse);

      // Another Esc does nothing because contentNavKey cannot pop
      App.pop();
      await tester.pumpAndSettle();
      expect(find.text('Comic: esc_test'), findsOneWidget);
    });

    testWidgets('6. Setting quickNavReadKeepSidebar disabled: read button opens via rootContext full-screen', (tester) async {
      appdata.settings['quickNavReadKeepSidebar'] = false;

      final contentNavKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = contentNavKey;
      App.mainNavigatorKey = contentNavKey;
      final rootObserver = _TrackingObserver();

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          rootObserver: rootObserver,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const _TestComicDetailWidget(
              comicId: 'setting_off_test',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap read button
      await tester.tap(find.byKey(const ValueKey('quick-nav-read')));
      await tester.pumpAndSettle();

      // Pushed to rootNavigatorKey (rootObserver sees 2 routes: Home and Reader)
      expect(rootObserver.pushedRoutes.length, equals(2));
      expect(contentNavKey.currentState!.canPop(), isFalse);
    });

    testWidgets('7. Total switch quickNavEnabled disabled: quick nav button group does not exist', (tester) async {
      appdata.settings['quickNavEnabled'] = false;

      final contentNavKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = contentNavKey;
      App.mainNavigatorKey = contentNavKey;

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const _TestComicDetailWidget(
              comicId: 'switch_off_test',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('quick-nav-read')), findsNothing);
      expect(find.byKey(const ValueKey('quick-nav-up')), findsNothing);
      expect(find.byKey(const ValueKey('quick-nav-down')), findsNothing);
    });

    testWidgets('8. Original details page read button still pushes to rootNavigatorKey without sidebar', (tester) async {
      final contentNavKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = contentNavKey;
      App.mainNavigatorKey = contentNavKey;
      final rootObserver = _TrackingObserver();

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          rootObserver: rootObserver,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const _TestComicDetailWidget(
              comicId: 'original_btn_test',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Click original details page button
      await tester.tap(find.byKey(const ValueKey('original-read-btn-original_btn_test')));
      await tester.pumpAndSettle();

      // Pushed to rootNavigatorKey, NOT contentNavKey
      expect(rootObserver.pushedRoutes.length, equals(2));
      expect(contentNavKey.currentState!.canPop(), isFalse);
    });

    testWidgets('9. Read button label displays "Continue reading" when history exists, "Read" when no history', (tester) async {
      final contentNavKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = contentNavKey;
      App.mainNavigatorKey = contentNavKey;

      // With history
      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const _TestComicDetailWidget(
              key: ValueKey('detail-has_history_comic'),
              comicId: 'has_history_comic',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
              initialHasHistory: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      var res = QuickNavController.instance.resolve();
      expect(res.readLabel, equals('Continue reading'.tl));

      // Without history
      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: contentNavKey,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const _TestComicDetailWidget(
              key: ValueKey('detail-no_history_comic'),
              comicId: 'no_history_comic',
              sourceKey: 'test_src',
              pane: QuickNavPane.single,
              initialHasHistory: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      res = QuickNavController.instance.resolve();
      expect(res.readLabel, equals('Read'.tl));
    });
  });
}
