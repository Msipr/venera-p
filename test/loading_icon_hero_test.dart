import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/custom_icon.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/custom_icons.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/theme_system.dart';
import 'package:venera/pages/launcher_home_page.dart';

FavoriteItem fav(String id, String time) {
  final f = FavoriteItem(
    id: id,
    name: 'Comic $id',
    coverPath: '',
    author: '',
    type: ComicType.local,
    tags: const [],
  );
  f.time = time;
  return f;
}

void main() {
  group('custom loading icon', () {
    test('defaults preserve image mode, pulse, clamped size', () {
      final c = ThemeSystemConfig();
      expect(c.loadingDisplayMode, LoadingDisplayMode.image);
      expect(c.loadingIconAnimation, LoadingIconAnimation.pulse);
      expect(ThemeSystemConfig(loadingIconSize: 999).loadingIconSize, 160);
      expect(ThemeSystemConfig(loadingIconSize: 1).loadingIconSize, 24);
    });

    test('mode/animation/size roundtrip and corrupt fallback', () {
      final c = ThemeSystemConfig(
        loadingDisplayMode: LoadingDisplayMode.icon,
        loadingIconAnimation: LoadingIconAnimation.spin,
        loadingIconSize: 96,
      );
      final back = ThemeSystemConfig.fromMap(c.toMap());
      expect(back.loadingDisplayMode, LoadingDisplayMode.icon);
      expect(back.loadingIconAnimation, LoadingIconAnimation.spin);
      expect(back.loadingIconSize, 96);
      final bad = ThemeSystemConfig.fromMap({
        'loadingDisplayMode': 'nope',
        'loadingIconAnimation': 42,
      });
      expect(bad.loadingDisplayMode, LoadingDisplayMode.image);
      expect(bad.loadingIconAnimation, LoadingIconAnimation.pulse);
    });

    test('loading slot is assignable with its own scope', () {
      expect(isCustomIconSlot('loading'), isTrue);
      expect(customIconSlotScope('loading'), IconSchemeScope.loading);
      final cfg = const CustomIconsConfig().withSlot(
        'loading',
        const CustomIconSpec(kind: CustomIconKind.emoji, value: '🌸'),
      );
      expect(cfg.specFor('loading')?.value, '🌸');
      final scoped = cfg.saveSchemeAs('L', scope: IconSchemeScope.loading);
      expect(scoped.schemes.single.icons.keys, contains('loading'));
    });
  });

  group('core reading hero sources', () {
    test('config defaults: last read, carousel auto off, ken burns off', () {
      const c = LauncherHomeConfig();
      expect(c.heroSource, LauncherHeroSource.lastRead);
      expect(c.heroCarouselAuto, isFalse);
      expect(c.heroKenBurns, isFalse);
      final back = LauncherHomeConfig.fromJson(
        c
            .copyWith(
              heroSource: LauncherHeroSource.randomFavorites,
              heroKenBurns: true,
            )
            .toJson(),
      );
      expect(back.heroSource, LauncherHeroSource.randomFavorites);
      expect(back.heroKenBurns, isTrue);
    });

    test('recent favorites: newest first across groups', () {
      final list = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.recentFavoriteGroups,
        allFavorites: [
          fav('a1', '2026-01-01'),
          fav('a2', '2026-01-03'),
          fav('b1', '2026-01-05'),
        ],
        favoriteGroups: {
          'A': [fav('a1', '2026-01-01'), fav('a2', '2026-01-03')],
          'B': [fav('b1', '2026-01-05')],
        },
      );
      expect(list.map((e) => e.id), ['b1', 'a2', 'a1']);
      expect(list.map((e) => e.groupName), ['B', 'A', 'A']);
    });

    test('random favorites: seeded shuffle, count limit, stable', () {
      final all = [for (var i = 0; i < 8; i++) fav('$i', '2026-01-0$i')];
      final a = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomFavorites,
        allFavorites: all,
        count: 3,
        randomSeed: 7,
      );
      final b = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomFavorites,
        allFavorites: all,
        count: 3,
        randomSeed: 7,
      );
      expect(a.length, 3);
      expect(a.map((e) => e.id), b.map((e) => e.id));
      expect(a.map((e) => e.id).toSet().length, 3);
    });
  });

  testWidgets('imported GIF loading icon validates and renders', (t) async {
    final dir = Directory.systemTemp.createTempSync('loading_gif');
    addTearDown(() => dir.deleteSync(recursive: true));
    // 1x1 transparent GIF.
    final gif = File('${dir.path}/spin.gif')
      ..writeAsBytesSync([
        0x47,
        0x49,
        0x46,
        0x38,
        0x39,
        0x61,
        0x01,
        0x00,
        0x01,
        0x00,
        0x80,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x21,
        0xF9,
        0x04,
        0x01,
        0x00,
        0x00,
        0x00,
        0x00,
        0x2C,
        0x00,
        0x00,
        0x00,
        0x00,
        0x01,
        0x00,
        0x01,
        0x00,
        0x00,
        0x02,
        0x02,
        0x44,
        0x01,
        0x00,
        0x3B,
      ]);
    final bad = File('${dir.path}/bad.gif')..writeAsStringSync('not a gif');
    final valid = await t.runAsync(() async => [
      await isValidIconImageFile(gif.path),
      await isValidIconImageFile(bad.path),
    ]);
    expect(valid, [isTrue, isFalse]);
    final cfg = const CustomIconsConfig().withSlot(
      'loading',
      CustomIconSpec(kind: CustomIconKind.image, value: gif.path),
    );
    expect(customIconSpecRenderable(cfg.specFor('loading')), isTrue);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomSlotIcon(
            slot: 'loading',
            fallback: Icons.hourglass_empty,
            size: 72,
            config: cfg,
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
