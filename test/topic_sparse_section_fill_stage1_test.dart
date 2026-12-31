import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/topic_slanted_covers.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, {String cover = ''}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: cover,
);

TopicAlbum _album(
  String id,
  String title, {
  TopicKind kind = TopicKind.tag,
  int workCount = 3,
  int readSeconds = 0,
  bool withCovers = true,
}) => TopicAlbum(
  id: id,
  title: title,
  kind: kind,
  works: [
    for (var i = 0; i < workCount; i++)
      _work('$id@$i', cover: withCovers ? 'cover_${id}_$i' : ''),
  ],
  totalReadSeconds: readSeconds,
);

TopicSnapshot _tagSnapshot(List<TopicAlbum> tagAlbums) => (
  works: [for (final a in tagAlbums) ...a.works],
  autoAlbums: tagAlbums,
  smartAlbums: const <TopicAlbum>[],
  customAlbums: const <TopicAlbum>[],
  knownKeys: {
    for (final a in tagAlbums)
      for (final w in a.works) w.workKey,
  },
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

List<TopicAlbum> _med1Light8({int medCovers = 3}) => [
  _album(
    'auto:tag:eh:genre:med0',
    'Medium Focus',
    workCount: medCovers,
    readSeconds: 3600,
  ),
  for (var i = 0; i < 8; i++)
    _album(
      'auto:tag:eh:genre:light$i',
      'Light $i',
      workCount: 3,
      readSeconds: 600,
    ),
];

Future<void> _pumpTagHub(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicSnapshot snapshot,
  required double width,
  double height = 1400,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: TopicHubPage(
        repository: repo,
        initialSnapshot: snapshot,
      ),
    ),
  );
  await tester.pumpAndSettle();
  final nav = find.byKey(const ValueKey('topic_nav_tag'));
  await tester.ensureVisible(nav);
  await tester.tap(nav);
  await tester.pumpAndSettle();
}

Future<void> _flushTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  group('pure sparse section helpers', () {
    TopicHubGroupSection makeSection({
      required String id,
      TopicHubGroupSectionKind kind = TopicHubGroupSectionKind.manualBucket,
      String? styleId = 'group:standard',
      required int count,
    }) => TopicHubGroupSection(
      id: id,
      kind: kind,
      sectionStyleId: styleId,
      albums: [
        for (var i = 0; i < count; i++)
          _album('auto:tag:eh:g:$id-$i', 'A$i', readSeconds: 3600),
      ],
    );

    test('resolveTopicGroupSectionStyleKey isolates manual buckets', () {
      expect(
        resolveTopicGroupSectionStyleKey(makeSection(id: 'rt:medium', count: 1)),
        'group:bucket:rt:medium',
      );
      expect(
        resolveTopicGroupSectionStyleKey(makeSection(id: 'rt:light', count: 5)),
        'group:bucket:rt:light',
      );
      expect(
        resolveTopicGroupSectionStyleKey(makeSection(id: 'wc:small', count: 2)),
        'group:standard',
      );
      expect(
        resolveTopicGroupSectionStyleKey(makeSection(id: 'wc:single', count: 1)),
        'group:standard',
      );
      expect(
        resolveTopicGroupSectionStyleKey(
          makeSection(
            id: 'tier:standard',
            kind: TopicHubGroupSectionKind.standard,
            count: 2,
          ),
        ),
        'group:standard',
      );
      expect(
        resolveTopicGroupSectionStyleKey(
          makeSection(
            id: 'src:eh:female',
            kind: TopicHubGroupSectionKind.sourceCategory,
            styleId: 'group:source_category',
            count: 2,
          ),
        ),
        'group:source_category',
      );
    });

    test('resolveTopicGroupSectionStyleOverride prefers bucket key over shared', () {
      final sec = makeSection(id: 'rt:medium', count: 1);
      expect(
        resolveTopicGroupSectionStyleOverride(const TopicScopeConfig(), sec),
        isNull,
      );
      final sharedScope = const TopicScopeConfig(
        sectionStyleById: {'group:standard': TopicHubCardStyle.detailedList},
      );
      expect(
        resolveTopicGroupSectionStyleOverride(sharedScope, sec),
        TopicHubCardStyle.detailedList,
      );
      final bothScope = const TopicScopeConfig(
        sectionStyleById: {
          'group:standard': TopicHubCardStyle.detailedList,
          'group:bucket:rt:medium': TopicHubCardStyle.verticalSliceStrip,
        },
      );
      expect(
        resolveTopicGroupSectionStyleOverride(bothScope, sec),
        TopicHubCardStyle.verticalSliceStrip,
      );
      expect(
        resolveTopicGroupSectionStyleOverride(
          bothScope,
          makeSection(id: 'rt:light', count: 3),
        ),
        TopicHubCardStyle.detailedList,
      );
    });

    test('resolveSparseSectionAutoStyle decision matrix', () {
      final one = makeSection(id: 'rt:medium', count: 1);
      final two = makeSection(id: 'rt:medium', count: 2);
      final three = makeSection(id: 'rt:medium', count: 3);

      // 1 card: 1 or 3 covers -> slanted; 4+ covers -> vertical slice strip.
      expect(
        resolveSparseSectionAutoStyle(
          section: one,
          baseStyle: TopicHubCardStyle.grid,
          normalColumns: 3,
          maxPreviewCovers: 1,
          autoAdaptEnabled: true,
          hasExplicitSectionOverride: false,
        ),
        TopicHubCardStyle.magazineSlanted,
      );
      expect(
        resolveSparseSectionAutoStyle(
          section: one,
          baseStyle: TopicHubCardStyle.immersiveGrid,
          normalColumns: 3,
          maxPreviewCovers: 3,
          autoAdaptEnabled: true,
          hasExplicitSectionOverride: false,
        ),
        TopicHubCardStyle.magazineSlanted,
      );
      expect(
        resolveSparseSectionAutoStyle(
          section: one,
          baseStyle: TopicHubCardStyle.grid,
          normalColumns: 3,
          maxPreviewCovers: 4,
          autoAdaptEnabled: true,
          hasExplicitSectionOverride: false,
        ),
        TopicHubCardStyle.verticalSliceStrip,
      );

      // 2 cards: triggers at 4 cols, not at 2 cols.
      expect(
        resolveSparseSectionAutoStyle(
          section: two,
          baseStyle: TopicHubCardStyle.grid,
          normalColumns: 4,
          maxPreviewCovers: 2,
          autoAdaptEnabled: true,
          hasExplicitSectionOverride: false,
        ),
        TopicHubCardStyle.magazineSlanted,
      );
      expect(
        resolveSparseSectionAutoStyle(
          section: two,
          baseStyle: TopicHubCardStyle.grid,
          normalColumns: 2,
          maxPreviewCovers: 2,
          autoAdaptEnabled: true,
          hasExplicitSectionOverride: false,
        ),
        isNull,
      );

      // 3+ cards never trigger.
      expect(
        resolveSparseSectionAutoStyle(
          section: three,
          baseStyle: TopicHubCardStyle.grid,
          normalColumns: 5,
          maxPreviewCovers: 4,
          autoAdaptEnabled: true,
          hasExplicitSectionOverride: false,
        ),
        isNull,
      );

      // Disabled or explicit override never trigger.
      expect(
        resolveSparseSectionAutoStyle(
          section: one,
          baseStyle: TopicHubCardStyle.grid,
          normalColumns: 3,
          maxPreviewCovers: 3,
          autoAdaptEnabled: false,
          hasExplicitSectionOverride: false,
        ),
        isNull,
      );
      expect(
        resolveSparseSectionAutoStyle(
          section: one,
          baseStyle: TopicHubCardStyle.grid,
          normalColumns: 3,
          maxPreviewCovers: 3,
          autoAdaptEnabled: true,
          hasExplicitSectionOverride: true,
        ),
        isNull,
      );

      // Excluded kinds and non-blankable base styles never trigger.
      for (final kind in [
        TopicHubGroupSectionKind.longTail,
        TopicHubGroupSectionKind.flat,
        TopicHubGroupSectionKind.compactShowcase,
        TopicHubGroupSectionKind.featured,
      ]) {
        expect(
          resolveSparseSectionAutoStyle(
            section: makeSection(id: 's', kind: kind, count: 1),
            baseStyle: TopicHubCardStyle.grid,
            normalColumns: 3,
            maxPreviewCovers: 3,
            autoAdaptEnabled: true,
            hasExplicitSectionOverride: false,
          ),
          isNull,
          reason: 'kind=$kind',
        );
      }
      for (final id in ['wc:small', 'wc:single']) {
        expect(
          resolveSparseSectionAutoStyle(
            section: makeSection(id: id, count: 1),
            baseStyle: TopicHubCardStyle.grid,
            normalColumns: 3,
            maxPreviewCovers: 3,
            autoAdaptEnabled: true,
            hasExplicitSectionOverride: false,
          ),
          isNull,
          reason: 'id=$id',
        );
      }
      for (final style in [
        TopicHubCardStyle.bannerStrip,
        TopicHubCardStyle.magazineSlanted,
        TopicHubCardStyle.verticalSliceStrip,
        TopicHubCardStyle.timeline,
      ]) {
        expect(
          resolveSparseSectionAutoStyle(
            section: one,
            baseStyle: style,
            normalColumns: 3,
            maxPreviewCovers: 3,
            autoAdaptEnabled: true,
            hasExplicitSectionOverride: false,
          ),
          isNull,
          reason: 'style=$style',
        );
      }
    });
  });

  testWidgets(
    'rt:medium (1 card) fills width as slanted card on 380dp & 768dp while rt:light stays multi-col, and style button overrides rt:medium independently',
    (tester) async {
      final snap = _tagSnapshot(_med1Light8(medCovers: 3));
      for (final width in [380.0, 768.0]) {
        final repo = TopicRepository(
          settings: {
            topicScopeConfigPrefsKey: const TopicScopeConfig(
              hubGroupingMode: TopicHubGroupingMode.byReadTime,
              hubCardStyle: TopicHubCardStyle.grid,
              hubCardSize: TopicHubCardSize.standard,
              hubAutoStyleByGroup: true,
            ).toJson(),
          },
          onSave: () {},
        );
        await _pumpTagHub(tester, repo: repo, snapshot: snap, width: width);

        final innerWidth = width - 24.0;
        final medCard = find.byKey(
          const ValueKey('topic_album_auto:tag:eh:genre:med0'),
        );
        final lightCard = find.byKey(
          const ValueKey('topic_album_auto:tag:eh:genre:light0'),
        );
        expect(medCard, findsOneWidget);
        expect(lightCard, findsOneWidget);

        // rt:medium fills row width as slanted strip.
        final medWidth = tester.getSize(medCard).width;
        expect(
          medWidth,
          greaterThanOrEqualTo(innerWidth - 4),
          reason: 'width=$width medWidth=$medWidth',
        );
        expect(
          find.descendant(
            of: medCard,
            matching: find.byType(MagazineSlantedCoverStrip),
          ),
          findsOneWidget,
          reason: 'width=$width',
        );

        // rt:light stays multi-column grid unaffected.
        final lightWidthInitial = tester.getSize(lightCard).width;
        expect(
          lightWidthInitial,
          lessThan(innerWidth * 0.6),
          reason: 'width=$width lightWidth=$lightWidthInitial',
        );

        // Independent style button switches only rt:medium to verticalSliceStrip.
        final styleBtn = find.byKey(
          const ValueKey('topic_section_style_group:bucket:rt:medium'),
        );
        expect(styleBtn, findsOneWidget);
        await tester.tap(styleBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('topic_section_style_opt_verticalSliceStrip')),
        );
        await tester.pumpAndSettle();

        expect(
          repo.loadScope().sectionStyleById['group:bucket:rt:medium'],
          TopicHubCardStyle.verticalSliceStrip,
        );
        expect(
          find.descendant(
            of: medCard,
            matching: find.byType(TopicVerticalSliceStrip),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSize(lightCard).width,
          closeTo(lightWidthInitial, 1.0),
        );

        // Switch rt:medium to grid, rt:light remains untouched.
        await tester.tap(styleBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('topic_section_style_opt_grid')),
        );
        await tester.pumpAndSettle();
        expect(
          repo.loadScope().sectionStyleById['group:bucket:rt:medium'],
          TopicHubCardStyle.grid,
        );
        expect(
          find.descendant(
            of: medCard,
            matching: find.byType(TopicVerticalSliceStrip),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: medCard,
            matching: find.byType(MagazineSlantedCoverStrip),
          ),
          findsNothing,
        );
        expect(
          tester.getSize(lightCard).width,
          closeTo(lightWidthInitial, 1.0),
        );

        // Restore default -> removes key and reverts to auto slanted full-width.
        await tester.tap(styleBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('topic_section_style_opt_default')),
        );
        await tester.pumpAndSettle();
        expect(
          repo.loadScope().sectionStyleById.containsKey('group:bucket:rt:medium'),
          isFalse,
        );
        expect(
          tester.getSize(medCard).width,
          greaterThanOrEqualTo(innerWidth - 4),
        );
        expect(
          find.descendant(
            of: medCard,
            matching: find.byType(MagazineSlantedCoverStrip),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);
      }
      await _flushTimers(tester);
    },
  );

  testWidgets('Bento preset fills sparse 4-cover rt:medium as full-width vertical slices', (
    tester,
  ) async {
    final snap = _tagSnapshot(_med1Light8(medCovers: 4));
    final repo = TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: const TopicScopeConfig(
          hubGroupingMode: TopicHubGroupingMode.byReadTime,
          hubVisualPreset: TopicHubVisualPreset.bento,
          hubCardStyle: TopicHubCardStyle.grid,
          hubCardSize: TopicHubCardSize.standard,
        ).toJson(),
      },
      onSave: () {},
    );
    await _pumpTagHub(tester, repo: repo, snapshot: snap, width: 768);
    final medCard = find.byKey(
      const ValueKey('topic_album_auto:tag:eh:genre:med0'),
    );
    expect(medCard, findsOneWidget);
    expect(tester.getSize(medCard).width, greaterThanOrEqualTo(768 - 24 - 4));
    expect(
      find.descendant(
        of: medCard,
        matching: find.byType(TopicVerticalSliceStrip),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_section_style_group:bucket:rt:medium')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(BackdropFilter), findsNothing);
    await _flushTimers(tester);
  });

  testWidgets('sparse auto fill responsive matrix: zero overflow, ErrorWidget, BackdropFilter', (
    tester,
  ) async {
    final snap = _tagSnapshot(_med1Light8(medCovers: 3));
    for (final width in [320.0, 380.0, 768.0, 1024.0]) {
      for (final scale in [1.0, 1.3]) {
        final repo = TopicRepository(
          settings: {
            topicScopeConfigPrefsKey: const TopicScopeConfig(
              hubGroupingMode: TopicHubGroupingMode.byReadTime,
              hubCardStyle: TopicHubCardStyle.grid,
              hubCardSize: TopicHubCardSize.standard,
              hubAutoStyleByGroup: true,
            ).toJson(),
          },
          onSave: () {},
        );
        await _pumpTagHub(
          tester,
          repo: repo,
          snapshot: snap,
          width: width,
          textScale: scale,
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'width=$width scale=$scale',
        );
        expect(
          find.byType(ErrorWidget),
          findsNothing,
          reason: 'width=$width scale=$scale',
        );
        expect(
          find.byType(BackdropFilter),
          findsNothing,
          reason: 'width=$width scale=$scale',
        );
      }
    }
    await _flushTimers(tester);
  });
}
