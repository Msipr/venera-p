import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/comic_details_page/comic_comments_hub.dart';
import 'package:venera/pages/reading_timeline/comic_timeline_page.dart';
import 'package:venera/pages/reading_timeline/entry_detail_page.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/reading_timeline_view.dart';
import 'package:venera/pages/reading_timeline/records_hub_page.dart';
import 'package:venera/pages/reading_timeline/widgets/entry_card.dart';

void main() {
  late Directory tempRoot;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('rt_tags_test_');
    appdata.settings['recordsHubTab'] = 'timeline';
    manager = ReadingTimelineManager.custom(
      dbPath: p.join(tempRoot.path, 'reading_timeline.db'),
      mediaRootPath: p.join(tempRoot.path, 'reading_timeline_media'),
    );
    await manager.init();
  });

  tearDown(() {
    manager.disposeManager();
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  group('Phase 3B Custom Tags Data Layer', () {
    test('normalizes, reuses case-insensitively, validates length/empty/limit, and preserves sort_order', () async {
      await expectLater(
        () => manager.createOrReuseTag('   '),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.emptyTagName,
          ),
        ),
      );
      await expectLater(
        () => manager.createOrReuseTag('a' * 25),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.tagNameTooLong,
          ),
        ),
      );

      final first = await manager.createOrReuseTag('  Sci-Fi  ');
      expect(first.created, isTrue);
      expect(first.tag.displayName, 'Sci-Fi');
      expect(first.tag.normalizedName, 'sci-fi');

      final reused = await manager.createOrReuseTag('sci-fi');
      expect(reused.created, isFalse);
      expect(reused.tag.tagId, first.tag.tagId);

      final second = await manager.createOrReuseTag('Action');
      await expectLater(
        () => manager.renameTag(tagId: second.tag.tagId, displayName: 'SCI-FI'),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.duplicateTagName,
          ),
        ),
      );

      final entry = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Ordered tags',
          tagDrafts: [
            ExistingTagDraft(second.tag.tagId),
            const NewTagDraft('  Mystery  '),
            ExistingTagDraft(first.tag.tagId),
            const NewTagDraft('SCI-FI'), // duplicate resolves & deduplicates
          ],
        ),
      );
      expect(entry.tags.map((t) => t.displayName).toList(), [
        'Action',
        'Mystery',
        'Sci-Fi',
      ]);

      final reloaded = manager.getEntry(entry.entryId)!;
      expect(reloaded.tags.map((t) => t.displayName).toList(), [
        'Action',
        'Mystery',
        'Sci-Fi',
      ]);

      // Exceeding 10 tags per entry is rejected.
      await expectLater(
        () => manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Too many tags',
            tagDrafts: List.generate(11, (i) => NewTagDraft('Tag$i')),
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.tooManyTags,
          ),
        ),
      );
    });

    test('deleting tag preserves entries/rating/progress; deleting entry preserves tags; single-tag query filters cleanly', () async {
      final t1 = (await manager.createOrReuseTag('Favorite')).tag;
      final t2 = (await manager.createOrReuseTag('Re-read')).tag;

      final e1 = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Entry one',
          rating: 5,
          comicContext: const ComicChapterContext(
            sourceKey: 'picacg',
            comicId: 'c1',
            comicTitleSnapshot: 'Comic 1',
            chapterIndex: 3,
            page: 12,
          ),
          tagDrafts: [ExistingTagDraft(t1.tagId), ExistingTagDraft(t2.tagId)],
        ),
      );
      final e2 = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Entry two',
          tagDrafts: [ExistingTagDraft(t2.tagId)],
        ),
      );

      final filteredT1 = manager.listEntries(ReadingEntryQuery(tagId: t1.tagId));
      expect(filteredT1.items.map((e) => e.entryId), [e1.entryId]);

      final filteredT2 = manager.listEntries(ReadingEntryQuery(tagId: t2.tagId));
      expect(filteredT2.items.map((e) => e.entryId).toSet(), {e1.entryId, e2.entryId});

      // Delete t1 -> e1 remains with content, rating, progress, and t2.
      await manager.deleteTag(t1.tagId);
      expect(manager.getTag(t1.tagId), isNull);
      final afterTagDelete = manager.getEntry(e1.entryId)!;
      expect(afterTagDelete.content, 'Entry one');
      expect(afterTagDelete.rating, 5);
      expect(afterTagDelete.page, 12);
      expect(afterTagDelete.tags.map((t) => t.tagId), [t2.tagId]);

      // Delete e2 -> t2 remains in reading_tags with count 1.
      await manager.deleteEntry(e2.entryId);
      final t2AfterEntryDelete = manager.getTag(t2.tagId)!;
      expect(t2AfterEntryDelete.entryCount, 1);
    });
  });

  group('Phase 3B Editor Draft Isolation, Tag Management & Dual-Pane Filtering UI', () {
    testWidgets('Editor uses inline tag chips + More picker with search/create and isolates drafts until Save', (tester) async {
      late ReadingTag existingTag;
      late ReadingTag secondTag;
      await tester.runAsync(() async {
        existingTag = (await manager.createOrReuseTag('Sci-Fi')).tag;
        secondTag = (await manager.createOrReuseTag('Mystery')).tag;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    ReadingEntryEditorPage.show(
                      context,
                      manager: manager,
                      initialRecordType: ReadingRecordType.moment,
                      initialComicContext: ComicChapterContext.empty,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Persistent input & add button & separate selected header are removed.
      expect(find.byKey(const ValueKey('editor_tag_input')), findsNothing);
      expect(find.byKey(const ValueKey('editor_add_tag_button')), findsNothing);
      expect(find.text('添加'), findsNothing);
      expect(find.byKey(const ValueKey('editor_inline_tag_strip')), findsOneWidget);
      expect(find.byKey(const ValueKey('editor_more_tags_button')), findsOneWidget);

      // Direct inline chip tap toggles selection & marks dirty.
      final inlineSciFi = find.byKey(ValueKey('editor_tag_chip_${existingTag.tagId}'));
      expect(tester.widget<FilterChip>(inlineSciFi).selected, isFalse);
      await tester.tap(inlineSciFi);
      await tester.pumpAndSettle();
      expect(tester.widget<FilterChip>(inlineSciFi).selected, isTrue);

      // Open "更多 +" picker, test search filter, duplicate check, and "创建 XXX".
      await tester.tap(find.byKey(const ValueKey('editor_more_tags_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tag_picker_dialog')), findsOneWidget);

      // Searching existing tag with different case/spaces must NOT show "创建".
      await tester.enterText(
        find.byKey(const ValueKey('tag_picker_search_input')),
        '  sci-fi ',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tag_picker_create_option')), findsNothing);
      expect(
        find.byKey(ValueKey('tag_picker_item_${existingTag.tagId}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('tag_picker_item_${secondTag.tagId}')),
        findsNothing,
      );

      // Searching non-existent tag shows "创建 DraftOnlyTag" -> tap closes picker & highlights it.
      await tester.enterText(
        find.byKey(const ValueKey('tag_picker_search_input')),
        'DraftOnlyTag',
      );
      await tester.pumpAndSettle();
      expect(find.text('创建 DraftOnlyTag'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tag_picker_create_option')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('tag_picker_dialog')), findsNothing);
      final draftChip = find.byKey(const ValueKey('editor_tag_chip_draftonlytag'));
      expect(draftChip, findsOneWidget);
      expect(tester.widget<FilterChip>(draftChip).selected, isTrue);
      expect(manager.listTags().length, 2); // Not persisted yet!

      // Discard -> confirmation -> DB still has only the 2 original tags.
      await tester.tap(find.text('放弃'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('editor_discard_confirm')));
      await tester.pumpAndSettle();

      expect(manager.listTags().length, 2);
      expect(manager.listEntries(const ReadingEntryQuery()).items, isEmpty);

      // Re-open, select Mystery inline, create PersistedTag via "更多 +", and Save.
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('entry_content_field')), 'Saved with tag');
      await tester.tap(find.byKey(ValueKey('editor_tag_chip_${secondTag.tagId}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('editor_more_tags_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tag_picker_search_input')),
        'PersistedTag',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tag_picker_create_option')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('save_entry_button')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      final tags = manager.listTags();
      expect(tags.length, 3);
      final savedEntries = manager.listEntries(const ReadingEntryQuery()).items;
      expect(savedEntries.length, 1);
      expect(
        savedEntries.single.tags.map((t) => t.displayName).toList(),
        ['Mystery', 'PersistedTag'],
      );
    });

    testWidgets('More tag picker stays contained inside triggering dual-pane panel without overflow', (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.runAsync(() async {
        await manager.createOrReuseTag('Alpha');
        await manager.createOrReuseTag('Beta');
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                Expanded(
                  child: Navigator(
                    key: const ValueKey('left_editor_pane'),
                    onGenerateRoute: (_) => MaterialPageRoute(
                      builder: (context) => Scaffold(
                        body: Center(
                          child: ElevatedButton(
                            onPressed: () {
                              ReadingEntryEditorPage.show(
                                context,
                                manager: manager,
                                initialRecordType: ReadingRecordType.moment,
                                initialComicContext: ComicChapterContext.empty,
                              );
                            },
                            child: const Text('OpenLeft'),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const Expanded(
                  child: SizedBox.expand(
                    key: ValueKey('right_empty_pane'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('OpenLeft'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('editor_more_tags_button')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final leftRect = tester.getRect(find.byKey(const ValueKey('left_editor_pane')));
      final pickerRect = tester.getRect(find.byKey(const ValueKey('tag_picker_dialog')));
      expect(pickerRect.left, greaterThanOrEqualTo(leftRect.left));
      expect(pickerRect.right, lessThanOrEqualTo(leftRect.right));
    });

    testWidgets('TagManagementPage supports create, rename, and delete with entryCount confirmation', (tester) async {
      late ReadingTag tag;
      late ReadingEntry entry;
      await tester.runAsync(() async {
        tag = (await manager.createOrReuseTag('Original')).tag;
        entry = await manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Keep me',
            tagDrafts: [ExistingTagDraft(tag.tagId)],
          ),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecordsHubPage(manager: manager),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('hub_manage_tags_button')));
      await tester.pumpAndSettle();

      expect(find.text('Original'), findsOneWidget);
      expect(find.text('1 条记录'), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('rename_tag_${tag.tagId}')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('rename_tag_input')), 'Renamed');
      await tester.tap(find.byKey(const ValueKey('rename_tag_confirm_button')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Renamed'), findsOneWidget);
      expect(manager.getTag(tag.tagId)?.displayName, 'Renamed');

      await tester.tap(find.byKey(ValueKey('delete_tag_${tag.tagId}')));
      await tester.pumpAndSettle();
      expect(find.textContaining('当前关联 1 条记录'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('delete_tag_confirm_button')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(manager.listTags(), isEmpty);
      expect(manager.getEntry(entry.entryId)?.content, 'Keep me');
    });

    testWidgets('Card shows max 3 tags + +N without overflow at 320px; Detail shows all tags; dual-pane filters stay independent', (tester) async {
      final tags = <ReadingTag>[];
      late ReadingEntry eMany;
      late ReadingEntry eNoTag;
      await tester.runAsync(() async {
        for (final name in ['Tag1', 'Tag2', 'Tag3', 'Tag4', 'Tag5']) {
          tags.add((await manager.createOrReuseTag(name)).tag);
        }

        eMany = await manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Five tags entry',
            tagDrafts: tags.map((t) => ExistingTagDraft(t.tagId)).toList(),
          ),
        );
        eNoTag = await manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Untagged entry',
          ),
        );
      });

      // 320px card test: 3 visible + "+2", zero overflow, untagged card has zero tag chips.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ReadingEntryCard(entry: eMany, manager: manager),
                    ReadingEntryCard(entry: eNoTag, manager: manager),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Tag1'), findsOneWidget);
      expect(find.text('Tag2'), findsOneWidget);
      expect(find.text('Tag3'), findsOneWidget);
      expect(find.text('Tag4'), findsNothing);
      expect(find.text('+2'), findsOneWidget);

      // Detail page shows all 5 tags.
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingEntryDetailPage(
            entryId: eMany.entryId,
            manager: manager,
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final t in tags) {
        expect(find.text(t.displayName), findsOneWidget);
      }

      // Dual-pane independent single-tag filtering.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                Expanded(
                  child: Navigator(
                    key: const ValueKey('left_pane_nav'),
                    onGenerateRoute: (_) => MaterialPageRoute(
                      builder: (_) => ReadingTimelineView(manager: manager),
                    ),
                  ),
                ),
                Expanded(
                  child: Navigator(
                    key: const ValueKey('right_pane_nav'),
                    onGenerateRoute: (_) => MaterialPageRoute(
                      builder: (_) => ReadingTimelineView(manager: manager),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Tag1 ONLY in left pane -> left pane filters to Five tags entry; right pane still shows both.
      final leftPane = find.byKey(const ValueKey('left_pane_nav'));
      final rightPane = find.byKey(const ValueKey('right_pane_nav'));
      await tester.tap(
        find.descendant(
          of: leftPane,
          matching: find.byKey(ValueKey('entry_tag_chip_${tags.first.tagId}')),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: leftPane, matching: find.text('Untagged entry')),
        findsNothing,
      );
      expect(
        find.descendant(of: leftPane, matching: find.byKey(const ValueKey('timeline_tag_filter_bar'))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rightPane, matching: find.text('Untagged entry')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: rightPane, matching: find.byKey(const ValueKey('timeline_tag_filter_bar'))),
        findsNothing,
      );
    });

    testWidgets('TagManagementPage pop returns selected tag to triggering RecordsHubPage panel without pushing new hub', (tester) async {
      late ReadingTag targetTag;
      await tester.runAsync(() async {
        targetTag = (await manager.createOrReuseTag('FilterTarget')).tag;
        await manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Matched entry',
            tagDrafts: [ExistingTagDraft(targetTag.tagId)],
          ),
        );
        await manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Other entry',
          ),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                Expanded(
                  child: Navigator(
                    key: const ValueKey('left_hub_nav'),
                    onGenerateRoute: (_) => MaterialPageRoute(
                      builder: (_) => RecordsHubPage(
                        manager: manager,
                        eventsViewBuilder: (_) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Navigator(
                    key: const ValueKey('right_hub_nav'),
                    onGenerateRoute: (_) => MaterialPageRoute(
                      builder: (_) => RecordsHubPage(
                        manager: manager,
                        eventsViewBuilder: (_) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftHub = find.byKey(const ValueKey('left_hub_nav'));
      final rightHub = find.byKey(const ValueKey('right_hub_nav'));

      await tester.tap(
        find.descendant(
          of: leftHub,
          matching: find.byKey(const ValueKey('hub_manage_tags_button')),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: leftHub,
          matching: find.byKey(ValueKey('tag_manage_tile_${targetTag.tagId}')),
        ),
      );
      await tester.pumpAndSettle();

      // Returned to the original left RecordsHubPage (only 2 hubs total in tree).
      expect(find.byType(RecordsHubPage), findsNWidgets(2));
      expect(
        find.descendant(of: leftHub, matching: find.byKey(const ValueKey('timeline_tag_filter_bar'))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: leftHub, matching: find.text('Other entry')),
        findsNothing,
      );
      expect(
        find.descendant(of: rightHub, matching: find.byKey(const ValueKey('timeline_tag_filter_bar'))),
        findsNothing,
      );
      expect(
        find.descendant(of: rightHub, matching: find.text('Other entry')),
        findsOneWidget,
      );
    });

    testWidgets('ComicTimelineContent shows filter button only when tags exist and filters current comic cleanly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicTimelineContent(
              sourceKey: 'picacg',
              comicId: 'c1',
              comicTitleSnapshot: 'Test Comic',
              manager: manager,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_timeline_tag_filter_button')), findsNothing);

      late ReadingTag tag;
      await tester.runAsync(() async {
        tag = (await manager.createOrReuseTag('ComicTag')).tag;
        await manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Tagged comic note',
            comicContext: const ComicChapterContext(
              sourceKey: 'picacg',
              comicId: 'c1',
              comicTitleSnapshot: 'Test Comic',
            ),
            tagDrafts: [ExistingTagDraft(tag.tagId)],
          ),
        );
        await manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Untagged comic note',
            comicContext: ComicChapterContext(
              sourceKey: 'picacg',
              comicId: 'c1',
              comicTitleSnapshot: 'Test Comic',
            ),
          ),
        );
      });
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('comic_timeline_tag_filter_button')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('comic_timeline_tag_filter_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('comic_tag_filter_dialog')), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('comic_tag_filter_item_${tag.tagId}')));
      await tester.pumpAndSettle();
      expect(find.text('Tagged comic note'), findsOneWidget);
      expect(find.text('Untagged comic note'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('clear_tag_filter_button')));
      await tester.pumpAndSettle();
      expect(find.text('Untagged comic note'), findsOneWidget);
    });

    testWidgets('ComicTimelinePreviewCard removes pseudo input & view-all; card opens list and compose opens editor without triggering card tap', (tester) async {
      var cardTapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicTimelinePreviewCard(
              sourceKey: 'picacg',
              comicId: 'c_preview',
              comicTitleSnapshot: 'Preview Comic',
              manager: manager,
              onTap: () => cardTapped++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('暂无记录'), findsOneWidget);
      expect(find.text('查看全部'), findsNothing);
      expect(find.text('记录这部漫画带给你的感受……'), findsNothing);
      expect(find.byKey(const ValueKey('comic_preview_compose_button')), findsOneWidget);

      // Tap Compose button -> opens editor WITHOUT triggering card onTap.
      await tester.tap(find.byKey(const ValueKey('comic_preview_compose_button')));
      await tester.pumpAndSettle();
      expect(cardTapped, 0);
      expect(find.byKey(const ValueKey('save_entry_button')), findsOneWidget);

      await tester.tap(find.text('放弃'));
      await tester.pumpAndSettle();

      // Tap card body -> triggers card onTap.
      await tester.tap(find.byKey(const ValueKey('comic_timeline_preview_card')));
      await tester.pumpAndSettle();
      expect(cardTapped, 1);
    });
  });
}
