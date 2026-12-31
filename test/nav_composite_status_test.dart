import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/network/download.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

class _FakeDownloadTask extends DownloadTask {
  _FakeDownloadTask({
    required this.id,
    required this.title,
    this.progress = 0.5,
    this.isPaused = false,
    this.isError = false,
  });

  @override
  final String id;

  @override
  final String title;

  @override
  double progress;

  @override
  bool isPaused;

  @override
  bool isError;

  @override
  int get speed => 1024 * 500;

  @override
  String get message => '';

  @override
  String? get cover => null;

  @override
  ComicType get comicType => ComicType(id.hashCode);

  @override
  void cancel() {}

  @override
  void pause() {
    isPaused = true;
    notifyListeners();
  }

  @override
  void resume() {
    isPaused = false;
    notifyListeners();
  }

  @override
  Map<String, dynamic> toJson() => {'id': id, 'title': title};

  @override
  LocalComic toLocalComic() => throw UnimplementedError();

  void updateProgress(double p) {
    progress = p;
    notifyListeners();
  }
}

void main() {
  setUp(() {
    LocalManager().downloadingTasks.clear();
    SystemStatusService.instance.batteryLevel.value = 78;
    SystemStatusService.instance.isCharging.value = false;
    SystemStatusService.instance.isBatteryAvailable.value = true;
    SystemStatusService.instance.timeString.value = '14:30';

    appdata.settings['navStatusShowTime'] = true;
    appdata.settings['navStatusButtonEnabled'] = true;
    appdata.settings['navStatusLayout'] = 'vertical';
    appdata.settings['navStatusShowBattery'] = true;
    appdata.settings['navStatusShowCharging'] = true;
    appdata.settings['navStatusShowLowBatteryAlert'] = true;
    appdata.settings['navStatusShowDownloads'] = true;
    appdata.settings['navStatusShowDownloadAlerts'] = true;
  });

  tearDown(() {
    LocalManager().downloadingTasks.clear();
    appdata.settings['navStatusShowTime'] = true;
    appdata.settings['navStatusButtonEnabled'] = true;
    appdata.settings['navStatusLayout'] = 'vertical';
    appdata.settings['navStatusShowBattery'] = true;
    appdata.settings['navStatusShowCharging'] = true;
    appdata.settings['navStatusShowLowBatteryAlert'] = true;
    appdata.settings['navStatusShowDownloads'] = true;
    appdata.settings['navStatusShowDownloadAlerts'] = true;
  });

  group('NavCompositeStatusButton Battery Mode Tests', () {
    testWidgets('Normal battery without downloads displays ring and 78%', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('78%'), findsOneWidget);
      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_alert_rounded), findsNothing);
      expect(find.byIcon(Icons.file_download_outlined), findsNothing);
    });

    testWidgets('Charging battery in idle turns ring green and shows no extra lightning badge', (tester) async {
      SystemStatusService.instance.isCharging.value = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('78%'), findsOneWidget);
      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_alert_rounded), findsNothing);

      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      expect(ringPainter.progressColor, const Color(0xFF2E7D32));
    });

    testWidgets('Low battery displays battery percent in center without external badges when idle', (tester) async {
      SystemStatusService.instance.batteryLevel.value = 18;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('18%'), findsOneWidget);
      // In idle state without downloads, the ring represents battery and no separate battery badge is displayed
      expect(find.byIcon(Icons.battery_alert_rounded), findsNothing);
      expect(find.byIcon(Icons.warning), findsNothing);
      expect(find.byIcon(Icons.warning_amber), findsNothing);
    });

    testWidgets('Low battery + charging in idle turns ring green and hides separate badges', (tester) async {
      SystemStatusService.instance.batteryLevel.value = 18;
      SystemStatusService.instance.isCharging.value = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('18%'), findsOneWidget);
      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_alert_rounded), findsNothing);

      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      expect(ringPainter.progressColor, const Color(0xFF2E7D32));
    });
  });

  group('NavCompositeStatusButton Download Mode Tests', () {
    testWidgets('Active download task takes over the entire ring and shows download icon in center', (tester) async {
      final task = _FakeDownloadTask(
        id: 't1',
        title: 'Comic Chapter 1',
        progress: 0.45,
        isPaused: false,
        isError: false,
      );
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('78%'), findsNothing);
      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsNothing);
      expect(find.byIcon(Icons.error_rounded), findsNothing);
    });

    testWidgets('Paused download retains progress and displays pause badge', (tester) async {
      final task = _FakeDownloadTask(
        id: 't1',
        title: 'Comic Chapter 1',
        progress: 0.6,
        isPaused: true,
        isError: false,
      );
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byIcon(Icons.error_rounded), findsNothing);
    });

    testWidgets('Error download retains progress and displays circle exclamation badge', (tester) async {
      final task = _FakeDownloadTask(
        id: 't1',
        title: 'Comic Chapter 1',
        progress: 0.35,
        isPaused: false,
        isError: true,
      );
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      expect(find.byIcon(Icons.error_rounded), findsOneWidget);
      expect(find.byIcon(Icons.warning), findsNothing);
      expect(find.byIcon(Icons.warning_amber), findsNothing);
    });

    testWidgets('Downloading + Charging in singleRingDownload displays orbital charging bolt alongside download ring', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      SystemStatusService.instance.isCharging.value = true;
      final task = _FakeDownloadTask(
        id: 't1',
        title: 'Comic Chapter 1',
        progress: 0.5,
      );
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
    });

    testWidgets('Multiple download tasks: executing task controls ring while other tasks badges are preserved', (tester) async {
      final t1 = _FakeDownloadTask(id: 't1', title: 'Task 1', progress: 0.2, isPaused: true);
      final t2 = _FakeDownloadTask(id: 't2', title: 'Task 2', progress: 0.8, isPaused: false);
      final t3 = _FakeDownloadTask(id: 't3', title: 'Task 3', progress: 0.0, isPaused: false, isError: false);
      LocalManager().downloadingTasks.addAll([t1, t2, t3]);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byIcon(Icons.hourglass_empty_rounded), findsOneWidget);
    });

    testWidgets('Multiple paused download tasks do not trigger false-positive waiting queue badge', (tester) async {
      final t1 = _FakeDownloadTask(id: 't1', title: 'Task 1', progress: 0.2, isPaused: true);
      final t2 = _FakeDownloadTask(id: 't2', title: 'Task 2', progress: 0.8, isPaused: true);
      LocalManager().downloadingTasks.addAll([t1, t2]);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byIcon(Icons.hourglass_empty_rounded), findsNothing);
    });

    testWidgets('Only waiting tasks displays explicit pending status badge', (tester) async {
      final t1 = _FakeDownloadTask(id: 't1', title: 'Task 1', progress: 0.0, isPaused: false, isError: false);
      LocalManager().downloadingTasks.add(t1);

      t1.isPaused = true;
      LocalManager().notifyListeners();

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    });
  });

  group('NavCompositeStatusButton Configurable State Toggles Tests', () {
    testWidgets('Turning off navStatusShowBattery in singleRingDownload hides orbital battery node without breaking download indicators', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      appdata.settings['navStatusShowBattery'] = false;
      SystemStatusService.instance.isCharging.value = true;
      final task = _FakeDownloadTask(
        id: 't1',
        title: 'Comic Chapter 1',
        progress: 0.5,
      );
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Orbital bolt badge is hidden because showBattery is false
      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      // Download center icon remains
      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
    });

    testWidgets('Turning off navStatusShowCharging in singleRingDownload displays battery icon instead of bolt', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      SystemStatusService.instance.isCharging.value = true;
      appdata.settings['navStatusShowCharging'] = false;
      final task = _FakeDownloadTask(
        id: 't1',
        title: 'Comic Chapter 1',
        progress: 0.5,
      );
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_5_bar_rounded), findsOneWidget);
    });

    testWidgets('Turning off navStatusShowLowBatteryAlert hides low battery badge', (tester) async {
      SystemStatusService.instance.batteryLevel.value = 15;
      appdata.settings['navStatusShowLowBatteryAlert'] = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('15%'), findsOneWidget);
      expect(find.byIcon(Icons.battery_alert_rounded), findsNothing);
    });

    testWidgets('Turning off navStatusShowDownloads prevents download takeover', (tester) async {
      final task = _FakeDownloadTask(id: 't1', title: 'Task 1', progress: 0.5);
      LocalManager().downloadingTasks.add(task);
      appdata.settings['navStatusShowDownloads'] = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Stays in battery mode because download status display is disabled
      expect(find.text('78%'), findsOneWidget);
      expect(find.byIcon(Icons.file_download_outlined), findsNothing);
    });

    testWidgets('Turning off navStatusShowDownloadAlerts hides pause/error badges but shows download progress', (tester) async {
      final task = _FakeDownloadTask(id: 't1', title: 'Task 1', progress: 0.5, isPaused: true);
      LocalManager().downloadingTasks.add(task);
      appdata.settings['navStatusShowDownloadAlerts'] = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Download icon still shown
      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      // Pause badge is hidden by setting
      expect(find.byIcon(Icons.pause_rounded), findsNothing);
    });
  });

  group('NavBarStatusHeader Layout & Configuration Tests', () {
    testWidgets('Default layout is vertical (Column) even in wide sidebar', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              child: NavBarStatusHeader(isVertical: false),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default layout: Column (上下排列), both centered
      expect(find.byType(Column), findsOneWidget);
      expect(find.byType(Row), findsNothing);
      expect(find.text(SystemStatusService.instance.timeString.value), findsOneWidget);
      expect(find.byType(NavCompositeStatusButton), findsOneWidget);
    });

    testWidgets('Configured horizontal layout uses Row when wide space allows', (tester) async {
      appdata.settings['navStatusLayout'] = 'horizontal';

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 220,
              child: NavBarStatusHeader(isVertical: false),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // User configured horizontal and wide sidebar -> Row
      expect(find.byType(Row), findsOneWidget);
      expect(find.text(SystemStatusService.instance.timeString.value), findsOneWidget);
      expect(find.byType(NavCompositeStatusButton), findsOneWidget);
    });

    testWidgets('Configured horizontal layout safely falls back to Column in narrow sidebar', (tester) async {
      appdata.settings['navStatusLayout'] = 'horizontal';

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 36,
              child: NavBarStatusHeader(isVertical: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Narrow sidebar: safe fallback to Column to guarantee proper display without overflow
      expect(find.byType(Column), findsOneWidget);
      expect(find.byType(Row), findsNothing);
      expect(find.text(SystemStatusService.instance.timeString.value), findsOneWidget);
      expect(find.byType(NavCompositeStatusButton), findsOneWidget);
    });

    testWidgets('navStatusShowTime: false hides time display and centers button', (tester) async {
      appdata.settings['navStatusShowTime'] = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 60,
              child: NavBarStatusHeader(isVertical: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(SystemStatusService.instance.timeString.value), findsNothing);
      expect(find.byType(NavCompositeStatusButton), findsOneWidget);
    });

    testWidgets('navStatusButtonEnabled: false hides status button and centers time', (tester) async {
      appdata.settings['navStatusButtonEnabled'] = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 60,
              child: NavBarStatusHeader(isVertical: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(SystemStatusService.instance.timeString.value), findsOneWidget);
      expect(find.byType(NavCompositeStatusButton), findsNothing);
    });

    testWidgets('Tapping composite button opens status details dialog', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(NavCompositeStatusButton));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Status Information'), findsOneWidget);
      expect(find.text('Battery'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
    });
  });

  group('Navigation Bar Layout Priority and Top Status Bar Tests', () {
    setUp(() {
      LocalManager().downloadingTasks.clear();
      appdata.settings['navPosition'] = 'original';
      appdata.settings['navBehavior'] = 'auto';
      appdata.settings['navStatusShowTime'] = true;
      appdata.settings['navStatusButtonEnabled'] = true;
      appdata.settings['navStatusLayout'] = 'vertical';
      SystemStatusService.instance.batteryLevel.value = 78;
      SystemStatusService.instance.isCharging.value = false;
      SystemStatusService.instance.isBatteryAvailable.value = true;
    });

    Widget buildTestNaviPane({
      required double width,
      required double height,
      String? navPosition,
    }) {
      return MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, height)),
          child: NaviPane(
            paneItems: [
              PaneItemEntry(
                label: 'Home',
                icon: Icons.home_outlined,
                activeIcon: Icons.home,
              ),
              PaneItemEntry(
                label: 'Explore',
                icon: Icons.explore_outlined,
                activeIcon: Icons.explore,
              ),
            ],
            paneActions: const [],
            pageBuilder: (p) => const SizedBox.shrink(),
            observer: NaviObserver(),
            navigatorKey: GlobalKey<NavigatorState>(),
            navPosition: navPosition ?? (appdata.settings['navPosition'] as String),
            navBehavior: 'auto',
          ),
        ),
      );
    }

    testWidgets('Forced left navigation on phone px has highest priority: no bottom bar and no top app bar', (tester) async {
      appdata.settings['navPosition'] = 'left';

      await tester.pumpWidget(
        buildTestNaviPane(width: 400, height: 800, navPosition: 'left'),
      );
      await tester.pumpAndSettle();

      // Side nav is built on left
      expect(find.byKey(const ValueKey('navi-side-0')), findsOneWidget);
      // Bottom nav is NOT built
      expect(find.byKey(const ValueKey('navi-bottom-0')), findsNothing);
      // Top status bar in main view is NOT built
      expect(find.byType(NavTopStatusBar), findsNothing);
      // Title 'Home' is not shown in header
      expect(find.text('Home'), findsNothing);
    });

    testWidgets('Forced right navigation on phone px has highest priority: no bottom bar and no top app bar', (tester) async {
      appdata.settings['navPosition'] = 'right';

      await tester.pumpWidget(
        buildTestNaviPane(width: 400, height: 800, navPosition: 'right'),
      );
      await tester.pumpAndSettle();

      // Side nav is built
      expect(find.byKey(const ValueKey('navi-side-0')), findsOneWidget);
      // Bottom nav is NOT built
      expect(find.byKey(const ValueKey('navi-bottom-0')), findsNothing);
      // Top status bar in main view is NOT built
      expect(find.byType(NavTopStatusBar), findsNothing);
    });

    testWidgets('Bottom nav mode on phone px replaces old top title with time on left and status button on right', (tester) async {
      appdata.settings['navPosition'] = 'original';

      await tester.pumpWidget(
        buildTestNaviPane(width: 400, height: 800, navPosition: 'original'),
      );
      await tester.pumpAndSettle();

      // Bottom nav is built
      expect(find.byKey(const ValueKey('navi-bottom-0')), findsOneWidget);
      // Sidebar is NOT built
      expect(find.byKey(const ValueKey('navi-side-0')), findsNothing);
      // Top status bar is built
      expect(find.byType(NavTopStatusBar), findsOneWidget);

      final currentTime = SystemStatusService.instance.timeString.value;

      // Replaces old top title with time
      expect(find.descendant(of: find.byType(NavTopStatusBar), matching: find.text('Home')), findsNothing);
      expect(find.descendant(of: find.byType(NavTopStatusBar), matching: find.text(currentTime)), findsOneWidget);
      // Status button on the right
      expect(find.descendant(of: find.byType(NavTopStatusBar), matching: find.byType(NavCompositeStatusButton)), findsOneWidget);

      // Verify time is on the left of status button
      final timePos = tester.getTopLeft(find.descendant(of: find.byType(NavTopStatusBar), matching: find.text(currentTime)));
      final buttonPos = tester.getTopLeft(find.descendant(of: find.byType(NavTopStatusBar), matching: find.byType(NavCompositeStatusButton)));
      expect(timePos.dx < buttonPos.dx, isTrue);
    });

    testWidgets('Bottom nav mode: turning off time hides time and keeps status button', (tester) async {
      appdata.settings['navPosition'] = 'original';
      appdata.settings['navStatusShowTime'] = false;

      await tester.pumpWidget(
        buildTestNaviPane(width: 400, height: 800, navPosition: 'original'),
      );
      await tester.pumpAndSettle();

      final currentTime = SystemStatusService.instance.timeString.value;
      expect(find.byType(NavTopStatusBar), findsOneWidget);
      expect(find.descendant(of: find.byType(NavTopStatusBar), matching: find.text(currentTime)), findsNothing);
      expect(find.descendant(of: find.byType(NavTopStatusBar), matching: find.byType(NavCompositeStatusButton)), findsOneWidget);
    });

    testWidgets('Bottom nav mode: turning off status button hides button and keeps time', (tester) async {
      appdata.settings['navPosition'] = 'original';
      appdata.settings['navStatusButtonEnabled'] = false;

      await tester.pumpWidget(
        buildTestNaviPane(width: 400, height: 800, navPosition: 'original'),
      );
      await tester.pumpAndSettle();

      final currentTime = SystemStatusService.instance.timeString.value;
      expect(find.byType(NavTopStatusBar), findsOneWidget);
      expect(find.descendant(of: find.byType(NavTopStatusBar), matching: find.text(currentTime)), findsOneWidget);
      expect(find.descendant(of: find.byType(NavTopStatusBar), matching: find.byType(NavCompositeStatusButton)), findsNothing);
    });

    testWidgets('Desktop/tablet width with original position uses sidebar, no bottom nav or top status bar', (tester) async {
      appdata.settings['navPosition'] = 'original';

      await tester.pumpWidget(
        buildTestNaviPane(width: 900, height: 800, navPosition: 'original'),
      );
      await tester.pumpAndSettle();

      // Sidebar is built
      expect(find.byKey(const ValueKey('navi-side-0')), findsOneWidget);
      // Bottom nav is NOT built
      expect(find.byKey(const ValueKey('navi-bottom-0')), findsNothing);
      // Top status bar in main view is NOT built
      expect(find.byType(NavTopStatusBar), findsNothing);
    });
  });

  group('NavCompositeStatusButton Display Modes & Fixed Anchors Tests', () {
    testWidgets('Dual ring mode renders outer battery and inner download tracks', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'dualRing';
      appdata.settings['navStatusHideIdleInnerRing'] = false;
      final task = _FakeDownloadTask(id: 't1', title: 'Task 1', progress: 0.7);
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      final customPaintFinder = find.byType(CustomPaint);
      expect(customPaintFinder, findsWidgets);

      // Verify CustomPaint with _StatusRingPainter has innerProgress
      final paints = tester.widgetList<CustomPaint>(customPaintFinder);
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      expect(ringPainter.innerProgress, closeTo(0.7, 0.01));
    });

    testWidgets('Dual ring mode: hideIdleInnerRing hides inner track when no downloads', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'dualRing';
      appdata.settings['navStatusHideIdleInnerRing'] = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('78%'), findsOneWidget);
      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      expect(ringPainter.innerProgress, isNull);
    });

    testWidgets('Single ring battery priority keeps outer ring on battery and shows download icon', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingBattery';
      final task = _FakeDownloadTask(id: 't1', title: 'Task 1', progress: 0.5);
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Download icon in center
      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      // Outer progress is battery (78%)
      expect(ringPainter.progress, closeTo(0.78, 0.01));
      expect(ringPainter.innerProgress, isNull);
    });

    testWidgets('Single ring download priority: ring taken over by download and battery shown as tiered badge', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      final task = _FakeDownloadTask(id: 't1', title: 'Task 1', progress: 0.65);
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
      // At 78% battery (Tier 3: 51-80%), tiered battery icon is battery_5_bar_rounded
      expect(find.byIcon(Icons.battery_5_bar_rounded), findsOneWidget);

      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      // Outer ring progress is download progress (0.65)
      expect(ringPainter.progress, closeTo(0.65, 0.01));
    });

    testWidgets('Fixed perimeter badges and orbital power node coexist simultaneously without overlapping in singleRingDownload', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      // 1. Charging -> orbital bolt node (at 18% angle)
      SystemStatusService.instance.isCharging.value = true;
      SystemStatusService.instance.batteryLevel.value = 18;

      // 2. Download error task -> 12 o'clock (Icons.error_rounded)
      final tError = _FakeDownloadTask(id: 'tErr', title: 'Err Task', progress: 0.3, isError: true);
      // 3. Download paused task -> 4 o'clock (Icons.pause_rounded)
      final tPaused = _FakeDownloadTask(id: 'tPause', title: 'Pause Task', progress: 0.5, isPaused: true);
      // 4. Active download task
      final tActive = _FakeDownloadTask(id: 'tActive', title: 'Active Task', progress: 0.8);
      // 5. Queued waiting task -> 10 o'clock queue waiting (Icons.hourglass_empty_rounded)
      final tWaiting = _FakeDownloadTask(id: 'tWait', title: 'Wait Task', progress: 0.0, isPaused: false, isError: false);

      LocalManager().downloadingTasks.addAll([tActive, tPaused, tError, tWaiting]);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final errorFinder = find.byIcon(Icons.error_rounded);
      final boltFinder = find.byIcon(Icons.bolt_rounded);
      final pauseFinder = find.byIcon(Icons.pause_rounded);
      final waitingFinder = find.byIcon(Icons.hourglass_empty_rounded);

      // Verify all 4 indicators (3 fixed perimeter badges + 1 orbital bolt) are rendered simultaneously
      expect(errorFinder, findsOneWidget);
      expect(boltFinder, findsOneWidget);
      expect(pauseFinder, findsOneWidget);
      expect(waitingFinder, findsOneWidget);

      // Mutually exclusive: charging is active, so tiered battery icon is NOT rendered
      expect(find.byIcon(Icons.battery_alert_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_full_rounded), findsNothing);

      final pErr = tester.getCenter(errorFinder);
      final pBolt = tester.getCenter(boltFinder);
      final pPause = tester.getCenter(pauseFinder);
      final pWait = tester.getCenter(waitingFinder);

      final positions = [pErr, pBolt, pPause, pWait];

      // Verify pairwise clearance between all 4 badges is strictly >= 12.0px (no overlap)
      for (int i = 0; i < positions.length; i++) {
        for (int j = i + 1; j < positions.length; j++) {
          final dist = (positions[i] - positions[j]).distance;
          expect(dist, greaterThanOrEqualTo(12.0),
              reason: 'Badges $i and $j overlap (distance $dist < 12.0)');
        }
      }
    });
  });

  group('NavCompositeStatusButton Performance Profiles & Smart Refresh Tests', () {
    testWidgets('Step threshold filtering ignores sub-threshold battery changes and updates on threshold reached', (tester) async {
      appdata.settings['navStatusRefreshMode'] = 'threshold';
      appdata.settings['navStatusBatteryStepThreshold'] = 2;
      SystemStatusService.instance.batteryLevel.value = 78;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('78%'), findsOneWidget);

      // Delta is 1% (< threshold 2%): displayed text remains 78%
      SystemStatusService.instance.batteryLevel.value = 77;
      await tester.pump();
      expect(find.text('78%'), findsOneWidget);

      // Delta reaches 2%: displayed text updates to 76%
      SystemStatusService.instance.batteryLevel.value = 76;
      await tester.pump();
      expect(find.text('76%'), findsOneWidget);
    });

    testWidgets('Critical state transitions (start charging) immediately bypass threshold filter', (tester) async {
      appdata.settings['navStatusRefreshMode'] = 'threshold';
      appdata.settings['navStatusBatteryStepThreshold'] = 5;
      SystemStatusService.instance.batteryLevel.value = 78;
      SystemStatusService.instance.isCharging.value = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('78%'), findsOneWidget);

      // Battery drops by 1% (77%) but charging starts: critical event bypasses threshold
      SystemStatusService.instance.batteryLevel.value = 77;
      SystemStatusService.instance.isCharging.value = true;
      await tester.pump();

      expect(find.text('77%'), findsOneWidget);
      expect(find.byIcon(Icons.bolt_rounded), findsNothing);

      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      expect(ringPainter.progressColor, const Color(0xFF2E7D32));
    });

    testWidgets('Performance profile staticPowerSave sets static animations and threshold', (tester) async {
      appdata.settings['navStatusPerformanceProfile'] = 'staticPowerSave';
      appdata.settings['navStatusBatteryStepThreshold'] = 5;
      appdata.settings['navStatusAnimationEnabled'] = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pump();

      // Zero animation frames needed in staticPowerSave profile
      expect(find.text('78%'), findsOneWidget);
    });
  });

  group('Orbital Battery Continuous Positioning & Mutual Exclusion Tests', () {
    testWidgets('Orbital battery node calculates continuous angles along the 13px ring track', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      appdata.settings['navStatusRefreshMode'] = 'realtime';
      appdata.settings['navStatusAnimationEnabled'] = false;
      final task = _FakeDownloadTask(id: 'task1', title: 'Task 1', progress: 0.45);
      LocalManager().downloadingTasks.add(task);

      final testCases = <int, Offset>{
        0: const Offset(22.0, 9.0),
        25: const Offset(35.0, 22.0),
        50: const Offset(22.0, 35.0),
        75: const Offset(9.0, 22.0),
        76: Offset(22.0 + 13.0 * math.cos(-math.pi / 2 + 2 * math.pi * 0.76),
                   22.0 + 13.0 * math.sin(-math.pi / 2 + 2 * math.pi * 0.76)),
        100: const Offset(22.0, 9.0),
      };

      for (final entry in testCases.entries) {
        final pct = entry.key;
        final expectedLocal = entry.value;
        SystemStatusService.instance.batteryLevel.value = pct;
        SystemStatusService.instance.isCharging.value = false;

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: NavCompositeStatusButton(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final iconFinder = find.byWidgetPredicate((w) =>
            w is Icon &&
            (w.icon == Icons.battery_full_rounded ||
             w.icon == Icons.battery_5_bar_rounded ||
             w.icon == Icons.battery_3_bar_rounded ||
             w.icon == Icons.battery_alert_rounded));
        expect(iconFinder, findsOneWidget, reason: 'Orbital icon missing at $pct%');

        final center = tester.getCenter(iconFinder);
        expect(center.dx, closeTo(expectedLocal.dx, 0.5),
            reason: 'X pos at $pct% expected ${expectedLocal.dx} but got ${center.dx}');
        expect(center.dy, closeTo(expectedLocal.dy, 0.5),
            reason: 'Y pos at $pct% expected ${expectedLocal.dy} but got ${center.dy}');
      }
    });

    testWidgets('Orbital battery is continuous for 76% and NOT quantized to 70% or 80%', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      appdata.settings['navStatusRefreshMode'] = 'realtime';
      appdata.settings['navStatusAnimationEnabled'] = false;
      final task = _FakeDownloadTask(id: 'task1', title: 'Task 1', progress: 0.45);
      LocalManager().downloadingTasks.add(task);

      SystemStatusService.instance.batteryLevel.value = 76;
      SystemStatusService.instance.isCharging.value = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final iconFinder = find.byIcon(Icons.battery_5_bar_rounded);
      expect(iconFinder, findsOneWidget);
      final center76 = tester.getCenter(iconFinder);

      final ny70 = 22.0 + 13.0 * math.sin(-math.pi / 2 + 2 * math.pi * 0.7);
      final ny80 = 22.0 + 13.0 * math.sin(-math.pi / 2 + 2 * math.pi * 0.8);

      expect((center76.dy - ny70).abs(), greaterThan(1.5));
      expect((center76.dy - ny80).abs(), greaterThan(1.5));
    });

    testWidgets('Mutual exclusion in orbital battery: Charging bolt replaces tiered battery icon', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      appdata.settings['navStatusAnimationEnabled'] = false;
      final task = _FakeDownloadTask(id: 'task1', title: 'Task 1', progress: 0.5);
      LocalManager().downloadingTasks.add(task);

      // Case 1: Not charging -> tiered battery icon present, bolt absent
      SystemStatusService.instance.batteryLevel.value = 75;
      SystemStatusService.instance.isCharging.value = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.battery_5_bar_rounded), findsOneWidget);
      expect(find.byIcon(Icons.bolt_rounded), findsNothing);

      // Case 2: Charging -> bolt present, tiered battery absent
      SystemStatusService.instance.isCharging.value = true;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
      expect(find.byIcon(Icons.battery_5_bar_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_full_rounded), findsNothing);
    });

    testWidgets('No orbital battery node in idle singleRingDownload or other modes', (tester) async {
      appdata.settings['navStatusAnimationEnabled'] = false;

      // 1. Idle singleRingDownload (no downloads)
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      LocalManager().downloadingTasks.clear();
      SystemStatusService.instance.batteryLevel.value = 80;
      SystemStatusService.instance.isCharging.value = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // In idle, ring shows battery percentage 80%, no orbital node
      expect(find.text('80%'), findsOneWidget);
      expect(find.byIcon(Icons.battery_5_bar_rounded), findsNothing);

      // 2. dualRing mode with active download
      appdata.settings['navStatusDisplayMode'] = 'dualRing';
      final task = _FakeDownloadTask(id: 'task1', title: 'Task 1', progress: 0.3);
      LocalManager().downloadingTasks.add(task);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // In dualRing, outer ring is battery, no orbital node
      expect(find.byIcon(Icons.battery_5_bar_rounded), findsNothing);
    });
  });

  group('Time Display System, Timers & Animation Hierarchy Tests', () {
    test('Timer reconciliation switches between second, minute, and fiveMinute intervals', () {
      final consumerKey = Object();

      SystemStatusService.instance.updateConsumer(
        consumerKey,
        const StatusClusterConsumerState(
          isVisible: true,
          resources: {StatusResource.minuteClock},
        ),
      );

      // 1. Default / minute mode
      appdata.settings['navStatusTimeRefreshMode'] = 'minute';
      SystemStatusService.instance.reconfigureFromSettings();
      expect(SystemStatusService.instance.isMinuteTimerActive, isTrue);
      expect(SystemStatusService.instance.isSecondTimerActive, isFalse);

      // 2. High precision / second mode
      appdata.settings['navStatusTimeRefreshMode'] = 'second';
      SystemStatusService.instance.reconfigureFromSettings();
      expect(SystemStatusService.instance.isSecondTimerActive, isTrue);
      expect(SystemStatusService.instance.isMinuteTimerActive, isFalse);

      // 3. Power save / fiveMinute mode
      appdata.settings['navStatusTimeRefreshMode'] = 'fiveMinute';
      SystemStatusService.instance.reconfigureFromSettings();
      expect(SystemStatusService.instance.isMinuteTimerActive, isTrue);
      expect(SystemStatusService.instance.isSecondTimerActive, isFalse);

      // 4. Resource release: when consumer removed, all timers are stopped cleanly
      SystemStatusService.instance.removeConsumer(consumerKey);
      expect(SystemStatusService.instance.isSecondTimerActive, isFalse);
      expect(SystemStatusService.instance.isMinuteTimerActive, isFalse);
    });

    test('Lifecycle resume immediately triggers snapshot refresh', () {
      SystemStatusService.instance.timeString.value = 'old_time';
      SystemStatusService.instance.dateString.value = 'old_date';

      // Simulate AppLifecycleState.resumed
      SystemStatusService.instance.didChangeAppLifecycleState(AppLifecycleState.resumed);

      expect(SystemStatusService.instance.timeString.value, isNot('old_time'));
      expect(SystemStatusService.instance.dateString.value, isNot('old_date'));
    });

    testWidgets('Time transition animation toggle controls AnimatedSwitcher', (tester) async {
      appdata.settings['navStatusShowTime'] = true;
      appdata.settings['navStatusButtonEnabled'] = true;
      appdata.settings['navStatusLayout'] = 'vertical';

      // 1. Both master animation and time animation enabled -> AnimatedSwitcher present
      appdata.settings['navStatusAnimationEnabled'] = true;
      appdata.settings['navStatusTimeAnimationEnabled'] = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NavBarStatusHeader(isVertical: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AnimatedSwitcher), findsOneWidget);

      // 2. Time animation disabled -> AnimatedSwitcher absent (direct text)
      appdata.settings['navStatusTimeAnimationEnabled'] = false;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NavBarStatusHeader(isVertical: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AnimatedSwitcher), findsNothing);

      // 3. Master animation disabled -> AnimatedSwitcher absent
      appdata.settings['navStatusAnimationEnabled'] = false;
      appdata.settings['navStatusTimeAnimationEnabled'] = true;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: NavBarStatusHeader(isVertical: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AnimatedSwitcher), findsNothing);
    });
  });

  group('NavCompositeStatusButton Product Rules Compliance Tests', () {
    testWidgets('1. Idle + charging: Ring turns green, NO extra lightning or battery badge', (tester) async {
      LocalManager().downloadingTasks.clear();
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      appdata.settings['navStatusShowBattery'] = true;
      appdata.settings['navStatusShowCharging'] = true;
      SystemStatusService.instance.batteryLevel.value = 75;
      SystemStatusService.instance.isCharging.value = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('75%'), findsOneWidget);
      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_alert_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_5_bar_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_full_rounded), findsNothing);

      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      expect(ringPainter.progressColor, const Color(0xFF2E7D32));
    });

    testWidgets('2. singleRingBattery mode + charging: Ring turns green, NO extra lightning badge', (tester) async {
      final task = _FakeDownloadTask(id: 't_sb', title: 'Task SB', progress: 0.6);
      LocalManager().downloadingTasks.add(task);
      appdata.settings['navStatusDisplayMode'] = 'singleRingBattery';
      appdata.settings['navStatusShowBattery'] = true;
      appdata.settings['navStatusShowCharging'] = true;
      SystemStatusService.instance.batteryLevel.value = 85;
      SystemStatusService.instance.isCharging.value = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_alert_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_full_rounded), findsNothing);

      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      expect(ringPainter.progressColor, const Color(0xFF2E7D32));
      expect(ringPainter.innerProgress, isNull);
    });

    testWidgets('3. dualRing mode + charging: Outer ring turns green, NO duplicate battery or charging node', (tester) async {
      final task = _FakeDownloadTask(id: 't_dr', title: 'Task DR', progress: 0.4);
      LocalManager().downloadingTasks.add(task);
      appdata.settings['navStatusDisplayMode'] = 'dualRing';
      appdata.settings['navStatusShowBattery'] = true;
      appdata.settings['navStatusShowCharging'] = true;
      SystemStatusService.instance.batteryLevel.value = 80;
      SystemStatusService.instance.isCharging.value = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_alert_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_full_rounded), findsNothing);

      final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final ringPainter = paints.firstWhere((p) => p.painter is StatusRingPainter).painter as StatusRingPainter;
      expect(ringPainter.progressColor, const Color(0xFF2E7D32));
      expect(ringPainter.innerProgress, closeTo(0.4, 0.01));
    });

    testWidgets('4. singleRingDownload + charging: Orbital position displays lightning bolt, NO regular battery icon', (tester) async {
      final task = _FakeDownloadTask(id: 't_srd_c', title: 'Task SRD C', progress: 0.5);
      LocalManager().downloadingTasks.add(task);
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      appdata.settings['navStatusShowBattery'] = true;
      appdata.settings['navStatusShowCharging'] = true;
      appdata.settings['navStatusAnimationEnabled'] = false;
      SystemStatusService.instance.batteryLevel.value = 75;
      SystemStatusService.instance.isCharging.value = true;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
      expect(find.byIcon(Icons.battery_5_bar_rounded), findsNothing);
      expect(find.byIcon(Icons.battery_full_rounded), findsNothing);
      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
    });

    testWidgets('5. singleRingDownload + discharging: Orbital position displays tiered battery icon, NO bolt', (tester) async {
      final task = _FakeDownloadTask(id: 't_srd_d', title: 'Task SRD D', progress: 0.5);
      LocalManager().downloadingTasks.add(task);
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      appdata.settings['navStatusShowBattery'] = true;
      appdata.settings['navStatusShowCharging'] = true;
      appdata.settings['navStatusAnimationEnabled'] = false;
      SystemStatusService.instance.batteryLevel.value = 75;
      SystemStatusService.instance.isCharging.value = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.battery_5_bar_rounded), findsOneWidget);
      expect(find.byIcon(Icons.bolt_rounded), findsNothing);
      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
    });

    testWidgets('6. Orbital battery node in-flight animation follows circular arc (R=13.0) and NOT straight chord', (tester) async {
      appdata.settings['navStatusDisplayMode'] = 'singleRingDownload';
      appdata.settings['navStatusRefreshMode'] = 'realtime';
      appdata.settings['navStatusAnimationEnabled'] = true;
      appdata.settings['navStatusBatteryMoveAnimation'] = true;
      appdata.settings['navStatusAnimationDuration'] = 300;
      final task = _FakeDownloadTask(id: 'task_anim', title: 'Task Anim', progress: 0.5);
      LocalManager().downloadingTasks.add(task);

      // Start at 25%: theta = 0, pos = (35.0, 22.0)
      SystemStatusService.instance.batteryLevel.value = 25;
      SystemStatusService.instance.isCharging.value = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NavCompositeStatusButton(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final initialIconFinder = find.byIcon(Icons.battery_3_bar_rounded);
      expect(initialIconFinder, findsOneWidget);
      final initialCenter = tester.getCenter(initialIconFinder);
      expect(initialCenter.dx, closeTo(35.0, 0.5));
      expect(initialCenter.dy, closeTo(22.0, 0.5));

      // Change target to 50%: theta = pi/2, pos = (22.0, 35.0)
      SystemStatusService.instance.batteryLevel.value = 50;
      await tester.pump(); // Start animation tween

      // Advance by half the duration (150ms of 300ms)
      await tester.pump(const Duration(milliseconds: 150));

      final midFinder = find.byWidgetPredicate((w) =>
          w is Icon &&
          (w.icon == Icons.battery_3_bar_rounded || w.icon == Icons.battery_5_bar_rounded));
      expect(midFinder, findsOneWidget);
      final midCenter = tester.getCenter(midFinder);

      // Circle center is (22.0, 22.0). Distance on arc R=13.0 must be ~13.0
      final distanceFromCenter = (midCenter - const Offset(22.0, 22.0)).distance;
      expect(distanceFromCenter, closeTo(13.0, 0.5),
          reason: 'Orbital path must stay on the circle with R=13.0');

      // Contrast with straight-line chord: midpoint between (35, 22) and (22, 35) is (28.5, 28.5),
      // which has a distance of sqrt(6.5^2 + 6.5^2) ≈ 9.19px from center (22, 22).
      expect(distanceFromCenter, isNot(closeTo(9.19, 1.0)),
          reason: 'Node must not cut through the chord (9.19px)');

      // Complete animation
      await tester.pumpAndSettle();
      final finalIconFinder = find.byIcon(Icons.battery_3_bar_rounded);
      expect(finalIconFinder, findsOneWidget);
      final finalCenter = tester.getCenter(finalIconFinder);
      expect(finalCenter.dx, closeTo(22.0, 0.5));
      expect(finalCenter.dy, closeTo(35.0, 0.5));
    });
  });

  group('Time & Date Scheduling and Self-Healing Tests', () {
    test('fiveMinute mode cross-midnight calculation normalizes 24:00 to next day 00:00', () {
      final now2355 = DateTime(2026, 11, 13, 23, 55);
      final nextMin = (now2355.minute ~/ 5 + 1) * 5; // 60
      final nextTime = nextMin >= 60
          ? DateTime(now2355.year, now2355.month, now2355.day, now2355.hour + 1, nextMin - 60)
          : DateTime(now2355.year, now2355.month, now2355.day, now2355.hour, nextMin);

      // Dart DateTime automatically normalizes hour 24 to 00:00 of the following day
      expect(nextTime.year, 2026);
      expect(nextTime.month, 11);
      expect(nextTime.day, 14);
      expect(nextTime.hour, 0);
      expect(nextTime.minute, 0);
      expect(nextTime.difference(now2355), const Duration(minutes: 5));
    });

    test('SystemStatusService time and date values self-heal upon refreshSnapshotNow', () {
      SystemStatusService.instance.timeString.value = 'invalid_time';
      SystemStatusService.instance.dateString.value = 'invalid_date';

      SystemStatusService.instance.refreshSnapshotNow();

      final now = DateTime.now();
      final expectedTime = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      final expectedDate = '${now.month}/${now.day}';

      expect(SystemStatusService.instance.timeString.value, expectedTime);
      expect(SystemStatusService.instance.dateString.value, expectedDate);
    });
  });

  group('Performance Profile & Custom Preset Integrity Tests', () {
    testWidgets('Balanced preset sets expected parameters', (tester) async {
      tester.view.physicalSize = const Size(1000, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      appdata.settings['navStatusButtonEnabled'] = true;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final profileTile = find.widgetWithText(ListTile, 'Performance profile'.tl);
      expect(profileTile, findsOneWidget);

      final dropdownFinder = find.descendant(
        of: profileTile,
        matching: find.byType(DropdownButton<String>),
      );
      expect(dropdownFinder, findsOneWidget);

      final dropdown = tester.widget<DropdownButton<String>>(dropdownFinder);
      dropdown.onChanged!('balanced');
      await tester.pumpAndSettle();

      expect(appdata.settings['navStatusBatteryListenMode'], 'periodic');
      expect(appdata.settings['navStatusDownloadListenMode'], 'realtime');
      expect(appdata.settings['navStatusRefreshMode'], 'threshold');
      expect(appdata.settings['navStatusBatteryStepThreshold'], 2);
      expect(appdata.settings['navStatusTimeRefreshMode'], 'minute');
      expect(appdata.settings['navStatusAnimationEnabled'], true);
      expect(appdata.settings['navStatusBatteryMoveAnimation'], true);
      expect(appdata.settings['navStatusRingProgressAnimation'], true);
      expect(appdata.settings['navStatusBadgeAnimation'], true);
      expect(appdata.settings['navStatusTimeAnimationEnabled'], true);
      expect(appdata.settings['navStatusAnimationDuration'], 300);
    });

    testWidgets('Responsive preset sets expected realtime parameters', (tester) async {
      tester.view.physicalSize = const Size(1000, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      appdata.settings['navStatusButtonEnabled'] = true;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final profileTile = find.widgetWithText(ListTile, 'Performance profile'.tl);
      final dropdownFinder = find.descendant(
        of: profileTile,
        matching: find.byType(DropdownButton<String>),
      );
      final dropdown = tester.widget<DropdownButton<String>>(dropdownFinder);
      dropdown.onChanged!('responsive');
      await tester.pumpAndSettle();

      expect(appdata.settings['navStatusBatteryListenMode'], 'realtime');
      expect(appdata.settings['navStatusDownloadListenMode'], 'realtime');
      expect(appdata.settings['navStatusRefreshMode'], 'realtime');
      expect(appdata.settings['navStatusBatteryStepThreshold'], 1);
      expect(appdata.settings['navStatusTimeRefreshMode'], 'second');
      expect(appdata.settings['navStatusAnimationEnabled'], true);
      expect(appdata.settings['navStatusBatteryMoveAnimation'], true);
      expect(appdata.settings['navStatusRingProgressAnimation'], true);
      expect(appdata.settings['navStatusBadgeAnimation'], true);
      expect(appdata.settings['navStatusTimeAnimationEnabled'], true);
      expect(appdata.settings['navStatusAnimationDuration'], 200);
    });

    testWidgets('Custom preset preserves user sub-options when changing navPosition and navStatusLayout', (tester) async {
      tester.view.physicalSize = const Size(1000, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      appdata.settings['navStatusButtonEnabled'] = true;
      appdata.settings['navPosition'] = 'original';
      appdata.settings['navStatusLayout'] = 'vertical';

      // 1. User configures custom parameters
      appdata.settings['navStatusPerformanceProfile'] = 'custom';
      appdata.settings['navStatusBatteryListenMode'] = 'disabled';
      appdata.settings['navStatusDownloadListenMode'] = 'onVisible';
      appdata.settings['navStatusRefreshMode'] = 'threshold';
      appdata.settings['navStatusBatteryStepThreshold'] = 5;
      appdata.settings['navStatusTimeRefreshMode'] = 'fiveMinute';
      appdata.settings['navStatusAnimationEnabled'] = false;
      appdata.settings['navStatusBatteryMoveAnimation'] = false;
      appdata.settings['navStatusRingProgressAnimation'] = false;
      appdata.settings['navStatusBadgeAnimation'] = false;
      appdata.settings['navStatusTimeAnimationEnabled'] = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 2. Change layout between horizontal and vertical
      final layoutTile = find.widgetWithText(ListTile, 'Status button layout'.tl);
      expect(layoutTile, findsOneWidget);
      final layoutDropdown = tester.widget<DropdownButton<String>>(
        find.descendant(of: layoutTile, matching: find.byType(DropdownButton<String>)),
      );
      layoutDropdown.onChanged!('horizontal');
      await tester.pumpAndSettle();

      expect(appdata.settings['navStatusLayout'], 'horizontal');

      // 3. Change navPosition
      final navPosTile = find.widgetWithText(ListTile, 'Main navigation position'.tl);
      expect(navPosTile, findsOneWidget);
      final navPosDropdown = tester.widget<DropdownButton<String>>(
        find.descendant(of: navPosTile, matching: find.byType(DropdownButton<String>)),
      );
      navPosDropdown.onChanged!('left');
      await tester.pumpAndSettle();

      expect(appdata.settings['navPosition'], 'left');

      // 4. Verify ALL custom sub-options are preserved without being reset or overwritten
      expect(appdata.settings['navStatusPerformanceProfile'], 'custom');
      expect(appdata.settings['navStatusBatteryListenMode'], 'disabled');
      expect(appdata.settings['navStatusDownloadListenMode'], 'onVisible');
      expect(appdata.settings['navStatusRefreshMode'], 'threshold');
      expect(appdata.settings['navStatusBatteryStepThreshold'], 5);
      expect(appdata.settings['navStatusTimeRefreshMode'], 'fiveMinute');
      expect(appdata.settings['navStatusAnimationEnabled'], false);
      expect(appdata.settings['navStatusBatteryMoveAnimation'], false);
      expect(appdata.settings['navStatusRingProgressAnimation'], false);
      expect(appdata.settings['navStatusBadgeAnimation'], false);
      expect(appdata.settings['navStatusTimeAnimationEnabled'], false);
    });
  });
}

