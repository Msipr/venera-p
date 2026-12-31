import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';

import 'ocr_models.dart';

export 'ocr_perf_diag.dart';

export 'translation_engine.dart';
export 'translation_cover_geometry.dart';

class TranslationRegion {
  const TranslationRegion({
    required this.regionId,
    required this.rawIndex,
    required this.sourceLineIndices,
    required this.originalText,
    required this.bounds,
    required this.quad,
    required this.status,
    this.translatedText,
    this.userEditedText,
    this.type,
    this.confidence,
  });

  final String regionId;
  final int rawIndex;
  final List<int> sourceLineIndices;
  final String originalText;
  final String? translatedText;
  final String? userEditedText;
  final OcrBounds bounds;
  final List<List<double>> quad;
  final String status;
  final String? type;
  final double? confidence;

  String? get displayText {
    final edited = userEditedText?.trim();
    if (edited != null && edited.isNotEmpty) return edited;
    final translated = translatedText?.trim();
    if (translated != null && translated.isNotEmpty) return translated;
    return null;
  }

  /// Legacy Stage 4A/4B disk records without a `type` field behave as
  /// `dialogue` only when already translated/edited with non-empty text.
  bool get isLegacyTranslatedDialogueCompat =>
      type == null &&
      (status == 'translated' || status == 'edited') &&
      (displayText?.trim().isNotEmpty ?? false);

  /// Explicit renderability whitelist: only `translated` or `edited` regions
  /// with non-empty display text may enter any rendering track.
  bool get isRenderableTranslationWhitelist =>
      (status == 'translated' || status == 'edited') &&
      (displayText?.trim().isNotEmpty ?? false);

  /// Track A (erasure + replacement text): whitelisted `dialogue` regions and
  /// legacy `type == null` translated/edited records.
  bool get isTrackADialogueRenderable =>
      isRenderableTranslationWhitelist &&
      (type == 'dialogue' || isLegacyTranslatedDialogueCompat);

  /// Track B (original artwork preserved + `PS:` footnote): whitelisted `sfx`
  /// and `unknown` regions.
  bool get isTrackBFootnoteRenderable =>
      isRenderableTranslationWhitelist && (type == 'sfx' || type == 'unknown');

  TranslationRegion copyWith({
    String? regionId,
    int? rawIndex,
    List<int>? sourceLineIndices,
    String? originalText,
    String? translatedText,
    bool clearTranslatedText = false,
    String? userEditedText,
    bool clearUserEditedText = false,
    OcrBounds? bounds,
    List<List<double>>? quad,
    String? status,
    String? type,
    bool clearType = false,
    double? confidence,
    bool clearConfidence = false,
  }) {
    return TranslationRegion(
      regionId: regionId ?? this.regionId,
      rawIndex: rawIndex ?? this.rawIndex,
      sourceLineIndices: sourceLineIndices ?? this.sourceLineIndices,
      originalText: originalText ?? this.originalText,
      translatedText: clearTranslatedText
          ? null
          : (translatedText ?? this.translatedText),
      userEditedText: clearUserEditedText
          ? null
          : (userEditedText ?? this.userEditedText),
      bounds: bounds ?? this.bounds,
      quad: quad ?? this.quad,
      status: status ?? this.status,
      type: clearType ? null : (type ?? this.type),
      confidence: clearConfidence
          ? null
          : parseValidTranslationConfidence(confidence ?? this.confidence),
    );
  }

  Map<String, dynamic> toJson() {
    final validConfidence = parseValidTranslationConfidence(confidence);
    return {
      'regionId': regionId,
      'rawIndex': rawIndex,
      'sourceLineIndices': sourceLineIndices,
      'originalText': originalText,
      'translatedText': translatedText,
      'userEditedText': userEditedText,
      'bounds': bounds.toJson(),
      'quad': quad,
      'status': status,
      if (type != null) 'type': type,
      if (validConfidence != null) 'confidence': validConfidence,
    };
  }

  factory TranslationRegion.fromJson(Map<String, dynamic> json) {
    final quadRaw = json['quad'];
    final quad = quadRaw is List
        ? quadRaw
              .whereType<List>()
              .map((point) => point.map((v) => (v as num).toDouble()).toList())
              .toList()
        : <List<double>>[];
    return TranslationRegion(
      regionId: json['regionId'] as String? ?? '',
      rawIndex: (json['rawIndex'] as num).toInt(),
      sourceLineIndices:
          ((json['sourceLineIndices'] as List<dynamic>? ?? const [])
              .whereType<num>()
              .map((v) => v.toInt())
              .toList()),
      originalText: json['originalText'] as String? ?? '',
      translatedText: json['translatedText'] as String?,
      userEditedText: json['userEditedText'] as String?,
      bounds: OcrBounds.fromJson(
        Map<String, dynamic>.from(json['bounds'] as Map),
      ),
      quad: quad,
      status: json['status'] as String? ?? 'pending',
      type: json['type'] is String ? json['type'] as String : null,
      confidence: parseValidTranslationConfidence(json['confidence']),
    );
  }
}

class TranslationPage {
  const TranslationPage({required this.rawIndex, required this.regions});

  final int rawIndex;
  final List<TranslationRegion> regions;

  Map<String, dynamic> toJson() => {
    'rawIndex': rawIndex,
    'regions': regions.map((region) => region.toJson()).toList(),
  };

  factory TranslationPage.fromJson(Map<String, dynamic> json) =>
      TranslationPage(
        rawIndex: (json['rawIndex'] as num).toInt(),
        regions: ((json['regions'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map(
              (region) =>
                  TranslationRegion.fromJson(Map<String, dynamic>.from(region)),
            )
            .toList()),
      );
}

class TranslationDocument {
  const TranslationDocument({
    required this.schemaVersion,
    required this.sourceKey,
    required this.cid,
    required this.eid,
    required this.ocrParamHash,
    required this.pages,
  });

  final int schemaVersion;
  final String sourceKey;
  final String cid;
  final String eid;
  final String ocrParamHash;
  final List<TranslationPage> pages;

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'sourceKey': sourceKey,
    'cid': cid,
    'eid': eid,
    'ocrParamHash': ocrParamHash,
    'pages': pages.map((page) => page.toJson()).toList(),
  };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory TranslationDocument.fromJson(Map<String, dynamic> json) {
    if (json['schemaVersion'] is! num ||
        (json['schemaVersion'] as num).toInt() != 1) {
      throw const FormatException('Unsupported translation schemaVersion');
    }
    return TranslationDocument(
      schemaVersion: 1,
      sourceKey: json['sourceKey'] as String,
      cid: json['cid'] as String,
      eid: json['eid'] as String,
      ocrParamHash: json['ocrParamHash'] as String,
      pages: ((json['pages'] as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map(
            (page) => TranslationPage.fromJson(Map<String, dynamic>.from(page)),
          )
          .toList()),
    );
  }

  static TranslationDocument? tryParseJson(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map) return null;
      return TranslationDocument.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }
}

String deterministicTranslationRegionId(
  String eid,
  int rawIndex,
  int lineIndex,
) {
  return 'e${eid}_p$rawIndex'
      '_l$lineIndex';
}

List<TranslationRegion> buildTranslationRegionsFromOcrPage(
  String eid,
  OcrPage page,
) {
  final regions = <TranslationRegion>[];
  for (var lineIndex = 0; lineIndex < page.lines.length; lineIndex++) {
    final line = page.lines[lineIndex];
    regions.add(
      TranslationRegion(
        regionId: deterministicTranslationRegionId(
          eid,
          page.rawIndex,
          lineIndex,
        ),
        rawIndex: page.rawIndex,
        sourceLineIndices: [lineIndex],
        originalText: line.text,
        bounds: line.bounds,
        quad: line.quad,
        status: 'pending',
      ),
    );
  }
  return regions;
}

class TranslationImportResult {
  const TranslationImportResult({
    required this.document,
    required this.successCount,
    required this.skippedCount,
    required this.reasons,
  });

  final TranslationDocument? document;
  final int successCount;
  final int skippedCount;
  final Map<String, int> reasons;
}

TranslationImportResult validateAndImportTranslationDocument({
  required String sourceJson,
  required OcrDocument ocrDocument,
  required String sourceKey,
  required String cid,
  required String eid,
  required String ocrParamHash,
}) {
  Map<String, dynamic> root;
  try {
    final decoded = jsonDecode(sourceJson);
    if (decoded is! Map) {
      return const TranslationImportResult(
        document: null,
        successCount: 0,
        skippedCount: 0,
        reasons: {'JSON/版本无效': 1},
      );
    }
    root = Map<String, dynamic>.from(decoded);
  } catch (_) {
    return const TranslationImportResult(
      document: null,
      successCount: 0,
      skippedCount: 0,
      reasons: {'JSON/版本无效': 1},
    );
  }

  if (root['schemaVersion'] is! num ||
      (root['schemaVersion'] as num).toInt() != 1) {
    return const TranslationImportResult(
      document: null,
      successCount: 0,
      skippedCount: 0,
      reasons: {'JSON/版本无效': 1},
    );
  }

  for (final key in <String>['sourceKey', 'cid', 'eid', 'ocrParamHash']) {
    if (root[key] is! String) {
      return TranslationImportResult(
        document: null,
        successCount: 0,
        skippedCount: 0,
        reasons: {'文档身份字段缺失': 1},
      );
    }
  }
  if (root['sourceKey'] != sourceKey ||
      root['cid'] != cid ||
      root['eid'] != eid ||
      root['ocrParamHash'] != ocrParamHash) {
    return const TranslationImportResult(
      document: null,
      successCount: 0,
      skippedCount: 0,
      reasons: {'文档身份不匹配': 1},
    );
  }

  if (ocrDocument.sourceKey != sourceKey || ocrDocument.cid != cid) {
    return const TranslationImportResult(
      document: null,
      successCount: 0,
      skippedCount: 0,
      reasons: {'OCR文档身份不匹配': 1},
    );
  }

  final targetChapter = ocrDocument.chapters
      .where((chapter) => chapter.eid == eid)
      .toList();
  if (targetChapter.length != 1) {
    return const TranslationImportResult(
      document: null,
      successCount: 0,
      skippedCount: 0,
      reasons: {'OCR章节身份无效': 1},
    );
  }
  if (root['pages'] is! List) {
    return const TranslationImportResult(
      document: null,
      successCount: 0,
      skippedCount: 0,
      reasons: {'顶层pages非数组': 1},
    );
  }

  final pages = targetChapter.first.pages;
  final pageByRawIndex = <int, OcrPage>{
    for (final page in pages) page.rawIndex: page,
  };
  final regionLineIndex = <String, (OcrPage, int, OcrLine)>{};
  for (final page in pages) {
    for (var lineIndex = 0; lineIndex < page.lines.length; lineIndex++) {
      final line = page.lines[lineIndex];
      regionLineIndex[deterministicTranslationRegionId(
        eid,
        page.rawIndex,
        lineIndex,
      )] = (
        page,
        lineIndex,
        line,
      );
    }
  }

  final reasons = <String, int>{};
  final acceptedByRawIndex = <int, List<TranslationRegion>>{};
  final seenRegionIds = <String>{};
  var skipped = 0;
  var success = 0;

  void addSkip(String reason) {
    skipped++;
    reasons[reason] = (reasons[reason] ?? 0) + 1;
  }

  for (final rawPage in root['pages'] as List) {
    if (rawPage is! Map) {
      addSkip('非对象页项');
      continue;
    }
    final pageMap = Map<String, dynamic>.from(rawPage);
    final rawIndexValue = pageMap['rawIndex'];
    if (rawIndexValue is! int ||
        rawIndexValue < 0 ||
        !pageByRawIndex.containsKey(rawIndexValue)) {
      addSkip('无效页rawIndex');
      continue;
    }
    final regionsValue = pageMap['regions'];
    if (regionsValue is! List) {
      addSkip('页regions非数组');
      continue;
    }

    for (final rawRegion in regionsValue) {
      if (rawRegion is! Map) {
        addSkip('非对象区域项');
        continue;
      }
      final regionMap = Map<String, dynamic>.from(rawRegion);
      final regionRawIndex = regionMap['rawIndex'];
      if (regionRawIndex is! int) {
        addSkip('无效区域rawIndex');
        continue;
      }
      if (regionRawIndex != rawIndexValue) {
        addSkip('区域rawIndex与页不一致');
        continue;
      }
      final regionId = regionMap['regionId'];
      if (regionId is! String ||
          !regionLineIndex.containsKey(regionId) ||
          regionLineIndex[regionId]!.$1.rawIndex != rawIndexValue) {
        addSkip('未知或格式错误的regionId');
        continue;
      }
      if (seenRegionIds.contains(regionId)) {
        addSkip('重复regionId');
        continue;
      }
      final translated = regionMap['translatedText'];
      final edited = regionMap['userEditedText'];
      final status = regionMap['status'] is String
          ? regionMap['status'] as String
          : 'pending';
      final type = regionMap['type'] is String
          ? regionMap['type'] as String
          : null;
      final confidence = parseValidTranslationConfidence(
        regionMap['confidence'],
      );
      final displayText = edited is String && edited.trim().isNotEmpty
          ? edited
          : translated is String
          ? translated
          : null;
      final isTranslatedNoise =
          status == 'translated' &&
          type == TranslationRegionSemanticType.noise.wireName;
      if (!isTranslatedNoise &&
          (displayText == null || displayText.trim().isEmpty)) {
        addSkip('有效译文为空');
        continue;
      }

      final authoritative = regionLineIndex[regionId]!;
      final lineIndex = authoritative.$2;
      final line = authoritative.$3;
      final normalizedTranslated = translated is String
          ? (isTranslatedNoise && translated.trim().isEmpty ? null : translated)
          : null;
      final region = TranslationRegion(
        regionId: regionId,
        rawIndex: regionRawIndex,
        sourceLineIndices: [lineIndex],
        originalText: line.text,
        translatedText: normalizedTranslated,
        userEditedText: edited is String ? edited : null,
        bounds: line.bounds,
        quad: line.quad,
        status: status,
        type: type,
        confidence: confidence,
      );
      seenRegionIds.add(regionId);
      acceptedByRawIndex
          .putIfAbsent(regionRawIndex, () => <TranslationRegion>[])
          .add(region);
      success++;
    }
  }

  if (success == 0) {
    return TranslationImportResult(
      document: null,
      successCount: 0,
      skippedCount: skipped,
      reasons: reasons,
    );
  }

  final acceptedPages = <TranslationPage>[];
  for (final page in pages) {
    final regions = acceptedByRawIndex[page.rawIndex];
    if (regions != null && regions.isNotEmpty) {
      acceptedPages.add(
        TranslationPage(rawIndex: page.rawIndex, regions: regions),
      );
    }
  }
  return TranslationImportResult(
    document: TranslationDocument(
      schemaVersion: 1,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: ocrParamHash,
      pages: acceptedPages,
    ),
    successCount: success,
    skippedCount: skipped,
    reasons: reasons,
  );
}

class TranslationRegionRect {
  const TranslationRegionRect({
    required this.regionId,
    required this.rect,
    required this.fontSize,
    required this.overflowed,
  });

  final String regionId;
  final Rect rect;
  final double fontSize;
  final bool overflowed;
}

class TranslationLayoutResult {
  const TranslationLayoutResult({
    required this.rects,
    required this.overflowRegionIds,
  });

  final List<TranslationRegionRect> rects;
  final Set<String> overflowRegionIds;
}

const kTranslationPlateHorizontalPadding = 4.0;
const kTranslationPlateVerticalPadding = 3.0;
const kTranslationTextLineHeight = 1.15;

TranslationLayoutResult computeTranslationRegionRects({
  required List<TranslationRegion> regions,
  required Rect destRect,
  required Rect? cropRect,
  double expansion = 8,
  double minFontSize = 10,
  double maxFontSize = 18,
}) {
  final boundedExpansion = math.min(12.0, math.max(0.0, expansion));
  final minFont = math.min(minFontSize, maxFontSize);
  final maxFont = math.max(minFontSize, maxFontSize);
  final baseRects = <Rect>[];
  final expandedRects = <Rect>[];
  final activeRegions = <TranslationRegion>[];

  for (final region in regions) {
    if (!region.isTrackADialogueRenderable) continue;
    final displayText = region.displayText;
    if (displayText == null || displayText.trim().isEmpty) continue;
    if (cropRect != null &&
        !(region.bounds.right > cropRect.left &&
            region.bounds.left < cropRect.right &&
            region.bounds.bottom > cropRect.top &&
            region.bounds.top < cropRect.bottom)) {
      continue;
    }

    final cropLeft = cropRect?.left ?? 0.0;
    final cropTop = cropRect?.top ?? 0.0;
    final cropWidth = cropRect?.width ?? 1.0;
    final cropHeight = cropRect?.height ?? 1.0;
    final left = ((region.bounds.left - cropLeft) / cropWidth).clamp(0.0, 1.0);
    final top = ((region.bounds.top - cropTop) / cropHeight).clamp(0.0, 1.0);
    final right = ((region.bounds.right - cropLeft) / cropWidth).clamp(
      0.0,
      1.0,
    );
    final bottom = ((region.bounds.bottom - cropTop) / cropHeight).clamp(
      0.0,
      1.0,
    );
    var baseRect = Rect.fromLTRB(
      destRect.left + left * destRect.width,
      destRect.top + top * destRect.height,
      destRect.left + right * destRect.width,
      destRect.top + bottom * destRect.height,
    ).intersect(destRect);
    if (baseRect.width <= 0 || baseRect.height <= 0) continue;

    var expandedRect = baseRect.inflate(boundedExpansion).intersect(destRect);
    if (expandedRect.width <= 0 || expandedRect.height <= 0) {
      expandedRect = baseRect;
    }
    activeRegions.add(region);
    baseRects.add(baseRect);
    expandedRects.add(expandedRect);
  }

  // Deterministic pairwise collision stopping for adjacent, non-overlapping bases.
  for (var i = 0; i < expandedRects.length; i++) {
    for (var j = i + 1; j < expandedRects.length; j++) {
      final baseI = baseRects[i];
      final baseJ = baseRects[j];
      var ri = expandedRects[i].intersect(destRect);
      var rj = expandedRects[j].intersect(destRect);

      if (ri.overlaps(rj)) {
        if (!baseI.overlaps(baseJ)) {
          if (baseI.right <= baseJ.left) {
            final gap = baseJ.left - baseI.right;
            final mid = (baseI.right + baseJ.left) / 2.0;
            final halfGap = math.min(1.0, gap / 2.0);
            ri = Rect.fromLTRB(
              ri.left,
              ri.top,
              math.max(baseI.right, math.min(ri.right, mid - halfGap)),
              ri.bottom,
            );
            rj = Rect.fromLTRB(
              math.min(baseJ.left, math.max(rj.left, mid + halfGap)),
              rj.top,
              rj.right,
              rj.bottom,
            );
          } else if (baseJ.right <= baseI.left) {
            final gap = baseI.left - baseJ.right;
            final mid = (baseJ.right + baseI.left) / 2.0;
            final halfGap = math.min(1.0, gap / 2.0);
            ri = Rect.fromLTRB(
              math.min(baseI.left, math.max(ri.left, mid + halfGap)),
              ri.top,
              ri.right,
              ri.bottom,
            );
            rj = Rect.fromLTRB(
              rj.left,
              rj.top,
              math.max(baseJ.right, math.min(rj.right, mid - halfGap)),
              rj.bottom,
            );
          } else if (baseI.bottom <= baseJ.top) {
            final gap = baseJ.top - baseI.bottom;
            final mid = (baseI.bottom + baseJ.top) / 2.0;
            final halfGap = math.min(1.0, gap / 2.0);
            ri = Rect.fromLTRB(
              ri.left,
              ri.top,
              ri.right,
              math.max(baseI.bottom, math.min(ri.bottom, mid - halfGap)),
            );
            rj = Rect.fromLTRB(
              rj.left,
              math.min(baseJ.top, math.max(rj.top, mid + halfGap)),
              rj.right,
              rj.bottom,
            );
          } else if (baseJ.bottom <= baseI.top) {
            final gap = baseI.top - baseJ.bottom;
            final mid = (baseJ.bottom + baseI.top) / 2.0;
            final halfGap = math.min(1.0, gap / 2.0);
            ri = Rect.fromLTRB(
              ri.left,
              math.min(baseI.top, math.max(ri.top, mid + halfGap)),
              ri.right,
              ri.bottom,
            );
            rj = Rect.fromLTRB(
              rj.left,
              rj.top,
              rj.right,
              math.max(baseJ.bottom, math.min(rj.bottom, mid - halfGap)),
            );
          }
        } else {
          if (baseI.left >= baseJ.left) {
            ri = Rect.fromLTRB(
              math.max(ri.left, baseI.left),
              ri.top,
              ri.right,
              ri.bottom,
            );
          }
          if (baseJ.left >= baseI.left) {
            rj = Rect.fromLTRB(
              math.max(rj.left, baseJ.left),
              rj.top,
              rj.right,
              rj.bottom,
            );
          }
          if (baseI.right <= baseJ.right) {
            ri = Rect.fromLTRB(
              ri.left,
              ri.top,
              math.min(ri.right, baseI.right),
              ri.bottom,
            );
          }
          if (baseJ.right <= baseI.right) {
            rj = Rect.fromLTRB(
              rj.left,
              rj.top,
              math.min(rj.right, baseJ.right),
              rj.bottom,
            );
          }
          if (baseI.top >= baseJ.top) {
            ri = Rect.fromLTRB(
              ri.left,
              math.max(ri.top, baseI.top),
              ri.right,
              ri.bottom,
            );
          }
          if (baseJ.top >= baseI.top) {
            rj = Rect.fromLTRB(
              rj.left,
              math.max(rj.top, baseJ.top),
              rj.right,
              rj.bottom,
            );
          }
          if (baseI.bottom <= baseJ.bottom) {
            ri = Rect.fromLTRB(
              ri.left,
              ri.top,
              ri.right,
              math.min(ri.bottom, baseI.bottom),
            );
          }
          if (baseJ.bottom <= baseI.bottom) {
            rj = Rect.fromLTRB(
              rj.left,
              rj.top,
              rj.right,
              math.min(rj.bottom, baseJ.bottom),
            );
          }
        }
      }

      for (var k = 0; k < 2; k++) {
        final baseRect = k == 0 ? baseI : baseJ;
        var rect = k == 0 ? ri : rj;
        rect = Rect.fromLTRB(
          math.min(rect.left, baseRect.left),
          math.min(rect.top, baseRect.top),
          math.max(rect.right, baseRect.right),
          math.max(rect.bottom, baseRect.bottom),
        ).intersect(destRect);
        if (rect.width <= 0 || rect.height <= 0) {
          rect = baseRect;
        }
        if (k == 0) {
          ri = rect;
        } else {
          rj = rect;
        }
      }

      expandedRects[i] = ri;
      expandedRects[j] = rj;
    }
  }

  final rects = <TranslationRegionRect>[];
  final overflowIds = <String>{};
  for (var i = 0; i < activeRegions.length; i++) {
    final region = activeRegions[i];
    final text = region.displayText!;
    var rect = expandedRects[i];
    if (rect.width <= 0 || rect.height <= 0) rect = baseRects[i];

    var fontSize = maxFont;
    var overflowed = false;
    for (
      var candidate = maxFont;
      candidate >= minFont - 1e-6;
      candidate -= 1.0
    ) {
      final clamped = candidate.clamp(minFont, maxFont).toDouble();
      final innerWidth = math.max(
        1.0,
        rect.width - kTranslationPlateHorizontalPadding * 2,
      );
      final innerHeight = math.max(
        1.0,
        rect.height - kTranslationPlateVerticalPadding * 2,
      );
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: clamped,
            height: kTranslationTextLineHeight,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: null,
      )..layout(maxWidth: innerWidth);
      if (painter.height <= innerHeight) {
        fontSize = clamped;
        overflowed = false;
        break;
      }
      fontSize = clamped;
      if (clamped <= minFont + 1e-6) overflowed = true;
    }
    fontSize = fontSize.clamp(minFont, maxFont).toDouble();
    if (fontSize <= minFont + 1e-6) {
      final innerWidth = math.max(
        1.0,
        rect.width - kTranslationPlateHorizontalPadding * 2,
      );
      final innerHeight = math.max(
        1.0,
        rect.height - kTranslationPlateVerticalPadding * 2,
      );
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: minFont,
            height: kTranslationTextLineHeight,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: null,
      )..layout(maxWidth: innerWidth);
      if (painter.height > innerHeight) overflowed = true;
    }
    if (overflowed) overflowIds.add(region.regionId);
    rects.add(
      TranslationRegionRect(
        regionId: region.regionId,
        rect: rect,
        fontSize: fontSize,
        overflowed: overflowed,
      ),
    );
  }
  return TranslationLayoutResult(rects: rects, overflowRegionIds: overflowIds);
}

Color resolveTranslationErasureFill(Color backgroundColor) {
  return backgroundColor.withAlpha(0xFF);
}

Color resolveDefaultStrokeColorForText(Color textColor) {
  return textColor.computeLuminance() < 0.42
      ? const Color(0xF5FFFFFF)
      : const Color(0xF0141414);
}

class TranslationRegionStyle {
  const TranslationRegionStyle({
    required this.backgroundColor,
    required this.textColor,
    required this.indicatorColor,
    this.strokeColor,
  });

  final Color backgroundColor;
  final Color textColor;
  final Color indicatorColor;
  final Color? strokeColor;

  Color get effectiveStrokeColor =>
      strokeColor ?? resolveDefaultStrokeColorForText(textColor);
}

TranslationRegionStyle defaultTranslationRegionStyle({required bool isDark}) {
  return isDark
      ? const TranslationRegionStyle(
          backgroundColor: Color(0xEC202020),
          textColor: Color(0xFFF5F5F5),
          indicatorColor: Color(0xB3FFFFFF),
        )
      : const TranslationRegionStyle(
          backgroundColor: Color(0xF2FFFFFF),
          textColor: Color(0xFF111111),
          indicatorColor: Color(0xB3404040),
        );
}

TranslationRegionStyle? estimateBubbleStyleFromRgba({
  required Uint8List rgbaBytes,
  required int imageWidth,
  required int imageHeight,
  required OcrBounds normalizedBounds,
  double paddingRatio = 0.12,
}) {
  if (imageWidth <= 0 ||
      imageHeight <= 0 ||
      rgbaBytes.length < imageWidth * imageHeight * 4) {
    return null;
  }

  final left = normalizedBounds.left.clamp(0.0, 1.0).toDouble();
  final top = normalizedBounds.top.clamp(0.0, 1.0).toDouble();
  final right = normalizedBounds.right.clamp(0.0, 1.0).toDouble();
  final bottom = normalizedBounds.bottom.clamp(0.0, 1.0).toDouble();
  if (right <= left || bottom <= top) return null;

  final padX = math.max(0.008, (right - left) * paddingRatio).toDouble();
  final padY = math.max(0.008, (bottom - top) * paddingRatio).toDouble();
  final expLeft = (left - padX).clamp(0.0, 1.0).toDouble();
  final expTop = (top - padY).clamp(0.0, 1.0).toDouble();
  final expRight = (right + padX).clamp(0.0, 1.0).toDouble();
  final expBottom = (bottom + padY).clamp(0.0, 1.0).toDouble();

  final x0 = (expLeft * imageWidth).floor().clamp(0, imageWidth - 1).toInt();
  final y0 = (expTop * imageHeight).floor().clamp(0, imageHeight - 1).toInt();
  final x1 = (expRight * imageWidth).ceil().clamp(x0 + 1, imageWidth).toInt();
  final y1 = (expBottom * imageHeight)
      .ceil()
      .clamp(y0 + 1, imageHeight)
      .toInt();

  final stepX = math.max(1, ((x1 - x0) / 32).floor()).toInt();
  final stepY = math.max(1, ((y1 - y0) / 32).floor()).toInt();

  final samples = <({double luma, int r, int g, int b})>[];
  for (var y = y0; y < y1; y += stepY) {
    final rowOffset = y * imageWidth * 4;
    for (var x = x0; x < x1; x += stepX) {
      final offset = rowOffset + x * 4;
      final a = rgbaBytes[offset + 3];
      if (a < 16) continue;
      final r = rgbaBytes[offset];
      final g = rgbaBytes[offset + 1];
      final b = rgbaBytes[offset + 2];
      final luma = 0.299 * r + 0.587 * g + 0.114 * b;
      samples.add((luma: luma, r: r, g: g, b: b));
    }
  }
  if (samples.isEmpty) return null;

  samples.sort((a, b) => a.luma.compareTo(b.luma));
  final q25Index = ((samples.length - 1) * 0.25).round();
  final q50Index = ((samples.length - 1) * 0.50).round();
  final q75Index = ((samples.length - 1) * 0.75).round();
  final q25Luma = samples[q25Index].luma;
  final q50Luma = samples[q50Index].luma;
  final q75Luma = samples[q75Index].luma;

  final List<({double luma, int r, int g, int b})> bgSamples;
  if (q50Luma >= 128.0) {
    final threshold = math.max(128.0, q75Luma - 35.0).toDouble();
    final filtered = samples.where((s) => s.luma >= threshold).toList();
    bgSamples = filtered.isNotEmpty ? filtered : samples;
  } else {
    final threshold = math.min(110.0, q25Luma + 35.0).toDouble();
    final filtered = samples.where((s) => s.luma <= threshold).toList();
    bgSamples = filtered.isNotEmpty ? filtered : samples;
  }

  final reds = bgSamples.map((s) => s.r).toList()..sort();
  final greens = bgSamples.map((s) => s.g).toList()..sort();
  final blues = bgSamples.map((s) => s.b).toList()..sort();
  final mid = bgSamples.length ~/ 2;
  final medR = reds[mid];
  final medG = greens[mid];
  final medB = blues[mid];

  final opaqueBg = Color.fromARGB(255, medR, medG, medB);
  final isLight = opaqueBg.computeLuminance() >= 0.42;
  return isLight
      ? TranslationRegionStyle(
          backgroundColor: Color.fromARGB(0xF2, medR, medG, medB),
          textColor: const Color(0xFF111111),
          indicatorColor: const Color(0xB3404040),
        )
      : TranslationRegionStyle(
          backgroundColor: Color.fromARGB(0xEE, medR, medG, medB),
          textColor: const Color(0xFFF5F5F5),
          indicatorColor: const Color(0xB3FFFFFF),
        );
}

Map<String, TranslationRegionStyle> estimatePageTranslationStylesFromRgba({
  required Uint8List rgbaBytes,
  required int imageWidth,
  required int imageHeight,
  required List<TranslationRegion> regions,
  Rect? cropRect,
  bool isImageAlreadyCropped = false,
}) {
  final result = <String, TranslationRegionStyle>{};
  if (imageWidth <= 0 || imageHeight <= 0) return result;
  final translated = regions
      .where((r) => r.isTrackADialogueRenderable)
      .toList();
  if (translated.isEmpty) return result;

  final crop =
      (isImageAlreadyCropped &&
          cropRect != null &&
          cropRect.width > 0 &&
          cropRect.height > 0)
      ? cropRect
      : null;
  var pageAspectRatio = imageWidth / imageHeight;
  if (crop != null) {
    pageAspectRatio = (imageWidth / crop.width) / (imageHeight / crop.height);
  }
  if (!pageAspectRatio.isFinite || pageAspectRatio <= 0) {
    pageAspectRatio = 1.0;
  }

  final covered = <String>{};
  final clusters = clusterTranslationRegionsForPage(
    translated,
    pageAspectRatio: pageAspectRatio,
  );
  for (final cluster in clusters) {
    var sampleBounds = cluster.mergedBounds;
    if (crop != null) {
      final b = cluster.mergedBounds;
      final interLeft = math.max(b.left, crop.left).toDouble();
      final interTop = math.max(b.top, crop.top).toDouble();
      final interRight = math.min(b.right, crop.right).toDouble();
      final interBottom = math.min(b.bottom, crop.bottom).toDouble();
      if (interRight <= interLeft || interBottom <= interTop) continue;
      sampleBounds = OcrBounds(
        left: ((interLeft - crop.left) / crop.width).clamp(0.0, 1.0).toDouble(),
        top: ((interTop - crop.top) / crop.height).clamp(0.0, 1.0).toDouble(),
        right: ((interRight - crop.left) / crop.width)
            .clamp(0.0, 1.0)
            .toDouble(),
        bottom: ((interBottom - crop.top) / crop.height)
            .clamp(0.0, 1.0)
            .toDouble(),
      );
    }
    final style = estimateBubbleStyleFromRgba(
      rgbaBytes: rgbaBytes,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      normalizedBounds: sampleBounds,
    );
    if (style == null) continue;
    for (final region in cluster.regions) {
      result[region.regionId] = style;
      covered.add(region.regionId);
    }
  }

  final remaining = translated
      .where((r) => !covered.contains(r.regionId))
      .toList();
  if (remaining.isNotEmpty) {
    result.addAll(
      _estimatePerRegionTranslationStylesFromRgba(
        rgbaBytes: rgbaBytes,
        imageWidth: imageWidth,
        imageHeight: imageHeight,
        regions: remaining,
        cropRect: cropRect,
        isImageAlreadyCropped: isImageAlreadyCropped,
      ),
    );
  }
  return result;
}

Map<String, TranslationRegionStyle>
_estimatePerRegionTranslationStylesFromRgba({
  required Uint8List rgbaBytes,
  required int imageWidth,
  required int imageHeight,
  required List<TranslationRegion> regions,
  Rect? cropRect,
  bool isImageAlreadyCropped = false,
}) {
  final result = <String, TranslationRegionStyle>{};
  for (final region in regions) {
    if (!region.isTrackADialogueRenderable) continue;
    final displayText = region.displayText;
    if (displayText == null || displayText.trim().isEmpty) continue;

    var sampleBounds = region.bounds;
    if (isImageAlreadyCropped && cropRect != null) {
      if (cropRect.width <= 0 || cropRect.height <= 0) continue;
      final interLeft = math.max(sampleBounds.left, cropRect.left).toDouble();
      final interTop = math.max(sampleBounds.top, cropRect.top).toDouble();
      final interRight = math
          .min(sampleBounds.right, cropRect.right)
          .toDouble();
      final interBottom = math
          .min(sampleBounds.bottom, cropRect.bottom)
          .toDouble();
      if (interRight <= interLeft || interBottom <= interTop) continue;
      sampleBounds = OcrBounds(
        left: ((interLeft - cropRect.left) / cropRect.width)
            .clamp(0.0, 1.0)
            .toDouble(),
        top: ((interTop - cropRect.top) / cropRect.height)
            .clamp(0.0, 1.0)
            .toDouble(),
        right: ((interRight - cropRect.left) / cropRect.width)
            .clamp(0.0, 1.0)
            .toDouble(),
        bottom: ((interBottom - cropRect.top) / cropRect.height)
            .clamp(0.0, 1.0)
            .toDouble(),
      );
    }

    final style = estimateBubbleStyleFromRgba(
      rgbaBytes: rgbaBytes,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      normalizedBounds: sampleBounds,
    );
    if (style != null) {
      result[region.regionId] = style;
    }
  }
  return result;
}

bool shouldDrawTranslationOverlay({
  required bool enabled,
  required List<TranslationRegion> regions,
}) {
  if (!enabled) return false;
  return regions.any(
    (region) =>
        region.isTrackADialogueRenderable || region.isTrackBFootnoteRenderable,
  );
}

/// 自动方向判定和气泡聚合均为排版启发式初始估计，后续允许用户手动
/// 切换；簇边界不可等同于真实气泡轮廓。
enum TranslationTextOrientation { horizontal, vertical }

enum TranslationTextOrientationMode { auto, horizontal, vertical }

TranslationTextOrientationMode translationTextOrientationModeFromInt(int mode) {
  switch (mode) {
    case 1:
      return TranslationTextOrientationMode.horizontal;
    case 2:
      return TranslationTextOrientationMode.vertical;
    default:
      return TranslationTextOrientationMode.auto;
  }
}

int translationTextOrientationModeToInt(TranslationTextOrientationMode mode) {
  switch (mode) {
    case TranslationTextOrientationMode.auto:
      return 0;
    case TranslationTextOrientationMode.horizontal:
      return 1;
    case TranslationTextOrientationMode.vertical:
      return 2;
  }
}

const double kVerticalRegionAspectRatioThreshold = 1.5;
const double kClusterHorizontalLineMaxGapRatio = 0.85;
const double kClusterVerticalColumnMaxGapRatio = 0.85;
const double kClusterMinAxisOverlapRatio = 0.35;
const double kClusterMaxCenterOffsetRatio = 0.35;
const double kClusterMinThicknessRatio = 0.55;
const double kClusterMaxMergedNormalizedSpan = 0.65;

class TranslationBubbleCluster {
  TranslationBubbleCluster({
    required this.clusterId,
    required this.rawIndex,
    required this.orientation,
    required List<TranslationRegion> regions,
    required this.mergedBounds,
  }) : regions = List.unmodifiable(regions);

  final String clusterId;
  final int rawIndex;
  final TranslationTextOrientation orientation;
  final List<TranslationRegion> regions;
  final OcrBounds mergedBounds;

  List<String> get regionIds =>
      regions.map((region) => region.regionId).toList();

  String get mergedText {
    final buffer = StringBuffer();
    for (final region in regions) {
      final text = region.displayText!.trim();
      if (buffer.isNotEmpty &&
          _isAsciiAlphaNumeric(
            buffer.toString().codeUnitAt(buffer.length - 1),
          ) &&
          _isAsciiAlphaNumeric(text.codeUnitAt(0))) {
        buffer.write(' ');
      }
      buffer.write(text);
    }
    return buffer.toString();
  }
}

/// Groups translated OCR lines into conservative, deterministic bubble-like
/// layout clusters. Regions without display text are not overlay candidates.
List<TranslationBubbleCluster> clusterTranslationRegions(
  List<TranslationRegion> regions, {
  double pageAspectRatio = 1.0,
  bool forceHorizontal = false,
  double horizontalMaxGapRatio = kClusterHorizontalLineMaxGapRatio,
  double verticalMaxGapRatio = kClusterVerticalColumnMaxGapRatio,
  double minAxisOverlapRatio = kClusterMinAxisOverlapRatio,
  double maxCenterOffsetRatio = kClusterMaxCenterOffsetRatio,
  double minThicknessRatio = kClusterMinThicknessRatio,
  double maxMergedSpan = kClusterMaxMergedNormalizedSpan,
}) {
  final safePageAspectRatio = pageAspectRatio.isFinite && pageAspectRatio > 0
      ? pageAspectRatio
      : 1.0;
  final activeRegions = regions
      .where(
        (region) =>
            region.isTrackADialogueRenderable &&
            region.bounds.right > region.bounds.left &&
            region.bounds.bottom > region.bounds.top,
      )
      .toList();
  final byPage = <int, List<TranslationRegion>>{};
  for (final region in activeRegions) {
    byPage
        .putIfAbsent(region.rawIndex, () => <TranslationRegion>[])
        .add(region);
  }

  final clusters = <TranslationBubbleCluster>[];
  final rawIndices = byPage.keys.toList()..sort();
  for (final rawIndex in rawIndices) {
    final pageRegions = byPage[rawIndex]!
      ..sort(_compareRegionsInCanonicalOrder);
    final regionOrientations = <TranslationTextOrientation>[
      for (final region in pageRegions)
        forceHorizontal
            ? TranslationTextOrientation.horizontal
            : _translationRegionOrientation(region, safePageAspectRatio),
    ];
    final orientations = <TranslationTextOrientation>[
      TranslationTextOrientation.horizontal,
      TranslationTextOrientation.vertical,
    ];
    for (final orientation in orientations) {
      final orientedRegions = <TranslationRegion>[];
      for (var i = 0; i < pageRegions.length; i++) {
        if (regionOrientations[i] == orientation) {
          orientedRegions.add(pageRegions[i]);
        }
      }
      if (orientedRegions.isEmpty) continue;

      final disjointSet = _TranslationRegionDisjointSet(orientedRegions.length);
      final pairs = <_TranslationRegionPair>[];
      for (var i = 0; i < orientedRegions.length; i++) {
        for (var j = i + 1; j < orientedRegions.length; j++) {
          final gap = _symmetricRegionPairGap(
            orientedRegions[i].bounds,
            orientedRegions[j].bounds,
            orientation,
          );
          if (_areTranslationRegionsAdjacent(
            orientedRegions[i].bounds,
            orientedRegions[j].bounds,
            orientation: orientation,
            horizontalMaxGapRatio: horizontalMaxGapRatio,
            verticalMaxGapRatio: verticalMaxGapRatio,
            minAxisOverlapRatio: minAxisOverlapRatio,
            maxCenterOffsetRatio: maxCenterOffsetRatio,
            minThicknessRatio: minThicknessRatio,
          )) {
            pairs.add(_TranslationRegionPair(i, j, gap));
          }
        }
      }
      pairs.sort((a, b) {
        final gapComparison = a.gap.compareTo(b.gap);
        if (gapComparison != 0) return gapComparison;
        final iComparison = a.i.compareTo(b.i);
        return iComparison != 0 ? iComparison : a.j.compareTo(b.j);
      });

      for (final pair in pairs) {
        final firstRoot = disjointSet.find(pair.i);
        final secondRoot = disjointSet.find(pair.j);
        if (firstRoot == secondRoot) continue;
        final unionBounds = _mergedTranslationBounds([
          ..._regionsInDisjointSet(orientedRegions, disjointSet, firstRoot),
          ..._regionsInDisjointSet(orientedRegions, disjointSet, secondRoot),
        ]);
        if (unionBounds.right - unionBounds.left <= maxMergedSpan &&
            unionBounds.bottom - unionBounds.top <= maxMergedSpan) {
          disjointSet.union(firstRoot, secondRoot);
        }
      }

      final grouped = <int, List<TranslationRegion>>{};
      for (var i = 0; i < orientedRegions.length; i++) {
        grouped
            .putIfAbsent(disjointSet.find(i), () => <TranslationRegion>[])
            .add(orientedRegions[i]);
      }
      for (final group in grouped.values) {
        group.sort((a, b) => _compareRegionsInReadingOrder(a, b, orientation));
        final mergedBounds = _mergedTranslationBounds(group);
        clusters.add(
          TranslationBubbleCluster(
            clusterId:
                'cluster_${rawIndex}_${group.map((r) => r.regionId).join('+')}',
            rawIndex: rawIndex,
            orientation: orientation,
            regions: group,
            mergedBounds: mergedBounds,
          ),
        );
      }
    }
  }
  clusters.sort((a, b) {
    final rawIndexComparison = a.rawIndex.compareTo(b.rawIndex);
    if (rawIndexComparison != 0) return rawIndexComparison;
    final orientationComparison = a.orientation.index.compareTo(
      b.orientation.index,
    );
    if (orientationComparison != 0) return orientationComparison;
    final firstA = a.regions.first;
    final firstB = b.regions.first;
    final primaryA = a.orientation == TranslationTextOrientation.horizontal
        ? firstA.bounds.top
        : -firstA.bounds.right;
    final primaryB = b.orientation == TranslationTextOrientation.horizontal
        ? firstB.bounds.top
        : -firstB.bounds.right;
    final primaryComparison = primaryA.compareTo(primaryB);
    if (primaryComparison != 0) return primaryComparison;
    final secondaryA = a.orientation == TranslationTextOrientation.horizontal
        ? firstA.bounds.left
        : firstA.bounds.top;
    final secondaryB = b.orientation == TranslationTextOrientation.horizontal
        ? firstB.bounds.left
        : firstB.bounds.top;
    final secondaryComparison = secondaryA.compareTo(secondaryB);
    if (secondaryComparison != 0) return secondaryComparison;
    return a.clusterId.compareTo(b.clusterId);
  });
  return clusters;
}

int _compareRegionsInCanonicalOrder(TranslationRegion a, TranslationRegion b) {
  final topComparison = a.bounds.top.compareTo(b.bounds.top);
  if (topComparison != 0) return topComparison;
  final leftComparison = a.bounds.left.compareTo(b.bounds.left);
  if (leftComparison != 0) return leftComparison;
  final bottomComparison = a.bounds.bottom.compareTo(b.bounds.bottom);
  if (bottomComparison != 0) return bottomComparison;
  final rightComparison = a.bounds.right.compareTo(b.bounds.right);
  if (rightComparison != 0) return rightComparison;
  return a.regionId.compareTo(b.regionId);
}

TranslationTextOrientation _translationRegionOrientation(
  TranslationRegion region,
  double pageAspectRatio,
) {
  final width = region.bounds.right - region.bounds.left;
  final height = region.bounds.bottom - region.bounds.top;
  if (width <= 0 || height <= 0) return TranslationTextOrientation.horizontal;
  return (height / width) / pageAspectRatio >
          kVerticalRegionAspectRatioThreshold
      ? TranslationTextOrientation.vertical
      : TranslationTextOrientation.horizontal;
}

int _compareRegionsInReadingOrder(
  TranslationRegion a,
  TranslationRegion b,
  TranslationTextOrientation orientation,
) {
  final primaryComparison = orientation == TranslationTextOrientation.horizontal
      ? a.bounds.top.compareTo(b.bounds.top)
      : b.bounds.right.compareTo(a.bounds.right);
  if (primaryComparison != 0) return primaryComparison;
  final secondaryComparison =
      orientation == TranslationTextOrientation.horizontal
      ? a.bounds.left.compareTo(b.bounds.left)
      : a.bounds.top.compareTo(b.bounds.top);
  if (secondaryComparison != 0) return secondaryComparison;
  return a.regionId.compareTo(b.regionId);
}

bool _areTranslationRegionsAdjacent(
  OcrBounds a,
  OcrBounds b, {
  required TranslationTextOrientation orientation,
  required double horizontalMaxGapRatio,
  required double verticalMaxGapRatio,
  required double minAxisOverlapRatio,
  required double maxCenterOffsetRatio,
  required double minThicknessRatio,
}) {
  final aThickness = orientation == TranslationTextOrientation.horizontal
      ? a.bottom - a.top
      : a.right - a.left;
  final bThickness = orientation == TranslationTextOrientation.horizontal
      ? b.bottom - b.top
      : b.right - b.left;
  final aAxisLength = orientation == TranslationTextOrientation.horizontal
      ? a.right - a.left
      : a.bottom - a.top;
  final bAxisLength = orientation == TranslationTextOrientation.horizontal
      ? b.right - b.left
      : b.bottom - b.top;
  final gap = _symmetricRegionPairGap(a, b, orientation);
  final maxGap =
      (orientation == TranslationTextOrientation.horizontal
          ? horizontalMaxGapRatio
          : verticalMaxGapRatio) *
      math.max(aThickness, bThickness);
  if (gap > maxGap) return false;
  final overlap = orientation == TranslationTextOrientation.horizontal
      ? math.max(0.0, math.min(a.right, b.right) - math.max(a.left, b.left))
      : math.max(0.0, math.min(a.bottom, b.bottom) - math.max(a.top, b.top));
  final overlapRatio = overlap / math.min(aAxisLength, bAxisLength);
  final centerOffset = orientation == TranslationTextOrientation.horizontal
      ? (((a.left + a.right) / 2) - ((b.left + b.right) / 2)).abs()
      : (((a.top + a.bottom) / 2) - ((b.top + b.bottom) / 2)).abs();
  final thicknessRatio =
      math.min(aThickness, bThickness) / math.max(aThickness, bThickness);
  return (overlapRatio >= minAxisOverlapRatio ||
          centerOffset <=
              maxCenterOffsetRatio * math.max(aAxisLength, bAxisLength)) &&
      thicknessRatio >= minThicknessRatio;
}

double _symmetricRegionPairGap(
  OcrBounds a,
  OcrBounds b,
  TranslationTextOrientation orientation,
) {
  return orientation == TranslationTextOrientation.horizontal
      ? math.max(a.top, b.top) - math.min(a.bottom, b.bottom)
      : math.max(a.left, b.left) - math.min(a.right, b.right);
}

List<TranslationRegion> _regionsInDisjointSet(
  List<TranslationRegion> regions,
  _TranslationRegionDisjointSet disjointSet,
  int root,
) => [
  for (var i = 0; i < regions.length; i++)
    if (disjointSet.find(i) == root) regions[i],
];

class _TranslationRegionPair {
  const _TranslationRegionPair(this.i, this.j, this.gap);

  final int i;
  final int j;
  final double gap;
}

class _TranslationRegionDisjointSet {
  _TranslationRegionDisjointSet(int length)
    : _parents = List<int>.generate(length, (index) => index);

  final List<int> _parents;

  int find(int index) {
    if (_parents[index] != index) _parents[index] = find(_parents[index]);
    return _parents[index];
  }

  void union(int first, int second) {
    final firstRoot = find(first);
    final secondRoot = find(second);
    if (firstRoot == secondRoot) return;
    if (firstRoot < secondRoot) {
      _parents[secondRoot] = firstRoot;
    } else {
      _parents[firstRoot] = secondRoot;
    }
  }
}

OcrBounds _mergedTranslationBounds(List<TranslationRegion> regions) {
  var left = regions.first.bounds.left;
  var top = regions.first.bounds.top;
  var right = regions.first.bounds.right;
  var bottom = regions.first.bounds.bottom;
  for (final region in regions.skip(1)) {
    left = math.min(left, region.bounds.left);
    top = math.min(top, region.bounds.top);
    right = math.max(right, region.bounds.right);
    bottom = math.max(bottom, region.bounds.bottom);
  }
  return OcrBounds(left: left, top: top, right: right, bottom: bottom);
}

bool _isAsciiAlphaNumeric(int codeUnit) =>
    (codeUnit >= 0x30 && codeUnit <= 0x39) ||
    (codeUnit >= 0x41 && codeUnit <= 0x5a) ||
    (codeUnit >= 0x61 && codeUnit <= 0x7a);

const double kTranslationErasureDefaultPaddingPx = 1.5;
const double kTranslationClusterBoxPaddingPx = 2.0;

/// 第 3b（绘制）与第 3c（环带估色）必须共同调用此入口。
List<TranslationBubbleCluster> clusterTranslationRegionsForPage(
  List<TranslationRegion> regions, {
  required double pageAspectRatio,
  bool forceHorizontal = false,
}) => clusterTranslationRegions(
  regions,
  pageAspectRatio: pageAspectRatio,
  forceHorizontal: forceHorizontal,
);

class TranslationErasureRect {
  const TranslationErasureRect({
    required this.regionId,
    required this.clusterId,
    required this.rect,
  });
  final String regionId;
  final String clusterId;
  final Rect rect;
}

class TranslationClusterTextBox {
  TranslationClusterTextBox({
    required this.clusterId,
    required this.orientation,
    required List<String> regionIds,
    required this.primaryRegionId,
    required this.text,
    required this.rect,
    required this.fontSize,
    required this.overflowed,
  }) : regionIds = List<String>.unmodifiable(regionIds);
  final String clusterId;
  final TranslationTextOrientation orientation;
  final List<String> regionIds;
  final String primaryRegionId;
  final String text;
  final Rect rect;
  final double fontSize;
  final bool overflowed;
}

class TranslationClusterLayoutResult {
  TranslationClusterLayoutResult({
    required List<TranslationErasureRect> erasureRects,
    required List<TranslationClusterTextBox> textBoxes,
    required List<TranslationClusterLayoutDiagnostic> diagnostics,
    required Set<String> overflowClusterIds,
    required Set<String> skippedCrossCropClusterIds,
  }) : erasureRects = List<TranslationErasureRect>.unmodifiable(erasureRects),
       textBoxes = List<TranslationClusterTextBox>.unmodifiable(textBoxes),
       diagnostics = List<TranslationClusterLayoutDiagnostic>.unmodifiable(
         diagnostics,
       ),
       overflowClusterIds = Set<String>.unmodifiable(overflowClusterIds),
       skippedCrossCropClusterIds = Set<String>.unmodifiable(
         skippedCrossCropClusterIds,
       );
  final List<TranslationErasureRect> erasureRects;
  final List<TranslationClusterTextBox> textBoxes;
  final List<TranslationClusterLayoutDiagnostic> diagnostics;
  final Set<String> overflowClusterIds;
  final Set<String> skippedCrossCropClusterIds;
}

enum TranslationSpatialLimitStatus {
  none,
  adopted,
  rejectedCrop,
  rejectedMap,
  rejectedNotContainBase,
}

enum TranslationBubbleRecoveryStatus {
  success,
  lowConfidence,
  conflict,
  invalidGeometry,
  failed,
}

class TranslationClusterLayoutDiagnostic {
  TranslationClusterLayoutDiagnostic({
    required this.clusterId,
    required this.recoveryStatus,
    required this.recoveryFailureReason,
    required List<OcrBounds> ocrBounds,
    required this.mergedBounds,
    required this.initialAnchorRect,
    required List<Rect> layoutCandidateRects,
    required this.selectedTextRect,
    required this.orientation,
    required List<List<String>> verticalColumns,
    required this.verticalColumnCapacity,
    required this.verticalRowsPerColumn,
    required this.verticalFits,
    required this.conflictBackoffCount,
    required this.validLimit,
    required this.validLimitStatus,
    this.coverGeometry,
    List<TranslationCoverCandidateDiagnostic> coverCandidates =
        const <TranslationCoverCandidateDiagnostic>[],
    this.selectedCoverCandidate,
    this.selectedSpatialLimitCandidate,
    this.coverSelectionReason,
    this.fellBackToOcrLayout = true,
  }) : layoutCandidateRects = List<Rect>.unmodifiable(layoutCandidateRects),
       ocrBounds = List<OcrBounds>.unmodifiable(ocrBounds),
       verticalColumns = List<List<String>>.unmodifiable(
         verticalColumns.map(List<String>.unmodifiable),
       ),
       coverCandidates = List<TranslationCoverCandidateDiagnostic>.unmodifiable(
         coverCandidates,
       );

  final String clusterId;
  final TranslationBubbleRecoveryStatus recoveryStatus;
  final String recoveryFailureReason;
  final List<OcrBounds> ocrBounds;
  final OcrBounds mergedBounds;
  final Rect initialAnchorRect;
  final List<Rect> layoutCandidateRects;
  final Rect selectedTextRect;
  final TranslationTextOrientation orientation;
  final List<List<String>> verticalColumns;
  final int verticalColumnCapacity;
  final int verticalRowsPerColumn;
  final bool? verticalFits;
  final int conflictBackoffCount;
  final Rect? validLimit;
  final TranslationSpatialLimitStatus validLimitStatus;
  final TranslationCoverGeometryPlan? coverGeometry;
  final List<TranslationCoverCandidateDiagnostic> coverCandidates;
  final TranslationCoverCandidateKind? selectedCoverCandidate;
  final TranslationCoverCandidateKind? selectedSpatialLimitCandidate;
  final String? coverSelectionReason;
  final bool fellBackToOcrLayout;
}

class TranslationCoverCandidateDiagnostic {
  TranslationCoverCandidateDiagnostic({
    required this.kind,
    required List<Rect> safeRects,
    required this.orientation,
    required this.fits,
    required this.availableCapacity,
    required this.capacityIsExact,
    required this.fontSize,
    required this.failureReason,
  }) : safeRects = List<Rect>.unmodifiable(safeRects);

  final TranslationCoverCandidateKind kind;
  final List<Rect> safeRects;
  final TranslationTextOrientation orientation;
  final bool? fits;
  final int availableCapacity;
  final bool capacityIsExact;
  final double? fontSize;
  final String? failureReason;
}

TranslationBubbleRecoveryStatus _coverRecoveryStatus({
  required TranslationCoverCandidateKind? selectedCoverCandidate,
  required TranslationCoverGeometryPlan? geometry,
  required String? selectionReason,
  required bool capacityFailure,
}) {
  if (selectedCoverCandidate != null) {
    return TranslationBubbleRecoveryStatus.success;
  }
  if (selectionReason?.contains('candidateConflict') == true) {
    return TranslationBubbleRecoveryStatus.conflict;
  }
  if (geometry?.failureReason?.contains('invalid') == true ||
      geometry?.failureReason == 'coordinateMappingFailed' ||
      geometry?.failureReason == 'unsupportedCoordinateSpace') {
    return TranslationBubbleRecoveryStatus.invalidGeometry;
  }
  if (capacityFailure || geometry?.failureReason == 'noProvablySafeRectangle') {
    return TranslationBubbleRecoveryStatus.failed;
  }
  return TranslationBubbleRecoveryStatus.lowConfidence;
}

TranslationClusterLayoutResult _emptyTranslationClusterLayoutResult() {
  return TranslationClusterLayoutResult(
    erasureRects: const [],
    textBoxes: const [],
    diagnostics: const [],
    overflowClusterIds: const <String>{},
    skippedCrossCropClusterIds: const <String>{},
  );
}

Rect computeClusterTextInnerRect(Rect outerRect) {
  if (!outerRect.left.isFinite ||
      !outerRect.top.isFinite ||
      !outerRect.right.isFinite ||
      !outerRect.bottom.isFinite ||
      outerRect.width <= 0 ||
      outerRect.height <= 0) {
    return Rect.zero;
  }
  final effectivePadX = outerRect.width > 1.0
      ? math.min(
          kTranslationPlateHorizontalPadding,
          (outerRect.width - 1.0) / 2.0,
        )
      : 0.0;
  final effectivePadY = outerRect.height > 1.0
      ? math.min(
          kTranslationPlateVerticalPadding,
          (outerRect.height - 1.0) / 2.0,
        )
      : 0.0;
  final left = outerRect.left + effectivePadX;
  final top = outerRect.top + effectivePadY;
  final right = outerRect.right - effectivePadX;
  final bottom = outerRect.bottom - effectivePadY;
  if (right <= left || bottom <= top) {
    return Rect.zero;
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

double computeClusterStrokeWidth(double fontSize, {bool enableStroke = true}) {
  if (!enableStroke || !fontSize.isFinite || fontSize <= 0) return 0.0;
  return (fontSize * 0.1).clamp(1.2, 3.0).toDouble();
}

double resolveEffectiveClusterStrokeWidth({
  required double fontSize,
  required double availableWidth,
  required double availableHeight,
  bool enableStroke = true,
}) {
  final base = computeClusterStrokeWidth(fontSize, enableStroke: enableStroke);
  if (base <= 0 || !availableWidth.isFinite || !availableHeight.isFinite) {
    return 0.0;
  }
  // Reserve at least 2.0px inside innerRect for glyph fill itself.
  final maxAllowed = math.min(availableWidth - 2.0, availableHeight - 2.0);
  if (maxAllowed < 0.6) {
    return 0.0;
  }
  return math.min(base, maxAllowed).toDouble();
}

TextPainter buildClusterTextPainter({
  required String text,
  required double fontSize,
  required Color color,
  required double maxWidth,
  double strokeWidth = 0.0,
  bool isStroke = false,
}) {
  if (kVeneraOcrDiag) OcrDiagCounters.textPainterLayouts++;
  final safeStrokeWidth = (strokeWidth.isFinite && strokeWidth > 0)
      ? strokeWidth
      : 0.0;
  final safeMaxWidth = math.max(1.0, maxWidth - safeStrokeWidth);
  final style = isStroke
      ? TextStyle(
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..strokeWidth = safeStrokeWidth
            ..color = color,
          fontSize: fontSize,
          height: kTranslationTextLineHeight,
        )
      : TextStyle(
          color: color,
          fontSize: fontSize,
          height: kTranslationTextLineHeight,
        );
  return TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
    maxLines: null,
  )..layout(maxWidth: safeMaxWidth);
}

bool _ocrBoundsIntersectsCrop(OcrBounds bounds, Rect? cropRect) {
  if (cropRect == null) return true;
  return bounds.right > cropRect.left &&
      bounds.left < cropRect.right &&
      bounds.bottom > cropRect.top &&
      bounds.top < cropRect.bottom;
}

Rect _mapNormalizedBoundsToDest(
  OcrBounds bounds,
  Rect destRect,
  Rect? cropRect,
) {
  final cropLeft = cropRect?.left ?? 0.0;
  final cropTop = cropRect?.top ?? 0.0;
  final cropWidth = cropRect?.width ?? 1.0;
  final cropHeight = cropRect?.height ?? 1.0;
  final left = ((bounds.left - cropLeft) / cropWidth).clamp(0.0, 1.0);
  final top = ((bounds.top - cropTop) / cropHeight).clamp(0.0, 1.0);
  final right = ((bounds.right - cropLeft) / cropWidth).clamp(0.0, 1.0);
  final bottom = ((bounds.bottom - cropTop) / cropHeight).clamp(0.0, 1.0);
  return Rect.fromLTRB(
    destRect.left + left * destRect.width,
    destRect.top + top * destRect.height,
    destRect.left + right * destRect.width,
    destRect.top + bottom * destRect.height,
  ).intersect(destRect);
}

bool _rectContainsRect(Rect outer, Rect inner) =>
    outer.left <= inner.left &&
    outer.top <= inner.top &&
    outer.right >= inner.right &&
    outer.bottom >= inner.bottom;

({Rect? mappedRect, TranslationSpatialLimitStatus? rejection})
_strictMapSpatialLimitToDest(
  Rect normalizedBounds,
  Rect destRect,
  Rect? cropRect,
) {
  final values = <double>[
    normalizedBounds.left,
    normalizedBounds.top,
    normalizedBounds.right,
    normalizedBounds.bottom,
  ];
  if (values.any((value) => !value.isFinite) ||
      normalizedBounds.width <= 0 ||
      normalizedBounds.height <= 0 ||
      normalizedBounds.left < 0 ||
      normalizedBounds.top < 0 ||
      normalizedBounds.right > 1 ||
      normalizedBounds.bottom > 1) {
    return (
      mappedRect: null,
      rejection: TranslationSpatialLimitStatus.rejectedMap,
    );
  }
  final effectiveCrop = cropRect ?? const Rect.fromLTWH(0, 0, 1, 1);
  if (normalizedBounds.left < effectiveCrop.left ||
      normalizedBounds.top < effectiveCrop.top ||
      normalizedBounds.right > effectiveCrop.right ||
      normalizedBounds.bottom > effectiveCrop.bottom) {
    return (
      mappedRect: null,
      rejection: TranslationSpatialLimitStatus.rejectedCrop,
    );
  }
  final mapped = Rect.fromLTRB(
    destRect.left +
        ((normalizedBounds.left - effectiveCrop.left) / effectiveCrop.width) *
            destRect.width,
    destRect.top +
        ((normalizedBounds.top - effectiveCrop.top) / effectiveCrop.height) *
            destRect.height,
    destRect.left +
        ((normalizedBounds.right - effectiveCrop.left) / effectiveCrop.width) *
            destRect.width,
    destRect.top +
        ((normalizedBounds.bottom - effectiveCrop.top) / effectiveCrop.height) *
            destRect.height,
  );
  if (!mapped.left.isFinite ||
      !mapped.top.isFinite ||
      !mapped.right.isFinite ||
      !mapped.bottom.isFinite ||
      mapped.width <= 0 ||
      mapped.height <= 0 ||
      !_rectContainsRect(destRect, mapped)) {
    return (
      mappedRect: null,
      rejection: TranslationSpatialLimitStatus.rejectedMap,
    );
  }
  return (mappedRect: mapped, rejection: null);
}

List<Rect> _buildSpatialLimitCandidateRects({
  required TranslationCoverCandidateKind kind,
  required Rect limitRect,
  required Rect baseRect,
}) {
  final candidate = switch (kind) {
    TranslationCoverCandidateKind.large => limitRect,
    TranslationCoverCandidateKind.small => Rect.fromLTRB(
      limitRect.left + limitRect.width * 0.15,
      limitRect.top + limitRect.height * 0.15,
      limitRect.right - limitRect.width * 0.15,
      limitRect.bottom - limitRect.height * 0.15,
    ),
    TranslationCoverCandidateKind.compact => Rect.fromCenter(
      center: limitRect.center,
      width: limitRect.width * 0.62,
      height: limitRect.height * 0.62,
    ),
  };
  if (!_rectContainsRect(limitRect, candidate) ||
      !_rectContainsRect(candidate, baseRect)) {
    return const <Rect>[];
  }
  return <Rect>[candidate];
}

TranslationClusterLayoutResult computeTranslationClusterLayouts({
  required List<TranslationRegion> regions,
  required Rect destRect,
  required Rect? cropRect,
  double pageAspectRatio = 1.0,
  bool forceHorizontal = false,
  TranslationTextOrientationMode? textOrientationMode,
  double erasurePadding = kTranslationErasureDefaultPaddingPx,
  double clusterPadding = kTranslationClusterBoxPaddingPx,
  double minFontSize = 10,
  double maxFontSize = 18,
  bool enableTextStroke = false,
  Map<String, TranslationBubbleBoundaryInput> bubbleBoundaryInputs =
      const <String, TranslationBubbleBoundaryInput>{},
  Map<String, Rect> spatialLimitsNorm = const <String, Rect>{},
  double coverSafetyPadding = 2,
  String? diagPageId,
}) {
  if (kVeneraOcrDiag) OcrDiagCounters.resetLayoutTrials();
  if (!destRect.left.isFinite ||
      !destRect.top.isFinite ||
      !destRect.right.isFinite ||
      !destRect.bottom.isFinite ||
      destRect.width <= 0 ||
      destRect.height <= 0) {
    return _emptyTranslationClusterLayoutResult();
  }
  if (cropRect != null &&
      (!cropRect.left.isFinite ||
          !cropRect.top.isFinite ||
          !cropRect.right.isFinite ||
          !cropRect.bottom.isFinite ||
          cropRect.width <= 0 ||
          cropRect.height <= 0)) {
    return _emptyTranslationClusterLayoutResult();
  }
  final safeErasurePadding = erasurePadding.isFinite
      ? erasurePadding.clamp(0.0, 3.0).toDouble()
      : kTranslationErasureDefaultPaddingPx;
  final safeClusterPadding = clusterPadding.isFinite
      ? clusterPadding.clamp(0.0, 4.0).toDouble()
      : kTranslationClusterBoxPaddingPx;
  final validMinFont = (minFontSize.isFinite && minFontSize > 0)
      ? minFontSize
      : 10.0;
  final validMaxFont = (maxFontSize.isFinite && maxFontSize > 0)
      ? maxFontSize
      : 18.0;
  final safeMinFont = math.min(validMinFont, validMaxFont);
  final safeMaxFont = math.max(validMinFont, validMaxFont);

  final effectiveOrientationMode =
      textOrientationMode ??
      (forceHorizontal
          ? TranslationTextOrientationMode.horizontal
          : TranslationTextOrientationMode.auto);
  final clusterForceHorizontal = textOrientationMode == null
      ? forceHorizontal
      : false;
  final clusters = clusterTranslationRegionsForPage(
    regions,
    pageAspectRatio: pageAspectRatio,
    forceHorizontal: clusterForceHorizontal,
  );
  final erasureRects = <TranslationErasureRect>[];
  final overflowClusterIds = <String>{};
  final skippedCrossCropClusterIds = <String>{};
  final layoutClusters = <TranslationBubbleCluster>[];
  final baseRects = <Rect>[];
  final expandedRects = <Rect>[];
  final spatialLimitRects = <Rect?>[];
  final spatialLimitStatuses = <TranslationSpatialLimitStatus>[];

  for (final cluster in clusters) {
    for (final region in cluster.regions) {
      if (!_ocrBoundsIntersectsCrop(region.bounds, cropRect)) continue;
      final baseRect = _mapNormalizedBoundsToDest(
        region.bounds,
        destRect,
        cropRect,
      );
      if (baseRect.width <= 0 || baseRect.height <= 0) continue;
      final erasureRect = baseRect
          .inflate(safeErasurePadding)
          .intersect(destRect);
      if (erasureRect.width > 0 && erasureRect.height > 0) {
        erasureRects.add(
          TranslationErasureRect(
            regionId: region.regionId,
            clusterId: cluster.clusterId,
            rect: erasureRect,
          ),
        );
      }
    }

    if (cropRect != null) {
      final merged = cluster.mergedBounds;
      final intersects =
          merged.right > cropRect.left &&
          merged.left < cropRect.right &&
          merged.bottom > cropRect.top &&
          merged.top < cropRect.bottom;
      if (!intersects) continue;
      final fullyContained =
          merged.left >= cropRect.left - 1e-6 &&
          merged.top >= cropRect.top - 1e-6 &&
          merged.right <= cropRect.right + 1e-6 &&
          merged.bottom <= cropRect.bottom + 1e-6;
      if (!fullyContained) {
        skippedCrossCropClusterIds.add(cluster.clusterId);
        continue;
      }
    }

    final baseClusterRect = _mapNormalizedBoundsToDest(
      cluster.mergedBounds,
      destRect,
      cropRect,
    );
    if (baseClusterRect.width <= 0 || baseClusterRect.height <= 0) continue;
    final hasSpatialLimit = spatialLimitsNorm.containsKey(cluster.clusterId);
    final normalizedLimit = spatialLimitsNorm[cluster.clusterId];
    final limitMapping = normalizedLimit == null
        ? null
        : _strictMapSpatialLimitToDest(normalizedLimit, destRect, cropRect);
    final mappedLimit = limitMapping?.mappedRect;
    final normalizedBase = Rect.fromLTRB(
      cluster.mergedBounds.left,
      cluster.mergedBounds.top,
      cluster.mergedBounds.right,
      cluster.mergedBounds.bottom,
    );
    final effectiveCrop = cropRect ?? const Rect.fromLTWH(0, 0, 1, 1);
    final baseIsStrictlyMappable =
        normalizedBase.left.isFinite &&
        normalizedBase.top.isFinite &&
        normalizedBase.right.isFinite &&
        normalizedBase.bottom.isFinite &&
        normalizedBase.width > 0 &&
        normalizedBase.height > 0 &&
        _rectContainsRect(effectiveCrop, normalizedBase);
    var validLimitStatus = !hasSpatialLimit
        ? TranslationSpatialLimitStatus.none
        : limitMapping?.rejection ?? TranslationSpatialLimitStatus.rejectedMap;
    Rect? validLimit;
    if (mappedLimit != null) {
      if (!baseIsStrictlyMappable) {
        validLimitStatus = TranslationSpatialLimitStatus.rejectedMap;
      } else if (!_rectContainsRect(mappedLimit, baseClusterRect)) {
        validLimitStatus = TranslationSpatialLimitStatus.rejectedNotContainBase;
      } else {
        validLimit = mappedLimit;
        validLimitStatus = TranslationSpatialLimitStatus.adopted;
      }
    }
    var expandedClusterRect = baseClusterRect
        .inflate(safeClusterPadding)
        .intersect(validLimit ?? destRect);
    if (expandedClusterRect.width <= 0 || expandedClusterRect.height <= 0) {
      expandedClusterRect = baseClusterRect;
    }
    layoutClusters.add(cluster);
    baseRects.add(baseClusterRect);
    expandedRects.add(expandedClusterRect);
    spatialLimitRects.add(validLimit);
    spatialLimitStatuses.add(validLimitStatus);
  }

  final canonicalIndices = List<int>.generate(layoutClusters.length, (i) => i);
  canonicalIndices.sort((a, b) {
    final rectA = baseRects[a];
    final rectB = baseRects[b];
    var comparison = rectA.top.compareTo(rectB.top);
    if (comparison != 0) return comparison;
    comparison = rectA.left.compareTo(rectB.left);
    if (comparison != 0) return comparison;
    comparison = rectA.bottom.compareTo(rectB.bottom);
    if (comparison != 0) return comparison;
    comparison = rectA.right.compareTo(rectB.right);
    if (comparison != 0) return comparison;
    return layoutClusters[a].clusterId.compareTo(layoutClusters[b].clusterId);
  });
  final canonicalClusters = <TranslationBubbleCluster>[];
  final canonicalBaseRects = <Rect>[];
  final canonicalExpandedRects = <Rect>[];
  final canonicalSpatialLimitRects = <Rect?>[];
  final canonicalSpatialLimitStatuses = <TranslationSpatialLimitStatus>[];
  for (final index in canonicalIndices) {
    canonicalClusters.add(layoutClusters[index]);
    canonicalBaseRects.add(baseRects[index]);
    canonicalExpandedRects.add(expandedRects[index]);
    canonicalSpatialLimitRects.add(spatialLimitRects[index]);
    canonicalSpatialLimitStatuses.add(spatialLimitStatuses[index]);
  }
  layoutClusters
    ..clear()
    ..addAll(canonicalClusters);
  baseRects
    ..clear()
    ..addAll(canonicalBaseRects);
  expandedRects
    ..clear()
    ..addAll(canonicalExpandedRects);
  spatialLimitRects
    ..clear()
    ..addAll(canonicalSpatialLimitRects);
  spatialLimitStatuses
    ..clear()
    ..addAll(canonicalSpatialLimitStatuses);

  for (var i = 0; i < expandedRects.length; i++) {
    for (var j = i + 1; j < expandedRects.length; j++) {
      final baseI = baseRects[i];
      final baseJ = baseRects[j];
      var ri = expandedRects[i].intersect(destRect);
      var rj = expandedRects[j].intersect(destRect);

      if (ri.overlaps(rj) && !baseI.overlaps(baseJ)) {
        if (baseI.right <= baseJ.left) {
          final gap = baseJ.left - baseI.right;
          final mid = (baseI.right + baseJ.left) / 2.0;
          final halfGap = math.min(1.0, gap / 2.0);
          ri = Rect.fromLTRB(
            ri.left,
            ri.top,
            math.max(baseI.right, math.min(ri.right, mid - halfGap)),
            ri.bottom,
          );
          rj = Rect.fromLTRB(
            math.min(baseJ.left, math.max(rj.left, mid + halfGap)),
            rj.top,
            rj.right,
            rj.bottom,
          );
        } else if (baseJ.right <= baseI.left) {
          final gap = baseI.left - baseJ.right;
          final mid = (baseJ.right + baseI.left) / 2.0;
          final halfGap = math.min(1.0, gap / 2.0);
          ri = Rect.fromLTRB(
            math.min(baseI.left, math.max(ri.left, mid + halfGap)),
            ri.top,
            ri.right,
            ri.bottom,
          );
          rj = Rect.fromLTRB(
            rj.left,
            rj.top,
            math.max(baseJ.right, math.min(rj.right, mid - halfGap)),
            rj.bottom,
          );
        }

        if (baseI.bottom <= baseJ.top) {
          final gap = baseJ.top - baseI.bottom;
          final mid = (baseI.bottom + baseJ.top) / 2.0;
          final halfGap = math.min(1.0, gap / 2.0);
          ri = Rect.fromLTRB(
            ri.left,
            ri.top,
            ri.right,
            math.max(baseI.bottom, math.min(ri.bottom, mid - halfGap)),
          );
          rj = Rect.fromLTRB(
            rj.left,
            math.min(baseJ.top, math.max(rj.top, mid + halfGap)),
            rj.right,
            rj.bottom,
          );
        } else if (baseJ.bottom <= baseI.top) {
          final gap = baseI.top - baseJ.bottom;
          final mid = (baseJ.bottom + baseI.top) / 2.0;
          final halfGap = math.min(1.0, gap / 2.0);
          ri = Rect.fromLTRB(
            ri.left,
            math.min(baseI.top, math.max(ri.top, mid + halfGap)),
            ri.right,
            ri.bottom,
          );
          rj = Rect.fromLTRB(
            rj.left,
            rj.top,
            rj.right,
            math.max(baseJ.bottom, math.min(rj.bottom, mid - halfGap)),
          );
        }
      } else if (ri.overlaps(rj) && baseI.overlaps(baseJ)) {
        // Preserve original bases and remove only padding edges that cross
        // into the other original base.
        if (baseJ.left < baseI.left && baseJ.right > baseI.left) {
          ri = Rect.fromLTRB(baseI.left, ri.top, ri.right, ri.bottom);
        }
        if (baseJ.right > baseI.right && baseJ.left < baseI.right) {
          ri = Rect.fromLTRB(ri.left, ri.top, baseI.right, ri.bottom);
        }
        if (baseI.left < baseJ.left && baseI.right > baseJ.left) {
          rj = Rect.fromLTRB(baseJ.left, rj.top, rj.right, rj.bottom);
        }
        if (baseI.right > baseJ.right && baseI.left < baseJ.right) {
          rj = Rect.fromLTRB(rj.left, rj.top, baseJ.right, rj.bottom);
        }

        if (baseJ.top < baseI.top && baseJ.bottom > baseI.top) {
          ri = Rect.fromLTRB(ri.left, baseI.top, ri.right, ri.bottom);
        }
        if (baseJ.bottom > baseI.bottom && baseJ.top < baseI.bottom) {
          ri = Rect.fromLTRB(ri.left, ri.top, ri.right, baseI.bottom);
        }
        if (baseI.top < baseJ.top && baseI.bottom > baseJ.top) {
          rj = Rect.fromLTRB(rj.left, baseJ.top, rj.right, rj.bottom);
        }
        if (baseI.bottom > baseJ.bottom && baseI.top < baseJ.bottom) {
          rj = Rect.fromLTRB(rj.left, rj.top, rj.right, baseJ.bottom);
        }
      }

      for (var k = 0; k < 2; k++) {
        final baseRect = k == 0 ? baseI : baseJ;
        var rect = k == 0 ? ri : rj;
        rect = Rect.fromLTRB(
          math.min(rect.left, baseRect.left),
          math.min(rect.top, baseRect.top),
          math.max(rect.right, baseRect.right),
          math.max(rect.bottom, baseRect.bottom),
        ).intersect(spatialLimitRects[k == 0 ? i : j] ?? destRect);
        if (rect.width <= 0 || rect.height <= 0) rect = baseRect;
        if (k == 0) {
          ri = rect;
        } else {
          rj = rect;
        }
      }
      expandedRects[i] = ri;
      expandedRects[j] = rj;
    }
  }

  final clusterCount = layoutClusters.length;
  final boxOrientations = List<TranslationTextOrientation>.generate(
    clusterCount,
    (i) {
      switch (effectiveOrientationMode) {
        case TranslationTextOrientationMode.auto:
          return layoutClusters[i].orientation;
        case TranslationTextOrientationMode.horizontal:
          return TranslationTextOrientation.horizontal;
        case TranslationTextOrientationMode.vertical:
          return TranslationTextOrientation.vertical;
      }
    },
  );
  final defaultRects = List<Rect>.generate(clusterCount, (i) {
    var rect = expandedRects[i].intersect(spatialLimitRects[i] ?? destRect);
    if (rect.width <= 0 || rect.height <= 0) rect = baseRects[i];
    return rect;
  });

  final fontCandidates = buildClusterFontSizeCandidates(
    safeMinFont,
    safeMaxFont,
  );
  final candMinFont = fontCandidates.isNotEmpty
      ? fontCandidates.last
      : safeMinFont;
  final candMaxFont = fontCandidates.isNotEmpty
      ? fontCandidates.first
      : safeMaxFont;

  final diagVerticalFontTrials = kVeneraOcrDiag
      ? List<int>.filled(clusterCount, 0)
      : const <int>[];
  final rankedCandidates = List<List<_VerticalBoxCandidate>>.generate(
    clusterCount,
    (i) {
      final cluster = layoutClusters[i];
      if (boxOrientations[i] != TranslationTextOrientation.vertical ||
          cluster.orientation != TranslationTextOrientation.horizontal) {
        return const <_VerticalBoxCandidate>[];
      }
      final diagTrialsBefore =
          kVeneraOcrDiag ? OcrDiagCounters.fontTrials : 0;
      final candidates = _buildVerticalExpansionCandidates(
            clusterIndex: i,
            cluster: cluster,
            baseRects: baseRects,
            defaultRects: defaultRects,
            erasureRects: erasureRects,
            destRect: destRect,
            fontCandidates: fontCandidates,
            candMinFont: candMinFont,
            candMaxFont: candMaxFont,
            safeMinFont: safeMinFont,
            enableTextStroke: enableTextStroke,
          )
          .where((candidate) {
            final limit = spatialLimitRects[i];
            return limit == null ||
                (_rectContainsRect(limit, candidate.rect) &&
                    _rectContainsRect(candidate.rect, baseRects[i]));
          })
          .toList(growable: false);
      if (kVeneraOcrDiag) {
        diagVerticalFontTrials[i] =
            OcrDiagCounters.fontTrials - diagTrialsBefore;
      }
      return candidates;
    },
  );

  // Stage 3d-4a: prevent new overlap between rendered text boxes across both
  // candidate-candidate and candidate-default pairs via full pairwise rescan.
  final cursors = List<int>.filled(clusterCount, 0);
  Rect currentRectFor(int index) {
    final list = rankedCandidates[index];
    final c = cursors[index];
    return c < list.length ? list[c].rect : defaultRects[index];
  }

  bool isExpandedAt(int index) =>
      cursors[index] < rankedCandidates[index].length;

  var resolved = false;
  var diagConflictIterations = 0;
  while (!resolved) {
    if (kVeneraOcrDiag) diagConflictIterations++;
    resolved = true;
    for (var i = 0; i < clusterCount && resolved; i++) {
      for (var j = i + 1; j < clusterCount; j++) {
        final expI = isExpandedAt(i);
        final expJ = isExpandedAt(j);
        if (!expI && !expJ) continue;

        final rectI = currentRectFor(i);
        final rectJ = currentRectFor(j);
        final conflictIJ =
            expI &&
            _createsNewOverlapWithNeighborBox(
              candidateRect: rectI,
              defaultRect: defaultRects[i],
              neighborRect: rectJ,
            );
        final conflictJI =
            expJ &&
            _createsNewOverlapWithNeighborBox(
              candidateRect: rectJ,
              defaultRect: defaultRects[j],
              neighborRect: rectI,
            );
        if (!conflictIJ && !conflictJI) continue;

        final candI = rankedCandidates[i][cursors[i]];
        final candJ = rankedCandidates[j][cursors[j]];
        final int loser;
        if (conflictIJ || conflictJI) {
          loser = resolveVerticalExpansionConflictLoser(
            indexI: i,
            indexJ: j,
            conflictIJ: conflictIJ,
            conflictJI: conflictJI,
            advantageComparison: _compareCandidateAdvantage(candI, candJ),
          )!;
        } else {
          loser = _compareCandidateAdvantage(candI, candJ) <= 0 ? j : i;
        }
        cursors[loser]++;
        resolved = false;
        break;
      }
    }
  }

  final textBoxes = <TranslationClusterTextBox>[];
  final diagnostics = <TranslationClusterLayoutDiagnostic>[];
  final selectedCoverRects = <int, Rect>{};
  for (var i = 0; i < clusterCount; i++) {
    final diagFontTrialsBefore =
        kVeneraOcrDiag ? OcrDiagCounters.fontTrials : 0;
    final diagPainterBefore =
        kVeneraOcrDiag ? OcrDiagCounters.textPainterLayouts : 0;
    final cluster = layoutClusters[i];
    final boxOrientation = boxOrientations[i];
    var rect = currentRectFor(i);
    final boundary = bubbleBoundaryInputs[cluster.clusterId];
    final coverGeometry = boundary == null
        ? null
        : planTranslationCoverGeometry(
            boundary: boundary,
            destRect: destRect,
            cropRect: cropRect,
            readingOrder:
                boxOrientations[i] == TranslationTextOrientation.vertical
                ? TranslationCoverReadingOrder.verticalRtl
                : TranslationCoverReadingOrder.horizontalLtr,
            safetyPadding: coverSafetyPadding,
          );
    final coverCandidateDiagnostics = <TranslationCoverCandidateDiagnostic>[];
    TranslationCoverCandidateKind? selectedCoverCandidate;
    TranslationCoverCandidateKind? selectedSpatialLimitCandidate;
    final spatialLimit = spatialLimitRects[i];
    String? coverSelectionReason;
    var fellBackToOcrLayout = true;
    var selectedMeasuredCandidate = false;
    var coverFontSize = safeMinFont;
    var overflowed = false;
    var diagFallbackFits = false;
    var coverCapacityFailure = false;
    final hasEligibleCoverGeometry =
        coverGeometry?.eligibleForAutomaticCoverage == true;
    final hasSpatialLimitOnly =
        !hasEligibleCoverGeometry && spatialLimit != null;
    if (hasEligibleCoverGeometry || hasSpatialLimitOnly) {
      final textLength = cluster.mergedText.runes.length;
      final candidateOrder = textLength <= 12
          ? const <TranslationCoverCandidateKind>[
              TranslationCoverCandidateKind.compact,
              TranslationCoverCandidateKind.small,
              TranslationCoverCandidateKind.large,
            ]
          : textLength <= 36
          ? const <TranslationCoverCandidateKind>[
              TranslationCoverCandidateKind.small,
              TranslationCoverCandidateKind.large,
              TranslationCoverCandidateKind.compact,
            ]
          : const <TranslationCoverCandidateKind>[
              TranslationCoverCandidateKind.large,
              TranslationCoverCandidateKind.small,
              TranslationCoverCandidateKind.compact,
            ];
      for (final kind in candidateOrder) {
        final candidate = hasSpatialLimitOnly
            ? null
            : coverGeometry?.candidate(kind);
        final candidateRects = hasSpatialLimitOnly
            ? _buildSpatialLimitCandidateRects(
                kind: kind,
                limitRect: spatialLimit,
                baseRect: baseRects[i],
              )
            : candidate != null && candidate.generated
            ? candidate.safeRects
            : const <Rect>[];
        if (candidateRects.isEmpty) {
          coverCandidateDiagnostics.add(
            TranslationCoverCandidateDiagnostic(
              kind: kind,
              safeRects: const <Rect>[],
              orientation: boxOrientation,
              fits: false,
              availableCapacity: 0,
              capacityIsExact:
                  boxOrientation == TranslationTextOrientation.vertical,
              fontSize: null,
              failureReason: 'candidateNotGenerated',
            ),
          );
          continue;
        }
        var candidateFits = false;
        var sawConflict = false;
        var sawCapacityEvaluation = false;
        var availableCapacity = 0;
        double? candidateFontSize;
        final orderedRects = candidateRects.toList()
          ..sort((a, b) {
            final areaOrder = (b.width * b.height).compareTo(
              a.width * a.height,
            );
            if (areaOrder != 0) return areaOrder;
            final topOrder = a.top.compareTo(b.top);
            return topOrder != 0 ? topOrder : a.left.compareTo(b.left);
          });
        for (final candidateRect in orderedRects) {
          if (spatialLimit != null &&
              (!_rectContainsRect(spatialLimit, candidateRect) ||
                  !_rectContainsRect(candidateRect, baseRects[i]))) {
            continue;
          }
          final inner = computeClusterTextInnerRect(candidateRect);
          if (inner.width <= 0 || inner.height <= 0) continue;
          final conflicts =
              List<int>.generate(clusterCount, (index) => index)
                  .where((index) => index != i)
                  .any(
                    (index) => candidateRect.overlaps(
                      selectedCoverRects[index] ?? currentRectFor(index),
                    ),
                  ) ||
              erasureRects.any(
                (erasure) =>
                    erasure.clusterId != cluster.clusterId &&
                    candidateRect.overlaps(erasure.rect),
              );
          if (conflicts) {
            sawConflict = true;
            continue;
          }
          sawCapacityEvaluation = true;
          for (final trialFontSize in fontCandidates) {
            if (kVeneraOcrDiag) OcrDiagCounters.fontTrials++;
            final strokeWidth = resolveEffectiveClusterStrokeWidth(
              fontSize: trialFontSize,
              availableWidth: inner.width,
              availableHeight: inner.height,
              enableStroke: enableTextStroke,
            );
            final bool fits;
            if (boxOrientation == TranslationTextOrientation.vertical) {
              final layout = layoutVerticalClusterText(
                text: cluster.mergedText,
                fontSize: trialFontSize,
                availableWidth: inner.width,
                availableHeight: inner.height,
                strokeWidth: strokeWidth,
              );
              final maxColumns =
                  ((inner.width - strokeWidth) /
                              (trialFontSize * kVerticalColumnAdvanceRatio) +
                          1e-9)
                      .floor()
                      .clamp(0, 100000);
              final rows =
                  ((inner.height - strokeWidth) /
                              (trialFontSize * kVerticalCharAdvanceRatio) +
                          1e-9)
                      .floor()
                      .clamp(0, 100000);
              availableCapacity = math
                  .max(availableCapacity, (maxColumns * rows).toInt())
                  .toInt();
              fits = layout.fits;
            } else {
              final painter = buildClusterTextPainter(
                text: cluster.mergedText,
                fontSize: trialFontSize,
                color: const Color(0xFF000000),
                maxWidth: inner.width,
                strokeWidth: strokeWidth,
              );
              final lines = painter.computeLineMetrics();
              final columns =
                  ((inner.width - strokeWidth) / (trialFontSize * 0.55) + 1e-9)
                      .floor()
                      .clamp(0, 100000);
              final rows =
                  ((inner.height - strokeWidth) /
                              (trialFontSize * kTranslationTextLineHeight) +
                          1e-9)
                      .floor()
                      .clamp(0, 100000);
              availableCapacity = math
                  .max(availableCapacity, (columns * rows).toInt())
                  .toInt();
              fits =
                  lines.every((line) => line.width <= inner.width + 1e-3) &&
                  painter.width <= inner.width + 1e-3 &&
                  painter.height + strokeWidth <= inner.height + 1e-6;
            }
            if (!fits) continue;
            candidateFits = true;
            candidateFontSize = trialFontSize;
            rect = candidateRect;
            selectedCoverRects[i] = candidateRect;
            selectedMeasuredCandidate = true;
            if (hasSpatialLimitOnly) {
              selectedSpatialLimitCandidate = kind;
              coverSelectionReason =
                  'firstFitting${kind.name}SpatialLimitCandidate';
            } else {
              selectedCoverCandidate = kind;
              coverSelectionReason = 'firstFitting${kind.name}Candidate';
            }
            fellBackToOcrLayout = false;
            break;
          }
          if (candidateFits) break;
        }
        coverCandidateDiagnostics.add(
          TranslationCoverCandidateDiagnostic(
            kind: kind,
            safeRects: candidateRects,
            orientation: boxOrientation,
            fits: candidateFits,
            availableCapacity: availableCapacity,
            capacityIsExact:
                boxOrientation == TranslationTextOrientation.vertical,
            fontSize: candidateFontSize,
            failureReason: candidateFits
                ? null
                : sawCapacityEvaluation
                ? 'candidateCapacityInsufficient'
                : sawConflict
                ? 'candidateConflictsWithNeighbor'
                : 'candidateCapacityInsufficient',
          ),
        );
        if (candidateFits) {
          coverFontSize = candidateFontSize!;
          break;
        }
      }
      if (!selectedMeasuredCandidate) {
        final conflictFailure = coverCandidateDiagnostics.any(
          (item) => item.failureReason == 'candidateConflictsWithNeighbor',
        );
        coverCapacityFailure = coverCandidateDiagnostics.any(
          (item) => item.failureReason == 'candidateCapacityInsufficient',
        );
        coverSelectionReason = coverCapacityFailure
            ? 'allCoverCandidatesOverflow; usingOcrLayout'
            : conflictFailure
            ? 'candidateConflict; usingOcrLayout'
            : 'noUsableCoverCandidate; usingOcrLayout';
        if (coverCapacityFailure) {
          overflowed = true;
          overflowClusterIds.add(cluster.clusterId);
        }
      }
    } else if (boundary != null) {
      coverSelectionReason =
          coverGeometry?.failureReason ??
          'boundaryNotEligibleForAutomaticCoverage';
    } else {
      coverSelectionReason = 'bubbleBoundaryEvidenceUnavailable';
    }
    final innerRect = computeClusterTextInnerRect(rect);
    var fontSize = selectedMeasuredCandidate ? coverFontSize : safeMinFont;

    if (innerRect.width <= 0 || innerRect.height <= 0) {
      overflowed = true;
      overflowClusterIds.add(cluster.clusterId);
    } else if (selectedMeasuredCandidate) {
      fontSize = coverFontSize;
    } else {
      var found = false;
      for (final trialFontSize in fontCandidates) {
        if (kVeneraOcrDiag) OcrDiagCounters.fontTrials++;
        final trialStrokeWidth = resolveEffectiveClusterStrokeWidth(
          fontSize: trialFontSize,
          availableWidth: innerRect.width,
          availableHeight: innerRect.height,
          enableStroke: enableTextStroke,
        );
        final bool fits;
        if (boxOrientation == TranslationTextOrientation.vertical) {
          fits = layoutVerticalClusterText(
            text: cluster.mergedText,
            fontSize: trialFontSize,
            availableWidth: innerRect.width,
            availableHeight: innerRect.height,
            strokeWidth: trialStrokeWidth,
          ).fits;
        } else {
          final painter = buildClusterTextPainter(
            text: cluster.mergedText,
            fontSize: trialFontSize,
            color: const Color(0xFF000000),
            maxWidth: innerRect.width,
            strokeWidth: trialStrokeWidth,
          );
          final lines = painter.computeLineMetrics();
          fits =
              lines.every((line) => line.width <= innerRect.width + 1e-3) &&
              painter.width <= innerRect.width + 1e-3 &&
              painter.height + trialStrokeWidth <= innerRect.height + 1e-6;
        }
        if (fits) {
          fontSize = trialFontSize;
          found = true;
          diagFallbackFits = true;
          break;
        }
      }
      if (!found) {
        fontSize = safeMinFont;
        overflowed = true;
        overflowClusterIds.add(cluster.clusterId);
      }
    }

    VerticalTextLayout? verticalLayout;
    var verticalColumnCapacity = 0;
    var verticalRowsPerColumn = 0;
    if (boxOrientation == TranslationTextOrientation.vertical &&
        innerRect.width > 0 &&
        innerRect.height > 0) {
      final strokeWidth = resolveEffectiveClusterStrokeWidth(
        fontSize: fontSize,
        availableWidth: innerRect.width,
        availableHeight: innerRect.height,
        enableStroke: enableTextStroke,
      );
      verticalLayout = layoutVerticalClusterText(
        text: cluster.mergedText,
        fontSize: fontSize,
        availableWidth: innerRect.width,
        availableHeight: innerRect.height,
        strokeWidth: strokeWidth,
      );
      final usableWidth = innerRect.width - strokeWidth;
      final usableHeight = innerRect.height - strokeWidth;
      final maxColumns = usableWidth > 0
          ? (usableWidth / (fontSize * kVerticalColumnAdvanceRatio) + 1e-9)
                .floor()
          : 0;
      verticalRowsPerColumn = usableHeight > 0
          ? (usableHeight / (fontSize * kVerticalCharAdvanceRatio) + 1e-9)
                .floor()
          : 0;
      verticalColumnCapacity = maxColumns * verticalRowsPerColumn;
    }

    textBoxes.add(
      TranslationClusterTextBox(
        clusterId: cluster.clusterId,
        orientation: boxOrientation,
        regionIds: cluster.regionIds,
        primaryRegionId: cluster.regions.first.regionId,
        text: cluster.mergedText,
        rect: rect,
        fontSize: fontSize,
        overflowed: overflowed,
      ),
    );
    final layoutCandidateRects = <Rect>[];
    for (final probeRect in [
      baseRects[i],
      defaultRects[i],
      for (final candidate in rankedCandidates[i]) candidate.rect,
    ]) {
      if (!layoutCandidateRects.contains(probeRect)) {
        layoutCandidateRects.add(probeRect);
      }
    }
    diagnostics.add(
      TranslationClusterLayoutDiagnostic(
        clusterId: cluster.clusterId,
        recoveryStatus: _coverRecoveryStatus(
          selectedCoverCandidate: selectedCoverCandidate,
          geometry: coverGeometry,
          selectionReason: coverSelectionReason,
          capacityFailure: coverCapacityFailure,
        ),
        recoveryFailureReason:
            coverSelectionReason ?? 'bubbleBoundaryEvidenceUnavailable',
        ocrBounds: cluster.regions.map((region) => region.bounds).toList(),
        mergedBounds: cluster.mergedBounds,
        initialAnchorRect: baseRects[i],
        layoutCandidateRects: layoutCandidateRects,
        selectedTextRect: rect,
        orientation: boxOrientation,
        verticalColumns: verticalLayout?.columns ?? const <List<String>>[],
        verticalColumnCapacity: verticalColumnCapacity,
        verticalRowsPerColumn: verticalRowsPerColumn,
        verticalFits: verticalLayout?.fits,
        conflictBackoffCount: cursors[i],
        validLimit: spatialLimitRects[i],
        validLimitStatus: spatialLimitStatuses[i],
        coverGeometry: coverGeometry,
        coverCandidates: coverCandidateDiagnostics,
        selectedCoverCandidate: selectedCoverCandidate,
        selectedSpatialLimitCandidate: selectedSpatialLimitCandidate,
        coverSelectionReason: coverSelectionReason,
        fellBackToOcrLayout: fellBackToOcrLayout,
      ),
    );
    if (kVeneraOcrDiag) {
      final overflowPreset = coverCapacityFailure;
      final fallbackFits = diagFallbackFits;
      OcrPerfDiag.recordEvent('layout_cluster', {
        'pageDiagId': diagPageId ?? 'na',
        'cluster': ocrDiagShortHash(cluster.clusterId),
        'fontTrialCount': OcrDiagCounters.fontTrials - diagFontTrialsBefore,
        'verticalFontTrialCount': diagVerticalFontTrials[i],
        'textPainterLayoutCount':
            OcrDiagCounters.textPainterLayouts - diagPainterBefore,
        'verticalCandidateCount': rankedCandidates[i].length,
        'conflictIterations': diagConflictIterations,
        'backoffCount': cursors[i],
        'overflowPreset': overflowPreset,
        'fallbackFits': fallbackFits,
        'overflowFinal': overflowed,
        'overflowFalsePositive': overflowPreset && fallbackFits,
      });
    }
  }

  if (kVeneraOcrDiag) {
    OcrPerfDiag.recordEvent('layout_summary', {
      'pageDiagId': diagPageId ?? 'na',
      'clusterCount': clusterCount,
      'fontTrialCountTotal': OcrDiagCounters.fontTrials,
      'textPainterLayoutCountTotal': OcrDiagCounters.textPainterLayouts,
      'conflictIterations': diagConflictIterations,
      'backoffCountTotal': cursors.fold<int>(0, (a, b) => a + b),
    });
  }
  return TranslationClusterLayoutResult(
    erasureRects: erasureRects,
    textBoxes: textBoxes,
    diagnostics: diagnostics,
    overflowClusterIds: overflowClusterIds,
    skippedCrossCropClusterIds: skippedCrossCropClusterIds,
  );
}

const Map<String, String> _kVerticalPresentationGlyphs = <String, String>{
  '（': '︵',
  '）': '︶',
  '「': '﹁',
  '」': '﹂',
  '『': '﹃',
  '』': '﹄',
  '【': '︻',
  '】': '︼',
  '《': '︽',
  '》': '︾',
  '〈': '︿',
  '〉': '﹀',
  '〔': '︹',
  '〕': '︺',
  '—': '︱',
  '―': '︱',
  '–': '︲',
  '－': '︱',
  '…': '︙',
  '⋯': '︙',
  '〜': '︴',
  '～': '︴',
  '、': '︑',
  '，': '︐',
  '。': '︒',
  '：': '︓',
  '；': '︔',
  '！': '︕',
  '？': '︖',
};

String resolveVerticalDisplayGlyph(String glyph) {
  return _kVerticalPresentationGlyphs[glyph] ?? glyph;
}

class _VerticalBoxCandidate {
  const _VerticalBoxCandidate({
    required this.rect,
    required this.orderIndex,
    required this.fits,
    required this.fontSize,
    required this.capacity,
    required this.overflowGlyphs,
    required this.score,
    required this.penalty,
    this.defaultBaseline,
  });

  final Rect rect;
  final int orderIndex;
  final bool fits;
  final double fontSize;
  final int capacity;
  final int overflowGlyphs;
  final double score;
  final double penalty;
  final _VerticalBoxCandidate? defaultBaseline;
}

double _rectIntersectionArea(Rect a, Rect b) {
  final inter = a.intersect(b);
  if (inter.width <= 0 || inter.height <= 0) return 0.0;
  return inter.width * inter.height;
}

bool _createsNewOverlapWithNeighborBox({
  required Rect candidateRect,
  required Rect defaultRect,
  required Rect neighborRect,
}) {
  final candInflated = candidateRect.inflate(1.0);
  if (!candInflated.overlaps(neighborRect)) {
    return false;
  }
  final defaultInflated = defaultRect.inflate(1.0);
  if (!defaultInflated.overlaps(neighborRect)) {
    return true;
  }
  final candArea = _rectIntersectionArea(candInflated, neighborRect);
  final defaultArea = _rectIntersectionArea(defaultInflated, neighborRect);
  return candArea > defaultArea + 1e-6;
}

_VerticalBoxCandidate _evaluateVerticalBoxCandidate({
  required Rect rect,
  required Rect baseRect,
  required int orderIndex,
  required String text,
  required int totalGlyphs,
  required List<double> fontCandidates,
  required double candMinFont,
  required double candMaxFont,
  required double safeMinFont,
  required bool enableTextStroke,
  _VerticalBoxCandidate? defaultBaseline,
}) {
  final innerRect = computeClusterTextInnerRect(rect);
  final safeBaseHeight = math.max(1.0, baseRect.height);
  final centerDist = (rect.center - baseRect.center).distance;
  final pShift = 18.0 * (centerDist / safeBaseHeight);
  final stretchExcess = math.max(0.0, rect.height / safeBaseHeight - 1.25);
  final pStretch = 15.0 * stretchExcess * stretchExcess;
  final penalty = pShift + pStretch;

  if (innerRect.width <= 0 || innerRect.height <= 0) {
    return _VerticalBoxCandidate(
      rect: rect,
      orderIndex: orderIndex,
      fits: false,
      fontSize: safeMinFont,
      capacity: 0,
      overflowGlyphs: totalGlyphs,
      score: -1e9,
      penalty: penalty,
      defaultBaseline: defaultBaseline,
    );
  }

  final minStroke = resolveEffectiveClusterStrokeWidth(
    fontSize: safeMinFont,
    availableWidth: innerRect.width,
    availableHeight: innerRect.height,
    enableStroke: enableTextStroke,
  );
  final usableW = innerRect.width - minStroke;
  final usableH = innerRect.height - minStroke;
  final maxCols = usableW > 0
      ? (usableW / (safeMinFont * kVerticalColumnAdvanceRatio) + 1e-9).floor()
      : 0;
  final maxRows = usableH > 0
      ? (usableH / (safeMinFont * kVerticalCharAdvanceRatio) + 1e-9).floor()
      : 0;
  final capacity = math.max(0, maxCols * maxRows);
  final overflowGlyphs = math.max(0, totalGlyphs - capacity);

  for (final trialFontSize in fontCandidates) {
    if (kVeneraOcrDiag) OcrDiagCounters.fontTrials++;
    final trialStroke = resolveEffectiveClusterStrokeWidth(
      fontSize: trialFontSize,
      availableWidth: innerRect.width,
      availableHeight: innerRect.height,
      enableStroke: enableTextStroke,
    );
    final layout = layoutVerticalClusterText(
      text: text,
      fontSize: trialFontSize,
      availableWidth: innerRect.width,
      availableHeight: innerRect.height,
      strokeWidth: trialStroke,
    );
    if (layout.fits) {
      final rFont = (candMaxFont <= candMinFont + 1e-6)
          ? 0.0
          : 100.0 * (trialFontSize - candMinFont) / (candMaxFont - candMinFont);
      final innerArea = math.max(1.0, innerRect.width * innerRect.height);
      final rFill = math.min(
        1.0,
        (layout.contentWidth * layout.contentHeight) / innerArea,
      );
      final pCol = 1.5 * math.max(0, layout.columns.length - 2);
      final score = rFont + 12.0 * rFill - pCol - penalty;
      return _VerticalBoxCandidate(
        rect: rect,
        orderIndex: orderIndex,
        fits: true,
        fontSize: trialFontSize,
        capacity: capacity,
        overflowGlyphs: 0,
        score: score,
        penalty: penalty,
        defaultBaseline: defaultBaseline,
      );
    }
  }

  return _VerticalBoxCandidate(
    rect: rect,
    orderIndex: orderIndex,
    fits: false,
    fontSize: safeMinFont,
    capacity: capacity,
    overflowGlyphs: overflowGlyphs,
    score: -1e9,
    penalty: penalty,
    defaultBaseline: defaultBaseline,
  );
}

int _compareOverflowVerticalCandidates(
  _VerticalBoxCandidate a,
  _VerticalBoxCandidate b,
) {
  if (a.capacity != b.capacity) {
    return b.capacity.compareTo(a.capacity);
  }
  if (a.overflowGlyphs != b.overflowGlyphs) {
    return a.overflowGlyphs.compareTo(b.overflowGlyphs);
  }
  if ((a.fontSize - b.fontSize).abs() > 1e-6) {
    return b.fontSize.compareTo(a.fontSize);
  }
  if ((a.penalty - b.penalty).abs() > 1e-6) {
    return a.penalty.compareTo(b.penalty);
  }
  return a.orderIndex.compareTo(b.orderIndex);
}

/// Compares relative improvement over each candidate's [defaultBaseline].
/// Returns < 0 if [a] has strictly higher priority than [b], > 0 if [b] wins,
/// and 0 on an exact tie.

@visibleForTesting
int? resolveVerticalExpansionConflictLoser({
  required int indexI,
  required int indexJ,
  required bool conflictIJ,
  required bool conflictJI,
  required int advantageComparison,
}) {
  if (!conflictIJ && !conflictJI) return null;
  if (conflictIJ && !conflictJI) return indexI;
  if (!conflictIJ && conflictJI) return indexJ;
  return advantageComparison <= 0 ? indexJ : indexI;
}

int _compareCandidateAdvantage(
  _VerticalBoxCandidate a,
  _VerticalBoxCandidate b,
) {
  if (a.fits != b.fits) {
    return a.fits ? -1 : 1;
  }
  final baseA = a.defaultBaseline;
  final baseB = b.defaultBaseline;
  if (a.fits && b.fits) {
    final aFromOverflow = baseA != null && !baseA.fits;
    final bFromOverflow = baseB != null && !baseB.fits;
    if (aFromOverflow != bFromOverflow) {
      return aFromOverflow ? -1 : 1;
    }
    final gainA = baseA != null ? a.score - baseA.score : a.score;
    final gainB = baseB != null ? b.score - baseB.score : b.score;
    if ((gainA - gainB).abs() > 1e-9) {
      return gainB.compareTo(gainA);
    }
    return 0;
  }

  // Both candidates overflow: compare net improvement over their respective baselines.
  if (baseA != null && baseB != null) {
    final capGainA = a.capacity - baseA.capacity;
    final capGainB = b.capacity - baseB.capacity;
    if (capGainA != capGainB) {
      return capGainB.compareTo(capGainA);
    }
    final ovfReducedA = baseA.overflowGlyphs - a.overflowGlyphs;
    final ovfReducedB = baseB.overflowGlyphs - b.overflowGlyphs;
    if (ovfReducedA != ovfReducedB) {
      return ovfReducedB.compareTo(ovfReducedA);
    }
    final fontGainA = a.fontSize - baseA.fontSize;
    final fontGainB = b.fontSize - baseB.fontSize;
    if ((fontGainA - fontGainB).abs() > 1e-6) {
      return fontGainB.compareTo(fontGainA);
    }
    if ((a.penalty - b.penalty).abs() > 1e-6) {
      return a.penalty.compareTo(b.penalty);
    }
    return 0;
  }
  return _compareOverflowVerticalCandidates(a, b);
}

List<_VerticalBoxCandidate> _buildVerticalExpansionCandidates({
  required int clusterIndex,
  required TranslationBubbleCluster cluster,
  required List<Rect> baseRects,
  required List<Rect> defaultRects,
  required List<TranslationErasureRect> erasureRects,
  required Rect destRect,
  required List<double> fontCandidates,
  required double candMinFont,
  required double candMaxFont,
  required double safeMinFont,
  required bool enableTextStroke,
}) {
  final baseRect = baseRects[clusterIndex];
  final defaultRect = defaultRects[clusterIndex];
  final text = cluster.mergedText;
  final totalGlyphs = _verticalGlyphs(text).length;

  final defaultEval = _evaluateVerticalBoxCandidate(
    rect: defaultRect,
    baseRect: baseRect,
    orderIndex: 0,
    text: text,
    totalGlyphs: totalGlyphs,
    fontCandidates: fontCandidates,
    candMinFont: candMinFont,
    candMaxFont: candMaxFont,
    safeMinFont: safeMinFont,
    enableTextStroke: enableTextStroke,
  );

  final minSafeWidth =
      kVerticalColumnAdvanceRatio * safeMinFont +
      2 * kTranslationPlateHorizontalPadding;
  final baseArea = baseRect.width * baseRect.height;

  const wScales = <double>[0.85, 0.72, 0.60];
  const hScales = <double>[1.25, 1.45, 1.65];
  const dyFactors = <double>[0.0, -0.15, 0.15];

  final seenRects = <String>{};
  final accepted = <_VerticalBoxCandidate>[];
  var orderIdx = 1;

  for (final wScale in wScales) {
    final targetW = math.max(minSafeWidth, baseRect.width * wScale);
    for (final hScale in hScales) {
      final targetH = baseRect.height * hScale;
      for (final dyFactor in dyFactors) {
        final currentOrder = orderIdx++;
        final rawCand = Rect.fromCenter(
          center: Offset(
            baseRect.center.dx,
            baseRect.center.dy + dyFactor * baseRect.height,
          ),
          width: targetW,
          height: targetH,
        );
        final cand = rawCand.intersect(destRect);
        if (cand.width <= 0 || cand.height <= 0) continue;

        final key =
            '${cand.left.toStringAsFixed(2)},${cand.top.toStringAsFixed(2)},'
            '${cand.right.toStringAsFixed(2)},${cand.bottom.toStringAsFixed(2)}';
        if (!seenRects.add(key)) continue;

        // Hard constraint: keep anchored over source cluster core.
        final selfOverlap = cand.intersect(baseRect);
        if (selfOverlap.width < math.min(cand.width, baseRect.width) * 0.70 ||
            selfOverlap.height <
                math.min(cand.height, baseRect.height) * 0.70) {
          continue;
        }

        // Hard constraint: moderate area/height guardrails.
        if (cand.width * cand.height > baseArea * 1.60 + 1e-6 ||
            cand.height > baseRect.height * 1.65 + 1e-6) {
          continue;
        }

        // Hard constraint: do not introduce new overlap with neighbor text boxes.
        var blockedByNeighbor = false;
        for (var j = 0; j < defaultRects.length; j++) {
          if (j == clusterIndex) continue;
          if (_createsNewOverlapWithNeighborBox(
            candidateRect: cand,
            defaultRect: defaultRect,
            neighborRect: defaultRects[j],
          )) {
            blockedByNeighbor = true;
            break;
          }
        }
        if (blockedByNeighbor) continue;

        // Hard constraint: do not cover other clusters' erasure rects.
        final candInflated = cand.inflate(1.0);
        var blockedByErasure = false;
        for (final erasure in erasureRects) {
          if (erasure.clusterId == cluster.clusterId) continue;
          if (candInflated.overlaps(erasure.rect)) {
            blockedByErasure = true;
            break;
          }
        }
        if (blockedByErasure) continue;

        final eval = _evaluateVerticalBoxCandidate(
          rect: cand,
          baseRect: baseRect,
          orderIndex: currentOrder,
          text: text,
          totalGlyphs: totalGlyphs,
          fontCandidates: fontCandidates,
          candMinFont: candMinFont,
          candMaxFont: candMaxFont,
          safeMinFont: safeMinFont,
          enableTextStroke: enableTextStroke,
          defaultBaseline: defaultEval,
        );

        final bool strictlyBetter;
        if (eval.fits && !defaultEval.fits) {
          strictlyBetter = true;
        } else if (eval.fits && defaultEval.fits) {
          strictlyBetter = eval.score > defaultEval.score + 0.5;
        } else if (!eval.fits && !defaultEval.fits) {
          strictlyBetter =
              _compareOverflowVerticalCandidates(eval, defaultEval) < 0;
        } else {
          strictlyBetter = false;
        }

        if (strictlyBetter) {
          accepted.add(eval);
        }
      }
    }
  }

  accepted.sort((a, b) {
    if (a.fits != b.fits) return a.fits ? -1 : 1;
    if (a.fits && b.fits) {
      if ((a.score - b.score).abs() > 1e-6) {
        return b.score.compareTo(a.score);
      }
      return a.orderIndex.compareTo(b.orderIndex);
    }
    return _compareOverflowVerticalCandidates(a, b);
  });

  return accepted;
}

const double kVerticalCharAdvanceRatio = 1.0;
const double kVerticalColumnAdvanceRatio = 1.2;

final Set<String> _kVerticalLineStartForbidden =
    '，。、．！？；：）］｝〉》」』】〕〗〙〛…‥ー～,.!?;:)]}'.split('').toSet();
final Set<String> _kVerticalLineEndForbidden = '（［｛〈《「『【〔〖〘〚([{'
    .split('')
    .toSet();

class VerticalTextLayout {
  VerticalTextLayout({
    required List<List<String>> columns,
    required this.charStep,
    required this.columnStep,
    required this.contentWidth,
    required this.contentHeight,
    required this.fits,
  }) : columns = List<List<String>>.unmodifiable(
         columns.map((c) => List<String>.unmodifiable(c)),
       );

  /// Columns in reading order: [columns].first is the right-most column and
  /// glyphs inside a column run from top to bottom.
  final List<List<String>> columns;
  final double charStep;
  final double columnStep;
  final double contentWidth;
  final double contentHeight;
  final bool fits;
}

bool _isVerticalSpaceRune(int r) =>
    r == 0x20 || r == 0x09 || r == 0x0A || r == 0x0D || r == 0x3000;

List<String> _verticalGlyphs(String text) {
  final runes = text.runes.toList();
  final out = <String>[];
  var i = 0;
  while (i < runes.length) {
    final r = runes[i];
    if (!_isVerticalSpaceRune(r)) {
      out.add(String.fromCharCode(r));
      i++;
      continue;
    }
    var j = i;
    while (j < runes.length && _isVerticalSpaceRune(runes[j])) {
      j++;
    }
    if (out.isNotEmpty && j < runes.length) {
      final prev = out.last;
      if (prev.length == 1 &&
          _isAsciiAlphaNumeric(prev.codeUnitAt(0)) &&
          _isAsciiAlphaNumeric(runes[j])) {
        out.add(' ');
      }
    }
    i = j;
  }
  return out;
}

List<List<String>> _splitVerticalColumns(
  List<String> glyphs,
  int soft,
  int hard,
) {
  final cols = <List<String>>[];
  var cur = <String>[];
  void flush() {
    if (cur.isNotEmpty) {
      cols.add(cur);
      cur = <String>[];
    }
  }

  for (final ch in glyphs) {
    if (cur.length >= soft) {
      final startForbidden = _kVerticalLineStartForbidden.contains(ch);
      if (startForbidden && cur.length < hard) {
        cur.add(ch);
        continue;
      }
      final carry = <String>[];
      if (startForbidden && cur.length > 1) {
        carry.add(cur.removeLast());
      }
      if (cur.length > 1 && _kVerticalLineEndForbidden.contains(cur.last)) {
        carry.insert(0, cur.removeLast());
      }
      flush();
      cur.addAll(carry);
    }
    cur.add(ch);
  }
  flush();
  return cols;
}

VerticalTextLayout layoutVerticalClusterText({
  required String text,
  required double fontSize,
  required double availableWidth,
  required double availableHeight,
  double strokeWidth = 0.0,
}) {
  VerticalTextLayout build(
    List<List<String>> cols,
    double charStep,
    double columnStep,
    bool fits,
  ) {
    var longest = 0;
    for (final col in cols) {
      longest = math.max(longest, col.length);
    }
    return VerticalTextLayout(
      columns: cols,
      charStep: charStep,
      columnStep: columnStep,
      contentWidth: cols.length * columnStep,
      contentHeight: longest * charStep,
      fits: fits,
    );
  }

  if (!fontSize.isFinite ||
      fontSize <= 0 ||
      !availableWidth.isFinite ||
      !availableHeight.isFinite) {
    return build(const <List<String>>[], 0.0, 0.0, false);
  }
  final charStep = fontSize * kVerticalCharAdvanceRatio;
  final columnStep = fontSize * kVerticalColumnAdvanceRatio;
  final glyphs = _verticalGlyphs(text);
  if (glyphs.isEmpty) {
    return build(const <List<String>>[], charStep, columnStep, true);
  }

  final safeStroke = (strokeWidth.isFinite && strokeWidth > 0)
      ? strokeWidth
      : 0.0;
  final usableWidth = availableWidth - safeStroke;
  final usableHeight = availableHeight - safeStroke;
  final maxPerColumn = usableHeight > 0
      ? (usableHeight / charStep + 1e-9).floor()
      : 0;
  final maxColumns = usableWidth > 0
      ? (usableWidth / columnStep + 1e-9).floor()
      : 0;

  if (maxPerColumn >= 1 && maxColumns >= 1) {
    for (var c = 1; c <= maxColumns; c++) {
      final soft = (glyphs.length / c).ceil();
      if (soft > maxPerColumn) continue;
      final cols = _splitVerticalColumns(glyphs, soft, maxPerColumn);
      if (cols.length <= maxColumns &&
          cols.every((col) => col.length <= maxPerColumn)) {
        return build(cols, charStep, columnStep, true);
      }
    }
  }

  final fallbackLimit = math.max(1, maxPerColumn);
  return build(
    _splitVerticalColumns(glyphs, fallbackLimit, fallbackLimit),
    charStep,
    columnStep,
    false,
  );
}

class VerticalGlyphPlacement {
  const VerticalGlyphPlacement({
    required this.glyph,
    required this.columnIndex,
    required this.rowIndex,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final String glyph;
  final int columnIndex;
  final int rowIndex;
  final double x;
  final double y;
  final double width;
  final double height;
}

class VerticalClusterGlyphLayout {
  VerticalClusterGlyphLayout({
    required this.metrics,
    required List<VerticalGlyphPlacement> placements,
  }) : placements = List<VerticalGlyphPlacement>.unmodifiable(placements);

  final VerticalTextLayout metrics;
  final List<VerticalGlyphPlacement> placements;
}

VerticalClusterGlyphLayout layoutVerticalClusterGlyphs({
  required String text,
  required double fontSize,
  required Rect innerRect,
  double strokeWidth = 0.0,
}) {
  final safeStroke = (strokeWidth.isFinite && strokeWidth > 0)
      ? strokeWidth
      : 0.0;
  final metrics = layoutVerticalClusterText(
    text: text,
    fontSize: fontSize,
    availableWidth: innerRect.width,
    availableHeight: innerRect.height,
    strokeWidth: safeStroke,
  );
  if (metrics.columns.isEmpty) {
    return VerticalClusterGlyphLayout(
      metrics: metrics,
      placements: const <VerticalGlyphPlacement>[],
    );
  }

  final paintedWidth = metrics.contentWidth + safeStroke;
  final paintedHeight = metrics.contentHeight + safeStroke;
  final blockLeft =
      innerRect.left +
      math.max(0.0, (innerRect.width - paintedWidth) / 2.0) +
      safeStroke / 2.0;
  final blockTop =
      innerRect.top +
      math.max(0.0, (innerRect.height - paintedHeight) / 2.0) +
      safeStroke / 2.0;

  final colCount = metrics.columns.length;
  final placements = <VerticalGlyphPlacement>[];
  for (var c = 0; c < colCount; c++) {
    final col = metrics.columns[c];
    // Right-to-left column progression: column 0 is rightmost.
    final colLeft = blockLeft + (colCount - 1 - c) * metrics.columnStep;
    for (var r = 0; r < col.length; r++) {
      final glyph = resolveVerticalDisplayGlyph(col[r]);
      if (glyph == ' ') {
        continue;
      }
      placements.add(
        VerticalGlyphPlacement(
          glyph: glyph,
          columnIndex: c,
          rowIndex: r,
          x: colLeft,
          y: blockTop + r * metrics.charStep,
          width: metrics.columnStep,
          height: metrics.charStep,
        ),
      );
    }
  }

  return VerticalClusterGlyphLayout(metrics: metrics, placements: placements);
}

@visibleForTesting
List<double> buildClusterFontSizeCandidates(double minFont, double maxFont) {
  if (!minFont.isFinite || !maxFont.isFinite) {
    return <double>[minFont.isFinite ? minFont : 10.0];
  }
  if (maxFont - minFont <= 1e-6) {
    return <double>[minFont];
  }

  final candidates = <double>[];
  var candidate = maxFont;
  while (candidate > minFont + 1e-6) {
    candidates.add(candidate);
    candidate -= 0.5;
  }
  candidates.add(minFont);
  return candidates;
}

const double kTranslationFootnoteDefaultFontSize = 11.0;
const double kTranslationFootnoteHorizontalPadding = 6.0;
const double kTranslationFootnoteVerticalPadding = 3.0;
const double kTranslationFootnoteAnchorGap = 4.0;
const double kTranslationFootnoteBorderRadius = 6.0;
const double kTranslationFootnoteMaxPillWidth = 220.0;

class TranslationFootnoteBox {
  const TranslationFootnoteBox({
    required this.regionId,
    required this.type,
    required this.text,
    required this.anchorRect,
    required this.rect,
    required this.fontSize,
  });

  final String regionId;
  final String type;
  final String text;
  final Rect anchorRect;
  final Rect rect;
  final double fontSize;
}

String formatTranslationFootnoteText(String rawText) {
  final trimmed = rawText.trim();
  if (trimmed.isEmpty) return '';
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('ps:') || lower.startsWith('ps：')) {
    return trimmed;
  }
  return 'PS: $trimmed';
}

TextPainter buildTranslationFootnoteTextPainter({
  required String text,
  required double fontSize,
  required Color color,
  required double maxWidth,
}) {
  final safeMaxWidth = math.max(1.0, maxWidth);
  return TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        height: 1.15,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.left,
    maxLines: null,
  )..layout(maxWidth: safeMaxWidth);
}

/// Computes non-destructive `PS:` footnote pill placements for Track B
/// (`sfx` / `unknown`) regions while avoiding self anchors, Track A boxes,
/// and previously placed footnotes.
List<TranslationFootnoteBox> computeTranslationFootnoteLayouts({
  required List<TranslationRegion> regions,
  required Rect destRect,
  required Rect? cropRect,
  List<TranslationErasureRect> erasureRects = const [],
  List<TranslationClusterTextBox> textBoxes = const [],
  double fontSize = kTranslationFootnoteDefaultFontSize,
  double horizontalPadding = kTranslationFootnoteHorizontalPadding,
  double verticalPadding = kTranslationFootnoteVerticalPadding,
  double anchorGap = kTranslationFootnoteAnchorGap,
}) {
  if (kVeneraOcrDiag) OcrDiagCounters.footnoteLayoutCalls++;
  if (!destRect.left.isFinite ||
      !destRect.top.isFinite ||
      !destRect.right.isFinite ||
      !destRect.bottom.isFinite ||
      destRect.width <= 0 ||
      destRect.height <= 0) {
    return const <TranslationFootnoteBox>[];
  }
  if (cropRect != null &&
      (!cropRect.left.isFinite ||
          !cropRect.top.isFinite ||
          !cropRect.right.isFinite ||
          !cropRect.bottom.isFinite ||
          cropRect.width <= 0 ||
          cropRect.height <= 0)) {
    return const <TranslationFootnoteBox>[];
  }

  final safeFontSize = (fontSize.isFinite && fontSize > 0)
      ? fontSize
      : kTranslationFootnoteDefaultFontSize;
  final safePadX = horizontalPadding.isFinite
      ? math.max(0.0, horizontalPadding).toDouble()
      : kTranslationFootnoteHorizontalPadding;
  final safePadY = verticalPadding.isFinite
      ? math.max(0.0, verticalPadding).toDouble()
      : kTranslationFootnoteVerticalPadding;
  final safeGap = anchorGap.isFinite
      ? math.max(0.0, anchorGap).toDouble()
      : kTranslationFootnoteAnchorGap;

  final trackBRegions =
      regions
          .where(
            (region) =>
                region.isTrackBFootnoteRenderable &&
                region.bounds.right > region.bounds.left &&
                region.bounds.bottom > region.bounds.top &&
                _ocrBoundsIntersectsCrop(region.bounds, cropRect),
          )
          .toList()
        ..sort(_compareRegionsInCanonicalOrder);

  if (trackBRegions.isEmpty) {
    return const <TranslationFootnoteBox>[];
  }

  final placedFootnotes = <TranslationFootnoteBox>[];

  for (final region in trackBRegions) {
    final formattedText = formatTranslationFootnoteText(region.displayText!);
    if (formattedText.isEmpty) continue;

    final anchorRect = _mapNormalizedBoundsToDest(
      region.bounds,
      destRect,
      cropRect,
    );
    if (anchorRect.width <= 0 || anchorRect.height <= 0) continue;

    final maxPillWidth = math.min(
      destRect.width,
      math.min(
        kTranslationFootnoteMaxPillWidth,
        math.max(120.0, destRect.width * 0.6),
      ),
    );
    final effectivePadX = maxPillWidth > 1.0
        ? math.min(safePadX, (maxPillWidth - 1.0) / 2.0)
        : 0.0;
    final maxTextWidth = math.max(1.0, maxPillWidth - effectivePadX * 2);
    final painter = buildTranslationFootnoteTextPainter(
      text: formattedText,
      fontSize: safeFontSize,
      color: const Color(0xFFFFFFFF),
      maxWidth: maxTextWidth,
    );
    final pillWidth = math.min(
      destRect.width,
      math.max(1.0, painter.width + effectivePadX * 2),
    );
    final effectivePadY = destRect.height > 1.0
        ? math.min(safePadY, (destRect.height - 1.0) / 2.0)
        : 0.0;
    final pillHeight = math.min(
      destRect.height,
      math.max(1.0, painter.height + effectivePadY * 2),
    );

    Rect clampCandidate(double rawLeft, double rawTop) {
      final minLeft = destRect.left;
      final maxLeft = math.max(minLeft, destRect.right - pillWidth);
      final minTop = destRect.top;
      final maxTop = math.max(minTop, destRect.bottom - pillHeight);
      final left = rawLeft.clamp(minLeft, maxLeft).toDouble();
      final top = rawTop.clamp(minTop, maxTop).toDouble();
      return Rect.fromLTWH(
        left,
        top,
        pillWidth,
        pillHeight,
      ).intersect(destRect);
    }

    // Fixed candidate priority: below -> above -> right -> left.
    final candidates = <Rect>[
      clampCandidate(
        anchorRect.center.dx - pillWidth / 2.0,
        anchorRect.bottom + safeGap,
      ),
      clampCandidate(
        anchorRect.center.dx - pillWidth / 2.0,
        anchorRect.top - safeGap - pillHeight,
      ),
      clampCandidate(
        anchorRect.right + safeGap,
        anchorRect.center.dy - pillHeight / 2.0,
      ),
      clampCandidate(
        anchorRect.left - safeGap - pillWidth,
        anchorRect.center.dy - pillHeight / 2.0,
      ),
    ];

    double totalOverlapFor(Rect candidate) {
      var area = _rectIntersectionArea(candidate, anchorRect);
      for (final erasure in erasureRects) {
        area += _rectIntersectionArea(candidate, erasure.rect);
      }
      for (final box in textBoxes) {
        area += _rectIntersectionArea(candidate, box.rect);
      }
      for (final placed in placedFootnotes) {
        area += _rectIntersectionArea(candidate, placed.rect);
      }
      return area;
    }

    Rect? chosen;
    var bestOverlap = double.infinity;
    for (final candidate in candidates) {
      if (candidate.width <= 0 || candidate.height <= 0) continue;
      final overlap = totalOverlapFor(candidate);
      if (overlap <= 1e-6) {
        chosen = candidate;
        break;
      }
      if (overlap < bestOverlap - 1e-6) {
        bestOverlap = overlap;
        chosen = candidate;
      }
    }
    if (chosen == null || chosen.width <= 0 || chosen.height <= 0) continue;

    placedFootnotes.add(
      TranslationFootnoteBox(
        regionId: region.regionId,
        type: region.type!,
        text: formattedText,
        anchorRect: anchorRect,
        rect: chosen,
        fontSize: safeFontSize,
      ),
    );
  }

  return List<TranslationFootnoteBox>.unmodifiable(placedFootnotes);
}
