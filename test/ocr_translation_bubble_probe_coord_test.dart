import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/translation_bubble_probe.dart';

TranslationBubbleProbeInput _input({
  int originalWidth = 200,
  int originalHeight = 100,
  int sampleWidth = 200,
  int sampleHeight = 100,
  Rect? cropRect,
  OcrBounds ocrBounds = const OcrBounds(
    left: 0.2,
    top: 0.2,
    right: 0.4,
    bottom: 0.4,
  ),
  List<OcrBounds> clusterBounds = const <OcrBounds>[],
  Rect destRect = const Rect.fromLTWH(0, 0, 400, 200),
  double devicePixelRatio = 1,
  int? rgbaByteLength,
}) {
  final expectedByteLength = sampleWidth > 0 && sampleHeight > 0
      ? sampleWidth * sampleHeight * 4
      : 0;
  return TranslationBubbleProbeInput(
    pixels: TranslationBubbleProbePixelData(
      width: sampleWidth,
      height: sampleHeight,
      rgbaBytes: Uint8List(rgbaByteLength ?? expectedByteLength),
    ),
    originalWidth: originalWidth,
    originalHeight: originalHeight,
    cropRect: cropRect,
    ocrBounds: ocrBounds,
    clusterBounds: clusterBounds,
    destRect: destRect,
    devicePixelRatio: devicePixelRatio,
  );
}

void main() {
  group('Translation bubble probe coordinate mapping', () {
    test('maps matching original and decoded dimensions', () {
      final result = TranslationBubbleProbeMapping.validate(_input());
      expect(result.isReady, isTrue);

      final mapped = result.mapping!.mapOcrBounds(
        const OcrBounds(left: 0.2, top: 0.2, right: 0.4, bottom: 0.4),
      );
      expect(mapped!.sampleEdges, const Rect.fromLTRB(40, 20, 80, 40));
      expect(mapped.cropLocal, const Rect.fromLTRB(0.2, 0.2, 0.4, 0.4));
      expect(mapped.destination, const Rect.fromLTRB(80, 40, 160, 80));
    });

    test(
      'maps reduced sampling dimensions and floors integer pixel indexes',
      () {
        final result = TranslationBubbleProbeMapping.validate(
          _input(
            originalWidth: 1000,
            originalHeight: 800,
            sampleWidth: 250,
            sampleHeight: 200,
          ),
        );
        final mapping = result.mapping!;
        expect(
          mapping.sampleEdgeToCropLocal(const Offset(50, 40)),
          const Offset(0.2, 0.2),
        );
        expect(
          mapping.cropLocalToSamplePixelIndex(const Offset(0.213, 0.217)),
          const Offset(53, 43),
        );
      },
    );

    test(
      'keeps floating point round trips within the documented tolerance',
      () {
        final mapping = TranslationBubbleProbeMapping.validate(
          _input(
            originalWidth: 1500,
            originalHeight: 1200,
            sampleWidth: 375,
            sampleHeight: 300,
            cropRect: const Rect.fromLTRB(0.13, 0.07, 0.91, 0.94),
            ocrBounds: const OcrBounds(
              left: 0.2,
              top: 0.2,
              right: 0.7,
              bottom: 0.8,
            ),
          ),
        ).mapping!;
        const point = Offset(0.3712345, 0.6287654);
        expect(mapping.cropLocalRoundTrips(point), isTrue);

        final sample = mapping.cropLocalToSampleEdge(point)!;
        final returned = mapping.sampleEdgeToCropLocal(sample)!;
        expect((returned.dx - point.dx).abs(), lessThanOrEqualTo(1e-6));
        expect((returned.dy - point.dy).abs(), lessThanOrEqualTo(1e-6));
      },
    );

    test('applies non-zero crop offsets and keeps quantized edges in crop', () {
      final mapping = TranslationBubbleProbeMapping.validate(
        _input(
          originalWidth: 100,
          originalHeight: 100,
          sampleWidth: 100,
          sampleHeight: 100,
          cropRect: const Rect.fromLTRB(0.25, 0.1, 0.75, 0.9),
          ocrBounds: const OcrBounds(
            left: 0.3,
            top: 0.2,
            right: 0.7,
            bottom: 0.8,
          ),
        ),
      ).mapping!;

      expect(mapping.sampleEdgeToCropLocal(const Offset(25, 10)), Offset.zero);
      expect(
        mapping.sampleEdgeToCropLocal(const Offset(75, 90)),
        const Offset(1, 1),
      );
      expect(
        mapping.cropLocalToSamplePixelIndex(Offset.zero),
        const Offset(25, 10),
      );
      expect(
        mapping.cropLocalToSamplePixelIndex(const Offset(1, 1)),
        const Offset(74, 89),
      );
      expect(mapping.sampleEdgeToCropLocal(const Offset(75.5, 90)), isNull);
      expect(mapping.samplePixelAt(const Offset(74, 89)), isNotNull);
      expect(mapping.samplePixelAt(const Offset(75, 89)), isNull);
    });

    test(
      'maps destination scale and offset in logical pixels for each size',
      () {
        final small = TranslationBubbleProbeMapping.validate(
          _input(destRect: const Rect.fromLTWH(10, 20, 200, 100)),
        ).mapping!;
        final large = TranslationBubbleProbeMapping.validate(
          _input(destRect: const Rect.fromLTWH(30, 40, 800, 400)),
        ).mapping!;

        expect(
          small.cropLocalToDestination(const Offset(0.25, 0.5)),
          const Offset(60, 70),
        );
        expect(
          large.cropLocalToDestination(const Offset(0.25, 0.5)),
          const Offset(230, 240),
        );
        expect(
          large.destinationToCropLocal(const Offset(230, 240)),
          const Offset(0.25, 0.5),
        );

        final highDpr = TranslationBubbleProbeMapping.validate(
          _input(
            destRect: const Rect.fromLTWH(30, 40, 800, 400),
            devicePixelRatio: 3,
          ),
        ).mapping!;
        expect(
          highDpr.cropLocalToDestination(const Offset(0.25, 0.5)),
          const Offset(230, 240),
        );
      },
    );

    test(
      'rejects invalid dimensions, pixel data, crop, transform, and bounds',
      () {
        for (final input in [
          _input(originalWidth: 0),
          _input(originalWidth: -1),
          _input(originalHeight: -1),
          _input(sampleWidth: 0),
          _input(sampleHeight: -1),
        ]) {
          expect(
            TranslationBubbleProbeMapping.validate(input).diagnostic.status,
            TranslationBubbleProbeStatus.invalidGeometry,
          );
        }

        expect(
          TranslationBubbleProbeMapping.validate(
            _input(rgbaByteLength: 3),
          ).diagnostic.reason,
          TranslationBubbleProbeReason.invalidPixelData,
        );
        expect(
          TranslationBubbleProbeMapping.validate(
            _input(cropRect: const Rect.fromLTRB(-0.1, 0, 1, 1)),
          ).diagnostic.reason,
          TranslationBubbleProbeReason.invalidCropRect,
        );
        expect(
          TranslationBubbleProbeMapping.validate(
            _input(cropRect: const Rect.fromLTRB(0.1, 0, 0.1, 1)),
          ).diagnostic.reason,
          TranslationBubbleProbeReason.invalidCropRect,
        );
        expect(
          TranslationBubbleProbeMapping.validate(
            _input(destRect: const Rect.fromLTWH(0, 0, 0, 10)),
          ).diagnostic.reason,
          TranslationBubbleProbeReason.invalidTargetMapping,
        );
        expect(
          TranslationBubbleProbeMapping.validate(
            _input(devicePixelRatio: double.nan),
          ).diagnostic.reason,
          TranslationBubbleProbeReason.invalidTargetMapping,
        );
        expect(
          TranslationBubbleProbeMapping.validate(
            _input(
              ocrBounds: const OcrBounds(
                left: 0.4,
                top: 0.2,
                right: 0.2,
                bottom: 0.4,
              ),
            ),
          ).diagnostic.reason,
          TranslationBubbleProbeReason.invalidOcrBounds,
        );
        expect(
          TranslationBubbleProbeMapping.validate(
            _input(
              cropRect: const Rect.fromLTRB(0.3, 0.3, 0.8, 0.8),
              ocrBounds: const OcrBounds(
                left: 0.2,
                top: 0.4,
                right: 0.4,
                bottom: 0.6,
              ),
            ),
          ).diagnostic.reason,
          TranslationBubbleProbeReason.ocrBoundsOutsideCrop,
        );

        final mapping = TranslationBubbleProbeMapping.validate(
          _input(),
        ).mapping!;
        expect(mapping.sampleEdgeToCropLocal(const Offset(-1, 2)), isNull);
        expect(
          mapping.cropLocalToSampleEdge(const Offset(double.infinity, 0)),
          isNull,
        );
        expect(
          mapping.cropLocalToDestination(const Offset(double.nan, 0)),
          isNull,
        );
        expect(mapping.samplePixelAt(const Offset(1.5, 2)), isNull);
      },
    );

    test(
      'probe remains not ready and never emits a trusted image boundary',
      () {
        final result = probeTranslationBubble(_input());
        expect(result.diagnostic.status, TranslationBubbleProbeStatus.notReady);
        expect(
          result.diagnostic.reason,
          TranslationBubbleProbeReason.probeNotImplemented,
        );
        expect(result.diagnostic.confidence, 0);
        expect(result.mapping, isNotNull);
      },
    );
  });
}
