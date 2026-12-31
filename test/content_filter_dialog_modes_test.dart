import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/settings/content_filter_page.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final trFile = File('assets/translation.json');
    final Map<String, Map<String, String>> trMap = {
      'en_US': {},
      'zh_CN': {},
      'zh_TW': {},
    };
    if (trFile.existsSync()) {
      final decoded = jsonDecode(trFile.readAsStringSync()) as Map<String, dynamic>;
      decoded.forEach((lang, map) {
        if (map is Map) {
          final inner = <String, String>{};
          map.forEach((k, v) {
            inner[k.toString()] = v.toString();
          });
          trMap[lang] = inner;
        }
      });
    }
    // Also map en_US to identity or translation keys
    AppTranslation.translations = trMap;

    TagsTranslation.data.clear();
    TagsTranslation.data['female'] = {
      'footjob': '足交',
      'foot fetish': '恋足',
      'fox girl': '狐狸娘',
    };
    TagsTranslation.data['male'] = {
      'male footjob': '男性足交',
    };
  });

  setUp(() {
    appdata.settings['comicFilterRules'] = [];
  });

  tearDownAll(() {
    TagsTranslation.data.clear();
  });

  group('ContentFilter Add/Edit Dialog Widget Tests', () {
    testWidgets('Dialog mounts without exception with uninitialized App.dataPath', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ContentFilterPage), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('Exact mode shows switch hint and clicking button changes mode to Starts With', (tester) async {
      tester.view.physicalSize = const Size(1000, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Tap '+' button to add rule
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      final patternField = find.byType(TextField).first;
      expect(patternField, findsOneWidget);

      // Enter 'foot'
      await tester.enterText(patternField, 'foot');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // Exact mode hint should be displayed (checking translated or English fallback)
      final switchBtnFinder = find.byWidgetPredicate(
        (w) => w is TextButton && (w.child is Text && ((w.child as Text).data == '改为以此开头' || (w.child as Text).data == 'Change to Starts With')),
      );
      expect(switchBtnFinder, findsOneWidget);

      await tester.ensureVisible(switchBtnFinder);
      await tester.pumpAndSettle();

      // Tap the switch button
      await tester.tap(switchBtnFinder);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // The hint button should disappear because mode is now prefix (Starts With)
      expect(switchBtnFinder, findsNothing);

      // Starts With chip should now be selected
      final startsWithChipFinder = find.byWidgetPredicate(
        (w) => w is ChoiceChip && (w.label is Text && ((w.label as Text).data == '以此开头' || (w.label as Text).data == 'Starts With')),
      );
      expect(startsWithChipFinder, findsOneWidget);
      final startsWithChip = tester.widget<ChoiceChip>(startsWithChipFinder);
      expect(startsWithChip.selected, isTrue);

      // Matched tags preview should be shown
      expect(find.textContaining('footjob'), findsWidgets);
    });

    testWidgets('Preview debounce: multiple rapid keystrokes trigger only one computation', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      final patternField = find.byType(TextField).first;

      // Rapidly enter text without waiting 200ms
      await tester.enterText(patternField, 'f');
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('改为以此开头'), findsNothing);

      await tester.enterText(patternField, 'fo');
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('改为以此开头'), findsNothing);

      await tester.enterText(patternField, 'foo');
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('改为以此开头'), findsNothing);

      await tester.enterText(patternField, 'foot');
      // Advance past 200ms debounce
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final switchBtnFinder = find.byWidgetPredicate(
        (w) => w is TextButton && (w.child is Text && ((w.child as Text).data == '改为以此开头' || (w.child as Text).data == 'Change to Starts With')),
      );
      expect(switchBtnFinder, findsOneWidget);
    });

    testWidgets('Short pattern warning is shown for non-CJK < 3 chars when in prefix/contains mode', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      // Switch to Starts With
      final startsWithChipFinder = find.byWidgetPredicate(
        (w) => w is ChoiceChip && (w.label is Text && ((w.label as Text).data == '以此开头' || (w.label as Text).data == 'Starts With')),
      );
      await tester.tap(startsWithChipFinder);
      await tester.pumpAndSettle();

      final patternField = find.byType(TextField).first;

      // Enter 2 chars 'fo'
      await tester.enterText(patternField, 'fo');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'Pattern is too short, may match a large number of tags'.tl,
        ),
        findsOneWidget,
      );

      // Enter 3 chars 'foo'
      await tester.enterText(patternField, 'foo');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'Pattern is too short, may match a large number of tags'.tl,
        ),
        findsNothing,
      );
    });
  });
}
