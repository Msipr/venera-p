import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/pages/comic_details_page/comic_comments_hub.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('reader_comments_panel_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;
    manager = ReadingTimelineManager.custom(
      dbPath: p.join(tempDir.path, 'reading_timeline.db'),
      mediaRootPath: p.join(tempDir.path, 'media'),
    );
    await manager.init();
  });

  tearDown(() async {
    manager.disposeManager();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  ComicDetails details() => ComicDetails.fromJson({
    'title': 'Panel Comic',
    'subtitle': '',
    'cover': '',
    'tags': <String, dynamic>{},
    'chapters': {'c1': 'Chapter 1'},
    'sourceKey': 'src',
    'comicId': 'c1',
  });

  for (final width in [1100.0, 360.0]) {
    testWidgets('comments side panel width $width, close keeps reader', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var page = 7;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return Stack(
                  children: [
                    Center(child: Text('Reader page $page')),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: IconButton(
                        key: const ValueKey('open_comments'),
                        icon: const Icon(Icons.rate_review_outlined),
                        onPressed: () => showSideBar(
                          context,
                          ComicUnifiedCommentsPage(
                            data: details(),
                            source: null,
                            initialTab: 'mine',
                            manager: manager,
                          ),
                          width: 400,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open_comments')));
      await tester.pumpAndSettle();
      expect(find.byType(ComicUnifiedCommentsPage), findsOneWidget);
      final panelWidth = tester
          .getSize(find.byType(ComicUnifiedCommentsPage))
          .width;
      expect(panelWidth, lessThanOrEqualTo(400));
      if (width > 400) expect(panelWidth, lessThan(width));
      expect(
        find.byKey(const ValueKey('unified_comments_segmented')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey('unified_comments_back_button')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ComicUnifiedCommentsPage), findsNothing);
      expect(find.text('Reader page 7'), findsOneWidget);
      expect(page, 7);
      expect(tester.takeException(), isNull);
    });
  }

  test('reader scaffold reuses unified comments in 400dp sidebar', () {
    final scaffold = File('lib/pages/reader/scaffold.dart').readAsStringSync();
    expect(scaffold, contains('ComicUnifiedCommentsPage('));
    expect(
      scaffold,
      contains("source?.commentsLoader != null ? 'source' : 'mine'"),
    );
    expect(scaffold, isNot(contains('builder: (_) => ComicTimelinePage(')));
  });
}
