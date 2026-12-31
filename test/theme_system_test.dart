import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/theme_system.dart';

DateTime d(int month, int day) => DateTime(2026, month, day, 12);

void main() {
  group('defaults', () {
    test('default original standard, holiday auto off, static color', () {
      final config = ThemeSystemConfig();
      expect(config.preset, ThemePreset.standard);
      expect(config.holidayAutoEnabled, isFalse);
      // Default is original style even on a holiday date.
      expect(config.effectivePreset(d(12, 25)), ThemePreset.standard);
      expect(config.manualHolidayOverride, isNull);
      expect(config.colorSource, ThemeColorSource.staticColor);
      expect(config.useDynamicColor, isFalse);
      expect(config.fontScale, 1.0);
      expect(config.readerToolbarMode, ReaderToolbarColorMode.follow);
      expect(config.readerToolbarColor, isNull);
      expect(config.globalBackground.enabled, isFalse);
      expect(config.pageBackground.enabled, isFalse);
      expect(config.loadingImagePaths, isEmpty);
      expect(
        config.loadingIntervalMs,
        ThemeSystemConfig.defaultLoadingIntervalMs,
      );
      expect(config.loadingRandom, isFalse);
      expect(config.comicAppearances, isEmpty);
      expect(ThemeSystemConfig.parse(null), config);
      expect(ThemeSystemConfig.parse('corrupt'), config);
      expect(ThemeSystemConfig.parse(42), config);
    });
  });

  group('holidayForDate', () {
    test('inclusive ranges and boundaries', () {
      // Christmas Dec 20-26.
      expect(ThemeSystemConfig.holidayForDate(d(12, 19)), HolidayTheme.none);
      expect(
        ThemeSystemConfig.holidayForDate(d(12, 20)),
        HolidayTheme.christmas,
      );
      expect(
        ThemeSystemConfig.holidayForDate(d(12, 25)),
        HolidayTheme.christmas,
      );
      expect(
        ThemeSystemConfig.holidayForDate(d(12, 26)),
        HolidayTheme.christmas,
      );
      expect(ThemeSystemConfig.holidayForDate(d(12, 27)), HolidayTheme.none);
      // Halloween Oct 25-31.
      expect(ThemeSystemConfig.holidayForDate(d(10, 24)), HolidayTheme.none);
      expect(
        ThemeSystemConfig.holidayForDate(d(10, 25)),
        HolidayTheme.halloween,
      );
      expect(
        ThemeSystemConfig.holidayForDate(d(10, 31)),
        HolidayTheme.halloween,
      );
      expect(ThemeSystemConfig.holidayForDate(d(11, 1)), HolidayTheme.none);
      // New Year Dec 31-Jan 2, across the year boundary.
      expect(ThemeSystemConfig.holidayForDate(d(12, 30)), HolidayTheme.none);
      expect(ThemeSystemConfig.holidayForDate(d(12, 31)), HolidayTheme.newYear);
      expect(
        ThemeSystemConfig.holidayForDate(DateTime(2027, 1, 1)),
        HolidayTheme.newYear,
      );
      expect(
        ThemeSystemConfig.holidayForDate(DateTime(2027, 1, 2, 23, 59)),
        HolidayTheme.newYear,
      );
      expect(
        ThemeSystemConfig.holidayForDate(DateTime(2027, 1, 3)),
        HolidayTheme.none,
      );
      // Ordinary day, and time-of-day does not matter.
      expect(ThemeSystemConfig.holidayForDate(d(6, 15)), HolidayTheme.none);
      expect(
        ThemeSystemConfig.holidayForDate(DateTime(2026, 12, 25, 0, 1)),
        HolidayTheme.christmas,
      );
    });
  });

  group('holiday resolution', () {
    test('auto holiday replaces standard preset only', () {
      final config = ThemeSystemConfig(holidayAutoEnabled: true);
      expect(config.effectivePreset(d(12, 25)), ThemePreset.christmas);
      expect(config.effectivePreset(d(10, 31)), ThemePreset.halloween);
      expect(config.effectivePreset(d(12, 31)), ThemePreset.newYear);
      expect(config.effectivePreset(d(6, 15)), ThemePreset.standard);
      expect(config.resolve(d(12, 25)).holiday, HolidayTheme.christmas);
      expect(config.resolve(d(12, 25)).isHoliday, isTrue);
      expect(
        config.effectiveColors(d(12, 25)),
        themePresetColors[ThemePreset.christmas],
      );

      // Explicit accessibility / custom choices are not overridden.
      for (final preset in [
        ThemePreset.windows,
        ThemePreset.blackWhite,
        ThemePreset.whiteBlack,
        ThemePreset.eink,
        ThemePreset.darkContrast,
        ThemePreset.custom,
      ]) {
        final explicit = ThemeSystemConfig(
          preset: preset,
          holidayAutoEnabled: true,
        );
        expect(
          explicit.effectivePreset(d(12, 25)),
          preset,
          reason: '$preset must survive auto holiday',
        );
        // The date still has a holiday; it just is not applied.
        expect(explicit.effectiveHoliday(d(12, 25)), HolidayTheme.christmas);
        expect(explicit.resolve(d(12, 25)).holiday, HolidayTheme.none);
      }
    });

    test('auto off disables date holiday', () {
      final config = ThemeSystemConfig(holidayAutoEnabled: false);
      expect(config.effectiveHoliday(d(12, 25)), HolidayTheme.none);
      expect(config.effectivePreset(d(12, 25)), ThemePreset.standard);
    });

    test('manual override forces, suppresses, and beats auto-off', () {
      final forced = ThemeSystemConfig(
        preset: ThemePreset.eink,
        holidayAutoEnabled: false,
        manualHolidayOverride: HolidayTheme.halloween,
      );
      expect(forced.effectiveHoliday(d(6, 15)), HolidayTheme.halloween);
      expect(forced.effectivePreset(d(6, 15)), ThemePreset.halloween);
      expect(forced.effectivePreset(d(12, 25)), ThemePreset.halloween);

      final suppressed = ThemeSystemConfig(
        manualHolidayOverride: HolidayTheme.none,
      );
      expect(suppressed.effectiveHoliday(d(12, 25)), HolidayTheme.none);
      expect(suppressed.effectivePreset(d(12, 25)), ThemePreset.standard);

      final suppressedExplicit = ThemeSystemConfig(
        preset: ThemePreset.darkContrast,
        manualHolidayOverride: HolidayTheme.none,
      );
      expect(
        suppressedExplicit.effectivePreset(d(12, 25)),
        ThemePreset.darkContrast,
      );
    });

    test('holiday chosen as base preset stays out of season', () {
      final config = ThemeSystemConfig(preset: ThemePreset.christmas);
      expect(config.effectivePreset(d(6, 15)), ThemePreset.christmas);
      expect(config.resolve(d(6, 15)).holiday, HolidayTheme.christmas);
    });
  });

  group('presets', () {
    test('every preset has colors with readable contrast', () {
      expect(themePresetColors.keys, containsAll(ThemePreset.values));
      for (final preset in ThemePreset.values) {
        final colors = themePresetColors[preset]!;
        expect(
          themeContrastRatio(colors.text, colors.background),
          greaterThanOrEqualTo(4.5),
          reason: '$preset text/background',
        );
        expect(
          themeContrastRatio(colors.onPrimary, colors.primary),
          greaterThanOrEqualTo(4.5),
          reason: '$preset onPrimary/primary',
        );
        for (final color in [
          colors.primary,
          colors.secondary,
          colors.background,
          colors.surface,
          colors.text,
          colors.onPrimary,
        ]) {
          expect(color >> 24, 0xFF, reason: '$preset color must be opaque');
        }
      }
    });

    test('high-contrast and holiday classification + brightness', () {
      expect(
        ThemePreset.values.where((p) => p.isHighContrast),
        containsAll([
          ThemePreset.windows,
          ThemePreset.blackWhite,
          ThemePreset.whiteBlack,
          ThemePreset.eink,
          ThemePreset.darkContrast,
        ]),
      );
      expect(ThemePreset.standard.isHighContrast, isFalse);
      expect(ThemePreset.custom.isHighContrast, isFalse);
      expect(
        ThemePreset.values.where((p) => p.isHoliday),
        containsAll([
          ThemePreset.christmas,
          ThemePreset.halloween,
          ThemePreset.newYear,
        ]),
      );
      // Exact black/white anchors.
      expect(themePresetColors[ThemePreset.blackWhite]!.background, 0xFF000000);
      expect(themePresetColors[ThemePreset.blackWhite]!.text, 0xFFFFFFFF);
      expect(themePresetColors[ThemePreset.whiteBlack]!.background, 0xFFFFFFFF);
      expect(themePresetColors[ThemePreset.whiteBlack]!.text, 0xFF000000);
      expect(themePresetColors[ThemePreset.windows]!.isDark, isTrue);
      expect(themePresetColors[ThemePreset.eink]!.isDark, isFalse);
      expect(themePresetColors[ThemePreset.halloween]!.isDark, isTrue);
      expect(themePresetColors[ThemePreset.newYear]!.isDark, isTrue);
      expect(themePresetColors[ThemePreset.christmas]!.isDark, isFalse);
      // Palettes are actually distinct.
      final primaries = ThemePreset.values
          .where((p) => p != ThemePreset.custom)
          .map((p) => themePresetColors[p]!.primary)
          .toSet();
      expect(primaries.length, ThemePreset.values.length - 1);
    });

    test('contrast helpers', () {
      expect(themeContrastRatio(0xFF000000, 0xFFFFFFFF), closeTo(21, 0.01));
      expect(themeContrastRatio(0xFF123456, 0xFF123456), closeTo(1, 1e-9));
      expect(themeColorLuminance(0xFFFFFFFF), closeTo(1, 1e-9));
      expect(themeColorLuminance(0xFF000000), 0);
    });
  });

  group('dynamic color', () {
    test('opt-in, and only for the standard effective preset', () {
      final dynamic = ThemeSystemConfig(
        holidayAutoEnabled: true,
        colorSource: ThemeColorSource.dynamicColor,
      );
      expect(dynamic.useDynamicColor, isTrue);
      expect(dynamic.resolve(d(6, 15)).useDynamicColor, isTrue);
      // Holiday theme is static even when dynamic was opted into.
      expect(dynamic.resolve(d(12, 25)).useDynamicColor, isFalse);
      expect(
        dynamic.resolve(d(12, 25)).colors,
        themePresetColors[ThemePreset.christmas],
      );
      // Static fallback colors are still provided.
      expect(
        dynamic.resolve(d(6, 15)).colors,
        themePresetColors[ThemePreset.standard],
      );

      final dynamicEink = ThemeSystemConfig(
        preset: ThemePreset.eink,
        colorSource: ThemeColorSource.dynamicColor,
      );
      expect(dynamicEink.resolve(d(6, 15)).useDynamicColor, isFalse);

      expect(ThemeSystemConfig().resolve(d(6, 15)).useDynamicColor, isFalse);
    });

    test('parse canonical and alias forms', () {
      expect(
        ThemeSystemConfig.parse({'colorSource': 'dynamic'}).colorSource,
        ThemeColorSource.dynamicColor,
      );
      expect(
        ThemeSystemConfig.parse({'useDynamicColor': true}).colorSource,
        ThemeColorSource.dynamicColor,
      );
      expect(
        ThemeSystemConfig.parse({'colorSource': 'bogus'}).colorSource,
        ThemeColorSource.staticColor,
      );
      expect(
        ThemeSystemConfig(
          colorSource: ThemeColorSource.dynamicColor,
        ).toMap()['colorSource'],
        'dynamic',
      );
    });
  });

  group('custom colors', () {
    test('overlay with per-field fallback, only in custom preset', () {
      final config = ThemeSystemConfig(
        preset: ThemePreset.custom,
        customColors: ThemeCustomColors(
          primary: 0xFF112233,
          background: 0xFFEEEEEE,
        ),
      );
      final colors = config.effectiveColors(d(6, 15));
      expect(colors.primary, 0xFF112233);
      expect(colors.background, 0xFFEEEEEE);
      expect(colors.surface, 0xFFEEEEEE);
      // Unset text auto-picks readable on custom background.
      expect(colors.text, themeReadableOn(0xFFEEEEEE));

      // Stored but not applied under another preset.
      final eink = config.copyWith(preset: ThemePreset.eink);
      expect(
        eink.effectiveColors(d(6, 15)),
        themePresetColors[ThemePreset.eink],
      );
      expect(eink.customColors.primary, 0xFF112233);
    });

    test('color normalization and rejection', () {
      expect(normalizeThemeColor(0x112233), 0xFF112233);
      expect(normalizeThemeColor(0x80112233), 0x80112233);
      expect(normalizeThemeColor('#112233'), 0xFF112233);
      expect(normalizeThemeColor('0xFF112233'), 0xFF112233);
      expect(normalizeThemeColor(-1), isNull);
      expect(normalizeThemeColor(0x100000000), isNull);
      expect(normalizeThemeColor('red'), isNull);
      expect(normalizeThemeColor(null), isNull);
      expect(ThemeCustomColors(primary: -5, text: 0x000000).primary, isNull);
      expect(ThemeCustomColors(text: 0x000000).text, 0xFF000000);
    });
  });

  group('font scale', () {
    test('clamped in constructor, parse, and copyWith', () {
      expect(
        ThemeSystemConfig(fontScale: 0.1).fontScale,
        ThemeSystemConfig.minFontScale,
      );
      expect(
        ThemeSystemConfig(fontScale: 9).fontScale,
        ThemeSystemConfig.maxFontScale,
      );
      expect(ThemeSystemConfig(fontScale: double.nan).fontScale, 1.0);
      expect(ThemeSystemConfig(fontScale: double.infinity).fontScale, 1.0);
      expect(ThemeSystemConfig.parse({'fontScale': 2}).fontScale, 1.6);
      expect(ThemeSystemConfig.parse({'fontScale': 'x'}).fontScale, 1.0);
      expect(ThemeSystemConfig().copyWith(fontScale: 1.25).fontScale, 1.25);
      expect(ThemeSystemConfig().resolve(d(6, 15)).fontScale, 1.0);
    });
  });

  group('reader toolbar', () {
    test('follow uses effective primary; independent uses its color', () {
      final follow = ThemeSystemConfig(
        holidayAutoEnabled: true,
        readerToolbarColor: 0xFF010203,
      );
      expect(
        follow.resolveReaderToolbarColor(d(6, 15)),
        themePresetColors[ThemePreset.standard]!.primary,
      );
      expect(
        follow.resolveReaderToolbarColor(d(12, 25)),
        themePresetColors[ThemePreset.christmas]!.primary,
      );

      final independent = ThemeSystemConfig(
        readerToolbarMode: ReaderToolbarColorMode.independent,
        readerToolbarColor: 0x010203,
      );
      expect(independent.readerToolbarColor, 0xFF010203);
      expect(independent.resolveReaderToolbarColor(d(12, 25)), 0xFF010203);
      expect(independent.resolve(d(12, 25)).readerToolbarColor, 0xFF010203);

      // Independent without a color falls back to follow.
      final unset = ThemeSystemConfig(
        readerToolbarMode: ReaderToolbarColorMode.independent,
      );
      expect(
        unset.resolveReaderToolbarColor(d(6, 15)),
        themePresetColors[ThemePreset.standard]!.primary,
      );
    });
  });

  group('backgrounds', () {
    test('opacity/blur clamped, path cleaned, clear works', () {
      final bg = ThemeBackgroundConfig(
        path: '  /tmp/a.png ',
        opacity: 2,
        blur: 999,
      );
      expect(bg.path, '/tmp/a.png');
      expect(bg.opacity, 1.0);
      expect(bg.blur, ThemeBackgroundConfig.maxBlur);
      expect(bg.enabled, isTrue);
      expect(ThemeBackgroundConfig(path: '   ').enabled, isFalse);
      expect(ThemeBackgroundConfig(opacity: double.nan, blur: -3).opacity, 1.0);
      expect(ThemeBackgroundConfig(blur: -3).blur, 0.0);
      expect(bg.copyWith(clearPath: true).enabled, isFalse);
      expect(bg.copyWith(opacity: 0.5).opacity, 0.5);
    });

    test('global and page backgrounds are independent; parse forms', () {
      final config = ThemeSystemConfig.parse({
        'globalBackground': {'path': '/g.png', 'opacity': 0.4, 'blur': 12},
        'pageBackgroundPath': '/p.png',
        'pageBackgroundOpacity': 0.8,
        'pageBackgroundBlur': 3,
      });
      expect(config.globalBackground.path, '/g.png');
      expect(config.globalBackground.opacity, 0.4);
      expect(config.globalBackground.blur, 12);
      expect(config.pageBackground.path, '/p.png');
      expect(config.pageBackground.opacity, 0.8);
      expect(config.pageBackground.blur, 3);
      expect(ThemeBackgroundConfig.fromMap('/only.png').path, '/only.png');
      expect(ThemeBackgroundConfig.fromMap('x').path, 'x');
      expect(ThemeBackgroundConfig.fromMap(7), ThemeBackgroundConfig());
    });
  });

  group('loading images', () {
    test('paths trimmed, deduplicated, capped; interval clamped', () {
      final config = ThemeSystemConfig(
        loadingImagePaths: [' /a.png ', '/b.png', '/a.png', '', '  '],
        loadingIntervalMs: 1,
      );
      expect(config.loadingImagePaths, ['/a.png', '/b.png']);
      expect(config.loadingIntervalMs, ThemeSystemConfig.minLoadingIntervalMs);
      expect(
        ThemeSystemConfig(loadingIntervalMs: 999999).loadingIntervalMs,
        ThemeSystemConfig.maxLoadingIntervalMs,
      );
      final many = ThemeSystemConfig(
        loadingImagePaths: [for (var i = 0; i < 80; i++) '/$i.png'],
      );
      expect(many.loadingImagePaths.length, ThemeSystemConfig.maxLoadingImages);
      expect(
        ThemeSystemConfig.parse({
          'loadingIntervalSeconds': 5,
        }).loadingIntervalMs,
        5000,
      );
      expect(
        ThemeSystemConfig.parse({
          'loadingImages': ['/x.png', 3, '/y.png'],
          'randomLoadingImage': true,
        }).loadingImagePaths,
        ['/x.png', '/y.png'],
      );
    });

    test('sequential wrap, random avoids current, empty/single', () {
      final seq = ThemeSystemConfig(loadingImagePaths: ['/a', '/b', '/c']);
      expect(seq.loadingImageAt(0), '/a');
      expect(seq.loadingImageAt(3), '/a');
      expect(seq.loadingImageAt(-1), '/c');
      expect(seq.nextLoadingIndex(0), 1);
      expect(seq.nextLoadingIndex(2), 0);
      expect(seq.nextLoadingIndex(-1), 0);

      final random = ThemeSystemConfig(
        loadingImagePaths: ['/a', '/b', '/c', '/d'],
        loadingRandom: true,
      );
      final rng = math.Random(42);
      var current = 0;
      for (var i = 0; i < 50; i++) {
        final next = random.nextLoadingIndex(current, random: rng);
        expect(next, inInclusiveRange(0, 3));
        expect(next, isNot(current));
        current = next;
      }

      final empty = ThemeSystemConfig();
      expect(empty.loadingImageAt(0), isNull);
      expect(empty.nextLoadingIndex(0), -1);
      final single = ThemeSystemConfig(
        loadingImagePaths: ['/only'],
        loadingRandom: true,
      );
      expect(single.nextLoadingIndex(0, random: math.Random(1)), 0);
    });
  });

  group('comic appearances', () {
    test('key is sourceKey@id; set, replace, remove', () {
      expect(ThemeSystemConfig.comicAppearanceKey('src', '123'), 'src@123');
      var config = ThemeSystemConfig().withComicAppearance(
        'src',
        '123',
        ComicAppearance(
          name: ' My Title ',
          coverPath: '/cover.png',
          backgroundPath: '/bg.png',
        ),
      );
      final appearance = config.comicAppearanceFor('src', '123')!;
      expect(appearance.name, 'My Title');
      expect(appearance.coverPath, '/cover.png');
      expect(appearance.backgroundPath, '/bg.png');
      expect(config.comicAppearanceFor('src', 'other'), isNull);
      expect(config.comicAppearanceFor('other', '123'), isNull);

      config = config.withComicAppearance('src', '123', ComicAppearance());
      expect(config.comicAppearances, isEmpty);
      config = config.withComicAppearance(
        'src',
        '123',
        ComicAppearance(name: 'X'),
      );
      config = config.withComicAppearance('src', '123', null);
      expect(config.comicAppearances, isEmpty);
    });

    test('malformed keys and empty entries dropped on construct/parse', () {
      final config = ThemeSystemConfig(
        comicAppearances: {
          'src@1': ComicAppearance(name: 'Ok'),
          'no-at-sign': ComicAppearance(name: 'Bad'),
          '@2': ComicAppearance(name: 'Bad'),
          'src@': ComicAppearance(name: 'Bad'),
          'src@3': ComicAppearance(),
        },
      );
      expect(config.comicAppearances.keys, ['src@1']);

      final parsed = ThemeSystemConfig.parse({
        'comicAppearances': {
          'src@1': {'name': 'N', 'cover': '/c.png', 'background': '/b.png'},
          'src@2': {'coverPath': '/c2.png', 'backgroundPath': '/b2.png'},
          'bad': {'name': 'Bad'},
          'src@3': 'corrupt',
          4: {'name': 'Bad'},
        },
      });
      expect(parsed.comicAppearanceFor('src', '1')!.coverPath, '/c.png');
      expect(parsed.comicAppearanceFor('src', '1')!.backgroundPath, '/b.png');
      expect(parsed.comicAppearanceFor('src', '2')!.coverPath, '/c2.png');
      expect(parsed.comicAppearances.length, 2);
      // Canonical serialization uses cover/background keys.
      final map = parsed.toMap()['comicAppearances'] as Map;
      expect(
        (map['src@1'] as Map).keys,
        containsAll(['name', 'cover', 'background']),
      );
    });
  });

  group('serialization', () {
    ThemeSystemConfig full() => ThemeSystemConfig(
      preset: ThemePreset.custom,
      holidayAutoEnabled: false,
      manualHolidayOverride: HolidayTheme.newYear,
      colorSource: ThemeColorSource.dynamicColor,
      customColors: ThemeCustomColors(
        primary: 0xFF101010,
        background: 0xFF202020,
        text: 0xFF303030,
      ),
      fontScale: 1.3,
      readerToolbarMode: ReaderToolbarColorMode.independent,
      readerToolbarColor: 0xFF404040,
      globalBackground: ThemeBackgroundConfig(
        path: '/g.png',
        opacity: 0.5,
        blur: 8,
      ),
      pageBackground: ThemeBackgroundConfig(
        path: '/p.png',
        opacity: 0.9,
        blur: 2,
      ),
      loadingImagePaths: ['/l1.png', '/l2.png'],
      loadingIntervalMs: 4500,
      loadingRandom: true,
      comicAppearances: {
        'src@1': ComicAppearance(
          name: 'One',
          coverPath: '/c.png',
          backgroundPath: '/b.png',
        ),
        'src@2': ComicAppearance(name: 'Two'),
      },
    );

    test('full round-trip preserves equality and hash', () {
      final config = full();
      final restored = ThemeSystemConfig.parse(config.toMap());
      expect(restored, config);
      expect(restored.hashCode, config.hashCode);
      expect(ThemeSystemConfig.parse(config.encode()), config);
      // Canonical storage names.
      expect(config.toMap()['manualHolidayOverride'], 'newyear');
      expect(config.toMap()['preset'], 'custom');
      expect(config.toMap()['version'], ThemeSystemConfig.version);
      // Default config also round-trips (nulls omitted).
      expect(
        ThemeSystemConfig.parse(ThemeSystemConfig().toMap()),
        ThemeSystemConfig(),
      );
    });

    test('every preset and holiday round-trips', () {
      for (final preset in ThemePreset.values) {
        final config = ThemeSystemConfig(preset: preset);
        expect(ThemeSystemConfig.parse(config.toMap()).preset, preset);
      }
      for (final holiday in HolidayTheme.values) {
        final config = ThemeSystemConfig(manualHolidayOverride: holiday);
        expect(
          ThemeSystemConfig.parse(config.toMap()).manualHolidayOverride,
          holiday,
        );
      }
      // Accepted aliases for new year.
      expect(
        ThemeSystemConfig.parse({'preset': 'newYear'}).preset,
        ThemePreset.newYear,
      );
      expect(
        ThemeSystemConfig.parse({
          'manualHolidayOverride': 'new_year',
        }).manualHolidayOverride,
        HolidayTheme.newYear,
      );
    });

    test('corrupt fields fall back per-field, valid ones survive', () {
      final config = ThemeSystemConfig.parse({
        'preset': 'bogus',
        'holidayAutoEnabled': 'yes',
        'manualHolidayOverride': 'easter',
        'customColors': {'primary': 'nope', 'text': 0xFF000000},
        'fontScale': double.nan,
        'readerToolbarMode': 'sideways',
        'readerToolbarColor': -1,
        'globalBackground': 12,
        'loadingImagePaths': 'not-a-list',
        'loadingIntervalMs': 'soon',
        'loadingRandom': 1,
        'unknownFutureKey': {'anything': true},
      });
      expect(config.preset, ThemePreset.standard);
      expect(config.holidayAutoEnabled, isFalse);
      // Default is original style even on a holiday date.
      expect(config.effectivePreset(d(12, 25)), ThemePreset.standard);
      expect(config.manualHolidayOverride, isNull);
      expect(config.customColors.primary, isNull);
      expect(config.customColors.text, 0xFF000000);
      expect(config.fontScale, 1.0);
      expect(config.readerToolbarMode, ReaderToolbarColorMode.follow);
      expect(config.readerToolbarColor, isNull);
      expect(config.globalBackground, ThemeBackgroundConfig());
      expect(config.loadingImagePaths, isEmpty);
      expect(
        config.loadingIntervalMs,
        ThemeSystemConfig.defaultLoadingIntervalMs,
      );
      expect(config.loadingRandom, isFalse);
    });

    test('flat custom color aliases parse', () {
      final config = ThemeSystemConfig.parse({
        'customPrimaryColor': 0x112233,
        'customBackgroundColor': '#445566',
        'customTextColor': 0xFF778899,
      });
      expect(config.customColors.primary, 0xFF112233);
      expect(config.customColors.background, 0xFF445566);
      expect(config.customColors.text, 0xFF778899);
    });
  });

  group('copyWith and immutability', () {
    test('nullable fields can be set and cleared', () {
      final config = ThemeSystemConfig(
        manualHolidayOverride: HolidayTheme.christmas,
        readerToolbarColor: 0xFF111111,
      );
      final cleared = config.copyWith(
        manualHolidayOverride: null,
        readerToolbarColor: null,
      );
      expect(cleared.manualHolidayOverride, isNull);
      expect(cleared.readerToolbarColor, isNull);
      // Omitting keeps the old values.
      expect(config.copyWith().manualHolidayOverride, HolidayTheme.christmas);
      expect(config.copyWith().readerToolbarColor, 0xFF111111);
      expect(
        config
            .copyWith(manualHolidayOverride: HolidayTheme.none)
            .manualHolidayOverride,
        HolidayTheme.none,
      );
    });

    test('collections are unmodifiable copies', () {
      final paths = ['/a.png'];
      final comics = {'src@1': ComicAppearance(name: 'One')};
      final config = ThemeSystemConfig(
        loadingImagePaths: paths,
        comicAppearances: comics,
      );
      paths.add('/b.png');
      comics['src@2'] = ComicAppearance(name: 'Two');
      expect(config.loadingImagePaths, ['/a.png']);
      expect(config.comicAppearances.length, 1);
      expect(() => config.loadingImagePaths.add('/x'), throwsUnsupportedError);
      expect(
        () => config.comicAppearances['src@9'] = ComicAppearance(name: 'X'),
        throwsUnsupportedError,
      );
    });

    test('equality distinguishes fields', () {
      expect(ThemeSystemConfig(), ThemeSystemConfig());
      expect(
        ThemeSystemConfig(fontScale: 1.1),
        isNot(ThemeSystemConfig(fontScale: 1.2)),
      );
      expect(
        ThemeSystemConfig(loadingImagePaths: ['/a', '/b']),
        isNot(ThemeSystemConfig(loadingImagePaths: ['/b', '/a'])),
      );
      // Comic map equality is order-insensitive.
      expect(
        ThemeSystemConfig(
          comicAppearances: {
            'a@1': ComicAppearance(name: '1'),
            'b@2': ComicAppearance(name: '2'),
          },
        ),
        ThemeSystemConfig(
          comicAppearances: {
            'b@2': ComicAppearance(name: '2'),
            'a@1': ComicAppearance(name: '1'),
          },
        ),
      );
    });
  });

  group('eye-care presets and corrupt-prefs recovery', () {
    test('default preset is original standard, not a contrast preset', () {
      expect(ThemeSystemConfig().preset, ThemePreset.standard);
      expect(ThemeSystemConfig.parse(null).preset, ThemePreset.standard);
      expect(
        ThemeSystemConfig.parse({'preset': 'bogus'}).preset,
        ThemePreset.standard,
      );
      // A persisted non-1 font scale (the startup-crash repro) parses
      // back clamped and never throws.
      final restored = ThemeSystemConfig.parse({
        'preset': 'bogus',
        'fontScale': 1.25,
      });
      expect(restored.preset, ThemePreset.standard);
      expect(restored.fontScale, 1.25);
      expect(ThemeSystemConfig.parse({'fontScale': 'NaN'}).fontScale, 1.0);
    });

    test('eye-care presets exist, are not high-contrast, survive holiday', () {
      final eyeCare = ThemePreset.values.where((p) => p.isEyeCare).toList();
      expect(eyeCare, [
        ThemePreset.sageGreen,
        ThemePreset.warmPaper,
        ThemePreset.mistBlue,
        ThemePreset.softCharcoal,
      ]);
      for (final preset in eyeCare) {
        expect(preset.isHighContrast, isFalse, reason: '$preset');
        expect(preset.isHoliday, isFalse, reason: '$preset');
        // Explicit eye-care choice is not replaced by auto holiday.
        expect(
          ThemeSystemConfig(preset: preset).effectivePreset(d(12, 25)),
          preset,
        );
        // Soft palettes: no pure black/white background glare.
        final bg = themePresetColors[preset]!.background;
        expect(bg, isNot(0xFF000000), reason: '$preset bg');
        expect(bg, isNot(0xFFFFFFFF), reason: '$preset bg');
        expect(
          ThemeSystemConfig.parse(
            ThemeSystemConfig(preset: preset).toMap(),
          ).preset,
          preset,
        );
      }
    });

    test('all presets light/dark variants readable incl chapter buttons', () {
      for (final preset in ThemePreset.values) {
        for (final dark in [false, true]) {
          final c = themePresetColorsFor(preset, dark: dark);
          if (!preset.isHighContrast) {
            expect(c.isDark, dark, reason: '$preset dark=$dark variant');
          }
          // Chapter FilledButton.tonal = surface bg + text fg in main.
          expect(
            themeContrastRatio(c.text, c.surface),
            greaterThanOrEqualTo(4.5),
            reason: '$preset dark=$dark chapter',
          );
          expect(
            themeContrastRatio(c.text, c.background),
            greaterThanOrEqualTo(4.5),
            reason: '$preset dark=$dark bg',
          );
          expect(
            themeContrastRatio(c.onPrimary, c.primary),
            greaterThanOrEqualTo(4.5),
            reason: '$preset dark=$dark primary',
          );
          expect(
            themeContrastRatio(themeReadableOn(c.secondary), c.secondary),
            greaterThanOrEqualTo(4.5),
            reason: '$preset dark=$dark secondary',
          );
        }
        // resolve() honours legacy dark/light mode per preset
        final cfg = ThemeSystemConfig(preset: preset);
        if (!preset.isHighContrast) {
          expect(
            cfg.resolve(d(6, 15), true).isDark,
            isTrue,
            reason: '$preset dark resolve',
          );
          expect(
            cfg.resolve(d(6, 15), false).isDark,
            isFalse,
            reason: '$preset light resolve',
          );
        }
      }
      // Custom dark background auto readable text
      final custom = ThemeSystemConfig(
        preset: ThemePreset.custom,
        customColors: ThemeCustomColors(background: 0xFF101010),
      );
      expect(
        themeContrastRatio(custom.effectiveColors().text, 0xFF101010),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('theme engine', () {
    test('classic is default and holiday does not overwrite base', () {
      final cfg = ThemeSystemConfig();
      expect(cfg.preset, ThemePreset.standard);
      expect(ThemePreset.standard.labelKey, 'Venera Classic');
      expect(cfg.holidayAutoEnabled, isFalse);
      expect(cfg.resolve(DateTime(2026, 12, 25)).preset,
          ThemePreset.standard);
      final auto = cfg.copyWith(holidayAutoEnabled: true);
      expect(auto.resolve(DateTime(2026, 12, 25)).preset,
          ThemePreset.christmas);
      expect(auto.preset, ThemePreset.standard);
      expect(auto.resolve(DateTime(2026, 6, 15)).preset,
          ThemePreset.standard);
    });
    test('library save apply delete and package roundtrip', () {
      var cfg = ThemeSystemConfig(preset: ThemePreset.mistBlue)
          .saveCurrentAs('Mine');
      expect(cfg.savedThemes.length, 1);
      cfg = cfg.copyWith(preset: ThemePreset.standard);
      expect(cfg.applySavedTheme('Mine')!.preset, ThemePreset.mistBlue);
      expect(cfg.deleteSavedTheme('Mine').savedThemes, isEmpty);
      final pkg = cfg.exportPackage('P');
      expect(ThemeSystemConfig.importPackage(pkg), isNotNull);
      expect(ThemeSystemConfig.importPackage({'format': 'x'}), isNull);
      expect(
          ThemeSystemConfig.importPackage(
              {'format': 'venera-theme', 'packageVersion': 99, 'theme': {}}),
          isNull);
    });
    test('scheduler wraps midnight below manual holiday', () {
      final cfg = ThemeSystemConfig(
        scheduleEnabled: true,
        scheduleStartHour: 19,
        scheduleEndHour: 7,
        schedulePreset: ThemePreset.softCharcoal,
      );
      expect(cfg.resolve(DateTime(2026, 6, 15, 22)).preset,
          ThemePreset.softCharcoal);
      expect(cfg.resolve(DateTime(2026, 6, 15, 12)).preset,
          ThemePreset.standard);
      final manual =
          cfg.copyWith(manualHolidayOverride: HolidayTheme.christmas);
      expect(manual.resolve(DateTime(2026, 6, 15, 22)).preset,
          ThemePreset.christmas);
    });
    test('layers gradient font roundtrip', () {
      final cfg = ThemeSystemConfig(
        extraBackgroundPaths: const ['/a.gif', '/b.png'],
        gradientOverlay: true,
        customFontPath: '/f.ttf',
      );
      final back = ThemeSystemConfig.fromMap(cfg.toMap());
      expect(back.extraBackgroundPaths, ['/a.gif', '/b.png']);
      expect(back.gradientOverlay, isTrue);
      expect(back.customFontPath, '/f.ttf');
    });
  });
}
