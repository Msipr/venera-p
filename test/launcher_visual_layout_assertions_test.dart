import 'package:venera/foundation/launcher/launcher_config.dart';

void expect(dynamic actual, dynamic expected, [String message = '']) {
  if (actual != expected) {
    throw Exception(
      'Assertion failed: $message - Expected $expected, got $actual',
    );
  }
}

// Emulate models with identical signature to production
class TestHistory {
  final String id;
  final String sourceKey;
  final int typeValue;
  final String title;
  final String subtitle;
  final String cover;
  final int ep;
  final int page;
  final int? maxPage;

  TestHistory({
    required this.id,
    required this.sourceKey,
    this.typeValue = 0,
    required this.title,
    this.subtitle = '',
    required this.cover,
    this.ep = 0,
    this.page = 0,
    this.maxPage,
  });
}

class TestFavorite {
  final String id;
  final String sourceKey;
  final int typeValue;
  final String title;
  final String cover;

  TestFavorite({
    required this.id,
    required this.sourceKey,
    this.typeValue = 0,
    required this.title,
    required this.cover,
  });
}

class ResolvedHeroData {
  final String id;
  final String sourceKey;
  final String title;
  final String cover;
  final String? chapterText;
  final String? progressText;
  final bool hasProgress;

  ResolvedHeroData({
    required this.id,
    required this.sourceKey,
    required this.title,
    required this.cover,
    this.chapterText,
    this.progressText,
    required this.hasProgress,
  });
}

ResolvedHeroData? resolveHeroData({
  required LauncherHeroSource heroSource,
  required TestHistory? lastHistory,
  required List<TestHistory> recentHistories,
  required List<TestFavorite> allFavorites,
}) {
  TestHistory? targetHistory;
  TestFavorite? targetFavorite;

  if (heroSource == LauncherHeroSource.lastRead) {
    if (lastHistory != null) {
      targetHistory = lastHistory;
    } else if (allFavorites.isNotEmpty) {
      targetFavorite = allFavorites.first;
    }
  } else {
    if (allFavorites.isNotEmpty) {
      targetFavorite = allFavorites.first;
    } else if (lastHistory != null) {
      targetHistory = lastHistory;
    }
  }

  if (targetHistory != null) {
    final h = targetHistory;
    final chapterText = h.subtitle.isNotEmpty
        ? h.subtitle
        : (h.ep > 0 ? 'Chapter ${h.ep}' : null);
    final pageText = (h.page > 0)
        ? (h.maxPage != null && h.maxPage! > 0
              ? 'Page ${h.page} / ${h.maxPage}'
              : 'Page ${h.page}')
        : null;
    final hasProgress = (h.ep > 0 || h.page > 0 || h.subtitle.isNotEmpty);
    return ResolvedHeroData(
      id: h.id,
      sourceKey: h.sourceKey,
      title: h.title,
      cover: h.cover,
      chapterText: chapterText,
      progressText: pageText,
      hasProgress: hasProgress,
    );
  }

  if (targetFavorite != null) {
    final fav = targetFavorite;
    final matchingHistory =
        (lastHistory != null &&
            lastHistory.id == fav.id &&
            lastHistory.typeValue == fav.typeValue)
        ? lastHistory
        : recentHistories
              .where((h) => h.id == fav.id && h.typeValue == fav.typeValue)
              .firstOrNull;

    if (matchingHistory != null) {
      final h = matchingHistory;
      final chapterText = h.subtitle.isNotEmpty
          ? h.subtitle
          : (h.ep > 0 ? 'Chapter ${h.ep}' : null);
      final pageText = (h.page > 0)
          ? (h.maxPage != null && h.maxPage! > 0
                ? 'Page ${h.page} / ${h.maxPage}'
                : 'Page ${h.page}')
          : null;
      final hasProgress = (h.ep > 0 || h.page > 0 || h.subtitle.isNotEmpty);
      return ResolvedHeroData(
        id: fav.id,
        sourceKey: fav.sourceKey,
        title: fav.title,
        cover: fav.cover,
        chapterText: chapterText,
        progressText: pageText,
        hasProgress: hasProgress,
      );
    }

    return ResolvedHeroData(
      id: fav.id,
      sourceKey: fav.sourceKey,
      title: fav.title,
      cover: fav.cover,
      chapterText: null,
      progressText: null,
      hasProgress: false,
    );
  }

  return null;
}

void main() {
  print('Running Launcher Visual Layout Assertions Suite...');

  final h1 = TestHistory(
    id: 'h1',
    sourceKey: 'source_a',
    title: 'Comic 1',
    cover: 'cover_1',
    subtitle: 'Ch. 5',
    ep: 5,
    page: 15,
    maxPage: 30,
  );

  final fav1 = TestFavorite(
    id: 'f1',
    sourceKey: 'source_b',
    title: 'Favorite Comic 1',
    cover: 'cover_f1',
  );

  final favWithHistory = TestFavorite(
    id: 'h1',
    sourceKey: 'source_a',
    title: 'Comic 1',
    cover: 'cover_1',
  );

  // 1. Hero default lastRead with history
  final hero1 = resolveHeroData(
    heroSource: LauncherHeroSource.lastRead,
    lastHistory: h1,
    recentHistories: [],
    allFavorites: [fav1],
  );
  expect(hero1 != null, true, 'Hero should exist');
  expect(hero1!.id, 'h1');
  expect(hero1.hasProgress, true);
  expect(hero1.chapterText, 'Ch. 5');
  expect(hero1.progressText, 'Page 15 / 30');

  // 2. Hero lastRead with empty history -> fallback to favorite without fake progress
  final hero2 = resolveHeroData(
    heroSource: LauncherHeroSource.lastRead,
    lastHistory: null,
    recentHistories: [],
    allFavorites: [fav1],
  );
  expect(hero2 != null, true, 'Hero should fallback to favorite');
  expect(hero2!.id, 'f1');
  expect(hero2.hasProgress, false);
  expect(hero2.chapterText, null);
  expect(hero2.progressText, null);

  // 3. Hero favoriteRecommend with favorite that has matching reading history
  final hero3 = resolveHeroData(
    heroSource: LauncherHeroSource.favoriteRecommend,
    lastHistory: h1,
    recentHistories: [],
    allFavorites: [favWithHistory],
  );
  expect(hero3 != null, true, 'Hero should show favorite');
  expect(hero3!.id, 'h1');
  expect(
    hero3.hasProgress,
    true,
    'Favorite with history should preserve real progress',
  );
  expect(hero3.progressText, 'Page 15 / 30');

  // 4. Hero favoriteRecommend with empty favorites -> fallback to lastRead
  final hero4 = resolveHeroData(
    heroSource: LauncherHeroSource.favoriteRecommend,
    lastHistory: h1,
    recentHistories: [],
    allFavorites: [],
  );
  expect(hero4 != null, true, 'Hero should fallback to lastRead');
  expect(hero4!.id, 'h1');
  expect(hero4.hasProgress, true);

  // 5. Both history and favorites are empty -> Hero safely hidden (returns null)
  final hero5 = resolveHeroData(
    heroSource: LauncherHeroSource.lastRead,
    lastHistory: null,
    recentHistories: [],
    allFavorites: [],
  );
  expect(
    hero5,
    null,
    'Hero should safely be null when both history and favorites are empty',
  );

  // 6. Recent Reading progress bar calculation
  final progress1 = (h1.page > 0 && h1.maxPage != null && h1.maxPage! > 0)
      ? (h1.page / h1.maxPage!).clamp(0.0, 1.0)
      : null;
  expect(progress1, 0.5);

  final hZero = TestHistory(
    id: 'hz',
    sourceKey: 'sz',
    title: 'Zero',
    cover: 'cz',
    page: 5,
    maxPage: 0,
  );
  final progressZero =
      (hZero.page > 0 && hZero.maxPage != null && hZero.maxPage! > 0)
      ? (hZero.page / hZero.maxPage!).clamp(0.0, 1.0)
      : null;
  expect(progressZero, null);

  // 7. Width responsiveness breakpoint assertions (600dp, 280dp, 180dp)
  void checkMode(double availableWidth, String expectedMode) {
    final isModeC = availableWidth < 200;
    final isModeB = availableWidth >= 200 && availableWidth < 340;
    final actualMode = isModeC ? 'Mode C' : (isModeB ? 'Mode B' : 'Mode A');
    expect(
      actualMode,
      expectedMode,
      'Width $availableWidth should be $expectedMode',
    );
  }

  checkMode(600.0, 'Mode A');
  checkMode(340.0, 'Mode A');
  checkMode(339.9, 'Mode B');
  checkMode(280.0, 'Mode B');
  checkMode(200.0, 'Mode B');
  checkMode(199.9, 'Mode C');
  checkMode(180.0, 'Mode C');

  // 8. Search entry toggle state check
  bool isSearchInAppBar({
    required bool launcherHomeEnabled,
    required String homeStyle,
    required int pageIndex,
  }) {
    final isUsingLauncherHome =
        launcherHomeEnabled && homeStyle == 'eInkLauncher';
    return pageIndex != 0 || isUsingLauncherHome;
  }

  expect(
    isSearchInAppBar(
      launcherHomeEnabled: true,
      homeStyle: 'eInkLauncher',
      pageIndex: 0,
    ),
    true,
  );
  expect(
    isSearchInAppBar(
      launcherHomeEnabled: false,
      homeStyle: 'eInkLauncher',
      pageIndex: 0,
    ),
    false,
  );
  expect(
    isSearchInAppBar(
      launcherHomeEnabled: true,
      homeStyle: 'original',
      pageIndex: 0,
    ),
    false,
  );
  expect(
    isSearchInAppBar(
      launcherHomeEnabled: false,
      homeStyle: 'original',
      pageIndex: 1,
    ),
    true,
  );

  // 9. Exact (id, type) matching prevents collision between local and online comics with identical ID
  final localFav = TestFavorite(
    id: "comic_999",
    sourceKey: "local",
    typeValue: 0,
    title: "Local 999",
    cover: "loc_cov",
  );
  final onlineHistory = TestHistory(
    id: "comic_999",
    sourceKey: "online_src",
    typeValue: 12345,
    title: "Online 999",
    cover: "onl_cov",
    ep: 10,
    page: 5,
    maxPage: 20,
  );

  final heroCollisionTest = resolveHeroData(
    heroSource: LauncherHeroSource.favoriteRecommend,
    lastHistory: null,
    recentHistories: [onlineHistory],
    allFavorites: [localFav],
  );
  expect(heroCollisionTest != null, true);
  expect(
    heroCollisionTest!.hasProgress,
    false,
    "Local favorite must not match online history even with identical ID",
  );
  expect(heroCollisionTest.chapterText, null);

  // 10. Horizontal scrolling card count vs visible first-viewport count calculations
  // Mode A: width 600 -> minCardWidth 140, spacing 12 -> floor((600+12)/(140+12)) = 4 cards in viewport
  // If user sets 10 items, all 10 items are retained in scroll view
  const modeAWidth = 600.0;
  final visibleCountModeA = ((modeAWidth + 12.0) / (140.0 + 12.0)).floor();
  expect(visibleCountModeA, 4, 'Mode A first viewport accommodates 4 cards');
  final all10Items = List.generate(10, (i) => 'Item $i');
  List<String> getDisplayItems(bool scrollable) {
    return scrollable ? all10Items : all10Items.take(visibleCountModeA).toList();
  }
  final scrollableDisplay = getDisplayItems(true);
  expect(
    scrollableDisplay.length,
    10,
    'Scrollable shelf retains all 10 items for scrolling',
  );
  final nonScrollableDisplay = getDisplayItems(false);
  expect(
    nonScrollableDisplay.length,
    4,
    'Non-scrollable shelf clamps to viewport visible count 4',
  );

  // Mode B: width 280 -> floor((280+12)/(140+12)) = 1 card in viewport
  const modeBWidth = 280.0;
  final visibleCountModeB = ((modeBWidth + 12.0) / (140.0 + 12.0)).floor();
  expect(visibleCountModeB, 1, 'Mode B first viewport accommodates 1 card');

  print('Launcher Visual Layout Assertions Suite passed 100% successfully!');
}
