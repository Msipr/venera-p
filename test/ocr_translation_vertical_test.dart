import 'package:flutter/material.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';

List<String> _joined(VerticalTextLayout layout) =>
    layout.columns.map((c) => c.join()).toList();

void main() {
  test('invalid input and empty text are safe', () {
    final bad = layoutVerticalClusterText(
      text: 'abc',
      fontSize: 0,
      availableWidth: 50,
      availableHeight: 50,
    );
    expect(bad.fits, isFalse);
    expect(bad.columns, isEmpty);

    final nan = layoutVerticalClusterText(
      text: 'abc',
      fontSize: 10,
      availableWidth: double.nan,
      availableHeight: 50,
    );
    expect(nan.fits, isFalse);

    final empty = layoutVerticalClusterText(
      text: '  \n ',
      fontSize: 10,
      availableWidth: 50,
      availableHeight: 50,
    );
    expect(empty.fits, isTrue);
    expect(empty.columns, isEmpty);
  });

  test('short text stays in one column and reports content size', () {
    final layout = layoutVerticalClusterText(
      text: '你好吗',
      fontSize: 10,
      availableWidth: 12,
      availableHeight: 40,
    );
    expect(layout.fits, isTrue);
    expect(_joined(layout), ['你好吗']);
    expect(layout.contentWidth, closeTo(12.0, 1e-9));
    expect(layout.contentHeight, closeTo(30.0, 1e-9));
  });

  test('uses the fewest columns and fills the right-most column first', () {
    final layout = layoutVerticalClusterText(
      text: '一二三四五六七八九十',
      fontSize: 10,
      availableWidth: 40,
      availableHeight: 40,
    );
    expect(layout.fits, isTrue);
    expect(_joined(layout), ['一二三四', '五六七八', '九十']);
  });

  test(
    'closing punctuation never starts a column (hang when room remains)',
    () {
      final layout = layoutVerticalClusterText(
        text: '一二三，四五',
        fontSize: 10,
        availableWidth: 24,
        availableHeight: 40,
      );
      expect(layout.fits, isTrue);
      expect(_joined(layout), ['一二三，', '四五']);
    },
  );

  test('closing punctuation pulls the previous glyph down when full', () {
    final layout = layoutVerticalClusterText(
      text: '一二三，四五',
      fontSize: 10,
      availableWidth: 36,
      availableHeight: 30,
    );
    expect(layout.fits, isTrue);
    expect(_joined(layout), ['一二', '三，四', '五']);
    for (final col in layout.columns) {
      expect(col.first, isNot('，'));
    }
  });

  test('opening brackets never end a column', () {
    final layout = layoutVerticalClusterText(
      text: '一二「三四',
      fontSize: 10,
      availableWidth: 24,
      availableHeight: 30,
    );
    expect(layout.fits, isTrue);
    expect(_joined(layout), ['一二', '「三四']);
  });

  test('stroke width reduces usable capacity', () {
    final plain = layoutVerticalClusterText(
      text: '一二三四',
      fontSize: 10,
      availableWidth: 30,
      availableHeight: 40,
    );
    expect(_joined(plain), ['一二三四']);

    final stroked = layoutVerticalClusterText(
      text: '一二三四',
      fontSize: 10,
      availableWidth: 30,
      availableHeight: 40,
      strokeWidth: 3,
    );
    expect(stroked.fits, isTrue);
    expect(_joined(stroked), ['一二', '三四']);
  });

  test('overflow still returns drawable columns with fits=false', () {
    final layout = layoutVerticalClusterText(
      text: 'abcdefgh',
      fontSize: 10,
      availableWidth: 12,
      availableHeight: 20,
    );
    expect(layout.fits, isFalse);
    expect(layout.columns.length, greaterThan(1));
    expect(layout.columns.every((c) => c.length <= 2), isTrue);
    expect(_joined(layout).join(), 'abcdefgh');
  });

  test('whitespace is dropped except between ASCII words', () {
    final cjk = layoutVerticalClusterText(
      text: '你 好\n吗',
      fontSize: 10,
      availableWidth: 12,
      availableHeight: 100,
    );
    expect(_joined(cjk), ['你好吗']);

    final ascii = layoutVerticalClusterText(
      text: 'Hi  there',
      fontSize: 10,
      availableWidth: 12,
      availableHeight: 100,
    );
    expect(_joined(ascii), ['Hi there']);
  });

  test('result collections are immutable', () {
    final layout = layoutVerticalClusterText(
      text: '你好',
      fontSize: 10,
      availableWidth: 12,
      availableHeight: 40,
    );
    expect(() => layout.columns.add(<String>['x']), throwsUnsupportedError);
    expect(() => layout.columns.first.add('x'), throwsUnsupportedError);
  });

  test('resolveVerticalDisplayGlyph maps punctuation to vertical forms', () {
    expect(resolveVerticalDisplayGlyph('「'), '﹁');
    expect(resolveVerticalDisplayGlyph('」'), '﹂');
    expect(resolveVerticalDisplayGlyph('（'), '︵');
    expect(resolveVerticalDisplayGlyph('）'), '︶');
    expect(resolveVerticalDisplayGlyph('…'), '︙');
    expect(resolveVerticalDisplayGlyph('～'), '︴');
    expect(resolveVerticalDisplayGlyph('，'), '︐');
    expect(resolveVerticalDisplayGlyph('。'), '︒');
    expect(resolveVerticalDisplayGlyph('！'), '︕');
    expect(resolveVerticalDisplayGlyph('？'), '︖');
    expect(resolveVerticalDisplayGlyph('汉'), '汉');
  });

  test(
    'layoutVerticalClusterGlyphs places RTL columns inside innerRect with stroke margin',
    () {
      const inner = Rect.fromLTWH(10, 20, 40, 50);
      const strokeWidth = 2.0;
      final placed = layoutVerticalClusterGlyphs(
        text: '甲乙丙丁戊',
        fontSize: 12,
        innerRect: inner,
        strokeWidth: strokeWidth,
      );
      expect(placed.metrics.fits, isTrue);
      expect(placed.metrics.columns.length, 2);
      expect(placed.placements, hasLength(5));

      final col0 = placed.placements.where((p) => p.columnIndex == 0).toList();
      final col1 = placed.placements.where((p) => p.columnIndex == 1).toList();
      expect(col0.first.x, greaterThan(col1.first.x));
      expect(col0[0].y, lessThan(col0[1].y));

      for (final slot in placed.placements) {
        expect(
          slot.x - strokeWidth / 2.0,
          greaterThanOrEqualTo(inner.left - 1e-6),
        );
        expect(
          slot.y - strokeWidth / 2.0,
          greaterThanOrEqualTo(inner.top - 1e-6),
        );
        expect(
          slot.x + slot.width + strokeWidth / 2.0,
          lessThanOrEqualTo(inner.right + 1e-6),
        );
        expect(
          slot.y + slot.height + strokeWidth / 2.0,
          lessThanOrEqualTo(inner.bottom + 1e-6),
        );
      }
    },
  );

  test(
    'computeTranslationClusterLayouts selects vertical font size and honors forceHorizontal',
    () {
      final tall = TranslationRegion(
        regionId: 'v-tall',
        rawIndex: 0,
        sourceLineIndices: const [0],
        originalText: '美味',
        translatedText: '美味的说',
        bounds: const OcrBounds(
          left: 0.40,
          top: 0.20,
          right: 0.54,
          bottom: 0.65,
        ),
        quad: const [],
        status: 'translated',
      );

      final autoVertical = computeTranslationClusterLayouts(
        regions: [tall],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        forceHorizontal: false,
        enableTextStroke: true,
      );
      expect(
        autoVertical.textBoxes.single.orientation,
        TranslationTextOrientation.vertical,
      );
      expect(autoVertical.textBoxes.single.overflowed, isFalse);

      final forcedHorizontal = computeTranslationClusterLayouts(
        regions: [tall],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        forceHorizontal: true,
        enableTextStroke: true,
      );
      expect(
        forcedHorizontal.textBoxes.single.orientation,
        TranslationTextOrientation.horizontal,
      );
    },
  );

  test(
    'forced vertical uses per-bubble capacity and never changes direction on overflow',
    () {
      TranslationRegion makeRegion(String id, Rect bounds, String text) =>
          TranslationRegion(
            regionId: id,
            rawIndex: 0,
            sourceLineIndices: const [],
            originalText: 'source',
            translatedText: text,
            bounds: OcrBounds(
              left: bounds.left,
              top: bounds.top,
              right: bounds.right,
              bottom: bounds.bottom,
            ),
            quad: const [],
            status: 'translated',
          );

      final result = computeTranslationClusterLayouts(
        regions: [
          makeRegion(
            'short-a',
            const Rect.fromLTRB(0.10, 0.10, 0.20, 0.30),
            '你好',
          ),
          makeRegion(
            'short-b',
            const Rect.fromLTRB(0.70, 0.60, 0.85, 0.85),
            '你好',
          ),
          makeRegion(
            'long',
            const Rect.fromLTRB(0.42, 0.12, 0.47, 0.20),
            '这是一段较长的竖排译文需要溢出检查',
          ),
        ],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        minFontSize: 10,
        maxFontSize: 10,
      );

      expect(result.textBoxes, hasLength(3));
      for (final box in result.textBoxes) {
        expect(box.orientation, TranslationTextOrientation.vertical);
      }

      for (final id in ['short-a', 'short-b']) {
        final box = result.textBoxes.singleWhere(
          (item) => item.primaryRegionId == id,
        );
        final diagnostic = result.diagnostics.singleWhere(
          (item) => item.clusterId == box.clusterId,
        );
        expect(box.overflowed, isFalse);
        expect(diagnostic.verticalFits, isTrue);
        expect(diagnostic.verticalColumns, hasLength(1));
        expect(diagnostic.verticalColumnCapacity, greaterThanOrEqualTo(2));
      }

      final longBox = result.textBoxes.singleWhere(
        (box) => box.primaryRegionId == 'long',
      );
      final longDiagnostic = result.diagnostics.singleWhere(
        (item) => item.clusterId == longBox.clusterId,
      );
      expect(longBox.orientation, TranslationTextOrientation.vertical);
      expect(longBox.overflowed, isTrue);
      expect(longDiagnostic.verticalFits, isFalse);
    },
  );

  test('spatial limit overflow preserves forced vertical direction', () {
    final region = TranslationRegion(
      regionId: 'limited-vertical',
      rawIndex: 0,
      sourceLineIndices: const [],
      originalText: 'source',
      translatedText: '你好你好你好',
      bounds: const OcrBounds(left: 0.40, top: 0.40, right: 0.45, bottom: 0.50),
      quad: const [],
      status: 'translated',
    );
    final cluster = clusterTranslationRegionsForPage(
      [region],
      pageAspectRatio: 1,
      forceHorizontal: false,
    ).single;
    const limit = Rect.fromLTRB(0.38, 0.38, 0.47, 0.53);
    final result = computeTranslationClusterLayouts(
      regions: [region],
      destRect: const Rect.fromLTWH(0, 0, 200, 200),
      cropRect: null,
      textOrientationMode: TranslationTextOrientationMode.vertical,
      minFontSize: 10,
      maxFontSize: 10,
      spatialLimitsNorm: {cluster.clusterId: limit},
    );
    final box = result.textBoxes.single;
    expect(box.orientation, TranslationTextOrientation.vertical);
    expect(box.overflowed, isTrue);
    expect(box.rect.left, greaterThanOrEqualTo(limit.left * 200));
    expect(box.rect.top, greaterThanOrEqualTo(limit.top * 200));
    expect(box.rect.right, lessThanOrEqualTo(limit.right * 200));
    expect(box.rect.bottom, lessThanOrEqualTo(limit.bottom * 200));
    expect(result.overflowClusterIds, contains(cluster.clusterId));
  });

  test(
    'horizontal English source with force vertical mode keeps horizontal clustering and erasure while laying out vertical translation',
    () {
      final line1 = TranslationRegion(
        regionId: 'en-line-1',
        rawIndex: 0,
        sourceLineIndices: const [0],
        originalText: 'I WILL',
        translatedText: '我绝',
        bounds: const OcrBounds(
          left: 0.20,
          top: 0.20,
          right: 0.52,
          bottom: 0.28,
        ),
        quad: const [],
        status: 'translated',
      );
      final line2 = TranslationRegion(
        regionId: 'en-line-2',
        rawIndex: 0,
        sourceLineIndices: const [1],
        originalText: 'NEVER GIVE',
        translatedText: '不会',
        bounds: const OcrBounds(
          left: 0.18,
          top: 0.30,
          right: 0.54,
          bottom: 0.38,
        ),
        quad: const [],
        status: 'translated',
      );
      final line3 = TranslationRegion(
        regionId: 'en-line-3',
        rawIndex: 0,
        sourceLineIndices: const [2],
        originalText: 'UP!',
        translatedText: '放弃！',
        bounds: const OcrBounds(
          left: 0.24,
          top: 0.40,
          right: 0.48,
          bottom: 0.48,
        ),
        quad: const [],
        status: 'translated',
      );

      final result = computeTranslationClusterLayouts(
        regions: [line1, line2, line3],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        enableTextStroke: true,
      );

      // Source clustering remains horizontal and merges in top-to-bottom order.
      final sourceClusters = clusterTranslationRegionsForPage([
        line1,
        line2,
        line3,
      ], pageAspectRatio: 1.0);
      expect(sourceClusters, hasLength(1));
      expect(
        sourceClusters.single.orientation,
        TranslationTextOrientation.horizontal,
      );
      expect(sourceClusters.single.mergedText, '我绝不会放弃！');

      // Erasure rects remain anchored to the 3 horizontal English source lines.
      expect(result.erasureRects, hasLength(3));
      expect(
        result.erasureRects[0].rect.width,
        greaterThan(result.erasureRects[0].rect.height),
      );

      // Output text box switches independently to vertical layout.
      final box = result.textBoxes.single;
      expect(box.orientation, TranslationTextOrientation.vertical);
      expect(box.text, '我绝不会放弃！');
      expect(box.overflowed, isFalse);
    },
  );

  test(
    'shallow wide horizontal bubble under force vertical stays bounded without invading adjacent bubble',
    () {
      final banner = TranslationRegion(
        regionId: 'en-banner',
        rawIndex: 0,
        sourceLineIndices: const [0],
        originalText: 'SCHOOL DAYS',
        translatedText: '校园日常物语纪念篇',
        bounds: const OcrBounds(
          left: 0.15,
          top: 0.10,
          right: 0.65,
          bottom: 0.17,
        ),
        quad: const [],
        status: 'translated',
      );
      final below = TranslationRegion(
        regionId: 'en-below',
        rawIndex: 0,
        sourceLineIndices: const [1],
        originalText: 'HELLO',
        translatedText: '你好',
        bounds: const OcrBounds(
          left: 0.15,
          top: 0.25,
          right: 0.45,
          bottom: 0.33,
        ),
        quad: const [],
        status: 'translated',
      );

      final result = computeTranslationClusterLayouts(
        regions: [banner, below],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        enableTextStroke: true,
      );

      final sourceClusters = clusterTranslationRegionsForPage([
        banner,
        below,
      ], pageAspectRatio: 1.0);
      expect(sourceClusters, hasLength(2));
      expect(result.textBoxes, hasLength(2));
      final bannerBox = result.textBoxes.firstWhere(
        (b) => b.primaryRegionId == 'en-banner',
      );
      final belowBox = result.textBoxes.firstWhere(
        (b) => b.primaryRegionId == 'en-below',
      );
      expect(bannerBox.orientation, TranslationTextOrientation.vertical);
      expect(bannerBox.overflowed, isTrue);
      expect(bannerBox.rect.overlaps(belowBox.rect), isFalse);
    },
  );

  test(
    'read/writeTranslationTextOrientationMode respects global, device, and comic priority with clean restoration',
    () async {
      const cid = 'comic-1';
      const sourceKey = 'src-1';
      const comicKey = '$cid@$sourceKey';

      final prevGlobal = appdata.settings['translationTextOrientationMode'];
      final prevDeviceEnabled = appdata.settings
          .isDeviceSpecificSettingsEnabled();
      final prevComicEnabled = appdata.settings.isComicSpecificSettingsEnabled(
        cid,
        sourceKey,
      );
      final prevDeviceId = appdata.settings['deviceId'] as String? ?? '';
      final rawDeviceSettings = appdata.settings['deviceSpecificSettings'];
      final Map<String, dynamic>? prevDeviceEntry =
          prevDeviceId.isNotEmpty &&
              rawDeviceSettings is Map &&
              rawDeviceSettings[prevDeviceId] is Map
          ? Map<String, dynamic>.from(rawDeviceSettings[prevDeviceId] as Map)
          : null;
      final rawComicSettings = appdata.settings['comicSpecificSettings'];
      final Map<String, dynamic>? prevComicEntry =
          rawComicSettings is Map && rawComicSettings[comicKey] is Map
          ? Map<String, dynamic>.from(rawComicSettings[comicKey] as Map)
          : null;
      final prevNotifier = translationOverlayChangedNotifier.value;

      addTearDown(() async {
        // 1. 恢复全局层设置
        if (prevGlobal == null) {
          appdata.settings.removeForTesting('translationTextOrientationMode');
        } else {
          appdata.settings['translationTextOrientationMode'] = prevGlobal;
        }

        // 2. 恢复原始 deviceId 与设备级设置条目
        final currentDeviceId = appdata.settings['deviceId'] as String? ?? '';
        if (prevDeviceId.isEmpty) {
          if (currentDeviceId.isNotEmpty) {
            appdata.settings.resetDeviceReaderSettings();
            appdata.settings.setRawForTesting('deviceId', '');
          }
        } else if (prevDeviceEntry == null) {
          appdata.settings.resetDeviceReaderSettings();
          appdata.settings.setRawForTesting('deviceId', prevDeviceId);
        } else {
          final deviceMap = appdata.settings['deviceSpecificSettings'];
          if (deviceMap is Map) {
            deviceMap[prevDeviceId] = Map<String, dynamic>.from(
              prevDeviceEntry,
            );
          }
          appdata.settings.setRawForTesting('deviceId', prevDeviceId);
        }

        // 3. 恢复漫画级设置条目
        if (prevComicEntry == null) {
          appdata.settings.resetComicReaderSettings(comicKey);
        } else {
          final comicMap = appdata.settings['comicSpecificSettings'];
          if (comicMap is Map) {
            comicMap[comicKey] = Map<String, dynamic>.from(prevComicEntry);
          }
        }

        // 4. 恢复设备级与漫画级开关状态
        if (appdata.settings.isDeviceSpecificSettingsEnabled() !=
            prevDeviceEnabled) {
          appdata.settings.setEnabledDeviceSpecificSettings(prevDeviceEnabled);
        }
        if (appdata.settings.isComicSpecificSettingsEnabled(cid, sourceKey) !=
            prevComicEnabled) {
          appdata.settings.setEnabledComicSpecificSettings(
            cid,
            sourceKey,
            prevComicEnabled,
          );
        }

        // 5. 落盘保存恢复后的状态
        await appdata.saveData();
      });

      // 1. Global tier: write Force Vertical (2)
      appdata.settings.setEnabledComicSpecificSettings(cid, sourceKey, false);
      appdata.settings.setEnabledDeviceSpecificSettings(false);
      await writeTranslationTextOrientationMode(null, null, 2);
      expect(
        readTranslationTextOrientationMode(null, null),
        TranslationTextOrientationMode.vertical,
      );
      expect(
        readTranslationTextOrientationMode(cid, sourceKey),
        TranslationTextOrientationMode.vertical,
      );
      expect(
        translationOverlayChangedNotifier.value,
        greaterThan(prevNotifier),
      );

      // 2. Device tier overrides Global: write Force Horizontal (1)
      appdata.settings.setEnabledDeviceSpecificSettings(true);
      await writeTranslationTextOrientationMode(null, null, 1);
      expect(
        readTranslationTextOrientationMode(null, null),
        TranslationTextOrientationMode.horizontal,
      );
      expect(
        readTranslationTextOrientationMode(cid, sourceKey),
        TranslationTextOrientationMode.horizontal,
      );
      expect(appdata.settings['translationTextOrientationMode'], 2);

      // 3. Comic tier overrides Device & Global: write Force Vertical (2)
      appdata.settings.setEnabledComicSpecificSettings(cid, sourceKey, true);
      await writeTranslationTextOrientationMode(cid, sourceKey, 2);
      expect(
        readTranslationTextOrientationMode(cid, sourceKey),
        TranslationTextOrientationMode.vertical,
      );
      expect(
        readTranslationTextOrientationMode(null, null),
        TranslationTextOrientationMode.horizontal,
      );

      // 4. Disabling Comic tier falls back to Device tier (horizontal)
      appdata.settings.setEnabledComicSpecificSettings(cid, sourceKey, false);
      expect(
        readTranslationTextOrientationMode(cid, sourceKey),
        TranslationTextOrientationMode.horizontal,
      );

      // 5. Disabling Device tier falls back to Global tier (vertical)
      appdata.settings.setEnabledDeviceSpecificSettings(false);
      expect(
        readTranslationTextOrientationMode(null, null),
        TranslationTextOrientationMode.vertical,
      );
      expect(
        readTranslationTextOrientationMode(cid, sourceKey),
        TranslationTextOrientationMode.vertical,
      );
    },
  );

  test(
    'Stage 3d-4a expands horizontal-to-vertical box height and increases fontSize while preserving erasure rects',
    () {
      final line1 = TranslationRegion(
        regionId: 'exp-h1',
        rawIndex: 0,
        sourceLineIndices: const [0],
        originalText: 'I WILL NEVER GIVE UP',
        translatedText: '我绝不会轻易',
        bounds: const OcrBounds(
          left: 0.25,
          top: 0.35,
          right: 0.65,
          bottom: 0.42,
        ),
        quad: const [],
        status: 'translated',
      );
      final line2 = TranslationRegion(
        regionId: 'exp-h2',
        rawIndex: 0,
        sourceLineIndices: const [1],
        originalText: 'NO MATTER WHAT HAPPENS',
        translatedText: '放弃这场战斗',
        bounds: const OcrBounds(
          left: 0.25,
          top: 0.44,
          right: 0.65,
          bottom: 0.51,
        ),
        quad: const [],
        status: 'translated',
      );

      final autoLayout = computeTranslationClusterLayouts(
        regions: [line1, line2],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.auto,
        minFontSize: 10,
        maxFontSize: 18,
      );
      final verticalLayout = computeTranslationClusterLayouts(
        regions: [line1, line2],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        minFontSize: 10,
        maxFontSize: 18,
      );

      final autoBox = autoLayout.textBoxes.single;
      final vertBox = verticalLayout.textBoxes.single;
      expect(vertBox.orientation, TranslationTextOrientation.vertical);
      expect(vertBox.overflowed, isFalse);
      expect(vertBox.rect.height, greaterThan(autoBox.rect.height));
      expect(vertBox.rect.width, lessThan(autoBox.rect.width));
      expect(vertBox.fontSize, greaterThan(10.0));
      expect(verticalLayout.erasureRects, hasLength(2));
      expect(
        verticalLayout.erasureRects[0].rect,
        autoLayout.erasureRects[0].rect,
      );
      expect(
        verticalLayout.erasureRects[1].rect,
        autoLayout.erasureRects[1].rect,
      );
    },
  );

  test(
    'Stage 3d-4a resolves candidate-candidate and candidate-default conflicts without overlap',
    () {
      final topA = TranslationRegion(
        regionId: 'c-top',
        rawIndex: 0,
        sourceLineIndices: const [0],
        originalText: 'TOP BUBBLE TEXT',
        translatedText: '上方气泡的竖排译文内容',
        bounds: const OcrBounds(
          left: 0.20,
          top: 0.22,
          right: 0.55,
          bottom: 0.32,
        ),
        quad: const [],
        status: 'translated',
      );
      final bottomB = TranslationRegion(
        regionId: 'c-bot',
        rawIndex: 0,
        sourceLineIndices: const [1],
        originalText: 'BOTTOM BUBBLE TEXT',
        translatedText: '下方气泡的竖排译文内容',
        bounds: const OcrBounds(
          left: 0.20,
          top: 0.42,
          right: 0.55,
          bottom: 0.52,
        ),
        quad: const [],
        status: 'translated',
      );
      final rightC = TranslationRegion(
        regionId: 'c-right',
        rawIndex: 0,
        sourceLineIndices: const [2],
        originalText: 'SIDE',
        translatedText: '侧边',
        bounds: const OcrBounds(
          left: 0.58,
          top: 0.20,
          right: 0.80,
          bottom: 0.54,
        ),
        quad: const [],
        status: 'translated',
      );

      final result = computeTranslationClusterLayouts(
        regions: [topA, bottomB, rightC],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        minFontSize: 10,
        maxFontSize: 18,
      );

      expect(result.textBoxes, hasLength(3));
      for (var i = 0; i < result.textBoxes.length; i++) {
        for (var j = i + 1; j < result.textBoxes.length; j++) {
          expect(
            result.textBoxes[i].rect.overlaps(result.textBoxes[j].rect),
            isFalse,
            reason:
                'Box ${result.textBoxes[i].clusterId} overlaps ${result.textBoxes[j].clusterId}',
          );
        }
      }
    },
  );

  test(
    'Stage 3d-4a produces identical layout and canonical order regardless of input region order',
    () {
      final r1 = TranslationRegion(
        regionId: 'ord-1',
        rawIndex: 0,
        sourceLineIndices: const [0],
        originalText: 'FIRST LINE',
        translatedText: '第一行竖排',
        bounds: const OcrBounds(
          left: 0.15,
          top: 0.25,
          right: 0.48,
          bottom: 0.35,
        ),
        quad: const [],
        status: 'translated',
      );
      final r2 = TranslationRegion(
        regionId: 'ord-2',
        rawIndex: 0,
        sourceLineIndices: const [1],
        originalText: 'SECOND BUBBLE',
        translatedText: '第二个独立气泡译文',
        bounds: const OcrBounds(
          left: 0.52,
          top: 0.28,
          right: 0.85,
          bottom: 0.38,
        ),
        quad: const [],
        status: 'translated',
      );
      final r3 = TranslationRegion(
        regionId: 'ord-3',
        rawIndex: 0,
        sourceLineIndices: const [2],
        originalText: 'THIRD BUBBLE',
        translatedText: '第三个下方气泡',
        bounds: const OcrBounds(
          left: 0.30,
          top: 0.55,
          right: 0.70,
          bottom: 0.65,
        ),
        quad: const [],
        status: 'translated',
      );

      final forward = computeTranslationClusterLayouts(
        regions: [r1, r2, r3],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
      );
      final reversed = computeTranslationClusterLayouts(
        regions: [r3, r1, r2],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
      );

      expect(forward.textBoxes, hasLength(3));
      expect(forward.textBoxes.map((b) => b.primaryRegionId).toList(), [
        'ord-1',
        'ord-2',
        'ord-3',
      ]);
      expect(reversed.textBoxes, hasLength(forward.textBoxes.length));
      for (var i = 0; i < forward.textBoxes.length; i++) {
        expect(forward.textBoxes[i].clusterId, reversed.textBoxes[i].clusterId);
        expect(forward.textBoxes[i].rect, reversed.textBoxes[i].rect);
        expect(forward.textBoxes[i].fontSize, reversed.textBoxes[i].fontSize);
      }
    },
  );

  test(
    'Stage 3d-4a falls back exactly to defaultRect when blocked by adjacent top/bottom neighbors or when all candidates overflow',
    () {
      // 1. Center horizontal box surrounded by 4 distinct non-merged clusters:
      // top and bottom neighbors block all vertical expansion candidates,
      // forcing an exact fallback to defaultRect.
      final centerBox = TranslationRegion(
        regionId: 'blocked-center',
        rawIndex: 0,
        sourceLineIndices: const [0],
        originalText: 'CENTER LINE',
        translatedText: '中间被阻挡译文',
        bounds: const OcrBounds(
          left: 0.35,
          top: 0.44,
          right: 0.65,
          bottom: 0.56,
        ),
        quad: const [],
        status: 'translated',
      );
      final guardTop = TranslationRegion(
        regionId: 'guard-top',
        rawIndex: 0,
        sourceLineIndices: const [1],
        originalText: 'TOP GUARD',
        translatedText: '上方独立气泡',
        bounds: const OcrBounds(
          left: 0.44,
          top: 0.15,
          right: 0.56,
          bottom: 0.42,
        ),
        quad: const [],
        status: 'translated',
      );
      final guardBottom = TranslationRegion(
        regionId: 'guard-bottom',
        rawIndex: 0,
        sourceLineIndices: const [2],
        originalText: 'BOTTOM GUARD',
        translatedText: '下方独立气泡',
        bounds: const OcrBounds(
          left: 0.44,
          top: 0.58,
          right: 0.56,
          bottom: 0.85,
        ),
        quad: const [],
        status: 'translated',
      );
      final guardLeft = TranslationRegion(
        regionId: 'guard-left',
        rawIndex: 0,
        sourceLineIndices: const [3],
        originalText: 'LEFT GUARD',
        translatedText: '左侧独立气泡',
        bounds: const OcrBounds(
          left: 0.02,
          top: 0.02,
          right: 0.22,
          bottom: 0.10,
        ),
        quad: const [],
        status: 'translated',
      );
      final guardRight = TranslationRegion(
        regionId: 'guard-right',
        rawIndex: 0,
        sourceLineIndices: const [4],
        originalText: 'RIGHT GUARD',
        translatedText: '右侧独立气泡',
        bounds: const OcrBounds(
          left: 0.78,
          top: 0.90,
          right: 0.98,
          bottom: 0.98,
        ),
        quad: const [],
        status: 'translated',
      );

      final fiveRegions = [
        centerBox,
        guardTop,
        guardBottom,
        guardLeft,
        guardRight,
      ];
      final clusters = clusterTranslationRegionsForPage(
        fiveRegions,
        pageAspectRatio: 1.0,
      );
      expect(clusters, hasLength(5));

      final autoBlocked = computeTranslationClusterLayouts(
        regions: fiveRegions,
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.auto,
      );
      final vertBlocked = computeTranslationClusterLayouts(
        regions: fiveRegions,
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
      );

      final defaultCenterRect = autoBlocked.textBoxes
          .firstWhere((b) => b.primaryRegionId == 'blocked-center')
          .rect;
      final vertCenterRect = vertBlocked.textBoxes
          .firstWhere((b) => b.primaryRegionId == 'blocked-center')
          .rect;
      expect(vertCenterRect, defaultCenterRect);

      // 2. Tiny corner box where all candidates overflow stays within destRect and falls back cleanly.
      final corner = TranslationRegion(
        regionId: 'tiny-corner',
        rawIndex: 0,
        sourceLineIndices: const [5],
        originalText: 'A',
        translatedText: '这是一段在极小角落框内无论如何都会溢出的超长译文测试字符串内容',
        bounds: const OcrBounds(
          left: 0.01,
          top: 0.01,
          right: 0.14,
          bottom: 0.07,
        ),
        quad: const [],
        status: 'translated',
      );
      final cornerAuto = computeTranslationClusterLayouts(
        regions: [corner],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.auto,
      );
      final cornerVert = computeTranslationClusterLayouts(
        regions: [corner],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
      );

      final box = cornerVert.textBoxes.single;
      expect(box.overflowed, isTrue);
      expect(box.rect.left, greaterThanOrEqualTo(0.0));
      expect(box.rect.top, greaterThanOrEqualTo(0.0));
      expect(box.rect.right, lessThanOrEqualTo(200.0));
      expect(box.rect.bottom, lessThanOrEqualTo(200.0));
      expect(box.rect, cornerAuto.textBoxes.single.rect);
    },
  );

  test(
    'Stage 3d-4a leaves native vertical and native horizontal layouts unchanged',
    () {
      final nativeVert = TranslationRegion(
        regionId: 'nv-1',
        rawIndex: 0,
        sourceLineIndices: const [0],
        originalText: '縦書き',
        translatedText: '竖排原文',
        bounds: const OcrBounds(
          left: 0.20,
          top: 0.20,
          right: 0.30,
          bottom: 0.55,
        ),
        quad: const [],
        status: 'translated',
      );
      final nativeHoriz = TranslationRegion(
        regionId: 'nh-1',
        rawIndex: 0,
        sourceLineIndices: const [1],
        originalText: 'HORIZONTAL',
        translatedText: '横排原文',
        bounds: const OcrBounds(
          left: 0.45,
          top: 0.30,
          right: 0.85,
          bottom: 0.40,
        ),
        quad: const [],
        status: 'translated',
      );

      final autoRes = computeTranslationClusterLayouts(
        regions: [nativeVert, nativeHoriz],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.auto,
      );
      final vertModeRes = computeTranslationClusterLayouts(
        regions: [nativeVert, nativeHoriz],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
      );
      final horizModeRes = computeTranslationClusterLayouts(
        regions: [nativeVert, nativeHoriz],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.horizontal,
      );

      expect(autoRes.textBoxes, hasLength(2));
      expect(
        autoRes.textBoxes[0].orientation,
        TranslationTextOrientation.vertical,
      );
      expect(
        autoRes.textBoxes[1].orientation,
        TranslationTextOrientation.horizontal,
      );

      // Native vertical box is unchanged between auto and force vertical.
      final autoVertBox = autoRes.textBoxes.firstWhere(
        (b) => b.primaryRegionId == 'nv-1',
      );
      final forcedVertBox = vertModeRes.textBoxes.firstWhere(
        (b) => b.primaryRegionId == 'nv-1',
      );
      expect(autoVertBox.rect, forcedVertBox.rect);
      expect(autoVertBox.fontSize, forcedVertBox.fontSize);
      expect(autoVertBox.overflowed, forcedVertBox.overflowed);

      // Native horizontal box is unchanged between auto and force horizontal.
      final autoHorizBox = autoRes.textBoxes.firstWhere(
        (b) => b.primaryRegionId == 'nh-1',
      );
      final forcedHorizBox = horizModeRes.textBoxes.firstWhere(
        (b) => b.primaryRegionId == 'nh-1',
      );
      expect(autoHorizBox.rect, forcedHorizBox.rect);
      expect(autoHorizBox.fontSize, forcedHorizBox.fontSize);
      expect(autoHorizBox.overflowed, forcedHorizBox.overflowed);
    },
  );

  test(
    'Stage 3d-4a preserves B expansion and backs off A in a dual-expansion conflict',
    () {
      final clusterA = TranslationRegion(
        regionId: 'dual-a',
        rawIndex: 0,
        sourceLineIndices: const [0],
        originalText: 'LINE A',
        translatedText: '短句一',
        bounds: const OcrBounds(
          left: 0.14,
          top: 0.20,
          right: 0.42,
          bottom: 0.32,
        ),
        quad: const [],
        status: 'translated',
      );
      final clusterB = TranslationRegion(
        regionId: 'dual-b',
        rawIndex: 0,
        sourceLineIndices: const [1],
        originalText: 'LINE B',
        translatedText: '短句一',
        bounds: const OcrBounds(
          left: 0.34,
          top: 0.36,
          right: 0.78,
          bottom: 0.43,
        ),
        quad: const [],
        status: 'translated',
      );

      final clusters = clusterTranslationRegionsForPage([
        clusterA,
        clusterB,
      ], pageAspectRatio: 1.0);
      expect(clusters, hasLength(2));

      const destRect = Rect.fromLTWH(0, 0, 200, 200);

      // 1. Both A and B genuinely expand without overflow when laid out independently in vertical mode
      final soloADefault = computeTranslationClusterLayouts(
        regions: [clusterA],
        destRect: destRect,
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.auto,
        minFontSize: 10,
        maxFontSize: 18,
      ).textBoxes.single;
      final soloAVert = computeTranslationClusterLayouts(
        regions: [clusterA],
        destRect: destRect,
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        minFontSize: 10,
        maxFontSize: 18,
      ).textBoxes.single;

      final soloBDefault = computeTranslationClusterLayouts(
        regions: [clusterB],
        destRect: destRect,
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.auto,
        minFontSize: 10,
        maxFontSize: 18,
      ).textBoxes.single;
      final soloBVert = computeTranslationClusterLayouts(
        regions: [clusterB],
        destRect: destRect,
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        minFontSize: 10,
        maxFontSize: 18,
      ).textBoxes.single;

      expect(soloAVert.rect, isNot(soloADefault.rect));
      expect(soloAVert.rect.height, greaterThan(soloADefault.rect.height));
      expect(soloAVert.overflowed, isFalse);
      expect(soloBVert.rect, isNot(soloBDefault.rect));
      expect(soloBVert.rect.height, greaterThan(soloBDefault.rect.height));
      expect(soloBVert.overflowed, isFalse);

      // 2. Combined layout resolves dual-expansion conflict: B retains its solo expansion and A backs off without overlap
      final combined = computeTranslationClusterLayouts(
        regions: [clusterA, clusterB],
        destRect: destRect,
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        minFontSize: 10,
        maxFontSize: 18,
      );
      expect(combined.textBoxes, hasLength(2));

      final combinedA = combined.textBoxes.firstWhere(
        (b) => b.primaryRegionId == 'dual-a',
      );
      final combinedB = combined.textBoxes.firstWhere(
        (b) => b.primaryRegionId == 'dual-b',
      );

      expect(combinedA.rect.overlaps(combinedB.rect), isFalse);
      expect(combinedB.rect, soloBVert.rect);
      expect(combinedB.fontSize, closeTo(soloBVert.fontSize, 1e-6));
      expect(combinedA.rect, isNot(soloAVert.rect));
      expect(combinedA.rect.height, lessThan(soloAVert.rect.height));
    },
  );

  test(
    'resolveVerticalExpansionConflictLoser prioritizes one-way conflict responsibility over candidate advantage',
    () {
      // 1. One-way I->J conflict: I must yield even when I has strictly higher candidate advantage (> 0)
      expect(
        resolveVerticalExpansionConflictLoser(
          indexI: 0,
          indexJ: 1,
          conflictIJ: true,
          conflictJI: false,
          advantageComparison: 10,
        ),
        0,
      );

      // 2. One-way J->I conflict: J must yield even when J has strictly higher candidate advantage (< 0)
      expect(
        resolveVerticalExpansionConflictLoser(
          indexI: 0,
          indexJ: 1,
          conflictIJ: false,
          conflictJI: true,
          advantageComparison: -10,
        ),
        1,
      );

      // 3. Two-way conflict: falls back to candidate advantage comparison (<= 0 -> J yields, > 0 -> I yields)
      expect(
        resolveVerticalExpansionConflictLoser(
          indexI: 2,
          indexJ: 5,
          conflictIJ: true,
          conflictJI: true,
          advantageComparison: 0,
        ),
        5,
      );
      expect(
        resolveVerticalExpansionConflictLoser(
          indexI: 2,
          indexJ: 5,
          conflictIJ: true,
          conflictJI: true,
          advantageComparison: -1,
        ),
        5,
      );
      expect(
        resolveVerticalExpansionConflictLoser(
          indexI: 2,
          indexJ: 5,
          conflictIJ: true,
          conflictJI: true,
          advantageComparison: 1,
        ),
        2,
      );

      // 4. No conflict: must not select any loser
      expect(
        resolveVerticalExpansionConflictLoser(
          indexI: 0,
          indexJ: 1,
          conflictIJ: false,
          conflictJI: false,
          advantageComparison: 5,
        ),
        isNull,
      );
    },
  );
}
