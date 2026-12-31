import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  String key, {
  TopicReadProgress progress = TopicReadProgress.reading,
  Set<String> tags = const {},
  int secs = 0,
  int last = 0,
  int revisit = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  canonicalTags: tags,
  totalReadSeconds: secs,
  lastReadAtMs: last,
  readProgress: progress,
  revisitCount: revisit,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  group('events readonly', () {
    test('missing file not created, real db counts alias, detail excluded', () {
      final dir = Directory.systemTemp.createTempSync('smart2_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final missing = '${dir.path}/events.db';
      expect(readFrequentCountsFromEventsDb(missing), isEmpty);
      expect(File(missing).existsSync(), isFalse);

      final db = sqlite3.open(missing);
      db.execute(
        'create table events (id text primary key, time int, type text, '
        'comic_id text, comic_type int, chapter_id text, page int, '
        'session_id text, metadata text);',
      );
      void insert(String id, String type, String cid, String? meta) {
        db.execute('insert into events values (?,?,?,?,?,?,?,?,?)', [
          id,
          1,
          type,
          cid,
          123,
          null,
          null,
          's',
          meta,
        ]);
      }

      insert('1', 'READING_START', '1', '{"sourceKey":"a"}');
      insert('2', 'READING_START', '1', '{"sourceKey":"a"}');
      insert('3', 'READING_START', '1', '{"sourceKey":"b"}');
      insert('4', 'COMIC_DETAIL_VIEW', '1', '{"sourceKey":"a"}');
      insert('5', 'READING_START', '2', '{"sourceKey":"a"}');
      db.dispose();

      final counts = readFrequentCountsFromEventsDb(
        missing,
        aliasLookup: const {'a@1': 'work1', 'b@1': 'work1'},
      );
      expect(counts, {'work1': 3, 'a@2': 1});

      final works = [
        _work('work1', secs: 10),
        _work('a@2', secs: 999),
        _work('a@3', secs: 5),
      ];
      final albums = buildSmartTopics(
        works,
        scope: const TopicScopeConfig(),
        revisitCountsByWorkKey: {...counts, 'a@3': 2},
      );
      final frequent = albums.singleWhere((a) => a.id == 'auto:smart:frequent');
      expect(frequent.works.map((w) => w.workKey), ['work1', 'a@3']);
    });

    test('sessions fallback chunks>=3 order', () {
      final works = [
        _work('a@1', secs: 1),
        _work('a@2', secs: 999),
        _work('a@3'),
      ];
      final albums = buildSmartTopics(
        works,
        scope: const TopicScopeConfig(),
        frequentSource: TopicFrequentSource.sessions,
        timeStatsByWorkKey: const {
          'a@1': TopicWorkTimeStats(sessionChunks: 5),
          'a@2': TopicWorkTimeStats(sessionChunks: 3),
          'a@3': TopicWorkTimeStats(sessionChunks: 2),
        },
      );
      final frequent = albums.singleWhere((a) => a.id == 'auto:smart:frequent');
      expect(frequent.works.map((w) => w.workKey), ['a@1', 'a@2']);
    });
  });

  group('composite rules', () {
    test('json roundtrip, envelope, old fallback, evaluate AND', () {
      const def = CustomTopicDefinition(
        id: 'custom:x',
        title: 'Unread + campus',
        mode: CustomTopicMode.rule,
        includeTags: ['校园'],
        includeProgress: [TopicReadProgress.unread],
        timeWindow: 'month-2026-09',
      );
      final restored = CustomTopicDefinition.fromJson(def.toJson())!;
      expect(restored.includeProgress, [TopicReadProgress.unread]);
      expect(restored.timeWindow, 'month-2026-09');
      final imported = importTopicsEnvelopeJson(
        exportTopicsEnvelopeJson(topics: [def]),
      );
      expect(imported.topics.single.includeProgress, def.includeProgress);
      expect(imported.topics.single.timeWindow, 'month-2026-09');
      final old = CustomTopicDefinition.fromJson({
        'id': 'custom:old',
        'title': 'Old',
        'mode': 'rule',
        'includeProgress': ['bogus', 'reading'],
        'timeWindow': '',
      })!;
      expect(old.includeProgress, [TopicReadProgress.reading]);
      expect(old.timeWindow, isNull);
      expect(def.copyWith(clearTimeWindow: true).timeWindow, isNull);

      final works = [
        _work('a@u', progress: TopicReadProgress.unread, tags: {'校园'}),
        _work('a@r', progress: TopicReadProgress.reading, tags: {'校园'}),
        _work('a@f', progress: TopicReadProgress.finished, tags: {'搞笑'}),
      ];
      final stats = {
        'a@u': const TopicWorkTimeStats(
          last7dLastReadAtMs: 10,
          monthLastReadAtMs: {'2026-09': 10},
        ),
        'a@r': const TopicWorkTimeStats(last7dLastReadAtMs: 20),
        'a@f': const TopicWorkTimeStats(last7dLastReadAtMs: 30),
      };
      List<String> eval(CustomTopicDefinition d) => evaluateCustomTopic(
        d,
        works,
        timeStatsByWorkKey: stats,
      ).works.map((w) => w.workKey).toList();
      expect(eval(def), ['a@u']);
      expect(
        eval(
          const CustomTopicDefinition(
            id: 'c2',
            title: 'reading campus',
            mode: CustomTopicMode.rule,
            includeTags: ['校园'],
            includeProgress: [TopicReadProgress.reading],
          ),
        ),
        ['a@r'],
      );
      expect(
        eval(
          const CustomTopicDefinition(
            id: 'c3',
            title: 'recent funny',
            mode: CustomTopicMode.rule,
            includeTags: ['搞笑'],
            timeWindow: 'recent-7d',
          ),
        ),
        ['a@f'],
      );
      expect(
        eval(
          const CustomTopicDefinition(
            id: 'c4',
            title: 'month only',
            mode: CustomTopicMode.rule,
            timeWindow: 'month-2026-09',
          ),
        ),
        ['a@u'],
      );
    });
  });

  testWidgets(
    'editor unread+campus auto title, smart frequent, patch revisit',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final works = [
        _work(
          'a@1',
          progress: TopicReadProgress.unread,
          tags: {'校园'},
          revisit: 3,
        ),
      ];
      final frequent = TopicAlbum(
        id: 'auto:smart:frequent',
        title: 'Frequently revisited',
        kind: TopicKind.smart,
        works: works,
      );
      final repo = TopicRepository(
        settings: <String, dynamic>{},
        onSave: () {},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            repository: repo,
            initialSnapshot: (
              works: works,
              autoAlbums: const [],
              smartAlbums: [frequent],
              customAlbums: const [],
              knownKeys: {'a@1'},
              aliasLookup: const {},
              candidates: const [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_nav_smart')));
      await tester.pumpAndSettle();
      expect(find.text('Frequently revisited'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('topic_new_button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('custom_topic_progress_unread')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('custom_topic_tags')),
        '校园',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final titleField = tester.widget<TextField>(
        find.byKey(const ValueKey('custom_topic_title')),
      );
      expect(titleField.controller!.text, 'Unread + 校园');
      // Time chips exist.
      expect(find.byKey(const ValueKey('custom_topic_time_any')), findsOne);
      expect(
        find.byKey(const ValueKey('custom_topic_time_recent-7d')),
        findsOne,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('custom_topic_save')),
      );
      await tester.tap(find.byKey(const ValueKey('custom_topic_save')));
      await tester.pumpAndSettle();
      final saved = repo.loadCustomTopics().single;
      expect(saved.includeProgress, [TopicReadProgress.unread]);
      expect(saved.includeTags, ['校园']);
      expect(saved.title, 'Unread + 校园');

      final patched = patchTopicWorkFromMeta(
        TopicWorkItem(
          workKey: 'a@1',
          memberKeys: const ['a@1'],
          title: 'https://example.com/x',
          cover: '',
          revisitCount: 3,
        ),
        {
          'a@1': const ComicMetaRecord(
            sourceKey: 'a',
            comicId: '1',
            title: 'Real',
            cover: 'c.jpg',
          ),
        },
      );
      expect(patched.revisitCount, 3);
      expect(tester.takeException(), isNull);
    },
  );

  test('translation new keys three zones no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Frequently revisited',
      'Reading progress',
      'Time window',
      'Any time',
    ]) {
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[zone] as Map).containsKey(key), isTrue);
      }
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
