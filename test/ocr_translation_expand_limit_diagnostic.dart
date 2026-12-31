import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_processing/image_codec.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/translation_bubble_probe.dart';

const _jsonPath =
    '/home/user/Desktop/OCR en/venera_ocr_5feceb66ffc8_6635d66c.json';
const _imageDirectory = '/home/user/Desktop/OCR en';
const _outputDirectory = '/tmp/venera_probe_diag_4d_d1b';

class _PageAnalysis {
  const _PageAnalysis({
    required this.number,
    required this.width,
    required this.height,
    required this.clusters,
    required this.candidates,
  });

  final int number;
  final int width;
  final int height;
  final List<TranslationBubbleCluster> clusters;
  final List<TranslationClusterExpandCandidates> candidates;

  List<ExpandLimitResult> get results => [
    for (final candidate in candidates) candidate.horizontal.toLegacyResult(),
  ];

  int get expanded => results
      .where((result) => result.status == ExpandLimitStatus.expanded)
      .length;

  double get meanAreaRatio => results.isEmpty
      ? 1
      : results.fold<double>(0, (sum, result) => sum + result.areaRatio) /
            results.length;

  Map<ExpandLimitReason, int> get reasons {
    final counts = <ExpandLimitReason, int>{};
    for (final result in results) {
      counts.update(result.reason, (value) => value + 1, ifAbsent: () => 1);
    }
    return counts;
  }
}

class _PageAB {
  const _PageAB({required this.baseline, required this.experiment});

  final _PageAnalysis baseline;
  final _PageAnalysis experiment;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('diagnose six verified source pages', () async {
    final source =
        jsonDecode(await File(_jsonPath).readAsString())
            as Map<String, dynamic>;
    final pages =
        (source['chapters'] as List<dynamic>)
            .expand(
              (chapter) => (chapter as Map<String, dynamic>)['pages'] as List,
            )
            .cast<Map<String, dynamic>>()
            .toList()
          ..sort(
            (a, b) =>
                (a['pageNumber'] as num).compareTo(b['pageNumber'] as num),
          );
    if (pages.length != 6) {
      throw StateError('Expected six OCR pages, found ${pages.length}.');
    }
    final imageFiles = Directory(_imageDirectory)
        .listSync()
        .whereType<File>()
        .where((file) => file.path.toLowerCase().endsWith('.webp'))
        .toList(growable: false);
    final codecAdapter = const FlutterImageCodecAdapter();
    final analyses = <_PageAB>[];

    await Directory(_outputDirectory).create(recursive: true);
    for (final page in pages) {
      final expectedSha = page['sha256'] as String;
      File? matchingFile;
      for (final file in imageFiles) {
        final digest = sha256.convert(await file.readAsBytes()).toString();
        if (digest == expectedSha) {
          matchingFile = file;
          break;
        }
      }
      if (matchingFile == null) {
        throw StateError('No WebP matches page ${page['pageNumber']} SHA-256.');
      }
      final encoded = await matchingFile.readAsBytes();
      final decoded = await codecAdapter.decodeToRgba(encoded);
      if (decoded.width != (page['imageWidth'] as num).toInt() ||
          decoded.height != (page['imageHeight'] as num).toInt()) {
        throw StateError('Decoded dimensions do not match page OCR metadata.');
      }
      final clusters = _buildClusters(page);
      final pixels = PixelBuffer(
        width: decoded.width,
        height: decoded.height,
        rawRgba: decoded.rgba,
      );
      final baseline = _analyzePage(
        pageNumber: (page['pageNumber'] as num).toInt(),
        pixels: pixels,
        clusters: clusters,
        width: decoded.width,
        height: decoded.height,
        config: const ExpandLimitConfig(
          enableVerticalCorridorBackgroundFallback: false,
        ),
      );
      final experiment = _analyzePage(
        pageNumber: (page['pageNumber'] as num).toInt(),
        pixels: pixels,
        clusters: clusters,
        width: decoded.width,
        height: decoded.height,
        config: const ExpandLimitConfig(
          enableVerticalCorridorBackgroundFallback: true,
        ),
      );
      analyses.add(_PageAB(baseline: baseline, experiment: experiment));
      await _writeOverlay(
        rgba: decoded,
        clusters: clusters,
        candidates: experiment.candidates,
        file: File('$_outputDirectory/page_${experiment.number}.png'),
        codecAdapter: codecAdapter,
      );
    }

    final baselinePages = analyses.map((page) => page.baseline).toList();
    final experimentPages = analyses.map((page) => page.experiment).toList();
    _printSummary('D1 BASELINE (fallback disabled)', baselinePages);
    _printSummary('D1B EXPERIMENT (fallback enabled)', experimentPages);
    _printPrioritySamples(baselinePages);
    _printSymbolClusters(baselinePages);
    _printPageSixTable(experimentPages);
    final nonBrightChanges = _printBrightSurroundingAb(analyses);
    print(
      '\nNON-BRIGHT-SURROUNDING CLUSTER CHANGES: '
      '$nonBrightChanges (expected 0)',
    );
    expect(nonBrightChanges, 0);
    _printL17CorridorDetails(analyses);
  });
}

List<TranslationBubbleCluster> _buildClusters(Map<String, dynamic> page) {
  final rawIndex = (page['rawIndex'] as num).toInt();
  final lines = (page['lines'] as List<dynamic>).cast<Map<String, dynamic>>();
  final regions = <TranslationRegion>[
    for (var i = 0; i < lines.length; i++)
      TranslationRegion(
        regionId: 'diag_${rawIndex}_$i',
        rawIndex: rawIndex,
        sourceLineIndices: [i],
        originalText: lines[i]['text'] as String,
        translatedText: lines[i]['text'] as String,
        bounds: OcrBounds.fromJson(
          (lines[i]['bounds'] as Map).cast<String, dynamic>(),
        ),
        quad: (lines[i]['quad'] as List<dynamic>)
            .map(
              (point) => (point as List<dynamic>)
                  .map((coordinate) => (coordinate as num).toDouble())
                  .toList(growable: false),
            )
            .toList(growable: false),
        status: 'translated',
        type: 'dialogue',
      ),
  ];
  return clusterTranslationRegionsForPage(
    regions,
    pageAspectRatio:
        (page['imageWidth'] as num).toDouble() /
        (page['imageHeight'] as num).toDouble(),
  );
}

_PageAnalysis _analyzePage({
  required int pageNumber,
  required PixelBuffer pixels,
  required List<TranslationBubbleCluster> clusters,
  required int width,
  required int height,
  required ExpandLimitConfig config,
}) {
  final bounds = clusters.map(_asRect).toList(growable: false);
  final results = <TranslationClusterExpandCandidates>[
    for (var i = 0; i < clusters.length; i++)
      computeExpandLimitCandidates(
        pixels: pixels,
        clusterBoundsNorm: bounds[i],
        otherOcrBoundsNorm: [
          for (var j = 0; j < bounds.length; j++)
            if (j != i) bounds[j],
        ],
        config: config,
      ),
  ];
  return _PageAnalysis(
    number: pageNumber,
    width: width,
    height: height,
    clusters: clusters,
    candidates: results,
  );
}

ui.Rect _asRect(TranslationBubbleCluster cluster) {
  final bounds = cluster.mergedBounds;
  return ui.Rect.fromLTRB(bounds.left, bounds.top, bounds.right, bounds.bottom);
}

void _printSummary(String title, List<_PageAnalysis> pages) {
  print('\n$title');
  print('page | clusters | expanded | reason counts | mean areaRatio');
  for (final page in pages) {
    final reasons = page.reasons.entries
        .map((entry) => '${entry.key.name}:${entry.value}')
        .join(', ');
    print(
      '${page.number} | ${page.clusters.length} | ${page.expanded} | '
      '$reasons | ${page.meanAreaRatio.toStringAsFixed(3)}',
    );
  }
}

void _printPrioritySamples(List<_PageAnalysis> pages) {
  final page1 = pages.firstWhere((page) => page.number == 1);
  final blackBubbleIndex = page1.clusters.indexWhere(
    (cluster) => cluster.mergedText.toLowerCase().contains('ugh'),
  );
  _printSample('page 1 black bubble', page1, blackBubbleIndex);

  final page4 = pages.firstWhere((page) => page.number == 4);
  final outfitIndex = page4.clusters.indexWhere((cluster) {
    final text = cluster.mergedText.toUpperCase();
    return text.contains('OUTFIT') || text.contains('OKAY?');
  });
  _printSample('page 4 outfit question', page4, outfitIndex);

  final page6 = pages.firstWhere((page) => page.number == 6);
  final greetings =
      <int>[
        for (var i = 0; i < page6.clusters.length; i++)
          if (page6.clusters[i].mergedText.toUpperCase().contains('HEL')) i,
      ]..sort((a, b) {
        final aBounds = page6.clusters[a].mergedBounds;
        final bBounds = page6.clusters[b].mergedBounds;
        return bBounds.left.compareTo(aBounds.left);
      });
  for (final index in greetings.take(2)) {
    final cluster = page6.clusters[index];
    final result = page6.results[index];
    final originalHeight =
        cluster.mergedBounds.bottom - cluster.mergedBounds.top;
    final limitHeight = result.limitRectNorm.height;
    print(
      'page 6 greeting x=${cluster.mergedBounds.left.toStringAsFixed(3)}: '
      'status=${result.status.name}, reason=${result.reason.name}, '
      'areaRatio=${result.areaRatio.toStringAsFixed(3)}, '
      'height=${(originalHeight * page6.height).toStringAsFixed(1)} -> '
      '${(limitHeight * page6.height).toStringAsFixed(1)} px '
      '(x${(limitHeight / originalHeight).toStringAsFixed(2)}), '
      'stops=${_stops(result)}',
    );
  }
}

void _printSample(String label, _PageAnalysis page, int index) {
  if (index < 0) {
    print('$label: no OCR cluster matched');
    return;
  }
  final cluster = page.clusters[index];
  final result = page.results[index];
  print(
    '$label "${cluster.mergedText}" at '
    '${cluster.mergedBounds.left.toStringAsFixed(3)},'
    '${cluster.mergedBounds.top.toStringAsFixed(3)}: '
    'status=${result.status.name}, reason=${result.reason.name}, '
    'areaRatio=${result.areaRatio.toStringAsFixed(3)}, '
    'stops=${_stops(result)}',
  );
}

void _printSymbolClusters(List<_PageAnalysis> pages) {
  print('Punctuation/symbol OCR clusters requiring visual review:');
  for (final page in pages) {
    for (var i = 0; i < page.clusters.length; i++) {
      final text = page.clusters[i].mergedText.trim();
      final symbolLike =
          text.contains('...') ||
          text.contains('…') ||
          text.contains('•') ||
          RegExp(r'^[^A-Za-z]+$').hasMatch(text);
      if (!symbolLike) continue;
      final result = page.results[i];
      print(
        'page ${page.number} "$text": ${result.status.name}/'
        '${result.reason.name}, stops=${_stops(result)}',
      );
    }
  }
}

String _stops(ExpandLimitResult result) => result.directionStops.entries
    .map((entry) => '${entry.key}:${entry.value.name}')
    .join(',');

String _candidateStops(ExpandLimitCandidateResult result) => result
    .directionStops
    .entries
    .map((entry) => '${entry.key}:${entry.value.name}')
    .join(',');

void _printPageSixTable(List<_PageAnalysis> pages) {
  final page = pages.firstWhere((value) => value.number == 6);
  print('\nPAGE 6 H/V CLUSTER MEASUREMENTS (source px)');
  print(
    'cluster | OCR w×h | candidate | seed w×h | final w×h | '
    'wRatio/hRatio | reason | stops | newAreaSafeFailed/retractions | '
    'background branch valid/sampled [8 probes]',
  );
  for (var i = 0; i < page.clusters.length; i++) {
    final cluster = page.clusters[i];
    final bounds = _asRect(cluster);
    final candidates = page.candidates[i];
    final label = _clusterLabel(cluster);
    final isPriority = const <String>{
      'l11',
      'l17',
      'l12+',
      'l33+',
      'l37+',
      'l43+',
    }.contains(label);
    final prefix = isPriority ? '*$label' : label;
    final originalWidth = bounds.width * page.width;
    final originalHeight = bounds.height * page.height;
    _printCandidateRow(
      prefix,
      'H',
      bounds,
      originalWidth,
      originalHeight,
      candidates.horizontal,
      page,
    );
    if (candidates.vertical.isEmpty) {
      print('$prefix | ${_size(originalWidth, originalHeight)} | V:auto=n/a');
      continue;
    }
    for (final candidate in candidates.vertical) {
      final ratioLabel = candidate.widthRatios
          .map((ratio) => ratio.toStringAsFixed(2))
          .join('+');
      _printCandidateRow(
        prefix,
        'V$ratioLabel${candidate.deduplicated ? '(dedup)' : ''}',
        candidate.seedRectNorm,
        originalWidth,
        originalHeight,
        candidate.result,
        page,
      );
    }
  }
}

int _printBrightSurroundingAb(List<_PageAB> analyses) {
  var nonBrightChanged = 0;
  print('\nALL-PAGE BRIGHT-SURROUNDING A/B (same decoded inputs)');
  for (final pageAb in analyses) {
    final baseline = pageAb.baseline;
    final experiment = pageAb.experiment;
    print('PAGE ${baseline.number}');
    for (var index = 0; index < baseline.clusters.length; index++) {
      final cluster = baseline.clusters[index];
      final baselineCandidates = baseline.candidates[index];
      final experimentCandidates = experiment.candidates[index];
      final baselineBackground =
          baselineCandidates.horizontal.backgroundDiagnostics;
      final isBrightSurrounding =
          baselineBackground?.failureStage ==
          ExpandLimitBackgroundFailureStage.brightSurrounding;
      var changed =
          _candidateSignature(baselineCandidates.horizontal) !=
          _candidateSignature(experimentCandidates.horizontal);
      for (
        var candidateIndex = 0;
        candidateIndex < baselineCandidates.vertical.length;
        candidateIndex++
      ) {
        changed =
            changed ||
            _candidateSignature(
                  baselineCandidates.vertical[candidateIndex].result,
                ) !=
                _candidateSignature(
                  experimentCandidates.vertical[candidateIndex].result,
                );
      }
      if (!isBrightSurrounding) {
        if (changed) nonBrightChanged++;
        continue;
      }
      final bounds = _asRect(cluster);
      final pixelBounds = _pixelRect(bounds, baseline.width, baseline.height);
      final fullWidthBackground =
          baselineCandidates.horizontal.backgroundDiagnostics;
      print(
        '  ${_clusterLabel(cluster)} text="${cluster.mergedText}" '
        'ocr=${_size(pixelBounds.width, pixelBounds.height)} '
        'bbox=${_rectEdges(pixelBounds)} '
        'V=${baselineCandidates.vertical.isEmpty ? 'none' : baselineCandidates.vertical.length} '
        'D1-background=${fullWidthBackground?.branch.name}/'
        '${fullWidthBackground?.failureStage.name} '
        '${fullWidthBackground?.valid ?? 'n/a'}/'
        '${fullWidthBackground?.sampled ?? 'n/a'} '
        '${fullWidthBackground == null ? 'probes=n/a' : _formatBackgroundProbes(fullWidthBackground)}',
      );
      _printAbCandidate(
        'H',
        baselineCandidates.horizontal,
        experimentCandidates.horizontal,
        bounds,
        bounds,
        baseline,
      );
      for (
        var candidateIndex = 0;
        candidateIndex < baselineCandidates.vertical.length;
        candidateIndex++
      ) {
        final before = baselineCandidates.vertical[candidateIndex];
        final after = experimentCandidates.vertical[candidateIndex];
        final ratio = before.widthRatios
            .map((value) => value.toStringAsFixed(2))
            .join('+');
        _printAbCandidate(
          'V$ratio${before.deduplicated ? '(dedup)' : ''}',
          before.result,
          after.result,
          before.seedRectNorm,
          bounds,
          baseline,
        );
      }
    }
  }
  return nonBrightChanged;
}

void _printAbCandidate(
  String label,
  ExpandLimitCandidateResult baselineResult,
  ExpandLimitCandidateResult experimentResult,
  ui.Rect seed,
  ui.Rect ocrBounds,
  _PageAnalysis page,
) {
  print(
    '    $label | D1 ${_candidateSummary(baselineResult, seed, ocrBounds, page)} '
    '| D1b ${_candidateSummary(experimentResult, seed, ocrBounds, page)}',
  );
}

String _candidateSummary(
  ExpandLimitCandidateResult result,
  ui.Rect seed,
  ui.Rect ocrBounds,
  _PageAnalysis page,
) {
  final seedPixels = _pixelRect(seed, page.width, page.height);
  final finalNorm = result.candidateRectNorm;
  final finalPixels = finalNorm == null
      ? null
      : _pixelRect(finalNorm, page.width, page.height);
  final ocrWidth = ocrBounds.width * page.width;
  final ocrHeight = ocrBounds.height * page.height;
  final wRatio = finalPixels == null ? null : finalPixels.width / ocrWidth;
  final hRatio = finalPixels == null ? null : finalPixels.height / ocrHeight;
  final corridor = result.verticalCorridorDiagnostics;
  return 'seed=${_size(seedPixels.width, seedPixels.height)}'
      '→final=${finalPixels == null ? 'null' : _size(finalPixels.width, finalPixels.height)}'
      ' ratio=${wRatio?.toStringAsFixed(3) ?? 'null'}/'
      '${hRatio?.toStringAsFixed(3) ?? 'null'}'
      ' reason=${result.reason.name}'
      ' stops=${_candidateStops(result)}'
      ' newAreaSafeFailed/retractions=${result.newAreaSafeFailed}/${result.newAreaSafetyRetractions}'
      ' corridor=${_corridorCounts(corridor)}';
}

String _corridorCounts(ExpandLimitVerticalCorridorDiagnostics? corridor) {
  if (corridor == null) return 'n/a';
  return 'upper=${corridor.upper.valid}/${corridor.upper.sampled}'
      '(ind=${corridor.upper.independentValid}/${corridor.upper.independentSampled}),'
      'lower=${corridor.lower.valid}/${corridor.lower.sampled}'
      '(ind=${corridor.lower.independentValid}/${corridor.lower.independentSampled}),'
      'combined=${corridor.combined.valid}/${corridor.combined.sampled}'
      '(ind=${corridor.combined.independentValid}/${corridor.combined.independentSampled}),'
      'unique=${corridor.uniqueProbeCount},sampled=${corridor.sampled},'
      'covered=${corridor.coveredGridCellCount},passed=${corridor.passed}';
}

void _printL17CorridorDetails(List<_PageAB> analyses) {
  final pageAb = analyses.firstWhere((item) => item.experiment.number == 6);
  final page = pageAb.experiment;
  final index = page.clusters.indexWhere(
    (cluster) => _clusterLabel(cluster) == 'l17',
  );
  print('\nPAGE 6 l17 THREE-SEED CORRIDOR DETAILS');
  if (index < 0) {
    print('l17 cluster missing');
    return;
  }
  final baselineCandidates = pageAb.baseline.candidates[index];
  final experimentCandidates = page.candidates[index];
  for (
    var candidateIndex = 0;
    candidateIndex < experimentCandidates.vertical.length;
    candidateIndex++
  ) {
    final candidate = experimentCandidates.vertical[candidateIndex];
    final before = baselineCandidates.vertical[candidateIndex];
    final ratio = candidate.widthRatios
        .map((value) => value.toStringAsFixed(2))
        .join('+');
    final result = candidate.result;
    final corridor = result.verticalCorridorDiagnostics;
    print('V$ratio');
    if (corridor == null) {
      print(
        '  corridor=n/a; result=${_candidateSummary(result, candidate.seedRectNorm, _asRect(page.clusters[index]), page)}',
      );
      continue;
    }
    print(
      '  seed px=${_rectEdges(corridor.seedPixelRect)} '
      'size=${_size(corridor.seedPixelRect.width, corridor.seedPixelRect.height)}',
    );
    print(
      '  H grid px=[${corridor.grid.leftPx},${corridor.grid.topPx},'
      '${corridor.grid.leftPx + corridor.grid.widthPx},'
      '${corridor.grid.topPx + corridor.grid.heightPx}] '
      '${corridor.grid.columns}x${corridor.grid.rows} '
      'cell=${corridor.grid.cellWidthPx.toStringAsFixed(3)}x'
      '${corridor.grid.cellHeightPx.toStringAsFixed(3)} px',
    );
    print(
      '  seed grid=[${corridor.seedGridLeft},${corridor.seedGridTop},'
      '${corridor.seedGridRight},${corridor.seedGridBottom}]',
    );
    for (final probe in corridor.probes) {
      final range =
          probe.gridRightExclusive <= probe.gridLeft ||
              probe.gridBottomExclusive <= probe.gridTop
          ? 'empty'
          : '[${probe.gridLeft}..${probe.gridRightExclusive - 1},'
                '${probe.gridTop}..${probe.gridBottomExclusive - 1}]';
      print(
        '  ${probe.side.name}#${probe.index} (${probe.gridX},${probe.gridY}) '
        'cells=$range centerMean=${probe.centerMean?.toStringAsFixed(2) ?? 'n/a'} '
        'median=${probe.medianGray?.toStringAsFixed(2) ?? 'n/a'} '
        'sampled=${probe.sampled} valid=${probe.valid} '
        'independent=${probe.independent}',
      );
    }
    final finalRect = result.candidateRectNorm == null
        ? null
        : _pixelRect(result.candidateRectNorm!, page.width, page.height);
    final seedRect = corridor.seedPixelRect;
    final ocrRect = _pixelRect(
      _asRect(page.clusters[index]),
      page.width,
      page.height,
    );
    final wRatio = finalRect == null ? null : finalRect.width / ocrRect.width;
    final hRatio = finalRect == null ? null : finalRect.height / ocrRect.height;
    print(
      '  counts ${_corridorCounts(corridor)}; '
      'seed→final=${_size(seedRect.width, seedRect.height)}→'
      '${finalRect == null ? 'null' : '${_rectEdges(finalRect)} ${_size(finalRect.width, finalRect.height)}'} '
      'ratio=${wRatio?.toStringAsFixed(3) ?? 'null'}/'
      '${hRatio?.toStringAsFixed(3) ?? 'null'}',
    );
    print(
      '  result reason=${result.reason.name} stops=${_candidateStops(result)} '
      'newAreaSafeFailed=${result.newAreaSafeFailed} '
      'retractions=${result.newAreaSafetyRetractions}; '
      'D1=${_candidateSummary(before.result, before.seedRectNorm, _asRect(page.clusters[index]), pageAb.baseline)}',
    );
  }
}

String _candidateSignature(ExpandLimitCandidateResult result) => jsonEncode({
  'seed': _rectValues(result.seedRectNorm),
  'candidate': result.candidateRectNorm == null
      ? null
      : _rectValues(result.candidateRectNorm!),
  'status': result.status.name,
  'reason': result.reason.name,
  'areaRatio': _finiteNumber(result.areaRatio),
  'stops': {
    for (final key in result.directionStops.keys.toList()..sort())
      key: result.directionStops[key]!.name,
  },
  'directions': {
    for (final key in result.directionDiagnostics.keys.toList()..sort())
      key: [
        result.directionDiagnostics[key]!.scannedCells,
        result.directionDiagnostics[key]!.nonBackgroundCells,
        result.directionDiagnostics[key]!.hardObstacleCells,
        result.directionDiagnostics[key]!.firstHardObstacle?.gridX,
        result.directionDiagnostics[key]!.firstHardObstacle?.gridY,
      ],
  },
  'background': _backgroundSignature(result.backgroundDiagnostics),
  'newAreaSafeFailed': result.newAreaSafeFailed,
  'retractions': result.newAreaSafetyRetractions,
  'safetyFailures': result.safetyFailures
      .map(
        (failure) => [
          failure.reason.name,
          _finiteNumber(failure.nonBackgroundAreaRatio),
          failure.hardObstacleCellCount,
          failure.hardObstacle?.gridX,
          failure.hardObstacle?.gridY,
        ],
      )
      .toList(),
});

Map<String, Object?>? _backgroundSignature(
  ExpandLimitBackgroundDiagnostics? diagnostics,
) {
  if (diagnostics == null) return null;
  ExpandLimitSurroundingSamples? probes =
      diagnostics.brightSurrounding ?? diagnostics.normalSurrounding;
  return {
    'branch': diagnostics.branch.name,
    'stage': diagnostics.failureStage.name,
    'pixelCount': diagnostics.pixelCount,
    'nearModeShare': _finiteNumber(diagnostics.nearModeShare),
    'brightPixelShare': _finiteNumber(diagnostics.brightPixelShare),
    'backgroundGray': _finiteNumber(diagnostics.backgroundGray),
    'brightBackgroundGray': _finiteNumber(diagnostics.brightBackgroundGray),
    'probes': probes?.probes
        .map(
          (probe) => [
            probe.gridX,
            probe.gridY,
            probe.sampled,
            probe.valid,
            probe.medianGray,
          ],
        )
        .toList(),
  };
}

List<double> _rectValues(ui.Rect rect) => [
  rect.left,
  rect.top,
  rect.right,
  rect.bottom,
];

Object? _finiteNumber(double? value) {
  if (value == null) return null;
  return value.isFinite ? value : value.toString();
}

ui.Rect _pixelRect(ui.Rect normalized, int width, int height) =>
    ui.Rect.fromLTRB(
      normalized.left * width,
      normalized.top * height,
      normalized.right * width,
      normalized.bottom * height,
    );

String _rectEdges(ui.Rect rect) =>
    '[${rect.left.toStringAsFixed(2)},${rect.top.toStringAsFixed(2)},'
    '${rect.right.toStringAsFixed(2)},${rect.bottom.toStringAsFixed(2)}]';

void _printCandidateRow(
  String label,
  String candidateName,
  ui.Rect seed,
  double originalWidth,
  double originalHeight,
  ExpandLimitCandidateResult result,
  _PageAnalysis page,
) {
  final seedWidth = seed.width * page.width;
  final seedHeight = seed.height * page.height;
  final finalRect = result.candidateRectNorm;
  final finalWidth = finalRect == null ? null : finalRect.width * page.width;
  final finalHeight = finalRect == null ? null : finalRect.height * page.height;
  final widthRatio = finalWidth == null ? null : finalWidth / originalWidth;
  final heightRatio = finalHeight == null ? null : finalHeight / originalHeight;
  final background = result.backgroundDiagnostics;
  final probes = background == null
      ? 'n/a'
      : _formatBackgroundProbes(background);
  print(
    '$label | ${_size(originalWidth, originalHeight)} | $candidateName | '
    '${_size(seedWidth, seedHeight)} | '
    '${finalWidth == null ? 'null' : _size(finalWidth, finalHeight!)} | '
    '${widthRatio?.toStringAsFixed(3) ?? 'null'}/'
    '${heightRatio?.toStringAsFixed(3) ?? 'null'} | '
    '${result.reason.name} | ${_candidateStops(result)} | '
    '${result.newAreaSafeFailed}/${result.newAreaSafetyRetractions} | '
    '${background?.branch.name ?? 'n/a'}'
    '${background == null ? '' : '/${background.failureStage.name}'} '
    '${background?.valid ?? 'n/a'}/${background?.sampled ?? 'n/a'} '
    '$probes',
  );
}

String _formatBackgroundProbes(ExpandLimitBackgroundDiagnostics diagnostics) {
  final samples =
      diagnostics.brightSurrounding ?? diagnostics.normalSurrounding;
  if (samples == null) return 'probes=n/a';
  return 'probes=${samples.probes.map((probe) {
    final status = !probe.sampled
        ? 'out'
        : probe.valid
        ? 'ok'
        : 'bad';
    final gray = probe.medianGray?.toStringAsFixed(0) ?? '-';
    return '${probe.index}:$status@$gray';
  }).join(',')}';
}

String _clusterLabel(TranslationBubbleCluster cluster) {
  final indices =
      cluster.regions
          .expand((region) => region.sourceLineIndices)
          .toSet()
          .toList()
        ..sort();
  if (indices.isEmpty) return cluster.clusterId;
  final first = indices.first + 1;
  return indices.length > 1 ? 'l$first+' : 'l$first';
}

String _size(double width, double height) =>
    '${width.toStringAsFixed(1)}×${height.toStringAsFixed(1)}';

Future<void> _writeOverlay({
  required ImageRgbaData rgba,
  required List<TranslationBubbleCluster> clusters,
  required List<TranslationClusterExpandCandidates> candidates,
  required File file,
  required FlutterImageCodecAdapter codecAdapter,
}) async {
  final source = await _decodeUiImage(rgba);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawImage(source, ui.Offset.zero, ui.Paint());
  for (var i = 0; i < clusters.length; i++) {
    final original = _asRect(clusters[i]);
    final candidate = candidates[i];
    final result = candidate.horizontal.toLegacyResult();
    final expanded = result.status == ExpandLimitStatus.expanded;
    final originalPaint = ui.Paint()
      ..color = const ui.Color(0xff2979ff)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 3;
    final limitPaint = ui.Paint()
      ..color = expanded
          ? const ui.Color(0xff00c853)
          : const ui.Color(0xffff9100)
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(
      _toPixels(original, rgba.width, rgba.height),
      originalPaint,
    );
    canvas.drawRect(
      _toPixels(result.limitRectNorm, rgba.width, rgba.height),
      limitPaint,
    );
    for (
      var candidateIndex = 0;
      candidateIndex < candidate.vertical.length;
      candidateIndex++
    ) {
      final vertical = candidate.vertical[candidateIndex].result;
      final rect = vertical.candidateRectNorm;
      if (rect == null) continue;
      final colors = <ui.Color>[
        const ui.Color(0xff00bcd4),
        const ui.Color(0xff7c4dff),
        const ui.Color(0xffff4081),
      ];
      canvas.drawRect(
        _toPixels(rect, rgba.width, rgba.height),
        ui.Paint()
          ..color = colors[candidateIndex % colors.length]
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    if (!expanded) {
      _drawLabel(
        canvas,
        _shortReason(result.reason),
        original.left * rgba.width,
        original.top * rgba.height,
      );
    }
  }
  final picture = recorder.endRecording();
  final overlay = await picture.toImage(rgba.width, rgba.height);
  try {
    final raw = await overlay.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (raw == null) throw StateError('Could not read diagnostic RGBA image.');
    await file.writeAsBytes(
      await codecAdapter.encodeRgbaToPng(
        ImageRgbaData(
          rgba: Uint8List.fromList(
            raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
          ),
          width: rgba.width,
          height: rgba.height,
        ),
      ),
    );
  } finally {
    overlay.dispose();
    source.dispose();
    picture.dispose();
  }
}

Future<ui.Image> _decodeUiImage(ImageRgbaData data) async {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    data.rgba,
    data.width,
    data.height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

ui.Rect _toPixels(ui.Rect rect, int width, int height) => ui.Rect.fromLTRB(
  rect.left * width,
  rect.top * height,
  rect.right * width,
  rect.bottom * height,
);

String _shortReason(ExpandLimitReason reason) => switch (reason) {
  ExpandLimitReason.backgroundUnstable => 'bgUnstable',
  ExpandLimitReason.insufficientBoundaryEvidence => 'noBoundary',
  ExpandLimitReason.blockedByOtherOcr => 'otherOCR',
  ExpandLimitReason.hitMaxRatio => 'maxLimit',
  ExpandLimitReason.coordMappingFailed => 'coordFailed',
  ExpandLimitReason.pixelsUnavailable => 'noPixels',
  ExpandLimitReason.invalidConfiguration => 'badConfig',
  ExpandLimitReason.noRoom => 'noRoom',
  ExpandLimitReason.ok => 'ok',
};

void _drawLabel(ui.Canvas canvas, String text, double x, double y) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: const TextStyle(
        color: ui.Color(0xffffa000),
        backgroundColor: ui.Color(0xff202020),
        fontSize: 11,
        fontWeight: FontWeight.bold,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: 96);
  final labelY = y >= 16 ? y - 15 : y + 3;
  painter.paint(
    canvas,
    ui.Offset(
      x.clamp(0, 100000).toDouble(),
      labelY.clamp(0, 100000).toDouble(),
    ),
  );
}
