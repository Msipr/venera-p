import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TabRouter Title and ID Rules', () {
    test('formatSearchTitle returns text without prefix', () {
      expect(TabRouter.formatSearchTitle('flutter'), 'flutter');
    });

    test('formatCategoryTitle formats title with source name when source exists', () {
      final dummySource = ComicSource(
        'Test Source',
        'test_source',
        null,
        CategoryData(
          title: 'Cat',
          key: 'cat_key',
          categories: [],
          enableRankingPage: false,
        ),
        null,
        null,
        [],
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        '',
        '',
        '',
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        false,
        false,
        null,
        null,
      );
      ComicSourceManager().add(dummySource);

      expect(
        TabRouter.formatCategoryTitle('Action', 'test_source'),
        'Action · Test Source',
      );

      ComicSourceManager().remove('test_source');
    });

    test('formatCategoryTitle falls back to category name when source not found', () {
      expect(
        TabRouter.formatCategoryTitle('Action', 'non_existent_source'),
        'Action',
      );
    });
  });

  group('TabRouter Tab Creation & Activation with TabPaneController', () {
    late TabPaneController controller;

    setUp(() {
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['listResultOpenMode'] = 'newTab';
      controller = TabPaneController(name: 'test_controller');
      TabRouter.singlePaneController = controller;
    });

    tearDown(() {
      TabRouter.singlePaneController = null;
    });

    test('openAggregatedSearch creates tab with correct id and title', () {
      TabRouter.openAggregatedSearch(
        keyword: 'genshin',
      );

      expect(controller.tabs.length, 1);
      final tab = controller.tabs.first;
      expect(tab.id, 'agg_search_genshin');
      expect(tab.title, 'genshin');
    });

    test('openSearch creates tab with options in id', () {
      TabRouter.openSearch(
        text: 'honkai',
        sourceKey: 'src_1',
        options: ['opt1', 'opt2'],
      );

      expect(controller.tabs.length, 1);
      final tab = controller.tabs.first;
      expect(tab.id, 'search_src_1_honkai_opt1,opt2');
      expect(tab.title, 'honkai');
    });

    test('Calling openSearch with same id activates existing tab without duplicate creation', () {
      TabRouter.openSearch(
        text: 'honkai',
        sourceKey: 'src_1',
        options: ['opt1'],
      );

      TabRouter.openSearch(
        text: 'other',
        sourceKey: 'src_2',
      );

      expect(controller.tabs.length, 2);
      expect(controller.activeIndex, 1);

      // Call same search again
      TabRouter.openSearch(
        text: 'honkai',
        sourceKey: 'src_1',
        options: ['opt1'],
      );

      expect(controller.tabs.length, 2);
      expect(controller.activeIndex, 0);
    });

    test('openJumpTarget with search/category creates tabs', () {
      TabRouter.openJumpTarget(
        PageJumpTarget('src_1', 'search', {'text': 'test_query'}),
      );

      expect(controller.tabs.length, 1);
      expect(controller.tabs.first.id, 'search_src_1_test_query_');
    });
  });
}
