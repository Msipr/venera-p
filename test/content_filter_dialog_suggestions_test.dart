import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/settings/content_filter_page.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    AppTranslation.translations = {
      'zh_CN': {
        'Content Filter': '内容过滤',
        'Add Filter Rule': '新增过滤规则',
        'Tag Pattern': '标签表达式',
        'Save': '保存',
        'Cancel': '取消',
      },
    };
    TagsTranslation.data['female'] = {
      'solo': '单人',
    };
  });

  group('Content Filter Dialog Autocomplete Widget Tests', () {
    testWidgets('Mounts ContentFilterPage and AddEditRuleDialog without exception when App.dataPath uninitialized', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Content Filter'), findsOneWidget);

      // Tap add button
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      expect(find.text('Add Filter Rule'), findsOneWidget);
      expect(find.text('Tag Pattern'), findsOneWidget);
    });

    testWidgets('Entering text in Tag Pattern shows autocomplete options and supports selecting', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ContentFilterPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open add rule dialog
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      final textFieldFinder = find.widgetWithText(TextField, 'Tag Pattern');
      expect(textFieldFinder, findsOneWidget);

      // Enter query 'sol'
      await tester.enterText(textFieldFinder, 'sol');
      await tester.pumpAndSettle();

      // Autocomplete list should show "单人 · solo"
      expect(find.text('单人 · solo'), findsOneWidget);

      // Tap suggestion
      await tester.tap(find.text('单人 · solo'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Tag Pattern'), findsOneWidget);
    });
  });
}
