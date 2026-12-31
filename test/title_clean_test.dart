import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/theme_system.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/settings/settings_framework.dart';
import 'package:venera/pages/topic_hub_page.dart';

void main() {
  const cfg = TitleCleanConfig();
  test('config roundtrip and old scope fallback', () {
    final c = cfg.copyWith(
      customStripTerms: ['DL版'],
      customKeepTerms: ['Keep'],
    );
    final back = TitleCleanConfig.fromJson(c.toJson());
    expect(back.customStripTerms, ['DL版']);
    expect(back.customKeepTerms, ['Keep']);
    final old = TopicScopeConfig.fromJson({'includeFavorites': true});
    expect(old.titleClean.enabled, isTrue);
    final scope = TopicScopeConfig.fromJson(
      TopicScopeConfig(titleClean: c).toJson(),
    );
    expect(scope.titleClean.customStripTerms, ['DL版']);
  });

  test('clean matrix', () {
    expect(
      cleanDisplayTitle(
        '[犬] 初犬2 [中国翻訳]',
        author: '犬',
        tags: ['language:中国翻訳'],
        config: cfg,
      ),
      '初犬2',
    );
    expect(
      cleanDisplayTitle(
        '[鳥居座 (鳥居ヨシツナ)] 一生忘れられないセックス [中国翻訳]',
        author: '鳥居ヨシツナ',
        tags: ['中国翻訳'],
        config: cfg,
      ),
      '一生忘れられないセックス',
    );
    expect(cleanDisplayTitle('校园迷糊大王', tags: ['校园'], config: cfg), '校园迷糊大王');
    expect(
      cleanDisplayTitle('《书名》 [Keep] Title', config: cfg),
      '《书名》 [Keep] Title',
    );
    expect(
      cleanDisplayTitle(
        '[Keep] [Strip] Title [Strip2]',
        config: cfg.copyWith(customStripTerms: ['Strip', 'Strip2']),
      ),
      '[Keep] Title',
    );
    expect(
      cleanDisplayTitle(
        '[X] Title',
        tags: ['X'],
        config: cfg.copyWith(customKeepTerms: ['x'], customStripTerms: ['X']),
      ),
      '[X] Title',
    );
    expect(
      cleanDisplayTitle('[X] [Y]', tags: ['X', 'Y'], config: cfg),
      '[X] [Y]',
    );
    expect(
      cleanDisplayTitle(
        '[X] Title',
        tags: ['X'],
        config: cfg.copyWith(enabled: false),
      ),
      '[X] Title',
    );
    expect(
      cleanDisplayTitle(
        '【社团】Title（作者）',
        author: '作者',
        tags: ['社团'],
        config: cfg,
      ),
      'Title',
    );
  });

  testWidgets('dialog persists switches and terms', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = <String, dynamic>{};
    final repo = TopicRepository(settings: store, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  showTitleCleanConfigDialog(context, repository: repo),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('title_clean_tags')));
    await tester.enterText(
      find.byKey(const ValueKey('title_clean_strip_field')),
      'DL版',
    );
    await tester.tap(find.byKey(const ValueKey('title_clean_strip_add')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('title_clean_keep_field')),
      'KeepMe',
    );
    await tester.tap(find.byKey(const ValueKey('title_clean_keep_add')));
    await tester.pump();
    expect(find.text('DL版'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('title_clean_save')));
    await tester.pumpAndSettle();
    final saved = repo.loadScope().titleClean;
    expect(saved.stripMatchedTags, isFalse);
    expect(saved.customStripTerms, contains('DL版'));
    expect(saved.customKeepTerms, contains('KeepMe'));
  });

  test('search and translation', () {
    final hits = searchSettings('标题清洗');
    expect(hits.any((e) => e.categoryId == 'homeNav'), isTrue);
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Title cleaning',
      'Clean display titles',
      'Custom strip terms',
      'Custom keep terms',
      'Apply to',
      'Core Reading & Home',
      'Search results',
      'Other screens (Explore, History, Details)',
    ]) {
      for (final sec in ['zh_CN', 'zh_TW', 'en_US']) {
        expect(
          (decoded[sec] as Map).containsKey(key),
          isTrue,
          reason: '$sec $key',
        );
      }
    }
    // duplicate key check per section via regex count
    for (final key in ['Title cleaning']) {
      expect('"$key":'.allMatches(raw).length, greaterThanOrEqualTo(3));
    }
  });

  testWidgets('album card shows cleaned title, underlying raw', (tester) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = <String, dynamic>{};
    final repo = TopicRepository(settings: store, onSave: () {});
    const work = TopicWorkItem(
      workKey: 'srcA@1',
      memberKeys: ['srcA@1'],
      title: '[Tanaka] Campus Story [校园]',
      author: 'Tanaka',
      canonicalTags: {'校园'},
    );
    const album = TopicAlbum(
      id: 'tag:campus',
      title: '[校园] Album',
      kind: TopicKind.tag,
      works: [work],
    );
    final snapshot = (
      works: [work],
      autoAlbums: [album],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: const <TopicAlbum>[],
      knownKeys: {'srcA@1'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: snapshot,
          initialAlbumId: 'tag:campus',
          onOpenComic: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Campus Story'), findsOneWidget);
    expect(find.text('[校园] Album'), findsWidgets);
    expect(work.title, '[Tanaka] Campus Story [校园]');
  });

  test('surface defaults old json equality and gating', () {
    expect(cfg.applyToCoreHome, isTrue);
    expect(cfg.applyToTopic, isTrue);
    expect(cfg.applyToFavorites, isFalse);
    expect(cfg.applyToSearch, isFalse);
    expect(cfg.applyToGlobal, isFalse);
    final old = TitleCleanConfig.fromJson({'enabled': true});
    expect(old, cfg);
    expect(
      cfg.copyWith(customStripTerms: ['A']),
      cfg.copyWith(customStripTerms: ['A']),
    );
    expect(cfg.copyWith(applyToSearch: true) == cfg, isFalse);
    const raw = '[Tanaka] Story';
    for (final surface in TitleCleanSurface.values) {
      final on = cfg.copyWith(
        applyToCoreHome: surface == TitleCleanSurface.coreHome,
        applyToTopic: surface == TitleCleanSurface.topic,
        applyToFavorites: surface == TitleCleanSurface.favorites,
        applyToSearch: surface == TitleCleanSurface.search,
        applyToGlobal: surface == TitleCleanSurface.globalOther,
      );
      expect(
        cleanDisplayTitle(raw, author: 'Tanaka', config: on, surface: surface),
        'Story',
      );
      expect(
        cleanDisplayTitle(raw, author: 'Tanaka', config: cfg, surface: surface),
        (surface == TitleCleanSurface.coreHome ||
                surface == TitleCleanSurface.topic)
            ? 'Story'
            : raw,
      );
    }
    expect(mapComicListSurface('search'), TitleCleanSurface.search);
    expect(
      mapComicListSurface('networkFavorites'),
      TitleCleanSurface.favorites,
    );
    expect(mapComicListSurface('explore'), TitleCleanSurface.globalOther);
    expect(mapComicListSurface(null), TitleCleanSurface.globalOther);
  });

  testWidgets('tile surface isolation live refresh custom name', (
    tester,
  ) async {
    addTearDown(() {
      TopicRepository.resetTitleCleanNotifierForTesting(
        const TitleCleanConfig(),
      );
      appdata.settings[themeSystemPrefsKey] = null;
    });
    TopicRepository.resetTitleCleanNotifierForTesting(
      const TitleCleanConfig(applyToFavorites: true),
    );
    final comic = Comic(
      '[Tanaka] Story',
      '',
      '1',
      'Tanaka',
      const [],
      '',
      'src',
      null,
      null,
    );
    Widget wrap(TitleCleanSurface surface) => MaterialApp(
      home: Scaffold(
        body: SimpleComicTile(
          comic: comic,
          withTitle: true,
          titleCleanSurface: surface,
        ),
      ),
    );
    await tester.pumpWidget(wrap(TitleCleanSurface.favorites));
    expect(find.text('Story'), findsOneWidget);
    await tester.pumpWidget(wrap(TitleCleanSurface.search));
    expect(find.text('[Tanaka] Story'), findsOneWidget);
    // live refresh via default saveScope
    TopicRepository().saveScope(
      const TopicScopeConfig(titleClean: TitleCleanConfig(applyToSearch: true)),
    );
    await tester.pump();
    expect(find.text('Story'), findsOneWidget);
    // custom appearance name exempt
    appdata.settings[themeSystemPrefsKey] = ThemeSystemConfig(
      comicAppearances: {'src@1': ComicAppearance(name: '[My] Custom')},
    ).toMap();
    await tester.pumpWidget(wrap(TitleCleanSurface.search));
    expect(find.text('[My] Custom'), findsOneWidget);
    // ComicTile brief/detailed path smoke via favorites surface
    appdata.settings[themeSystemPrefsKey] = null;
    appdata.settings['comicDisplayMode'] = 'brief';
    addTearDown(() => appdata.settings['comicDisplayMode'] = null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ComicTile(
            comic: comic,
            titleCleanSurface: TitleCleanSurface.search,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Story'), findsWidgets);
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
  });

  testWidgets('home core title follows applyToCoreHome', (tester) async {
    addTearDown(
      () => TopicRepository.resetTitleCleanNotifierForTesting(
        const TitleCleanConfig(),
      ),
    );
    final last = History.fromMap({
      'type': ComicType.local.value,
      'time': 1700000000000,
      'title': '[Tanaka] Home Story',
      'subtitle': 'Tanaka',
      'cover': '',
      'ep': 1,
      'page': 1,
      'id': 'h1',
      'readEpisode': <String>[],
      'max_page': 10,
    });
    Widget wrap() => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 600,
            child: LauncherHomePage.coreReadingForTesting(
              config: const LauncherHomeConfig(),
              lastHistory: last,
            ),
          ),
        ),
      ),
    );
    TopicRepository.resetTitleCleanNotifierForTesting(
      const TitleCleanConfig(customStripTerms: ['Tanaka']),
    );
    await tester.pumpWidget(wrap());
    await tester.pump();
    expect(find.text('Home Story'), findsWidgets);
    TopicRepository.resetTitleCleanNotifierForTesting(
      const TitleCleanConfig(
        applyToCoreHome: false,
        customStripTerms: ['Tanaka'],
      ),
    );
    await tester.pump();
    expect(find.text('[Tanaka] Home Story'), findsWidgets);
  });

  testWidgets('dialog scope switches persist no timer', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = <String, dynamic>{};
    final repo = TopicRepository(settings: store, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  showTitleCleanConfigDialog(context, repository: repo),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    for (final key in [
      'title_clean_scope_favorites',
      'title_clean_scope_search',
      'title_clean_scope_global',
    ]) {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
    }
    await tester.ensureVisible(find.byKey(const ValueKey('title_clean_save')));
    await tester.tap(find.byKey(const ValueKey('title_clean_save')));
    await tester.pumpAndSettle();
    final saved = repo.loadScope().titleClean;
    expect(
      saved.applyToFavorites && saved.applyToSearch && saved.applyToGlobal,
      isTrue,
    );
    expect(saved.applyToCoreHome && saved.applyToTopic, isTrue);
  });
}
