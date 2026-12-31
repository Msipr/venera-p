import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';

const int _dayMs = 86400000;

TopicWorkItem _work(
  String key, {
  String source = 'srcA',
  int readSeconds = 0,
  bool finished = false,
  bool reading = false,
  int? lastReadAtMs,
  int? addedAtMs,
  String cover = 'https://example.com/cover.jpg',
}) => TopicWorkItem(
  workKey: key,
  memberKeys: ['$source@$key'],
  title: 'Work $key',
  cover: cover,
  author: 'Author $key',
  readProgress: finished
      ? TopicReadProgress.finished
      : (reading ? TopicReadProgress.reading : TopicReadProgress.unread),
  totalReadSeconds: readSeconds,
  lastReadAtMs: lastReadAtMs,
  addedAtMs: addedAtMs,
);

TopicAlbum _album(
  String id,
  String title, {
  int workCount = 1,
  List<TopicWorkItem>? works,
  int totalReadSeconds = 0,
  int? lastActivityMs,
  String source = 'srcA',
  TopicKind kind = TopicKind.tag,
}) {
  final list =
      works ??
      [
        for (var i = 0; i < workCount; i++)
          TopicWorkItem(
            workKey: '$source@${id}_$i',
            memberKeys: ['$source@${id}_$i'],
            title: 'Work $i',
            cover: 'https://example.com/$id-$i.jpg',
            totalReadSeconds: workCount == 0 ? 0 : totalReadSeconds ~/ workCount,
            lastReadAtMs: lastActivityMs,
            readProgress: TopicReadProgress.unread,
          ),
      ];
  return TopicAlbum(
    id: id,
    title: title,
    kind: kind,
    works: list,
    totalReadSeconds: totalReadSeconds,
    lastActivityMs: lastActivityMs,
  );
}

TopicSnapshot _buildSnapshot({int? nowMs}) {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final aAlpha = _album(
    'auto:tag:alpha',
    'alpha',
    workCount: 55,
    totalReadSeconds: 3600,
    lastActivityMs: now - 3600 * 1000,
    source: 'srcA',
  );
  final aBeta = _album(
    'auto:tag:beta',
    'beta',
    workCount: 25,
    totalReadSeconds: 1800,
    lastActivityMs: now - 10 * _dayMs,
    source: 'srcA',
  );
  final aSchool = _album(
    'auto:tag:schoolgirl uniform',
    'schoolgirl uniform',
    works: [
      for (var i = 0; i < 12; i++)
        _work(
          'school_$i',
          source: 'srcB',
          readSeconds: 100,
          lastReadAtMs: now - 45 * _dayMs,
        ),
    ],
    totalReadSeconds: 1200,
    lastActivityMs: now - 45 * _dayMs,
    source: 'srcB',
  );
  final aClear = _album(
    'auto:tag:zeta',
    'zeta',
    works: [
      _work(
        'z0',
        source: 'srcB',
        readSeconds: 7200,
        finished: true,
        lastReadAtMs: now - 200 * _dayMs,
      ),
      _work(
        'z1',
        source: 'srcB',
        readSeconds: 3600,
        finished: true,
        lastReadAtMs: now - 200 * _dayMs,
      ),
    ],
    totalReadSeconds: 10800,
    lastActivityMs: now - 200 * _dayMs,
    source: 'srcB',
  );
  final albums = [aAlpha, aBeta, aSchool, aClear];
  return (
    works: [for (final a in albums) ...a.works],
    autoAlbums: albums,
    smartAlbums: const [],
    customAlbums: const [],
    knownKeys: {for (final a in albums) ...a.works.map((w) => w.workKey)},
    aliasLookup: const {},
    candidates: const [],
  );
}

TopicRepository _makeRepo([TopicScopeConfig? scope]) => TopicRepository(
  settings: {if (scope != null) topicScopeConfigPrefsKey: scope.toJson()},
  onSave: () {},
);

Future<void> _pumpHub(
  WidgetTester tester, {
  required TopicRepository repo,
  TopicSnapshot? snapshot,
  double width = 1024,
  double height = 1000,
  double scaler = 1.0,
  Map<String, String>? tagOverrides,
  String navKey = 'topic_nav_tag',
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        size: Size(width, height),
        textScaler: TextScaler.linear(scaler),
      ),
      child: MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: snapshot ?? _buildSnapshot(),
          tagTranslationOverrides: tagOverrides,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final navTarget = find.byKey(ValueKey(navKey));
  await tester.ensureVisible(navTarget);
  await tester.pumpAndSettle();
  await tester.tap(navTarget);
  await tester.pumpAndSettle();
}

void _expectNoDuplicateValueKeys(WidgetTester tester) {
  final seen = <String>{};
  for (final element in find.byType(Widget).evaluate()) {
    final key = element.widget.key;
    if (key is ValueKey<String> && key.value.startsWith('topic_')) {
      expect(
        seen.add(key.value),
        isTrue,
        reason: 'Duplicate ValueKey found: ${key.value}',
      );
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Map<String, String>> rawTranslations;

  setUpAll(() {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    rawTranslations = {
      for (final e in decoded.entries)
        e.key: Map<String, String>.from(e.value as Map),
    };
    AppTranslation.translations = rawTranslations;
  });

  group('Orthogonal directory view & grouping modes', () {
    testWidgets('flat mode hides headers & index bar; all 9 modes drive directory sections', (
      tester,
    ) async {
      final repo = _makeRepo(
        const TopicScopeConfig(
          hubVisualPreset: TopicHubVisualPreset.directory,
          hubGroupingMode: TopicHubGroupingMode.none,
          hubWorkCountThresholds: [10, 20, 50],
        ),
      );
      await _pumpHub(
        tester,
        repo: repo,
        tagOverrides: const {'schoolgirl uniform': '校服'},
      );

      // Flat mode: zero section headers and zero index bar.
      expect(find.byKey(const ValueKey('topic_hub_directory_view')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_index_bar')), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>).value.startsWith('topic_directory_section_'),
        ),
        findsNothing,
      );

      // Expand controls drawer and confirm all 9 inline mode chips exist.
      await tester.tap(find.byKey(const ValueKey('topic_hub_controls_expand_toggle')));
      await tester.pumpAndSettle();
      for (final mode in TopicHubGroupingMode.values) {
        expect(
          find.byKey(ValueKey('topic_hub_inline_group_${mode.name}')),
          findsOneWidget,
          reason: 'Missing inline chip for ${mode.name}',
        );
      }

      Future<void> pickMode(TopicHubGroupingMode mode) async {
        final chip = find.byKey(ValueKey('topic_hub_inline_group_${mode.name}'));
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }

      // byNameAz: translated '校服' still lands in 'az:S' via raw English tag.
      await pickMode(TopicHubGroupingMode.byNameAz);
      expect(find.byKey(const ValueKey('topic_directory_index_bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_section_az:A')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_section_az:S')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_index_az:S')), findsOneWidget);

      // byWorkCount with custom [10, 20, 50].
      await pickMode(TopicHubGroupingMode.byWorkCount);
      expect(find.byKey(const ValueKey('topic_directory_section_wc:custom:50+')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_section_wc:custom:20-49')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_section_wc:custom:10-19')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_section_wc:custom:0-9')), findsOneWidget);
      expect(find.text('≥ 50 works'), findsWidgets);

      // byCalendarPeriod.
      await pickMode(TopicHubGroupingMode.byCalendarPeriod);
      expect(find.byKey(const ValueKey('topic_directory_section_cal:this_week')), findsOneWidget);

      // byBacklog.
      await pickMode(TopicHubGroupingMode.byBacklog);
      expect(find.byKey(const ValueKey('topic_directory_section_bl:high')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_section_bl:clear')), findsOneWidget);

      // sourceAndCategory.
      await pickMode(TopicHubGroupingMode.sourceAndCategory);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>).value.startsWith('topic_directory_section_src:'),
        ),
        findsNWidgets(2),
      );

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('byNameAz renders collapsible pinned shortcut strip while keeping letter bucket copy', (
      tester,
    ) async {
      final repo = _makeRepo(
        const TopicScopeConfig(
          hubVisualPreset: TopicHubVisualPreset.directory,
          hubGroupingMode: TopicHubGroupingMode.byNameAz,
          pinnedTopicIds: ['auto:tag:schoolgirl uniform'],
        ),
      );
      await _pumpHub(
        tester,
        repo: repo,
        tagOverrides: const {'schoolgirl uniform': '校服'},
      );

      expect(find.byKey(const ValueKey('topic_az_pinned_section')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('topic_az_pinned_auto:tag:schoolgirl uniform')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_album_auto:tag:schoolgirl uniform')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('topic_directory_section_az:S')), findsOneWidget);
      _expectNoDuplicateValueKeys(tester);

      // Collapse pinned strip, then expand again.
      await tester.tap(find.byKey(const ValueKey('topic_az_pinned_toggle')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_az_pinned_auto:tag:schoolgirl uniform')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('topic_album_auto:tag:schoolgirl uniform')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('topic_az_pinned_toggle')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_az_pinned_auto:tag:schoolgirl uniform')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });

  group('Layout dialog, hide covers, multi-col, index bar & custom thresholds UI', () {
    testWidgets('directory cols, hide covers, and always-on index bar persist & apply', (
      tester,
    ) async {
      final repo = _makeRepo(
        const TopicScopeConfig(
          hubVisualPreset: TopicHubVisualPreset.directory,
          hubGroupingMode: TopicHubGroupingMode.byBacklog,
        ),
      );
      await _pumpHub(tester, repo: repo, width: 1024, height: 900);

      // Initially covers are shown.
      expect(find.byType(TopicCoverThumb), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('topic_directory_cols_3')));
      await tester.tap(find.byKey(const ValueKey('topic_directory_cols_3')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('topic_directory_show_covers')));
      await tester.tap(find.byKey(const ValueKey('topic_directory_show_covers')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('topic_index_bar_on')));
      await tester.tap(find.byKey(const ValueKey('topic_index_bar_on')));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      final saved = repo.loadScope();
      expect(saved.directoryColumns, 3);
      expect(saved.directoryShowCovers, isFalse);
      expect(saved.showHubGroupIndexBar, isTrue);
      expect(find.byType(TopicCoverThumb), findsNothing);

      // Switch to classic preset -> index bar remains visible because Always on.
      await tester.tap(find.byKey(const ValueKey('topic_hub_preset_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_preset_opt_classic')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic_hub_group_index_bar')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('group tune dialog applies custom work-count thresholds', (
      tester,
    ) async {
      final repo = _makeRepo(
        const TopicScopeConfig(
          hubVisualPreset: TopicHubVisualPreset.directory,
          hubGroupingMode: TopicHubGroupingMode.byWorkCount,
        ),
      );
      await _pumpHub(tester, repo: repo, width: 1024, height: 900);

      await tester.tap(find.byKey(const ValueKey('topic_group_tune_button')));
      await tester.pumpAndSettle();

      final input = find.byKey(const ValueKey('topic_wc_thresholds_input'));
      await tester.ensureVisible(input);
      await tester.enterText(input, '10， 20 50');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('topic_wc_thresholds_apply')));
      await tester.pumpAndSettle();

      expect(repo.loadScope().hubWorkCountThresholds, [10, 20, 50]);
      expect(find.byKey(const ValueKey('topic_directory_section_wc:custom:50+')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_section_wc:custom:20-49')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_section_wc:custom:10-19')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_directory_section_wc:custom:0-9')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });

  group('English locale guard for built-in tag translation', () {
    late String prevLang;
    late Map<String, Map<String, String>> prevData;

    setUp(() {
      prevLang = appdata.settings['language'];
      prevData = Map<String, Map<String, String>>.from(TagsTranslation.data);
      TagsTranslation.data['female'] = {'schoolgirl uniform': '水手服'};
    });

    tearDown(() {
      appdata.settings['language'] = prevLang;
      TagsTranslation.data
        ..clear()
        ..addAll(prevData);
    });

    testWidgets('English UI keeps raw tags; Chinese UI translates', (
      tester,
    ) async {
      appdata.settings['language'] = 'en-US';
      expect(builtInTopicTagDictionary(), isEmpty);
      final enRepo = _makeRepo(
        const TopicScopeConfig(hubVisualPreset: TopicHubVisualPreset.directory),
      );
      await _pumpHub(tester, repo: enRepo);
      expect(find.text('schoolgirl uniform'), findsWidgets);
      expect(find.text('水手服'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));

      appdata.settings['language'] = 'zh-CN';
      expect(builtInTopicTagDictionary()['schoolgirl uniform'], '水手服');
      final zhRepo = _makeRepo(
        const TopicScopeConfig(hubVisualPreset: TopicHubVisualPreset.directory),
      );
      await _pumpHub(tester, repo: zhRepo);
      expect(find.text('水手服'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });

  group('Responsive matrix & translation key uniqueness', () {
    testWidgets('320/360/420/768/1024dp x 1.0/1.3x hide-covers A-Z has zero overflow', (
      tester,
    ) async {
      final scope = const TopicScopeConfig(
        hubVisualPreset: TopicHubVisualPreset.directory,
        hubGroupingMode: TopicHubGroupingMode.byNameAz,
        directoryShowCovers: false,
        pinnedTopicIds: ['auto:tag:schoolgirl uniform'],
      );
      for (final width in [320.0, 360.0, 420.0, 768.0, 1024.0]) {
        for (final scaler in [1.0, 1.3]) {
          final repo = _makeRepo(scope);
          await _pumpHub(
            tester,
            repo: repo,
            width: width,
            height: 900,
            scaler: scaler,
            tagOverrides: const {'schoolgirl uniform': '校服'},
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'width=$width scaler=$scaler',
          );
          expect(find.byType(ErrorWidget), findsNothing);
          expect(find.byType(BackdropFilter), findsNothing);
          expect(find.byType(TopicCoverThumb), findsNothing);
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });

    test('new translation keys appear once per locale', () {
      const addedKeys = [
        'By name (A-Z)',
        'By week / month',
        'By backlog',
        'Name (A-Z)',
        'Directory columns',
        'Show directory covers',
        'Group index bar',
        'Always on',
        'Always off',
        'Work count thresholds',
      ];
      final raw = File('assets/translation.json').readAsStringSync();
      for (final key in addedKeys) {
        final count = RegExp(
          '"${RegExp.escape(key)}"\\s*:',
        ).allMatches(raw).length;
        expect(count, 3, reason: 'Expected 3 occurrences for "$key", got $count');
        for (final locale in const ['zh_CN', 'zh_TW', 'en_US']) {
          expect(
            rawTranslations[locale]!.containsKey(key),
            isTrue,
            reason: 'Missing "$key" in $locale',
          );
        }
      }
    });
  });
}
