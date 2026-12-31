import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/pages/reading_timeline/comic_timeline_page.dart';
import 'package:venera/pages/settings/storage/storage_category_page.dart';

StorageScanSnapshot _buildReadingTimelineStorageSnapshot() {
  final rtDbGroup = SQLiteDatabaseGroup(
    name: 'reading_timeline.db',
    mainDbPath: '/tmp/venera/reading_timeline.db',
    mainDbExists: true,
    mainDbBytes: 65536,
    companionFiles: const {'reading_timeline.db-wal': 8192},
    totalBytes: 73728,
    fileCount: 2,
    tableRowCounts: const {
      'reading_entries': 12,
      'reading_attachments': 5,
      'reading_replies': 8,
    },
  );

  final historyGroup = SQLiteDatabaseGroup(
    name: 'history.db',
    mainDbPath: '/tmp/venera/history.db',
    mainDbExists: true,
    mainDbBytes: 4096,
    companionFiles: const {},
    totalBytes: 4096,
    fileCount: 1,
  );

  return StorageScanSnapshot(
    status: StorageScanStatus.complete,
    timestamp: DateTime(2026, 3, 1),
    durationMs: 15,
    scanRoots: const [
      ScanRoot(path: '/tmp/venera', description: 'Data', isPrimary: true),
    ],
    unclassifiedFiles: const [],
    unclassifiedRollup: const [],
    errorCount: 0,
    scanErrors: const [],
    classifiedItems: {
      'history.db': PhysicalItemRecord(
        id: 'history.db',
        displayName: '阅读历史库 (history.db)',
        group: 'C',
        totalBytes: 4096,
        fileCount: 1,
        matchedRootPaths: const ['/tmp/venera/history.db'],
        dbGroup: historyGroup,
      ),
      'reading_timeline.db': PhysicalItemRecord(
        id: 'reading_timeline.db',
        displayName: '阅读时间线数据库 (reading_timeline.db)',
        group: 'C',
        totalBytes: 73728,
        fileCount: 2,
        matchedRootPaths: const ['/tmp/venera/reading_timeline.db'],
        dbGroup: rtDbGroup,
        dbRecordCount: 25,
      ),
      'reading_timeline_media': const PhysicalItemRecord(
        id: 'reading_timeline_media',
        displayName: '阅读时间线附件媒体 (reading_timeline_media)',
        group: 'A',
        totalBytes: 262144,
        fileCount: 5,
        matchedRootPaths: ['/tmp/venera/reading_timeline_media'],
        note: '个人阅读笔记与吐槽原图附件目录（受保护）',
      ),
    },
    totalSuccessfulBytes: 339968,
    totalSuccessfulFiles: 8,
    containerTotalBytes: 339968,
  );
}

void main() {
  group('Read-Only Storage UI & Local Isolation', () {
    testWidgets(
      'StorageCategoryPage 数据库分类以纯只读卡片展示 reading_timeline.db（无点击导出或删除入口）',
      (tester) async {
        final snapshot = _buildReadingTimelineStorageSnapshot();

        await tester.pumpWidget(
          MaterialApp(
            home: StorageCategoryPage(
              categoryType: StorageCategoryType.databases,
              snapshot: snapshot,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rtDbCard = find.byKey(
          const ValueKey('readonly_reading_timeline_db_card'),
        );
        expect(rtDbCard, findsOneWidget);
        expect(find.text('阅读时间线数据库 (reading_timeline.db)'), findsOneWidget);
        expect(find.text('记录总数: 25 行'), findsOneWidget);
        expect(
          find.textContaining('reading_entries: 12'),
          findsOneWidget,
        );
        expect(find.text('受保护核心数据 · 仅只读统计'), findsOneWidget);

        // Must be strictly non-tappable and must not open StorageContentDetailPage / export
        final tile = tester.widget<ListTile>(
          find.descendant(of: rtDbCard, matching: find.byType(ListTile)),
        );
        expect(tile.onTap, isNull);
        expect(find.byIcon(Icons.delete), findsNothing);
        expect(find.byIcon(Icons.delete_outline), findsNothing);
      },
    );

    testWidgets(
      'StorageCategoryPage 媒体分类以纯只读卡片展示 reading_timeline_media（无目录浏览或删除入口）',
      (tester) async {
        final snapshot = _buildReadingTimelineStorageSnapshot();

        await tester.pumpWidget(
          MaterialApp(
            home: StorageCategoryPage(
              categoryType: StorageCategoryType.mediaAssets,
              snapshot: snapshot,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rtMediaCard = find.byKey(
          const ValueKey('readonly_reading_timeline_media_card'),
        );
        expect(rtMediaCard, findsOneWidget);
        expect(
          find.text('阅读时间线附件原图 (reading_timeline_media)'),
          findsOneWidget,
        );
        expect(find.textContaining('256.00 KB | 5 个文件'), findsOneWidget);

        final tile = tester.widget<ListTile>(
          find.descendant(of: rtMediaCard, matching: find.byType(ListTile)),
        );
        expect(tile.onTap, isNull);
        expect(find.byIcon(Icons.delete), findsNothing);
        expect(find.byIcon(Icons.delete_outline), findsNothing);
      },
    );

    testWidgets(
      'ComicTimelinePage 严格隔离 local 漫画与在线漫画详情入口',
      (tester) async {
        var detailCallbackCalled = false;

        await tester.pumpWidget(
          MaterialApp(
            home: ComicTimelinePage(
              sourceKey: 'local',
              comicId: 'local-1',
              comicTitleSnapshot: '本地导入漫画',
              onOpenComicDetail: (_, _, _, _) => detailCallbackCalled = true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('open_comic_detail_button')),
          findsNothing,
        );
        expect(detailCallbackCalled, isFalse);

        await tester.pumpWidget(
          MaterialApp(
            home: ComicTimelinePage(
              sourceKey: 'ehentai',
              comicId: 'eh-99',
              comicTitleSnapshot: '在线漫画',
              onOpenComicDetail: (_, _, _, _) => detailCallbackCalled = true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('open_comic_detail_button')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('open_comic_detail_button')));
        await tester.pump();
        expect(detailCallbackCalled, isTrue);
      },
    );
  });
}
