import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/settings/settings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  appdata.settings.toJson();

  setUp(() {
    App.isInitialized = false;
    App.dataPath = '';
    appdata.settings.setEnabledDeviceSpecificSettings(false);
    appdata.settings.resetDeviceReaderSettings();
    appdata.settings.setRawForTesting(
      'comicSpecificSettings',
      <String, dynamic>{},
    );
    appdata.settings['translationAutoMode'] = 'off';
    appdata.settings['translationOverlayEnabled'] = false;
    appdata.settings['showTranslationCoverageRegions'] = false;
  });

  testWidgets('Reader translation controls share scoped Appdata settings', (
    tester,
  ) async {
    const comicId = 'stage2_comic';
    const sourceKey = 'stage2_source';
    appdata.settings.setEnabledComicSpecificSettings(comicId, sourceKey, true);

    await tester.pumpWidget(
      const MaterialApp(
        home: TranslationSettingsPage(comicId: comicId, comicSource: sourceKey),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      readTranslationAutoMode(comicId, sourceKey),
      TranslationAutoMode.off,
    );
    expect(readTranslationOverlayEnabled(comicId, sourceKey), isFalse);

    await tester.tap(find.byKey(const Key('translation_auto_mode_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Current page + preload').last);
    await tester.pumpAndSettle();

    expect(
      readTranslationAutoMode(comicId, sourceKey),
      TranslationAutoMode.visibleAndPreload,
    );
    expect(readTranslationAutoMode(null, null), TranslationAutoMode.off);
    expect(readTranslationOverlayEnabled(comicId, sourceKey), isFalse);

    await tester.tap(
      find.byKey(const Key('translation_overlay_enabled_switch')),
    );
    await tester.pumpAndSettle();

    expect(readTranslationOverlayEnabled(comicId, sourceKey), isTrue);
    expect(readTranslationOverlayEnabled(null, null), isFalse);
    expect(
      readTranslationAutoMode(comicId, sourceKey),
      TranslationAutoMode.visibleAndPreload,
    );
  });

  test('async spatial-limit arrival repaints only the translation overlay', () {
    final region = TranslationRegion(
      regionId: 'dialogue',
      rawIndex: 0,
      sourceLineIndices: const [],
      originalText: 'hello',
      translatedText: '你好',
      bounds: const OcrBounds(left: 0.3, top: 0.3, right: 0.4, bottom: 0.4),
      quad: const [],
      status: 'translated',
    );
    const pageSize = Size(200, 200);
    final before = TranslationOverlayPainter(
      regions: [region],
      naturalSize: pageSize,
      outputSize: pageSize,
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
    );
    final after = TranslationOverlayPainter(
      regions: [region],
      naturalSize: pageSize,
      outputSize: pageSize,
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      spatialLimitsNorm: const {'dialogue': Rect.fromLTRB(0.2, 0.2, 0.6, 0.6)},
    );
    expect(after.shouldRepaint(before), isTrue);

    final baseline = computeTranslationClusterLayouts(
      regions: [region],
      destRect: const Rect.fromLTWH(0, 0, 200, 200),
      cropRect: null,
      forceHorizontal: true,
    );
    final constrained = computeTranslationClusterLayouts(
      regions: [region],
      destRect: const Rect.fromLTWH(0, 0, 200, 200),
      cropRect: null,
      forceHorizontal: true,
      spatialLimitsNorm: const {
        'not-the-cluster-id': Rect.fromLTRB(0.2, 0.2, 0.6, 0.6),
      },
    );
    expect(
      constrained.erasureRects.map((item) => item.rect).toList(),
      baseline.erasureRects.map((item) => item.rect).toList(),
    );
  });

  test('diagnostic painter flags independently request repaint', () {
    TranslationOverlayPainter painter({
      bool showCoverage = false,
      bool debug = false,
      bool drawOcrBounds = true,
    }) {
      return TranslationOverlayPainter(
        regions: const <TranslationRegion>[],
        naturalSize: const Size(200, 200),
        outputSize: const Size(200, 200),
        fit: BoxFit.fill,
        cropRect: null,
        alignment: Alignment.center,
        isDark: false,
        showTranslationCoverageRegions: showCoverage,
        debugLayoutDiagnostics: debug,
        drawDiagnosticOcrBounds: drawOcrBounds,
      );
    }

    final baseline = painter();
    expect(painter(showCoverage: true).shouldRepaint(baseline), isTrue);
    expect(painter(debug: true).shouldRepaint(baseline), isTrue);
    expect(painter(drawOcrBounds: false).shouldRepaint(baseline), isTrue);
  });

  test(
    'coverage diagnostics setting is global and notifies only itself',
    () async {
      const comicId = 'diagnostics_comic';
      const sourceKey = 'diagnostics_source';
      appdata.settings.setEnabledComicSpecificSettings(
        comicId,
        sourceKey,
        true,
      );
      appdata.settings.setReaderSetting(
        comicId,
        sourceKey,
        'showTranslationCoverageRegions',
        false,
      );
      final diagnosticsBefore =
          translationLayoutDiagnosticsChangedNotifier.value;
      final ocrBefore = ocrOverlayChangedNotifier.value;
      final translationBefore = translationOverlayChangedNotifier.value;

      await writeShowTranslationCoverageRegions(true);

      expect(readShowTranslationCoverageRegions(), isTrue);
      expect(
        appdata.settings.getReaderSetting(
          comicId,
          sourceKey,
          'showTranslationCoverageRegions',
        ),
        isFalse,
      );
      expect(
        translationLayoutDiagnosticsChangedNotifier.value,
        diagnosticsBefore + 1,
      );
      expect(ocrOverlayChangedNotifier.value, ocrBefore);
      expect(translationOverlayChangedNotifier.value, translationBefore);
    },
  );

  test('coverage diagnostics do not change layout geometry', () async {
    final region = TranslationRegion(
      regionId: 'dialogue',
      rawIndex: 0,
      sourceLineIndices: const [],
      originalText: 'hello',
      translatedText: '你好',
      bounds: const OcrBounds(left: 0.3, top: 0.3, right: 0.4, bottom: 0.4),
      quad: const [],
      status: 'translated',
    );
    TranslationClusterLayoutResult layout() => computeTranslationClusterLayouts(
      regions: [region],
      destRect: const Rect.fromLTWH(0, 0, 200, 200),
      cropRect: null,
      forceHorizontal: true,
      spatialLimitsNorm: const {'dialogue': Rect.fromLTRB(0.2, 0.2, 0.6, 0.6)},
    );

    final before = layout();
    await writeShowTranslationCoverageRegions(true);
    final after = layout();
    expect(
      after.erasureRects.map((item) => (item.regionId, item.rect)).toList(),
      before.erasureRects.map((item) => (item.regionId, item.rect)).toList(),
    );
    expect(
      after.textBoxes.map(
        (box) => (
          box.clusterId,
          box.orientation,
          box.rect,
          box.fontSize,
          box.overflowed,
        ),
      ),
      before.textBoxes.map(
        (box) => (
          box.clusterId,
          box.orientation,
          box.rect,
          box.fontSize,
          box.overflowed,
        ),
      ),
    );
  });
}
