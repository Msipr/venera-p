import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/translation_http_engines.dart';
import 'package:venera/foundation/topic/topic_ai_organizer.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';

TopicWorkItem _work(int i) => TopicWorkItem(
  workKey: 'src@$i',
  memberKeys: ['src@$i'],
  title: 'Work $i',
  author: 'Author $i',
  inFavorite: true,
  totalReadSeconds: 600,
  maxSourceTier: 3,
  canonicalTags: {'tag$i', '校园'},
);

class _Adapter implements HttpClientAdapter {
  _Adapter(this.body);
  final Object body;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (requestStream != null) await requestStream.drain<void>();
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

void main() {
  test('prompt truncates to maxItems with compact indices', () {
    final prompt = buildAiOrganizerPrompt(
      works: [for (var i = 1; i <= 30; i++) _work(i)],
      maxItems: 10,
      userGoal: '按题材分 2 组',
    );
    expect(prompt.indexMap.length, 10);
    expect(prompt.userPrompt, contains('"idx":10'));
    expect(prompt.userPrompt, isNot(contains('"idx":11')));
    expect(prompt.userPrompt, contains('按题材分 2 组'));
    expect(prompt.systemPrompt, contains('"topics"'));
  });

  test('parse json and codeblock, drops hallucinated indices', () {
    final works = [_work(1), _work(2), _work(3)];
    final prompt = buildAiOrganizerPrompt(works: works);
    final plain = parseAiOrganizerResponse(
      '{"topics":[{"title":"校园","indices":[1,2,99,2,"x"]}]}',
      prompt.indexMap,
    );
    expect(plain.groups.single.memberKeys, ['src@1', 'src@2']);
    expect(plain.validMemberCount, 2);
    expect(plain.droppedIndexCount, 3);
    final fenced = parseAiOrganizerResponse(
      '```json\n{"topics":[{"title":"A","indices":[3]}]}\n```',
      prompt.indexMap,
    );
    expect(fenced.groups.single.memberKeys, ['src@3']);
    expect(
      parseAiOrganizerResponse('not json', prompt.indexMap).errorMessage,
      isNotNull,
    );
    expect(plain.groups.single.toCustomTopic().mode, CustomTopicMode.curated);
  });

  test('completeText content_filter throws content_blocked', () async {
    final engine = OpenAiCompatibleTranslationEngine(
      baseUrl: 'https://api.example.com/v1',
      model: 'test-model',
      dio: Dio()
        ..httpClientAdapter = _Adapter({
          'choices': [
            {
              'message': {'role': 'assistant', 'content': ''},
              'finish_reason': 'content_filter',
            },
          ],
        }),
    );
    await expectLater(
      engine.completeText(systemPrompt: 's', userPrompt: 'u', jsonMode: true),
      throwsA(
        isA<TranslationEngineException>()
            .having((e) => e.code, 'code', 'content_blocked')
            .having((e) => e.isRetryable, 'retryable', false),
      ),
    );
  });

  TopicSnapshot snapshot() {
    final works = [_work(1), _work(2)];
    return (
      works: works,
      autoAlbums: const [],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: const [],
      knownKeys: {'src@1', 'src@2'},
      aliasLookup: const {},
      candidates: const [],
    );
  }

  testWidgets('hub AI dialog preview, uncheck, save as topics', (tester) async {
    final settings = <String, dynamic>{};
    final repo = TopicRepository(settings: settings, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: snapshot(),
          aiCompleter: (s, u) async =>
              '{"topics":[{"title":"Group A","indices":[1]},'
              '{"title":"Group B","indices":[2]}]}',
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_ai_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_ai_count')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_ai_run')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_ai_group_0')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_ai_group_1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_ai_save_topics')));
    await tester.pumpAndSettle();
    final saved = repo.loadCustomTopics();
    expect(saved.map((t) => t.title), ['Group A']);
    expect(saved.single.memberKeys, ['src@1']);
  });

  testWidgets('hub AI content_blocked shows readable error', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: TopicRepository(settings: {}, onSave: () {}),
          initialSnapshot: snapshot(),
          aiCompleter: (s, u) async => throw const TranslationEngineException(
            message: 'blocked',
            code: 'content_blocked',
            isRetryable: false,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_ai_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_ai_run')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_ai_error')), findsOneWidget);
  });

  testWidgets('closing dialog while AI runs does not throw', (tester) async {
    final completer = Completer<String>();
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: TopicRepository(settings: {}, onSave: () {}),
          initialSnapshot: snapshot(),
          aiCompleter: (s, u) => completer.future,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_ai_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_ai_run')));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    completer.complete('{"topics":[{"title":"A","indices":[1]}]}');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty pool and zero selection disable actions, copy status', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: TopicRepository(settings: {}, onSave: () {}),
          initialSnapshot: (
            works: const <TopicWorkItem>[],
            autoAlbums: const [],
            smartAlbums: const <TopicAlbum>[],
            customAlbums: const [],
            knownKeys: const <String>{},
            aliasLookup: const {},
            candidates: const [],
          ),
          aiCompleter: (s, u) async => '{}',
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_ai_button')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('topic_ai_run')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const ValueKey('topic_ai_copy_prompt')),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          key: const ValueKey('hub_second'),
          repository: TopicRepository(settings: {}, onSave: () {}),
          initialSnapshot: snapshot(),
          aiCompleter: (s, u) async =>
              '{"topics":[{"title":"Group A","indices":[1]},'
              '{"title":"Group B","indices":[2]}]}',
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_ai_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_ai_copy_prompt')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_ai_status')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_ai_error')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('topic_ai_run')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_ai_group_0')));
    await tester.tap(find.byKey(const ValueKey('topic_ai_group_1')));
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('topic_ai_save_topics')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const ValueKey('topic_ai_save_folders')),
          )
          .onPressed,
      isNull,
    );
  });

  test('favorite member fallback skips uninstalled source', () {
    final work = TopicWorkItem(
      workKey: 'uninstalled_src@1',
      memberKeys: const ['uninstalled_src@1', 'local@2'],
      title: 'Cross-source',
    );
    expect(pickAiFavoriteMemberKey(work), 'local@2');
    expect(
      pickAiFavoriteMemberKey(
        TopicWorkItem(
          workKey: 'uninstalled_src@1',
          memberKeys: const ['uninstalled_src@1'],
        ),
      ),
      isNull,
    );
  });

  test('translation keys four sections, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'AI Organize',
      'Copy prompt',
      'Run AI organize',
      'Save as topics',
      'Create favorite folders',
      'Works to send',
      'Include detail-viewed cache',
      'Organizing goal (optional)',
      'Valid members',
      'Dropped indices',
      'Prompt copied',
      'AI returned no valid groups',
      'The model blocked this request for safety reasons',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$section $k');
      }
    }
    final en = decoded['en_US'] as Map<String, dynamic>;
    expect(en['AI 整理'], 'AI Organize');
    // Duplicate-key guard: raw occurrences of a new key are bounded
    // (zh_CN + zh_TW + en_US + reverse value).
    expect('"AI Organize"'.allMatches(raw).length, lessThanOrEqualTo(5));
  });
}
