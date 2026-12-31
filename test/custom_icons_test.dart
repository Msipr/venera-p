import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/custom_icon.dart';
import 'package:venera/components/theme_system.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/svg_icon.dart';
import 'package:venera/foundation/theme_system.dart';

void main() {
  test('parse tolerant: corrupt, unknown slot/material dropped', () {
    expect(CustomIconsConfig.parse(null).icons, isEmpty);
    expect(CustomIconsConfig.parse('junk').schemes, isEmpty);
    final cfg = CustomIconsConfig.parse({
      'icons': {
        'nav_home': {'kind': 'emoji', 'value': ' 🏠 '},
        'bogus_slot': {'kind': 'emoji', 'value': 'x'},
        'nav_search': {'kind': 'material', 'value': 'not_a_real_icon'},
        'overview': {
          'kind': 'image',
          'value': '/tmp/a.png',
          'color': 0xFF112233,
        },
        'nav_settings': {'kind': 'weird', 'value': 'x'},
      },
      'style': {'sizeScale': 99, 'shape': 'circle', 'padding': -3},
    });
    expect(cfg.icons.keys, containsAll(['nav_home', 'overview']));
    expect(cfg.icons.length, 2);
    expect(cfg.specFor('nav_home')!.value, '🏠');
    expect(cfg.style.sizeScale, 1.8);
    expect(cfg.style.shape, CustomIconShape.circle);
    expect(cfg.style.padding, 0);
  });

  test('round trip + scheme save/apply/delete/reset', () {
    var cfg = const CustomIconsConfig()
        .withSlot(
          'nav_home',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🏠'),
        )
        .withSlot(
          'overview',
          const CustomIconSpec(kind: CustomIconKind.material, value: 'apps'),
        )
        .copyWith(
          style: const CustomIconStyle(
            sizeScale: 1.2,
            shape: CustomIconShape.rounded,
          ),
        );
    cfg = cfg.saveSchemeAs('My Scheme');
    expect(cfg.activeScheme, 'My Scheme');
    // Edit after saving: saved scheme untouched, active detached.
    cfg = cfg.withSlot('nav_home', null);
    expect(cfg.activeScheme, isNull);
    expect(cfg.specFor('nav_home'), isNull);
    final restored = CustomIconsConfig.parse(cfg.toMap());
    expect(restored.schemes.single.name, 'My Scheme');
    final applied = restored.applyScheme('My Scheme')!;
    expect(applied.specFor('nav_home')!.value, '🏠');
    expect(applied.style.sizeScale, 1.2);
    expect(applied.activeScheme, 'My Scheme');
    expect(restored.applyScheme('missing'), isNull);
    final deleted = applied.deleteScheme('My Scheme');
    expect(deleted.schemes, isEmpty);
    expect(deleted.activeScheme, isNull);
    expect(applied.resetAll().icons, isEmpty);
    // Same-name save replaces, no duplicates.
    final twice = cfg.saveSchemeAs('My Scheme').saveSchemeAs('My Scheme');
    expect(twice.schemes.length, 1);
  });

  testWidgets('glyph renders emoji/material, missing image falls back', (
    tester,
  ) async {
    const cfg = CustomIconsConfig(
      icons: {
        'nav_home': CustomIconSpec(kind: CustomIconKind.emoji, value: '🚀'),
        'nav_search': CustomIconSpec(
          kind: CustomIconKind.material,
          value: 'rocket_launch',
        ),
        'overview': CustomIconSpec(
          kind: CustomIconKind.image,
          value: '/nonexistent/icon.png',
        ),
      },
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              CustomSlotIcon(
                slot: 'nav_home',
                fallback: Icons.home,
                config: cfg,
              ),
              CustomSlotIcon(
                slot: 'nav_search',
                fallback: Icons.search,
                config: cfg,
              ),
              CustomSlotIcon(
                slot: 'overview',
                fallback: Icons.grid_view_rounded,
                config: cfg,
              ),
              CustomSlotIcon(
                slot: 'nav_settings',
                fallback: Icons.settings,
                config: cfg,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(find.text('🚀'), findsOneWidget);
    expect(find.byIcon(Icons.rocket_launch), findsOneWidget);
    expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);
    expect(find.byIcon(Icons.settings), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('scoped scheme merges only its group; copy/export/import', () {
    var cfg = const CustomIconsConfig()
        .withSlot(
          'nav_home',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🏠'),
        )
        .withSlot(
          'overview',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🧩'),
        );
    cfg = cfg.saveSchemeAs('NavOnly', scope: IconSchemeScope.nav);
    expect(cfg.schemes.single.icons.keys, ['nav_home']);
    var other = const CustomIconsConfig()
        .withSlot(
          'overview',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '⭐'),
        )
        .copyWith(schemes: cfg.schemes);
    other = other.applyScheme('NavOnly')!;
    expect(other.specFor('nav_home')!.value, '🏠');
    expect(other.specFor('overview')!.value, '⭐'); // tab group untouched
    final copied = other.duplicateScheme('NavOnly');
    expect(copied.schemes.map((e) => e.name), contains('NavOnly copy'));
    final pkg = other.exportScheme('NavOnly')!;
    final imported = const CustomIconsConfig().importScheme(pkg)!;
    expect(imported.schemes.single.scope, IconSchemeScope.nav);
    expect(const CustomIconsConfig().importScheme({'format': 'x'}), isNull);
    // Classic default clears everything.
    final classic = other.applyScheme(CustomIconsConfig.classicSchemeName)!;
    expect(classic.icons, isEmpty);
    expect(classic.activeScheme, 'Venera Classic');
    expect(
      CustomIconsConfig.parse(classic.toMap()).activeScheme,
      'Venera Classic',
    );
  });

  test('theme package carries icon scheme reference', () {
    final icons = const CustomIconsConfig()
        .withSlot(
          'nav_home',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🏠'),
        )
        .saveSchemeAs('S1');
    final pkg = ThemeSystemConfig().exportPackage(
      'T',
      iconScheme: icons.exportScheme('S1'),
    );
    final extracted = ThemeSystemConfig.extractIconScheme(pkg)!;
    final restored = const CustomIconsConfig().importScheme(extracted)!;
    expect(restored.schemes.single.name, 'S1');
    expect(ThemeSystemConfig.extractIconScheme({'format': 'x'}), isNull);
  });

  test('safe svg subset parses, unsafe rejected', () {
    final ok = parseSafeSvg(
      '<svg viewBox="0 0 24 24"><path d="M4 4h16v16H4z" fill="#ff0000"/>'
      '<circle cx="12" cy="12" r="3" fill="currentColor"/></svg>',
    );
    expect(ok, isNotNull);
    expect(ok!.shapes.length, 2);
    expect(ok.viewBox.width, 24);
    for (final bad in [
      '<svg><script>alert(1)</script></svg>',
      '<svg><image href="http://x/y.png"/></svg>',
      '<svg><path d="M0 0" onclick="x()"/></svg>',
      '<svg><foreignObject><div/></foreignObject></svg>',
      '<svg><path d="M0 0" fill="url(#g)"/></svg>',
      'not svg',
    ]) {
      expect(parseSafeSvg(bad), isNull, reason: bad);
    }
  });

  test('state style + active value', () {
    const spec = CustomIconSpec(
      kind: CustomIconKind.emoji,
      value: '☆',
      activeValue: '★',
    );
    expect(spec.valueFor(active: false), '☆');
    expect(spec.valueFor(active: true), '★');
    const style = CustomIconStyle(
      sizeScale: 1,
      activeSizeScale: 1.4,
      backgroundOpacity: 0.1,
      activeBackgroundOpacity: 0.3,
      hoverBackgroundOpacity: 0.2,
    );
    expect(style.sizeScaleFor(active: true), 1.4);
    expect(style.backgroundOpacityFor(active: false, hovered: true), 0.2);
    expect(style.backgroundOpacityFor(active: true, hovered: true), 0.3);
  });
  test('gesture + per-desktop slots, scopes, default fallback', () {
    var cfg = const CustomIconsConfig()
        .withSlot(
          'gesture_up',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '⬆️'),
        )
        .withSlot(
          'desktop_default',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🖥️'),
        )
        .withSlot(
          desktopIconSlot('d1'),
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🌸'),
        );
    expect(cfg.specFor('gesture_up')!.value, '⬆️');
    expect(cfg.specForDesktop('d1')!.value, '🌸');
    expect(cfg.specForDesktop('other')!.value, '🖥️');
    expect(customIconSlotScope('gesture_read'), IconSchemeScope.gesture);
    expect(customIconSlotScope(desktopIconSlot('d1')), IconSchemeScope.desktop);
    // round trip keeps dynamic desktop slot; scoped scheme isolates
    cfg = CustomIconsConfig.parse(cfg.toMap());
    expect(cfg.specForDesktop('d1')!.value, '🌸');
    final scoped = cfg.saveSchemeAs('g', scope: IconSchemeScope.gesture);
    expect(scoped.schemes.single.icons.keys, ['gesture_up']);
    expect(isCustomIconSlot('desktop:'), isFalse);
    expect(isCustomIconSlot('desktop:has space'), isFalse);
    final states = cfg
        .withSlot(
          'gesture_docked_up',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🔼'),
        )
        .withSlot(
          'gesture_floating_up',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🚀'),
        );
    expect(states.specFor('gesture_docked_up')!.value, '🔼');
    expect(states.specFor('gesture_floating_up')!.value, '🚀');
    expect(customIconSlotScope('gesture_floating_up'), IconSchemeScope.gesture);
  });

  test('loading scope parse roundtrip does not clear other icons', () {
    var cfg = const CustomIconsConfig()
        .withSlot(
          'nav_home',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🏠'),
        )
        .withSlot(
          'loading',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🌸'),
        );
    cfg = cfg.saveSchemeAs('LoadOnly', scope: IconSchemeScope.loading);
    // Persist + restart parse.
    final restored = CustomIconsConfig.parse(
      jsonDecode(jsonEncode(cfg.toMap())),
    );
    expect(restored.schemes.single.scope, IconSchemeScope.loading);
    final applied = restored.applyScheme('LoadOnly')!;
    expect(applied.specFor('loading')!.value, '🌸');
    expect(applied.specFor('nav_home')!.value, '🏠');
    // Scheme package import roundtrip keeps scope too.
    final imported = const CustomIconsConfig().importScheme(
      jsonDecode(jsonEncode(cfg.exportScheme('LoadOnly'))),
    )!;
    expect(imported.schemes.single.scope, IconSchemeScope.loading);
  });

  test('theme export carries direct icons, no local path leak', () {
    final icons = const CustomIconsConfig()
        .withSlot(
          'nav_home',
          const CustomIconSpec(
            kind: CustomIconKind.image,
            value: '/home/user/secret/icon.png',
          ),
        )
        .withSlot(
          'loading',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🌸'),
        );
    expect(icons.activeScheme, isNull);
    final pkg = ThemeSystemConfig(
      loadingImagePaths: const ['/home/user/secret/load.png'],
      customFontPath: '/home/user/secret/font.ttf',
    ).exportPackage('T', iconScheme: icons.exportCurrentScheme());
    final encoded = jsonEncode(pkg);
    expect(encoded, isNot(contains('/home/user')));
    expect(encoded, contains('icon.png'));
    expect(encoded, contains('🌸'));
    final restored = const CustomIconsConfig().importScheme(
      ThemeSystemConfig.extractIconScheme(pkg),
    )!;
    final applied = restored.applyScheme('Current icons')!;
    expect(applied.specFor('loading')!.value, '🌸');
    expect(applied.specFor('nav_home')!.value, 'icon.png');
  });

  test('portable package embeds and materializes icon file', () async {
    final tmp = await Directory.systemTemp.createTemp('icon_pkg');
    addTearDown(() => tmp.delete(recursive: true));
    final src = File('${tmp.path}/my icon.png');
    await src.writeAsBytes([1, 2, 3, 4]);
    final icons = const CustomIconsConfig().withSlot(
      'nav_home',
      CustomIconSpec(kind: CustomIconKind.image, value: src.path),
    );
    final pkg = portableIconSchemePackage(icons.exportCurrentScheme(), icons);
    expect(jsonEncode(pkg), isNot(contains(tmp.path)));
    App.dataPath = tmp.path;
    final materialized = await materializeIconSchemePackage(
      jsonDecode(jsonEncode(pkg)) as Map<String, dynamic>,
    );
    final restored = const CustomIconsConfig().importScheme(materialized)!;
    final applied = restored.applyScheme('Current icons')!;
    final value = applied.specFor('nav_home')!.value;
    expect(value, startsWith('${tmp.path}/custom_icons/'));
    expect(await File(value).readAsBytes(), [1, 2, 3, 4]);
  });

  testWidgets('loading missing file falls back; eink static', (t) async {
    appdata.settings[themeSystemPrefsKey] = ThemeSystemConfig(
      loadingDisplayMode: LoadingDisplayMode.icon,
    ).toMap();
    appdata.settings[customIconsPrefsKey] = const CustomIconsConfig()
        .withSlot(
          'loading',
          const CustomIconSpec(
            kind: CustomIconKind.image,
            value: '/nonexistent/loading.png',
          ),
        )
        .toMap();
    expect(hasThemeLoadingDisplay(), isFalse);
    appdata.settings[customIconsPrefsKey] = const CustomIconsConfig()
        .withSlot(
          'loading',
          const CustomIconSpec(kind: CustomIconKind.emoji, value: '🌸'),
        )
        .toMap();
    expect(hasThemeLoadingDisplay(), isTrue);
    appdata.settings[themeSystemPrefsKey] = ThemeSystemConfig(
      preset: ThemePreset.eink,
      loadingDisplayMode: LoadingDisplayMode.icon,
    ).toMap();
    await t.pumpWidget(
      const MaterialApp(home: Scaffold(body: ThemeLoadingCarousel())),
    );
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byIcon(Icons.hourglass_empty), findsOneWidget);
    expect(find.text('🌸'), findsOneWidget);
    appdata.settings[themeSystemPrefsKey] = null;
    appdata.settings[customIconsPrefsKey] = null;
  });
}
