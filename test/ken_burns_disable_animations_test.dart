import 'dart:convert';
import 'dart:io';


import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/ken_burns.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

/// Stage 8-Fix: explicit Ken Burns enable must keep nominal
/// duration under system disableAnimations (framework would
/// otherwise compress AnimationController to 5%).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
  );

  void enableReduceMotion(WidgetTester tester) {
    // Framework compression reads SemanticsBinding, which is
    // fed by the platform accessibility features — MediaQuery
    // alone would not reproduce the desktop bug.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }

  Widget wrap(Widget child) => MaterialApp(
    home: MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 800, height: 500, child: child),
        ),
      ),
    ),
  );

  testWidgets('multi manual 6s not compressed under disableAnimations', (
    tester,
  ) async {
    enableReduceMotion(tester);
    var advances = 0;
    await tester.pumpWidget(
      wrap(
        MultiCoverKenBurns(
          enabled: true,
          providers: [for (var i = 0; i < 4; i++) MemoryImage(png)],
          autoHandoff: false,
          handoffCap: const Duration(seconds: 6),
          onSweepComplete: () {
            advances++;
            return true;
          },
        ),
      ),
    );
    // 5% compression would finish the 6s cycle at 0.3s.
    await tester.pump(const Duration(milliseconds: 1500));
    expect(advances, 0);
    await tester.pump(const Duration(milliseconds: 500));
    expect(advances, 0);
    await tester.pump(const Duration(milliseconds: 4100));
    await tester.pump();
    expect(advances, 1);
  });

  testWidgets('multi auto slow 30s not compressed under disableAnimations', (
    tester,
  ) async {
    enableReduceMotion(tester);
    var advances = 0;
    await tester.pumpWidget(
      wrap(
        MultiCoverKenBurns(
          enabled: true,
          providers: [for (var i = 0; i < 4; i++) MemoryImage(png)],
          speed: LauncherKenBurnsSpeed.slow,
          rhythmPreset: MultiCoverRhythmPreset.longDisplay,
          autoHandoff: true,
          onSweepComplete: () {
            advances++;
            return true;
          },
        ),
      ),
    );
    // User-reported desktop case: nominal 30s ran in ~1.5s.
    await tester.pump(const Duration(milliseconds: 2000));
    expect(advances, 0);
    await tester.pump(const Duration(milliseconds: 28100));
    await tester.pump();
    expect(advances, 1);
  });

  testWidgets('single sweep not compressed under disableAnimations', (
    tester,
  ) async {
    enableReduceMotion(tester);
    var sweeps = 0;
    await tester.pumpWidget(
      wrap(
        CoreReadingKenBurns(
          enabled: true,
          style: LauncherKenBurnsStyle.zoomIn,
          speed: LauncherKenBurnsSpeed.ultraFast, // 5s nominal
          onSweepComplete: () => sweeps++,
          child: const ColoredBox(color: Colors.red),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1500));
    expect(sweeps, 0);
    await tester.pump(const Duration(milliseconds: 3600));
    expect(sweeps, 1);
  });

  testWidgets('single ping-pong leg not compressed (detail breathing)', (
    tester,
  ) async {
    enableReduceMotion(tester);
    var coverage = 0;
    await tester.pumpWidget(
      wrap(
        CoreReadingKenBurns(
          enabled: true,
          style: LauncherKenBurnsStyle.zoomIn,
          speed: LauncherKenBurnsSpeed.ultraFast,
          onCoverageComplete: () => coverage++,
          child: const ColoredBox(color: Colors.red),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1500));
    expect(coverage, 0);
    await tester.pump(const Duration(milliseconds: 3600));
    expect(coverage, greaterThanOrEqualTo(1));
  });

  group('AppearanceSettings cycle-ownership subtitles', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      LauncherHomeConfig config,
    ) async {
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      appdata.settings['launcherHomeEnabled'] = true;
      appdata.settings['launcherHomeConfig'] = config.toJson();
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AppearanceSettings())),
      );
      await tester.pump();
    }

    testWidgets('auto + Ken Burns: interval unused hint', (tester) async {
      await pumpSettings(
        tester,
        const LauncherHomeConfig(
          heroCarouselAuto: true,
          heroKenBurns: true,
          heroCarouselTiming: LauncherHeroCarouselTiming.auto,
        ),
      );
      expect(
        find.text('Auto: interval unused; switches after sweep'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('manual + Multi-Cover: speed unused hint', (tester) async {
      await pumpSettings(
        tester,
        const LauncherHomeConfig(
          heroCarouselAuto: true,
          heroKenBurns: true,
          heroMultiCover: true,
          heroCarouselTiming: LauncherHeroCarouselTiming.manual,
        ),
      );
      expect(
        find.text('Multi-Cover manual: interval sets the cycle; speed unused'),
        findsOneWidget,
      );
      expect(
        find.text('Manual: fixed interval sets the cycle'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  test('translation keys in all sections, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Auto: interval unused; switches after sweep',
      'Multi-Cover manual: interval sets the cycle; speed unused',
      'Manual: fixed interval sets the cycle',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$section $k');
      }
    }
    final en = decoded['en_US'] as Map<String, dynamic>;
    for (final zh in [
      '自动：间隔不参与周期；扫完后切换',
      '多封面手动：间隔决定周期；速度不参与',
      '手动：固定间隔决定周期',
    ]) {
      expect(en.containsKey(zh), isTrue, reason: 'reverse $zh');
    }
    // Duplicate-key scan per section (raw text).
    final seen = <String, Set<String>>{};
    var section = '';
    for (final line in raw.split('\n')) {
      final m = RegExp(r'^  "(\w+)": \{$').firstMatch(line);
      if (m != null) section = m.group(1)!;
      final km = RegExp(r'^    "((?:[^"\\]|\\.)*)":').firstMatch(line);
      if (km != null && section.isNotEmpty) {
        expect(
          seen.putIfAbsent(section, () => <String>{}).add(km.group(1)!),
          isTrue,
          reason: 'duplicate $section ${km.group(1)}',
        );
      }
    }
  });
}
