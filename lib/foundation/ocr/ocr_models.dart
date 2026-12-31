import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:venera/foundation/appdata.dart';

import 'translation_models.dart';

export 'package:venera/foundation/appdata.dart' show TranslationAutoMode;
export 'translation_models.dart';
export 'translation_sampling.dart';

final ValueNotifier<int> ocrOverlayChangedNotifier = ValueNotifier<int>(0);
final ValueNotifier<int> translationOverlayChangedNotifier = ValueNotifier<int>(
  0,
);
final ValueNotifier<int> translationLayoutDiagnosticsChangedNotifier =
    ValueNotifier<int>(0);
final ValueNotifier<int> translationAutoModeChangedNotifier =
    ValueNotifier<int>(0);

int readEffectiveOcrOverlayMode(String? comicId, String? sourceKey) {
  if (comicId == null || sourceKey == null) {
    if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
      final value = appdata.settings.getDeviceReaderSetting('ocrOverlayMode');
      return value is num ? value.toInt().clamp(0, 2) : 0;
    }
    final value = appdata.settings['ocrOverlayMode'];
    return value is num ? value.toInt().clamp(0, 2) : 0;
  }
  final value = appdata.settings.getReaderSetting(
    comicId,
    sourceKey,
    'ocrOverlayMode',
  );
  return value is num ? value.toInt().clamp(0, 2) : 0;
}

Future<void> writeEffectiveOcrOverlayMode(
  String? comicId,
  String? sourceKey,
  int mode,
) async {
  final normalized = mode.clamp(0, 2);
  final isComicSpecific =
      comicId != null &&
      sourceKey != null &&
      appdata.settings.isComicSpecificSettingsEnabled(comicId, sourceKey);
  if (isComicSpecific) {
    appdata.settings.setReaderSetting(
      comicId,
      sourceKey,
      'ocrOverlayMode',
      normalized,
    );
  } else if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
    appdata.settings.setDeviceReaderSetting('ocrOverlayMode', normalized);
  } else {
    appdata.settings['ocrOverlayMode'] = normalized;
  }
  await appdata.saveData();
  notifyOcrOverlayChanged();
}

void notifyOcrOverlayChanged() {
  ocrOverlayChangedNotifier.value++;
}

bool readTranslationOverlayEnabled(String? comicId, String? sourceKey) {
  if (comicId == null || sourceKey == null) {
    if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
      return appdata.settings.getDeviceReaderSetting(
            'translationOverlayEnabled',
          ) ==
          true;
    }
    return appdata.settings['translationOverlayEnabled'] == true;
  }
  return appdata.settings.getReaderSetting(
        comicId,
        sourceKey,
        'translationOverlayEnabled',
      ) ==
      true;
}

Future<void> writeTranslationOverlayEnabled(
  String? comicId,
  String? sourceKey,
  bool enabled,
) async {
  final isComicSpecific =
      comicId != null &&
      sourceKey != null &&
      appdata.settings.isComicSpecificSettingsEnabled(comicId, sourceKey);
  if (isComicSpecific) {
    appdata.settings.setReaderSetting(
      comicId,
      sourceKey,
      'translationOverlayEnabled',
      enabled,
    );
  } else if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
    appdata.settings.setDeviceReaderSetting(
      'translationOverlayEnabled',
      enabled,
    );
  } else {
    appdata.settings['translationOverlayEnabled'] = enabled;
  }
  await appdata.saveData();
  notifyTranslationOverlayChanged();
}

void notifyTranslationOverlayChanged() {
  translationOverlayChangedNotifier.value++;
}

bool readShowTranslationCoverageRegions() =>
    appdata.settings['showTranslationCoverageRegions'] == true;

Future<void> writeShowTranslationCoverageRegions(bool enabled) async {
  appdata.settings['showTranslationCoverageRegions'] = enabled;
  await appdata.saveData();
  notifyTranslationLayoutDiagnosticsChanged();
}

void notifyTranslationLayoutDiagnosticsChanged() {
  translationLayoutDiagnosticsChangedNotifier.value++;
}

TranslationAutoMode readTranslationAutoMode(
  String? comicId,
  String? sourceKey,
) {
  if (comicId == null || sourceKey == null) {
    return appdata.settings.getDeviceTranslationAutoMode();
  }
  return appdata.settings.getTranslationAutoMode(
    comicId: comicId,
    sourceKey: sourceKey,
  );
}

Future<void> writeTranslationAutoMode(
  String? comicId,
  String? sourceKey,
  TranslationAutoMode mode,
) async {
  appdata.settings.setTranslationAutoMode(
    mode,
    comicId: comicId,
    sourceKey: sourceKey,
  );
  await appdata.saveData();
  notifyTranslationAutoModeChanged();
}

void notifyTranslationAutoModeChanged() {
  translationAutoModeChangedNotifier.value++;
}

int readTranslationTextOrientationModeValue(
  String? comicId,
  String? sourceKey,
) {
  if (comicId == null || sourceKey == null) {
    if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
      final value = appdata.settings.getDeviceReaderSetting(
        'translationTextOrientationMode',
      );
      return value is num ? value.toInt().clamp(0, 2).toInt() : 0;
    }
    final value = appdata.settings['translationTextOrientationMode'];
    return value is num ? value.toInt().clamp(0, 2).toInt() : 0;
  }
  final value = appdata.settings.getReaderSetting(
    comicId,
    sourceKey,
    'translationTextOrientationMode',
  );
  return value is num ? value.toInt().clamp(0, 2).toInt() : 0;
}

TranslationTextOrientationMode readTranslationTextOrientationMode(
  String? comicId,
  String? sourceKey,
) {
  return translationTextOrientationModeFromInt(
    readTranslationTextOrientationModeValue(comicId, sourceKey),
  );
}

Future<void> writeTranslationTextOrientationMode(
  String? comicId,
  String? sourceKey,
  int mode,
) async {
  final normalized = mode.clamp(0, 2).toInt();
  final isComicSpecific =
      comicId != null &&
      sourceKey != null &&
      appdata.settings.isComicSpecificSettingsEnabled(comicId, sourceKey);
  if (isComicSpecific) {
    appdata.settings.setReaderSetting(
      comicId,
      sourceKey,
      'translationTextOrientationMode',
      normalized,
    );
  } else if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
    appdata.settings.setDeviceReaderSetting(
      'translationTextOrientationMode',
      normalized,
    );
  } else {
    appdata.settings['translationTextOrientationMode'] = normalized;
  }
  await appdata.saveData();
  notifyTranslationOverlayChanged();
}

class OcrBounds {
  const OcrBounds({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  Map<String, dynamic> toJson() => {
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };

  factory OcrBounds.fromJson(Map<String, dynamic> json) => OcrBounds(
    left: (json['left'] as num).toDouble(),
    top: (json['top'] as num).toDouble(),
    right: (json['right'] as num).toDouble(),
    bottom: (json['bottom'] as num).toDouble(),
  );

  bool get isValid =>
      left.isFinite &&
      top.isFinite &&
      right.isFinite &&
      bottom.isFinite &&
      left >= 0 &&
      top >= 0 &&
      right <= 1 &&
      bottom <= 1 &&
      right > left &&
      bottom > top;
}

class OcrLine {
  const OcrLine({
    required this.text,
    required this.confidence,
    required this.bounds,
    required this.quad,
  });

  final String text;
  final double confidence;
  final OcrBounds bounds;
  final List<List<double>> quad;

  Map<String, dynamic> toJson() => {
    'text': text,
    'confidence': confidence,
    'bounds': bounds.toJson(),
    'quad': quad,
  };

  factory OcrLine.fromJson(Map<String, dynamic> json) {
    final quadRaw = json['quad'] as List<dynamic>;
    final quad = quadRaw
        .map(
          (point) => (point as List<dynamic>)
              .map((v) => (v as num).toDouble())
              .toList(),
        )
        .toList();
    return OcrLine(
      text: json['text'] as String,
      confidence: (json['confidence'] as num).toDouble(),
      bounds: OcrBounds.fromJson(
        Map<String, dynamic>.from(json['bounds'] as Map),
      ),
      quad: quad,
    );
  }

  bool get quadIsValid {
    if (quad.length != 4) return false;
    for (final point in quad) {
      if (point.length != 2 || !point[0].isFinite || !point[1].isFinite) {
        return false;
      }
      if (point[0] < 0 || point[0] > 1 || point[1] < 0 || point[1] > 1) {
        return false;
      }
    }
    return true;
  }
}

class OcrPage {
  const OcrPage({
    required this.rawIndex,
    required this.pageNumber,
    required this.imageKey,
    required this.imageWidth,
    required this.imageHeight,
    required this.sha256,
    required this.elapsedMs,
    required this.lines,
    this.dimensionMismatch,
    this.flutterDecodedWidth,
    this.flutterDecodedHeight,
  });

  final int rawIndex;
  final int pageNumber;
  final String imageKey;
  final int imageWidth;
  final int imageHeight;
  final String sha256;
  final int elapsedMs;
  final List<OcrLine> lines;
  final bool? dimensionMismatch;
  final int? flutterDecodedWidth;
  final int? flutterDecodedHeight;

  Map<String, dynamic> toJson({bool includeRuntimeDiagnostics = false}) {
    final json = <String, dynamic>{
      'rawIndex': rawIndex,
      'pageNumber': pageNumber,
      'imageKey': imageKey,
      'imageWidth': imageWidth,
      'imageHeight': imageHeight,
      'sha256': sha256,
      'elapsedMs': elapsedMs,
      'lines': lines.map((e) => e.toJson()).toList(),
    };
    if (dimensionMismatch != null) {
      json['dimensionMismatch'] = dimensionMismatch;
    }
    if (includeRuntimeDiagnostics) {
      if (flutterDecodedWidth != null) {
        json['flutterDecodedWidth'] = flutterDecodedWidth;
      }
      if (flutterDecodedHeight != null) {
        json['flutterDecodedHeight'] = flutterDecodedHeight;
      }
    }
    return json;
  }

  factory OcrPage.fromJson(Map<String, dynamic> json) => OcrPage(
    rawIndex: json['rawIndex'] as int,
    pageNumber: json['pageNumber'] as int,
    imageKey: json['imageKey'] as String,
    imageWidth: json['imageWidth'] as int,
    imageHeight: json['imageHeight'] as int,
    sha256: json['sha256'] as String,
    elapsedMs: json['elapsedMs'] as int,
    lines: (json['lines'] as List<dynamic>)
        .map((line) => OcrLine.fromJson(Map<String, dynamic>.from(line as Map)))
        .toList(),
    dimensionMismatch: json['dimensionMismatch'] as bool? ?? false,
    flutterDecodedWidth: json['flutterDecodedWidth'] as int?,
    flutterDecodedHeight: json['flutterDecodedHeight'] as int?,
  );

  bool get dimensionsMatchIfAvailable =>
      flutterDecodedWidth == null ||
      flutterDecodedHeight == null ||
      (imageWidth == flutterDecodedWidth &&
          imageHeight == flutterDecodedHeight);
}

class OcrChapter {
  const OcrChapter({required this.eid, required this.pages});

  final String eid;
  final List<OcrPage> pages;

  Map<String, dynamic> toJson() => {
    'eid': eid,
    'pages': pages.map((e) => e.toJson()).toList(),
  };

  factory OcrChapter.fromJson(Map<String, dynamic> json) => OcrChapter(
    eid: json['eid'] as String,
    pages: (json['pages'] as List<dynamic>)
        .map((page) => OcrPage.fromJson(Map<String, dynamic>.from(page as Map)))
        .toList(),
  );
}

class OcrDocument {
  const OcrDocument({
    required this.sourceKey,
    required this.cid,
    required this.title,
    required this.sourceLanguage,
    required this.ocrEngine,
    required this.ocrRevision,
    required this.recognitionLevel,
    required this.usesLanguageCorrection,
    required this.appVersion,
    required this.chapters,
    this.recognitionLanguages = const [],
    this.automaticallyDetectsLanguage = false,
    this.minimumTextHeight,
    this.regionOfInterest,
    this.revision,
    this.orientationOverride,
    this.customWords = const [],
    this.importedFrom,
  });

  static const int schemaVersion = 1;

  final String sourceKey;
  final String cid;
  final String title;
  final String sourceLanguage;
  final String ocrEngine;
  final String ocrRevision;
  final String recognitionLevel;
  final bool usesLanguageCorrection;
  final List<String> recognitionLanguages;
  final bool automaticallyDetectsLanguage;
  final double? minimumTextHeight;
  final Map<String, double>? regionOfInterest;
  final int? revision;
  final int? orientationOverride;
  final List<String> customWords;
  final String appVersion;
  final Map<String, dynamic>? importedFrom;
  final List<OcrChapter> chapters;

  Map<String, dynamic> toJson({bool includeRuntimeDiagnostics = false}) {
    final json = <String, dynamic>{
      'schemaVersion': schemaVersion,
      'sourceKey': sourceKey,
      'cid': cid,
      'title': title,
      'sourceLanguage': sourceLanguage,
      'ocrEngine': ocrEngine,
      'ocrRevision': ocrRevision,
      'recognitionLevel': recognitionLevel,
      'usesLanguageCorrection': usesLanguageCorrection,
      'recognitionLanguages': recognitionLanguages,
      'automaticallyDetectsLanguage': automaticallyDetectsLanguage,
      'minimumTextHeight': minimumTextHeight,
      'regionOfInterest': regionOfInterest,
      'revision': revision,
      'orientationOverride': orientationOverride,
      'customWords': customWords,
      'appVersion': appVersion,
      'chapters': chapters
          .map(
            (chapter) => <String, dynamic>{
              'eid': chapter.eid,
              'pages': chapter.pages
                  .map(
                    (page) => page.toJson(
                      includeRuntimeDiagnostics: includeRuntimeDiagnostics,
                    ),
                  )
                  .toList(),
            },
          )
          .toList(),
    };
    if (importedFrom != null) json['importedFrom'] = importedFrom;
    return json;
  }

  String toPrettyJson({bool includeRuntimeDiagnostics = false}) =>
      const JsonEncoder.withIndent(
        '  ',
      ).convert(toJson(includeRuntimeDiagnostics: includeRuntimeDiagnostics));

  factory OcrDocument.fromJson(Map<String, dynamic> json) {
    final version = json['schemaVersion'];
    if (version != 1) {
      throw FormatException('Unsupported OCR schemaVersion: $version');
    }
    return OcrDocument(
      sourceKey: json['sourceKey'] as String,
      cid: json['cid'] as String,
      title: json['title'] as String,
      sourceLanguage: json['sourceLanguage'] as String,
      ocrEngine: json['ocrEngine'] as String,
      ocrRevision: json['ocrRevision'] as String,
      recognitionLevel: json['recognitionLevel'] as String,
      usesLanguageCorrection: json['usesLanguageCorrection'] as bool,
      recognitionLanguages:
          (json['recognitionLanguages'] as List<dynamic>? ?? const <dynamic>[])
              .whereType<String>()
              .toList(),
      automaticallyDetectsLanguage:
          json['automaticallyDetectsLanguage'] as bool? ?? false,
      minimumTextHeight: normalizeOcrMinimumTextHeight(
        json['minimumTextHeight'],
      ),
      regionOfInterest: normalizeOcrRegionOfInterest(json['regionOfInterest']),
      revision: normalizeOcrRevision(json['revision']),
      orientationOverride: normalizeOcrOrientationOverride(
        json['orientationOverride'],
      ),
      customWords: normalizeOcrCustomWords(
        json['customWords'] as List<dynamic>?,
      ),
      appVersion: json['appVersion'] as String,
      importedFrom: json['importedFrom'] == null
          ? null
          : Map<String, dynamic>.from(json['importedFrom'] as Map),
      chapters: (json['chapters'] as List<dynamic>)
          .map(
            (chapter) =>
                OcrChapter.fromJson(Map<String, dynamic>.from(chapter as Map)),
          )
          .toList(),
    );
  }

  static OcrDocument? tryParseJson(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map) return null;
      return OcrDocument.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }
}

List<String> normalizeOcrRecognitionLanguages(
  List<dynamic>? values,
  String sourceLanguage,
) {
  final result = <String>[];
  for (final raw in values ?? const <dynamic>[]) {
    if (raw is! String) continue;
    final value = raw.trim();
    if (value.isEmpty || result.contains(value)) continue;
    result.add(value);
  }
  if (result.isEmpty) {
    final fallback = sourceLanguage.trim();
    if (fallback.isNotEmpty) result.add(fallback);
  }
  return result;
}

List<String> normalizeOcrCustomWords(List<dynamic>? values) {
  final result = <String>[];
  for (final raw in values ?? const <dynamic>[]) {
    if (raw is! String) continue;
    final value = raw.trim();
    if (value.isEmpty || result.contains(value)) continue;
    result.add(value);
  }
  return result;
}

String normalizeOcrRecognitionLevel(String value) =>
    value.trim().toLowerCase() == 'fast' ? 'fast' : 'accurate';

int? normalizeOcrRevision(dynamic value) {
  if (value is! num || !value.isFinite) return null;
  if (value != value.toInt()) return null;
  final revision = value.toInt();
  return revision >= 1 ? revision : null;
}

int? normalizeOcrOrientationOverride(dynamic value) {
  if (value is! num || !value.isFinite) return null;
  if (value != value.toInt()) return null;
  final orientation = value.toInt();
  return orientation >= 1 && orientation <= 8 ? orientation : null;
}

double? normalizeOcrMinimumTextHeight(dynamic value) {
  if (value is! num || !value.isFinite) return null;
  final height = value.toDouble();
  if (height < 0.0 || height > 1.0) return null;
  return height;
}

Map<String, double>? normalizeOcrRegionOfInterest(dynamic value) {
  if (value is! Map) return null;
  final x = value['x'];
  final y = value['y'];
  final width = value['width'];
  final height = value['height'];
  if (x is! num || y is! num || width is! num || height is! num) return null;
  if (!x.isFinite || !y.isFinite || !width.isFinite || !height.isFinite)
    return null;
  final dx = x.toDouble();
  final dy = y.toDouble();
  final dw = width.toDouble();
  final dh = height.toDouble();
  if (dx < 0 || dy < 0 || dw <= 0 || dh <= 0 || dx + dw > 1 || dy + dh > 1) {
    return null;
  }
  return {'x': dx, 'y': dy, 'width': dw, 'height': dh};
}

class OcrOptions {
  const OcrOptions({
    required this.sourceLanguage,
    required this.recognitionLevel,
    required this.usesLanguageCorrection,
    this.recognitionLanguages = const [],
    this.automaticallyDetectsLanguage = false,
    this.minimumTextHeight,
    this.regionOfInterest,
    this.revision,
    this.orientationOverride,
    this.customWords = const [],
    this.debugMode = false,
    this.includeDebugText = false,
    this.diagnosticLanguages = const [],
  });

  final String sourceLanguage;
  final String recognitionLevel;
  final bool usesLanguageCorrection;
  final List<String> recognitionLanguages;
  final bool automaticallyDetectsLanguage;
  final double? minimumTextHeight;
  final Map<String, double>? regionOfInterest;
  final int? revision;
  final int? orientationOverride;
  final List<String> customWords;
  final bool debugMode;
  final bool includeDebugText;
  final List<String> diagnosticLanguages;
}

class OcrPageResult {
  const OcrPageResult({
    required this.imageWidth,
    required this.imageHeight,
    required this.elapsedMs,
    required this.lines,
    required this.ocrRevision,
    this.nativeObservationCount,
    this.nativeDiagnostic,
  });

  final int imageWidth;
  final int imageHeight;
  final int elapsedMs;
  final List<OcrLine> lines;
  final String ocrRevision;
  final int? nativeObservationCount;
  final Map<String, dynamic>? nativeDiagnostic;

  bool dimensionsMatch(int flutterWidth, int flutterHeight) =>
      imageWidth == flutterWidth && imageHeight == flutterHeight;
}

extension OcrPageGeometry on OcrPage {
  double get aspectRatio =>
      imageHeight == 0 ? 0 : math.max(0, imageWidth) / math.max(1, imageHeight);
}

Uint8List textBytes(String text) => Uint8List.fromList(utf8.encode(text));
