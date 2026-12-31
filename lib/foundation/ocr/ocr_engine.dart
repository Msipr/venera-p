import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ocr_models.dart';

abstract interface class OcrEngine {
  Future<OcrPageResult> recognize(Uint8List bytes, OcrOptions options);
}

class ImportedJsonEngine implements OcrEngine {
  const ImportedJsonEngine();

  @override
  Future<OcrPageResult> recognize(Uint8List bytes, OcrOptions options) {
    throw UnsupportedError(
      'ImportedJsonEngine only loads already imported OCR JSON',
    );
  }
}

class AppleVisionEngine implements OcrEngine {
  AppleVisionEngine({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('venera/ocr');

  final MethodChannel _channel;

  @override
  Future<OcrPageResult> recognize(Uint8List bytes, OcrOptions options) async {
    final language = options.sourceLanguage.trim();
    final effectiveLanguages = normalizeOcrRecognitionLanguages(
      options.recognitionLanguages,
      language,
    );
    final recognitionLevel = normalizeOcrRecognitionLevel(options.recognitionLevel);
    final minimumTextHeight = normalizeOcrMinimumTextHeight(options.minimumTextHeight);
    final regionOfInterest = normalizeOcrRegionOfInterest(options.regionOfInterest);
    final revision = normalizeOcrRevision(options.revision);
    final orientationOverride = normalizeOcrOrientationOverride(options.orientationOverride);
    final customWords = normalizeOcrCustomWords(options.customWords);
    final result = await _channel.invokeMethod<dynamic>('recognizeText', {
      'bytes': bytes,
      'languages': effectiveLanguages,
      'recognitionLevel': recognitionLevel,
      'usesLanguageCorrection': options.usesLanguageCorrection,
      'automaticallyDetectsLanguage': options.automaticallyDetectsLanguage,
      if (minimumTextHeight != null) 'minimumTextHeight': minimumTextHeight,
      if (regionOfInterest != null) 'regionOfInterest': regionOfInterest,
      if (revision != null) 'revision': revision,
      if (orientationOverride != null)
        'orientationOverride': orientationOverride,
      'customWords': customWords,
      'debugMode': options.debugMode,
      'includeDebugText': options.includeDebugText,
      'diagnosticLanguages': options.diagnosticLanguages,
    });

    if (result is! Map) {
      throw PlatformException(
        code: 'INVALID_NATIVE_RESPONSE',
        message: 'Apple Vision returned an invalid OCR response',
      );
    }

    final map = Map<String, dynamic>.from(result);

    final imageWidth = map['imageWidth'];
    final imageHeight = map['imageHeight'];
    final ocrRevision = map['ocrRevision'];

    if (imageWidth is! num || imageWidth <= 0) {
      throw PlatformException(
        code: 'INVALID_NATIVE_RESPONSE',
        message: 'Apple Vision imageWidth is missing or invalid',
      );
    }
    if (imageHeight is! num || imageHeight <= 0) {
      throw PlatformException(
        code: 'INVALID_NATIVE_RESPONSE',
        message: 'Apple Vision imageHeight is missing or invalid',
      );
    }
    if (ocrRevision is! num) {
      throw PlatformException(
        code: 'INVALID_NATIVE_RESPONSE',
        message: 'Apple Vision ocrRevision is missing or invalid',
      );
    }

    final lines = <OcrLine>[];
    var parsedCount = 0;
    var parseFailureCount = 0;
    final parseFailureReasons = <String>[];
    var quadFailureCount = 0;

    final rawLines = map['lines'];
    if (rawLines is! List) {
      parseFailureCount++;
      parseFailureReasons.add('linesNotList');
    } else {
      for (final rawLine in rawLines) {
        if (rawLine is! Map) {
          parseFailureCount++;
          parseFailureReasons.add('rawLineNotMap');
          continue;
        }
        final line = Map<String, dynamic>.from(rawLine);

        final rawText = line['text'];
        if (rawText is! String) {
          parseFailureCount++;
          parseFailureReasons.add('textMissingOrInvalid');
          continue;
        }

        final rawBounds = line['bounds'];
        if (rawBounds is! Map) {
          parseFailureCount++;
          parseFailureReasons.add('boundsMissing');
          continue;
        }
        final bounds = Map<String, dynamic>.from(rawBounds);
        final left = bounds['left'];
        final top = bounds['top'];
        final right = bounds['right'];
        final bottom = bounds['bottom'];
        if (left is! num || top is! num || right is! num || bottom is! num) {
          parseFailureCount++;
          parseFailureReasons.add('boundsInvalid');
          continue;
        }

        var quad = <List<double>>[];
        final rawQuad = line['quad'];
        if (rawQuad is List && rawQuad.length == 4) {
          var quadIsValid = true;
          final parsedQuad = <List<double>>[];
          for (final rawPoint in rawQuad) {
            if (rawPoint is! List || rawPoint.length < 2) {
              quadIsValid = false;
              break;
            }
            final x = rawPoint[0];
            final y = rawPoint[1];
            if (x is! num || y is! num) {
              quadIsValid = false;
              break;
            }
            parsedQuad.add(<double>[x.toDouble(), y.toDouble()]);
          }
          if (quadIsValid) {
            quad = parsedQuad;
          } else {
            quadFailureCount++;
          }
        } else if (rawQuad != null) {
          quadFailureCount++;
        }

        final confidence = line['confidence'];
        if (confidence is! num) {
          parseFailureReasons.add('confidenceMissingOrInvalid');
        }

        lines.add(
          OcrLine(
            text: rawText,
            confidence: confidence is num ? confidence.toDouble() : 0,
            bounds: OcrBounds(
              left: left.toDouble(),
              top: top.toDouble(),
              right: right.toDouble(),
              bottom: bottom.toDouble(),
            ),
            quad: quad,
          ),
        );
        parsedCount++;
      }
    }

    final diagnostic = map['debug'];
    final nativeDiagnostic = diagnostic is Map
        ? Map<String, dynamic>.from(diagnostic)
        : null;
    final nativeObservationCount = nativeDiagnostic?['observationsCount'];

    if (options.debugMode) {
      debugPrint(
        'OCR_DEBUG nativeObservations=${nativeObservationCount is num ? nativeObservationCount.toInt() : 0} '
        'dartRawLines=${rawLines is List ? rawLines.length : 0} '
        'dartParsed=$parsedCount dartParseFailures=$parseFailureCount '
        'quadFailures=$quadFailureCount reasons=${parseFailureReasons.join(',')}',
      );
      if (nativeDiagnostic != null) {
        debugPrint('OCR_DEBUG native=$nativeDiagnostic');
      }
    }

    return OcrPageResult(
      imageWidth: imageWidth.toInt(),
      imageHeight: imageHeight.toInt(),
      elapsedMs: (map['elapsedMs'] is num)
          ? (map['elapsedMs'] as num).toInt()
          : 0,
      lines: lines,
      ocrRevision: ocrRevision.toInt().toString(),
      nativeObservationCount: nativeObservationCount is num
          ? nativeObservationCount.toInt()
          : null,
      nativeDiagnostic: nativeDiagnostic,
    );
  }
}

OcrEngine createDefaultOcrEngine() {
  if (Platform.isIOS) return AppleVisionEngine();
  return const ImportedJsonEngine();
}

bool get isNativeOcrSupported => Platform.isIOS;
