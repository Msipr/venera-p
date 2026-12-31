import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/translation_bubble_probe.dart';

TranslationRegion region(
  String id, {
  double left = 0.1,
  int rawIndex = 3,
  String? translatedText = 'text',
}) {
  return TranslationRegion(
    regionId: id,
    rawIndex: rawIndex,
    sourceLineIndices: const [0],
    originalText: id,
    bounds: OcrBounds(left: left, top: 0.1, right: 0.5, bottom: 0.5),
    quad: const [],
    status: 'translated',
    translatedText: translatedText,
  );
}

TranslationStyleEstimator estimator([int Function()? counter]) =>
    ({
      required rgbaBytes,
      required imageWidth,
      required imageHeight,
      required regions,
    }) {
      counter?.call();
      return {
        for (final r in regions)
          r.regionId: const TranslationRegionStyle(
            backgroundColor: Color(0xffffffff),
            textColor: Color(0xff111111),
            indicatorColor: Color(0xff404040),
          ),
      };
    };

void main() {
  test('concurrent requests share loader decoder estimator', () async {
    var loads = 0, decodes = 0, estimates = 0;
    final gate = Completer<Uint8List>();
    final service = TranslationSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) {
            loads++;
            return gate.future;
          },
      decoder: (_) async {
        decodes++;
        return TranslationDecodedPage(width: 2, height: 2, rgba: Uint8List(16));
      },
      estimator: estimator(() => estimates++),
    );
    final r = region('r');
    final a = service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 1,
      imageKey: 'p',
      regions: [r],
    );
    final b = service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 1,
      imageKey: 'p',
      regions: [r],
    );
    gate.complete(Uint8List(16));
    expect(await a, await b);
    expect(loads, 1);
    expect(decodes, 1);
    expect(estimates, 1);
  });

  test('identity fields and geometry keys isolate cache', () async {
    var loads = 0;
    final service = TranslationSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) async {
            loads++;
            return Uint8List(16);
          },
      decoder: (_) async =>
          TranslationDecodedPage(width: 2, height: 2, rgba: Uint8List(16)),
      estimator: estimator(),
    );
    await service.sample(
      sourceKey: 's1',
      cid: 'c1',
      eid: 'e1',
      rawIndex: 1,
      imageKey: 'a',
      regions: [region('r')],
    );
    await service.sample(
      sourceKey: 's1',
      cid: 'c1',
      eid: 'e1',
      rawIndex: 1,
      imageKey: 'b',
      regions: [region('r')],
    );
    await service.sample(
      sourceKey: 's2',
      cid: 'c1',
      eid: 'e1',
      rawIndex: 1,
      imageKey: 'b',
      regions: [region('r')],
    );
    await service.sample(
      sourceKey: 's2',
      cid: 'c2',
      eid: 'e1',
      rawIndex: 1,
      imageKey: 'b',
      regions: [region('r')],
    );
    await service.sample(
      sourceKey: 's2',
      cid: 'c2',
      eid: 'e2',
      rawIndex: 1,
      imageKey: 'b',
      regions: [region('r')],
    );
    expect(loads, 5);
    await service.sample(
      sourceKey: 's1',
      cid: 'c1',
      eid: 'e1',
      rawIndex: 1,
      imageKey: 'a',
      regions: [region('r', left: 0.11)],
    );
    expect(loads, 6);
  });

  test(
    'geometry order is cache equivalent and region styles stay mapped',
    () async {
      var loads = 0, decodes = 0;
      final service = TranslationSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async {
              loads++;
              return Uint8List(16);
            },
        decoder: (_) async {
          decodes++;
          return TranslationDecodedPage(
            width: 2,
            height: 2,
            rgba: Uint8List(16),
          );
        },
        estimator: estimator(),
      );
      final r1 = region('r1'), r2 = region('r2', left: 0.6);
      final first = await service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'p',
        regions: [r1, r2],
      );
      final reversed = await service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'p',
        regions: [r2, r1],
      );
      expect(reversed, same(first));
      expect(first?.keys, {'r1', 'r2'});
      expect(loads, 2);
      expect(decodes, 1);
    },
  );

  test(
    'multiple regions use one decode and fragment identity shares',
    () async {
      var loads = 0, decodes = 0, estimates = 0;
      final loaderGate = Completer<Uint8List>();
      final service = TranslationSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) {
              loads++;
              return loaderGate.future;
            },
        decoder: (_) async {
          decodes++;
          return TranslationDecodedPage(
            width: 2,
            height: 2,
            rgba: Uint8List(16),
          );
        },
        estimator: estimator(() => estimates++),
      );
      final r1 = region('r1'), r2 = region('r2');

      final left = service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'p',
        regions: [r1, r2],
      );
      final right = service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'p',
        regions: [r1, r2],
      );

      await Future<void>.delayed(Duration.zero);
      expect(loads, 1);
      expect(decodes, 0);
      expect(estimates, 0);

      loaderGate.complete(Uint8List(16));
      final results = await Future.wait([left, right]);
      expect(results[1], same(results[0]));
      expect(results[0]?.keys, {'r1', 'r2'});
      expect(loads, 1);
      expect(decodes, 1);
      expect(estimates, 1);
    },
  );

  test('loader decoder estimator failures allow retry', () async {
    for (final failingPhase in ['loader', 'decoder', 'estimator']) {
      var phaseFailures = 0, loads = 0, decodes = 0, estimates = 0;
      final service = TranslationSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async {
              loads++;
              if (failingPhase == 'loader' && phaseFailures++ == 0) {
                throw Exception();
              }
              return Uint8List(16);
            },
        decoder: (_) async {
          decodes++;
          if (failingPhase == 'decoder' && phaseFailures++ == 0) {
            throw Exception();
          }
          return TranslationDecodedPage(
            width: 2,
            height: 2,
            rgba: Uint8List(16),
          );
        },
        estimator:
            ({
              required rgbaBytes,
              required imageWidth,
              required imageHeight,
              required regions,
            }) {
              estimates++;
              if (failingPhase == 'estimator' && phaseFailures++ == 0) {
                throw Exception();
              }
              return estimator()(
                rgbaBytes: rgbaBytes,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                regions: regions,
              );
            },
      );
      final r = region('r');
      expect(
        await service.sample(
          sourceKey: 's',
          cid: 'c',
          eid: 'e',
          rawIndex: 1,
          imageKey: 'p',
          regions: [r],
        ),
        isNull,
      );
      final success = await service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'p',
        regions: [r],
      );
      expect(success, isNotNull);
      expect(loads, 2);
      if (failingPhase == 'loader') {
        expect(decodes, 1);
        expect(estimates, 1);
      } else {
        expect(decodes, 2);
        expect(estimates, failingPhase == 'decoder' ? 1 : 2);
      }
      expect(
        await service.sample(
          sourceKey: 's',
          cid: 'c',
          eid: 'e',
          rawIndex: 1,
          imageKey: 'p',
          regions: [r],
        ),
        same(success),
      );
    }
  });

  test('clear protects old and new in-flight entries', () async {
    var loads = 0;
    final gates = <Completer<Uint8List>>[];
    final service = TranslationSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) {
            loads++;
            final gate = Completer<Uint8List>();
            gates.add(gate);
            return gate.future;
          },
      decoder: (_) async =>
          TranslationDecodedPage(width: 2, height: 2, rgba: Uint8List(16)),
      estimator: estimator(),
    );
    final r = region('r');
    final a = service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 1,
      imageKey: 'p',
      regions: [r],
    );
    await Future<void>.delayed(Duration.zero);
    service.clear();
    final b = service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 1,
      imageKey: 'p',
      regions: [r],
    );
    await Future<void>.delayed(Duration.zero);
    gates[0].complete(Uint8List(16));
    expect(await a, isNull);
    final third = service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 1,
      imageKey: 'p',
      regions: [r],
    );
    expect(loads, 2);
    gates[1].complete(Uint8List(16));
    final bResult = await b, thirdResult = await third;
    expect(thirdResult, same(bResult));
    final cached = service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 1,
      imageKey: 'p',
      regions: [r],
    );
    await Future<void>.delayed(Duration.zero);
    gates[2].complete(Uint8List(16));
    expect(await cached, same(bResult));
    expect(loads, 3);
    expect(service.cacheEntryCount, 1);
  });

  test('dimension validation and normalized cache keys', () async {
    var loads = 0;
    final service = TranslationSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) async {
            loads++;
            return Uint8List(16);
          },
      decoder: (_) async =>
          TranslationDecodedPage(width: 100, height: 80, rgba: Uint8List(16)),
      estimator: estimator(),
    );
    final r = region('r');
    expect(
      await service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'p',
        regions: [r],
        expectedWidth: 99,
      ),
      isNull,
    );
    expect(
      await service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'p',
        regions: [r],
        expectedHeight: 79,
      ),
      isNull,
    );
    await service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 1,
      imageKey: 'q',
      regions: [r],
    );
    await service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 1,
      imageKey: 'q',
      regions: [r],
      expectedWidth: 0,
      expectedHeight: 0,
    );
    await service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 1,
      imageKey: 'q',
      regions: [r],
      expectedWidth: -1,
      expectedHeight: -1,
    );
    expect(loads, 5);
  });

  test(
    'invalid expected dimensions skip limits without colliding with null dimensions',
    () async {
      var decodes = 0;
      final service = TranslationSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async => Uint8List(16),
        decoder: (_) async {
          decodes++;
          return TranslationDecodedPage(
            width: 2,
            height: 2,
            rgba: Uint8List(16),
          );
        },
        estimator: estimator(),
      );
      final r = region('r');

      Future<TranslationPageSamplingResult?> request({
        int? expectedWidth,
        int? expectedHeight,
      }) => service.samplePageWithExpandLimits(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'page',
        regions: [r],
        obstacleRegions: [r],
        expectedWidth: expectedWidth,
        expectedHeight: expectedHeight,
      );

      final unconstrained = await request();
      final zeroWidth = await request(expectedWidth: 0);
      final zeroHeight = await request(expectedHeight: 0);
      final negativeWidth = await request(expectedWidth: -1);
      final negativeHeight = await request(expectedHeight: -1);
      final matchingDimensions = await request(
        expectedWidth: 2,
        expectedHeight: 2,
      );
      final mismatchedDimensions = await request(
        expectedWidth: 3,
        expectedHeight: 2,
      );

      expect(unconstrained, isNotNull);
      expect(unconstrained!.expandLimits, isNotEmpty);
      expect(zeroWidth, isNotNull);
      expect(zeroWidth!.styles, isNotEmpty);
      expect(zeroWidth.expandLimits, isEmpty);
      expect(zeroHeight, isNotNull);
      expect(zeroHeight!.styles, isNotEmpty);
      expect(zeroHeight.expandLimits, isEmpty);
      expect(negativeWidth, isNotNull);
      expect(negativeWidth!.styles, isNotEmpty);
      expect(negativeWidth.expandLimits, isEmpty);
      expect(negativeHeight, isNotNull);
      expect(negativeHeight!.styles, isNotEmpty);
      expect(negativeHeight.expandLimits, isEmpty);
      expect(matchingDimensions, isNotNull);
      expect(matchingDimensions!.expandLimits, isNotEmpty);
      expect(mismatchedDimensions, isNull);

      expect(await request(), same(unconstrained));
      expect(await request(expectedWidth: 0), same(zeroWidth));
      expect(decodes, 7);
    },
  );

  test('LRU bound and immutable returned maps', () async {
    var loads = 0;
    final service = TranslationSamplingService(
      maxCacheEntries: 24,
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) async {
            loads++;
            return Uint8List(16);
          },
      decoder: (_) async =>
          TranslationDecodedPage(width: 2, height: 2, rgba: Uint8List(16)),
      estimator: estimator(),
    );
    for (var i = 0; i < 26; i++) {
      await service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: i,
        imageKey: 'p$i',
        regions: [region('r')],
      );
    }
    expect(service.cacheEntryCount, lessThanOrEqualTo(24));
    await service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 0,
      imageKey: 'p0',
      regions: [region('r')],
    );
    expect(loads, 27);
    final first = await service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 30,
      imageKey: 'immutable',
      regions: [region('x')],
    );
    expect(
      () => first!['x'] = const TranslationRegionStyle(
        backgroundColor: Colors.red,
        textColor: Colors.blue,
        indicatorColor: Colors.green,
      ),
      throwsUnsupportedError,
    );
    final hit = await service.sample(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 30,
      imageKey: 'immutable',
      regions: [region('x')],
    );
    expect(hit?['x']?.backgroundColor, const Color(0xffffffff));
  });

  test(
    'blank regions are filtered and caller mutations cannot alter sampling',
    () async {
      var loads = 0;
      var decodes = 0;
      var estimates = 0;
      var estimatedRegionIds = <String>[];
      final loaderGate = Completer<Uint8List>();
      final service = TranslationSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) {
              loads++;
              return loaderGate.future;
            },
        decoder: (_) async {
          decodes++;
          return TranslationDecodedPage(
            width: 2,
            height: 2,
            rgba: Uint8List(16),
          );
        },
        estimator:
            ({
              required rgbaBytes,
              required imageWidth,
              required imageHeight,
              required regions,
            }) {
              estimates++;
              estimatedRegionIds = regions.map((r) => r.regionId).toList();
              return estimator()(
                rgbaBytes: rgbaBytes,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                regions: regions,
              );
            },
      );

      final valid = region('valid');
      final callerRegions = <TranslationRegion>[
        valid,
        region('blank', translatedText: '   '),
      ];
      final pending = service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'p',
        regions: callerRegions,
      );
      await Future<void>.delayed(Duration.zero);
      callerRegions.add(region('added-after-snapshot'));

      expect(loads, 1);
      expect(decodes, 0);
      expect(estimates, 0);

      loaderGate.complete(Uint8List(16));
      final result = await pending;
      expect(estimatedRegionIds, ['valid']);
      expect(result?.keys, {'valid'});

      final cached = await service.sample(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'p',
        regions: [valid],
      );
      expect(cached, same(result));
      expect(loads, 2);
    },
  );

  test(
    'combined page sampling decodes once and caches no pixel buffer',
    () async {
      var decodes = 0;
      final service = TranslationSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async => Uint8List(16),
        decoder: (_) async {
          decodes++;
          return TranslationDecodedPage(
            width: 2,
            height: 2,
            rgba: Uint8List(16),
          );
        },
        estimator: estimator(),
      );
      final dialogue = region('dialogue').copyWith(
        bounds: const OcrBounds(left: 0.1, top: 0.1, right: 0.9, bottom: 0.3),
      );
      final first = await service.samplePageWithExpandLimits(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'page',
        regions: [dialogue],
        obstacleRegions: [dialogue],
        expectedWidth: 2,
        expectedHeight: 2,
      );
      final cached = await service.samplePageWithExpandLimits(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'page',
        regions: [dialogue],
        obstacleRegions: [dialogue],
        expectedWidth: 2,
        expectedHeight: 2,
      );
      expect(decodes, 1);
      expect(cached, same(first));
      expect(first, isNotNull);
      expect(first!.styles, isNotEmpty);
      expect(first.expandLimits, isNotEmpty);
      expect(first.expandLimitCandidates.keys, first.expandLimits.keys);
      final sampledVertical =
          first.expandLimitCandidates.values.single.vertical;
      expect(sampledVertical, hasLength(1));
      expect(sampledVertical.single.deduplicated, isTrue);
      expect(sampledVertical.single.widthRatios, [0.70, 0.50, 0.35]);
      expect(first.isExpandedLimit(first.expandLimits.keys.single), isFalse);
      expect(first.toString(), isNot(contains('PixelBuffer')));
      expect(first.toString(), isNot(contains('rawRgba')));
    },
  );

  test('encoded-byte digest changes invalidate derived page results', () async {
    var loads = 0, decodes = 0;
    final service = TranslationSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) async => Uint8List.fromList([++loads]),
      decoder: (_) async {
        decodes++;
        return TranslationDecodedPage(width: 2, height: 2, rgba: Uint8List(16));
      },
      estimator: estimator(),
    );
    final r = region('r');
    Future<TranslationPageSamplingResult?> request() =>
        service.samplePageWithExpandLimits(
          sourceKey: 's',
          cid: 'c',
          eid: 'e',
          rawIndex: 1,
          imageKey: 'same-path',
          regions: [r],
          obstacleRegions: [r],
        );
    final first = await request();
    final second = await request();
    expect(first, isNotNull);
    expect(second, isNotNull);
    expect(loads, 2);
    expect(decodes, 2);
  });

  test('all ExpandLimitConfig fields participate in cache identity', () async {
    expect(translationSamplingAlgorithmVersion, 'v4');
    var decodes = 0;
    final service = TranslationSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) async => Uint8List(16),
      decoder: (_) async {
        decodes++;
        return TranslationDecodedPage(width: 2, height: 2, rgba: Uint8List(16));
      },
      estimator: estimator(),
    );
    final r = region('r');
    final configs = <ExpandLimitConfig>[
      const ExpandLimitConfig(maxExpandRatio: 2.9),
      const ExpandLimitConfig(minBackgroundShare: 0.56),
      const ExpandLimitConfig(stripInkTolerance: 0.03),
      const ExpandLimitConfig(bgTolerance: 19),
      const ExpandLimitConfig(maxAreaRatio: 11),
      const ExpandLimitConfig(safetyInsetPx: 3),
      const ExpandLimitConfig(maxNewAreaNonBgRatio: 0.05),
      const ExpandLimitConfig(maxGridSide: 255),
      const ExpandLimitConfig(backgroundHistogramBinWidth: 5),
      const ExpandLimitConfig(backgroundStabilityTolerance: 19),
      const ExpandLimitConfig(minBrightBackgroundShare: 0.46),
      const ExpandLimitConfig(minBackgroundModePurity: 0.81),
      const ExpandLimitConfig(minBrightBackgroundSurroundingShare: 0.88),
      const ExpandLimitConfig(minBrightBackgroundPatchShare: 0.05),
      const ExpandLimitConfig(brightBackgroundPatchPurity: 0.76),
      const ExpandLimitConfig(darkTextPatchShare: 0.36),
      const ExpandLimitConfig(brightBackgroundPatchSide: 9),
      const ExpandLimitConfig(brightBackgroundMinGray: 193),
      const ExpandLimitConfig(darkTextMaxGray: 95),
      const ExpandLimitConfig(hardObstacleContrast: 65),
      const ExpandLimitConfig(hardObstacleStripShare: 0.21),
      const ExpandLimitConfig(otherOcrSafetyMarginPx: 3),
      const ExpandLimitConfig(horizontalSeedPolicy: SeedPolicy.auto),
      const ExpandLimitConfig(verticalSeedPolicy: SeedPolicy.alwaysContainOcr),
      const ExpandLimitConfig(
        verticalSeedWidthRatios: <double>[0.71, 0.50, 0.35],
      ),
      const ExpandLimitConfig(minVerticalSeedWidthImageRatio: 0.011),
      const ExpandLimitConfig(minVerticalSeedWidthFallbackPx: 3),
      const ExpandLimitConfig(),
      const ExpandLimitConfig(enableVerticalCorridorBackgroundFallback: false),
    ];
    final results = <Object?>[];
    for (final config in configs) {
      final result = await service.samplePageWithExpandLimits(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'page',
        regions: [r],
        obstacleRegions: [r],
        config: config,
      );
      expect(result, isNotNull);
      results.add(result);
    }
    expect(results[results.length - 2], isNot(same(results.last)));
    expect(decodes, configs.length);
  });

  test(
    'decoded dimensions that disagree with OCR reject page sampling',
    () async {
      var decodes = 0;
      final service = TranslationSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async => Uint8List(16),
        decoder: (_) async {
          decodes++;
          return TranslationDecodedPage(
            width: 2,
            height: 2,
            rgba: Uint8List(16),
          );
        },
        estimator: estimator(),
      );
      final r = region('r');
      final result = await service.samplePageWithExpandLimits(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'page',
        regions: [r],
        obstacleRegions: [r],
        expectedWidth: 3,
        expectedHeight: 2,
      );
      expect(result, isNull);
      expect(decodes, 1);
      expect(service.cacheEntryCount, 0);
    },
  );

  test(
    'obstacle geometry sorting is stable and changed bounds invalidate',
    () async {
      var decodes = 0;
      final service = TranslationSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async => Uint8List(16),
        decoder: (_) async {
          decodes++;
          return TranslationDecodedPage(
            width: 100,
            height: 100,
            rgba: Uint8List(40000),
          );
        },
        estimator: estimator(),
      );
      final a = region('a');
      final b = region('b').copyWith(
        bounds: const OcrBounds(left: 0.7, top: 0.1, right: 0.8, bottom: 0.5),
      );
      Future<TranslationPageSamplingResult?> request(
        List<TranslationRegion> obstacles,
      ) => service.samplePageWithExpandLimits(
        sourceKey: 's',
        cid: 'c',
        eid: 'e',
        rawIndex: 1,
        imageKey: 'page',
        regions: [a],
        obstacleRegions: obstacles,
      );
      final first = await request([a, b]);
      final reordered = await request([b, a]);
      final changed = await request([
        a,
        region('b').copyWith(
          bounds: const OcrBounds(
            left: 0.72,
            top: 0.1,
            right: 0.82,
            bottom: 0.5,
          ),
        ),
      ]);
      expect(first, same(reordered));
      expect(changed, isNotNull);
      expect(decodes, 2);
    },
  );
}
