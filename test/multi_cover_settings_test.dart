import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    AppTranslation.translations = {};
  });

  group('heroMultiCoverRhythm config model', () {
    test('default classic7b, copyWith, json roundtrip, fallback', () {
      const config = LauncherHomeConfig();
      expect(config.heroMultiCoverRhythm, MultiCoverRhythmPreset.classic7b);

      final long = config.copyWith(
        heroMultiCoverRhythm: MultiCoverRhythmPreset.longDisplay,
      );
      expect(long.heroMultiCoverRhythm, MultiCoverRhythmPreset.longDisplay);
      expect(config.heroMultiCoverRhythm, MultiCoverRhythmPreset.classic7b);

      final json = long.toJson();
      expect(json['heroMultiCoverRhythm'], 'longDisplay');
      final restored = LauncherHomeConfig.fromJson(
        jsonDecode(jsonEncode(json)),
      );
      expect(restored.heroMultiCoverRhythm, MultiCoverRhythmPreset.longDisplay);

      // Missing / unknown / wrong-type values fall back safely.
      expect(
        LauncherHomeConfig.fromJson({}).heroMultiCoverRhythm,
        MultiCoverRhythmPreset.classic7b,
      );
      expect(
        LauncherHomeConfig.fromJson({
          'heroMultiCoverRhythm': 'bogus',
        }).heroMultiCoverRhythm,
        MultiCoverRhythmPreset.classic7b,
      );
      expect(
        LauncherHomeConfig.fromJson({
          'heroMultiCoverRhythm': 42,
        }).heroMultiCoverRhythm,
        MultiCoverRhythmPreset.classic7b,
      );
      // LauncherHomeConfig has no ==/hashCode override
      // (verified in source); identity semantics retained.
    });
  });

  group('translation.json rhythm keys', () {
    test('valid JSON, all sections contain the 3 keys', () {
      final decoded =
          jsonDecode(File('assets/translation.json').readAsStringSync())
              as Map<String, dynamic>;
      const keys = [
        'Multi-cover rhythm',
        'Classic 7b (Smooth)',
        'Long Display',
        // Pre-existing adjacent keys: guard against
        // accidental deletion when inserting new keys.
        'Multi-Cover Cinematic',
        'Multi-cover count',
        'Multi-cover display preset',
        'Classic 7b',
        'Centered Gallery',
        'Strong Focus Cinema',
        'Multi-cover layout',
        'Left-aligned (Classic 7b)',
        'Centered (Prev/Next Peek)',
        'Multi-cover breathing depth',
        'Strong',
        'Side-cover dim',
        'Soft (22%)',
        'Medium (32%)',
        // Reused generic keys must stay present too.
        'Custom',
        'Standard',
        'Off',
      ];
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        final map = decoded[section] as Map<String, dynamic>;
        for (final key in keys) {
          expect(map.containsKey(key), isTrue, reason: '$section $key');
          expect(map[key], isA<String>());
          expect((map[key] as String).isNotEmpty, isTrue);
        }
      }
      // Reverse section (Chinese keys inside en_US).
      final en = decoded['en_US'] as Map<String, dynamic>;
      expect(en['多封面节奏'], 'Multi-cover rhythm');
      expect(en['经典 7b（连贯柔滑）'], 'Classic 7b (Smooth)');
      expect(en['长展示（充分停留）'], 'Long Display');
      expect(en['多封面節奏'], 'Multi-cover rhythm');
      expect(en['經典 7b（連貫柔滑）'], 'Classic 7b (Smooth)');
      expect(en['長展示（充分停留）'], 'Long Display');
      expect(en['多封面电影感'], 'Multi-Cover Cinematic');
      expect(en['多封面数量'], 'Multi-cover count');
      expect(en['多封面展示预设'], 'Multi-cover display preset');
      expect(en['多封面展示預設'], 'Multi-cover display preset');
      expect(en['居中画廊'], 'Centered Gallery');
      expect(en['居中畫廊'], 'Centered Gallery');
      expect(en['强聚焦电影'], 'Strong Focus Cinema');
      expect(en['強聚焦電影'], 'Strong Focus Cinema');
      expect(en['多封面布局'], 'Multi-cover layout');
      expect(en['多封面佈局'], 'Multi-cover layout');
      expect(en['侧翼封面暗幕'], 'Side-cover dim');
      expect(en['側翼封面暗幕'], 'Side-cover dim');
      // No duplicate keys anywhere in the file: a raw scan
      // of each section's key lines must be unique.
      final raw = File('assets/translation.json').readAsStringSync();
      final keyLine = RegExp(r'^    "((?:[^"\\]|\\.)*)":', multiLine: true);
      var section = '';
      final seen = <String, Set<String>>{};
      for (final line in raw.split('\n')) {
        final trimmed = line.trim();
        if (trimmed == '"zh_CN": {') section = 'zh_CN';
        if (trimmed == '"zh_TW": {') section = 'zh_TW';
        if (trimmed == '"en_US": {') section = 'en_US';
        final m = keyLine.firstMatch(line);
        if (m != null && section.isNotEmpty) {
          final key = m.group(1)!;
          expect(
            seen.putIfAbsent(section, () => <String>{}).add(key),
            isTrue,
            reason: 'duplicate key $section $key',
          );
        }
      }
    });
  });

  group('AppearanceSettings rhythm/style linkage', () {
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

    testWidgets('rhythm dropdown visible+persist when multi && kenBurns', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const LauncherHomeConfig(heroMultiCover: true, heroKenBurns: true),
      );
      expect(find.text('Multi-cover rhythm'), findsOneWidget);
      // Style hidden while multi on; speed/breathing remain.
      expect(find.text('Ken Burns style'), findsNothing);
      expect(find.text('Ken Burns speed'), findsOneWidget);
      expect(find.text('Ken Burns breathing zoom'), findsOneWidget);

      await tester.tap(find.byType(DropdownButton<MultiCoverRhythmPreset>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Long Display').last);
      await tester.pumpAndSettle();
      final saved = LauncherHomeConfig.fromJson(
        appdata.settings['launcherHomeConfig'],
      );
      expect(saved.heroMultiCoverRhythm, MultiCoverRhythmPreset.longDisplay);
      expect(tester.takeException(), isNull);
    });

    testWidgets('rhythm hidden when either switch off; style gating', (
      tester,
    ) async {
      // multi off, kenBurns on: style visible, rhythm hidden,
      // saved style value preserved.
      await pumpSettings(
        tester,
        const LauncherHomeConfig(
          heroMultiCover: false,
          heroKenBurns: true,
          heroKenBurnsStyle: LauncherKenBurnsStyle.panLeft,
          heroMultiCoverRhythm: MultiCoverRhythmPreset.longDisplay,
        ),
      );
      expect(find.text('Multi-cover rhythm'), findsNothing);
      expect(find.text('Ken Burns style'), findsOneWidget);
      expect(find.text('Ken Burns speed'), findsOneWidget);
      expect(find.text('Ken Burns breathing zoom'), findsOneWidget);
      var saved = LauncherHomeConfig.fromJson(
        appdata.settings['launcherHomeConfig'],
      );
      expect(saved.heroKenBurnsStyle, LauncherKenBurnsStyle.panLeft);
      expect(saved.heroMultiCoverRhythm, MultiCoverRhythmPreset.longDisplay);

      // multi on, kenBurns off: rhythm + style both hidden.
      await pumpSettings(
        tester,
        const LauncherHomeConfig(
          heroMultiCover: true,
          heroKenBurns: false,
          heroKenBurnsStyle: LauncherKenBurnsStyle.panLeft,
        ),
      );
      expect(find.text('Multi-cover rhythm'), findsNothing);
      expect(find.text('Ken Burns style'), findsNothing);
      saved = LauncherHomeConfig.fromJson(
        appdata.settings['launcherHomeConfig'],
      );
      expect(saved.heroKenBurnsStyle, LauncherKenBurnsStyle.panLeft);
      expect(tester.takeException(), isNull);
    });
  });

  group('presentation fields config model', () {
    test('defaults, copyWith, json roundtrip, fallback', () {
      const config = LauncherHomeConfig();
      expect(config.heroMultiCoverLayout, MultiCoverLayoutMode.leftAligned);
      expect(
        config.heroMultiCoverBreathingIntensity,
        MultiCoverBreathingIntensity.standard,
      );
      expect(config.heroMultiCoverSideDim, MultiCoverSideDim.off);

      final changed = config.copyWith(
        heroMultiCoverLayout: MultiCoverLayoutMode.centeredPeek,
        heroMultiCoverBreathingIntensity: MultiCoverBreathingIntensity.strong,
        heroMultiCoverSideDim: MultiCoverSideDim.medium,
      );
      final json = changed.toJson();
      expect(json['heroMultiCoverLayout'], 'centeredPeek');
      expect(json['heroMultiCoverBreathingIntensity'], 'strong');
      expect(json['heroMultiCoverSideDim'], 'medium');
      final restored = LauncherHomeConfig.fromJson(
        jsonDecode(jsonEncode(json)),
      );
      expect(restored.heroMultiCoverLayout, MultiCoverLayoutMode.centeredPeek);
      expect(
        restored.heroMultiCoverBreathingIntensity,
        MultiCoverBreathingIntensity.strong,
      );
      expect(restored.heroMultiCoverSideDim, MultiCoverSideDim.medium);

      for (final bad in [
        <String, dynamic>{},
        {
          'heroMultiCoverLayout': 'bogus',
          'heroMultiCoverBreathingIntensity': 42,
          'heroMultiCoverSideDim': null,
        },
      ]) {
        final c = LauncherHomeConfig.fromJson(bad);
        expect(c.heroMultiCoverLayout, MultiCoverLayoutMode.leftAligned);
        expect(
          c.heroMultiCoverBreathingIntensity,
          MultiCoverBreathingIntensity.standard,
        );
        expect(c.heroMultiCoverSideDim, MultiCoverSideDim.off);
      }
    });
  });

  group('AppearanceSettings preset/custom linkage', () {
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

    LauncherHomeConfig saved() =>
        LauncherHomeConfig.fromJson(appdata.settings['launcherHomeConfig']);

    Future<void> pickPreset(WidgetTester tester, String label) async {
      final dropdown = find.byWidgetPredicate(
        (w) =>
            w is DropdownButton &&
            w.value.toString().contains('_MultiCoverDisplayPreset'),
      );
      if (dropdown.evaluate().isNotEmpty) {
        await tester.tap(dropdown.first);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    testWidgets('preset switch writes fields collapsed; custom unlocks', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const LauncherHomeConfig(heroMultiCover: true, heroKenBurns: true),
      );
      expect(find.text('Multi-cover display preset'), findsOneWidget);
      expect(find.text('Classic 7b'), findsOneWidget);
      expect(find.text('Multi-cover layout'), findsNothing);
      expect(find.text('Side-cover dim'), findsNothing);

      await pickPreset(tester, 'Centered Gallery');
      var c = saved();
      expect(c.heroMultiCoverLayout, MultiCoverLayoutMode.centeredPeek);
      expect(
        c.heroMultiCoverBreathingIntensity,
        MultiCoverBreathingIntensity.standard,
      );
      expect(c.heroMultiCoverSideDim, MultiCoverSideDim.soft);
      expect(find.text('Multi-cover layout'), findsNothing);

      await pickPreset(tester, 'Strong Focus Cinema');
      c = saved();
      expect(c.heroMultiCoverLayout, MultiCoverLayoutMode.centeredPeek);
      expect(
        c.heroMultiCoverBreathingIntensity,
        MultiCoverBreathingIntensity.strong,
      );
      expect(c.heroMultiCoverSideDim, MultiCoverSideDim.soft);
      expect(find.text('Multi-cover layout'), findsNothing);

      await pickPreset(tester, 'Custom');
      expect(find.text('Multi-cover layout'), findsOneWidget);
      expect(find.text('Multi-cover breathing depth'), findsOneWidget);
      expect(find.text('Side-cover dim'), findsOneWidget);
      // No bounce: fields unchanged by merely unlocking.
      c = saved();
      expect(
        c.heroMultiCoverBreathingIntensity,
        MultiCoverBreathingIntensity.strong,
      );

      // Change a sub-item: dim soft -> medium persists.
      await tester.tap(find.byType(DropdownButton<MultiCoverSideDim>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Medium (32%)').last);
      await tester.pumpAndSettle();
      expect(saved().heroMultiCoverSideDim, MultiCoverSideDim.medium);
      expect(find.text('Multi-cover layout'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('breathing off hides depth only; group gating', (tester) async {
      await pumpSettings(
        tester,
        const LauncherHomeConfig(
          heroMultiCover: true,
          heroKenBurns: true,
          heroKenBurnsBreathing: false,
          heroMultiCoverLayout: MultiCoverLayoutMode.centeredPeek,
          heroMultiCoverBreathingIntensity: MultiCoverBreathingIntensity.strong,
          heroMultiCoverSideDim: MultiCoverSideDim.medium,
        ),
      );
      // Non-preset combo = custom: sub-configs unlocked,
      // depth hidden while breathing off, value preserved.
      expect(find.text('Multi-cover display preset'), findsOneWidget);
      expect(find.text('Multi-cover layout'), findsOneWidget);
      expect(find.text('Multi-cover breathing depth'), findsNothing);
      expect(find.text('Side-cover dim'), findsOneWidget);
      expect(
        saved().heroMultiCoverBreathingIntensity,
        MultiCoverBreathingIntensity.strong,
      );

      await pumpSettings(
        tester,
        const LauncherHomeConfig(heroMultiCover: false, heroKenBurns: true),
      );
      expect(find.text('Multi-cover display preset'), findsNothing);
      expect(find.text('Multi-cover layout'), findsNothing);

      await pumpSettings(
        tester,
        const LauncherHomeConfig(heroMultiCover: true, heroKenBurns: false),
      );
      expect(find.text('Multi-cover display preset'), findsNothing);
      expect(find.text('Multi-cover layout'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
