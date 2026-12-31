import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/settings/settings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('reader_ocr_cleanup_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;
  });

  setUp(() {
    appdata.settings['deviceId'] = 'device-test';
    appdata.settings['comicSpecificSettings'] =
        <String, Map<String, dynamic>>{};
    appdata.settings['deviceSpecificSettings'] =
        <String, Map<String, dynamic>>{};
    appdata.settings['language'] = 'en-US';
  });

  Future<void> pumpReaderSettings(WidgetTester tester, double width) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: ReaderSettings(
              comicId: 'c1',
              comicSource: 'src',
              useSectionNavigation: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> jumpToBottom(WidgetTester tester) async {
    final state = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    state.position.jumpTo(state.position.maxScrollExtent);
    await tester.pumpAndSettle();
  }

  for (final width in [360.0, 400.0, 1100.0]) {
    testWidgets(
      'width $width: OCR collapsed at bottom, boundary scroll stays, '
      'explicit image entry works',
      (tester) async {
        await pumpReaderSettings(tester, width);
        expect(tester.takeException(), isNull);

        await jumpToBottom(tester);
        // OCR is a single collapsed entry at the very bottom.
        expect(
          find.byKey(const ValueKey('reader_ocr_expand_toggle')),
          findsOneWidget,
        );
        expect(find.text('Expand advanced settings'), findsWidgets);
        expect(find.text('OCR Source Language'), findsNothing);
        expect(find.text('OCR Custom Words'), findsNothing);
        // Collaboration is its own collapsed section after OCR.
        expect(
          find.byKey(const ValueKey('reader_collab_expand_toggle')),
          findsOneWidget,
        );
        expect(find.text('LAN Collaboration'), findsNothing);
        expect(find.byKey(const ValueKey('reader_ocr_action_recognize')),
            findsNothing);

        // Continued dragging past the bottom must not navigate into
        // the image-processing section page (breadcrumb + back).
        for (var i = 0; i < 6; i++) {
          await tester.drag(
            find.byType(CustomScrollView).first,
            const Offset(0, -300),
          );
          await tester.pumpAndSettle();
        }
        expect(
          find.byKey(const ValueKey('reader_ocr_expand_toggle')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.arrow_back), findsNothing);

        // Expand: full OCR configuration appears in place.
        await tester.tap(
          find.byKey(const ValueKey('reader_ocr_expand_toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Collapse advanced settings'), findsOneWidget);
        expect(find.byKey(const ValueKey('reader_ocr_action_recognize')),
            findsNothing);
        await jumpToBottom(tester);
        expect(find.text('OCR Custom Words'), findsOneWidget);
        expect(find.text('OCR Source Language'), findsWidgets);
        expect(tester.takeException(), isNull);

        // Collapse again from the toggle (scroll back to it first).
        final state = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('reader_ocr_expand_toggle')),
          -400,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('reader_ocr_expand_toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Expand advanced settings'), findsWidgets);
        expect(find.text('OCR Source Language'), findsNothing);

        // Expand collaboration: existing configure entry appears.
        await jumpToBottom(tester);
        await tester.tap(
          find.byKey(const ValueKey('reader_collab_expand_toggle')),
        );
        await tester.pumpAndSettle();
        await jumpToBottom(tester);
        expect(find.text('LAN Collaboration'), findsOneWidget);
        expect(find.text('Configure'), findsWidgets);
        expect(tester.takeException(), isNull);

        // Top boundary: dragging past the top stays on the index.
        state.position.jumpTo(0);
        await tester.pumpAndSettle();
        for (var i = 0; i < 4; i++) {
          await tester.drag(
            find.byType(CustomScrollView).first,
            const Offset(0, 300),
          );
          await tester.pumpAndSettle();
        }
        expect(find.text('Reading mode'), findsWidgets);
        expect(find.byIcon(Icons.arrow_back), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('explicit custom image processing entry still opens',
      (tester) async {
    await pumpReaderSettings(tester, 400);
    await tester.scrollUntilVisible(
      find.text('Custom Image Processing'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom Image Processing').first);
    await tester.pumpAndSettle();
    // Breadcrumb sub-page reached only via the explicit entry.
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    expect(find.text('Custom Image Processing'), findsWidgets);
  });

  test('top bar has no auxiliary entry; actions in settings', () {
    final scaffold =
        File('lib/pages/reader/scaffold.dart').readAsStringSync();
    expect(scaffold, isNot(contains('reader_auxiliary_tools_button')));
    expect(scaffold, isNot(contains('Icons.more_vert')));
    expect(scaffold, isNot(contains('reader_menu_collab_configure')));
    expect(scaffold, isNot(contains("'More tools'")));
    expect(scaffold, contains('reader_settings'));
    expect(scaffold, isNot(contains('ReaderOcrActionSet')));
    expect(scaffold, contains('ComicUnifiedCommentsPage('));
    expect(scaffold, contains('width: 400'));
    expect(scaffold, isNot(contains('builder: (_) => ComicTimelinePage(')));
    final settings =
        File('lib/pages/settings/reader.dart').readAsStringSync();
    expect(settings, contains('reader_ocr_expand_toggle'));
    expect(settings, contains('reader_collab_expand_toggle'));
    expect(settings, isNot(contains('ReaderOcrActionSet')));
    expect(settings, isNot(contains('reader_ocr_action_')));
    expect(settings, contains('CollabSettingsDialog.show'));

    final translations = jsonDecode(
      File('assets/translation.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(translations.keys, containsAll(['zh_CN', 'zh_TW', 'en_US']));
    for (final zone in translations.values) {
      final map = zone as Map<String, dynamic>;
      for (final key in [
        'Expand advanced settings',
        'Collapse advanced settings',
      ]) {
        expect(map.containsKey(key), isTrue, reason: key);
      }
    }
  });
}
