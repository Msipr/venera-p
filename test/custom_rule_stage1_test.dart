import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _w1 = TopicWorkItem(
  workKey: 's@1',
  memberKeys: ['s@1'],
  title: 'One',
  canonicalTags: {'campus', 'music'},
);
const _w2 = TopicWorkItem(
  workKey: 's@2',
  memberKeys: ['s@2'],
  title: 'Two',
  canonicalTags: {'campus'},
);
const _w3 = TopicWorkItem(
  workKey: 's@3',
  memberKeys: ['s@3'],
  title: 'Three',
  canonicalTags: {'music'},
);
const _works = [_w1, _w2, _w3];

TopicSnapshot _snapshot() => (
  works: _works,
  autoAlbums: const [],
  smartAlbums: const [
    TopicAlbum(
      id: 'auto:smart:recent-7d',
      title: 'Last 7 days',
      kind: TopicKind.smart,
      works: [_w1, _w2],
    ),
  ],
  customAlbums: const [],
  knownKeys: {'s@1', 's@2', 's@3'},
  aliasLookup: const {},
  candidates: const [],
);

Future<TopicRepository> _pumpHub(
  WidgetTester tester, {
  Size size = const Size(1000, 1600),
  double scaler = 1,
  List<({TopicParentSelector selector, int workCount})>?
  availableParentSelectorsOverride,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = TopicRepository(settings: {}, onSave: () {});
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: TopicHubPage(
        repository: repo,
        initialSnapshot: _snapshot(),
        availableParentSelectorsOverride: availableParentSelectorsOverride,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _openEditor(WidgetTester tester) async {
  final direct = find.byKey(const ValueKey('topic_new_button'));
  if (direct.evaluate().isNotEmpty) {
    await tester.tap(direct);
  } else {
    await tester.tap(find.byKey(const ValueKey('topic_import_export_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_new_button')));
  }
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('custom_topic_title')), findsOneWidget);
}

Future<void> _addTag(WidgetTester tester, String tag) async {
  await tester.ensureVisible(find.byKey(const ValueKey('custom_topic_tags')));
  await tester.enterText(find.byKey(const ValueKey('custom_topic_tags')), tag);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

String _preview(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('custom_topic_preview_count')))
    .data!;

String _title(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const ValueKey('custom_topic_title')))
    .controller!
    .text;

Future<void> _tapSwitch(WidgetTester tester) async {
  await tester.ensureVisible(
    find.byKey(const ValueKey('custom_topic_tag_match_all')),
  );
  await tester.tap(find.byKey(const ValueKey('custom_topic_tag_match_all')));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  testWidgets('AND switch sits under include tags, toggles with no tags', (
    tester,
  ) async {
    await _pumpHub(tester);
    await _openEditor(tester);
    final tagsDy = tester
        .getTopLeft(find.byKey(const ValueKey('custom_topic_tags')))
        .dy;
    final switchDy = tester
        .getTopLeft(find.byKey(const ValueKey('custom_topic_tag_match_all')))
        .dy;
    final authorsDy = tester
        .getTopLeft(find.byKey(const ValueKey('custom_topic_authors')))
        .dy;
    expect(switchDy, greaterThan(tagsDy));
    expect(switchDy, lessThan(authorsDy));
    expect(
      find.text('Matches works containing any selected tag'),
      findsOneWidget,
    );
    expect(_preview(tester), 'Matching works: 0');
    await _tapSwitch(tester);
    expect(
      find.text('Matches works containing all selected tags'),
      findsOneWidget,
    );
    await _tapSwitch(tester);
    expect(
      find.text('Matches works containing any selected tag'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'live preview OR/AND/time, auto title, manual title, save filters',
    (tester) async {
      final repo = await _pumpHub(tester);
      await _openEditor(tester);
      await _addTag(tester, 'campus');
      await _addTag(tester, 'music');
      expect(_preview(tester), 'Matching works: 3');
      expect(_title(tester), 'campus + music');

      await _tapSwitch(tester);
      expect(_preview(tester), 'Matching works: 1');
      expect(_title(tester), 'campus × music');

      // Back to OR, then the recent-7d smart album (works 1+2)
      // narrows the exact preview from 3 to 2, never a false 0.
      await _tapSwitch(tester);
      expect(_preview(tester), 'Matching works: 3');
      final timeChip = find.byKey(
        const ValueKey('custom_topic_time_recent-7d'),
      );
      await tester.ensureVisible(timeChip);
      await tester.tap(timeChip);
      await tester.pumpAndSettle();
      expect(_preview(tester), 'Matching works: 2');
      await _tapSwitch(tester);
      expect(_preview(tester), 'Matching works: 1');

      // Manual title survives AND/OR toggles.
      await tester.ensureVisible(
        find.byKey(const ValueKey('custom_topic_title')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('custom_topic_title')),
        'My manual title',
      );
      await tester.pumpAndSettle();
      await _tapSwitch(tester);
      expect(_title(tester), 'My manual title');
      expect(_preview(tester), 'Matching works: 2');
      await _tapSwitch(tester);
      expect(_title(tester), 'My manual title');

      // Clear the time window so the saved rule evaluates plainly.
      final anyChip = find.byKey(const ValueKey('custom_topic_time_any'));
      await tester.ensureVisible(anyChip);
      await tester.tap(anyChip);
      await tester.pumpAndSettle();
      expect(_preview(tester), 'Matching works: 1');

      await tester.ensureVisible(
        find.byKey(const ValueKey('custom_topic_save')),
      );
      await tester.tap(find.byKey(const ValueKey('custom_topic_save')));
      await tester.pumpAndSettle();
      final saved = repo.loadCustomTopics().single;
      expect(saved.tagMatchAll, isTrue);
      expect(saved.includeTags, ['campus', 'music']);
      expect(saved.title, 'My manual title');
      final album = evaluateCustomTopic(saved, _works);
      expect(album.works.map((w) => w.workKey), ['s@1']);
    },
  );

  testWidgets('parent selector preview is honest about exclusion', (
    tester,
  ) async {
    await _pumpHub(
      tester,
      availableParentSelectorsOverride: const [
        (
          selector: TopicParentSelector(sourceKey: 'src', parent: 'genre'),
          workCount: 2,
        ),
      ],
    );
    await _openEditor(tester);
    await _addTag(tester, 'campus');
    expect(_preview(tester), 'Matching works: 2');
    final chip = find.byKey(const ValueKey('custom_topic_parent_src_genre'));
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('custom_topic_preview_count')),
    );
    expect(_preview(tester), 'Matching works: 2 (Excluding parent filter)');
  });

  testWidgets('narrow 360x720 at 1.3x scaler has no overflow', (tester) async {
    await _pumpHub(tester, size: const Size(360, 720), scaler: 1.3);
    await _openEditor(tester);
    await _addTag(tester, 'campus');
    await _addTag(tester, 'music');
    await _tapSwitch(tester);
    expect(_preview(tester), 'Matching works: 1');
    expect(tester.takeException(), isNull);
  });

  test('translation keys present once per section', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    expect(decoded.keys, containsAll(['zh_CN', 'zh_TW', 'en_US']));
    for (final key in [
      'Matches works containing all selected tags',
      'Matches works containing any selected tag',
      'Excluding parent filter',
    ]) {
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        expect(
          (decoded[section] as Map).containsKey(key),
          isTrue,
          reason: '$key missing in $section',
        );
      }
      expect(
        RegExp('"${RegExp.escape(key)}"\\s*:').allMatches(raw).length,
        3,
        reason: key,
      );
    }
  });
}
