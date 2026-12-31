import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/reader/spread_split_analyzer.dart';

void main() {
  final sampleDirPath = Platform.environment['VENERA_SPREAD_SAMPLE_DIR'];
  final dir = sampleDirPath != null && sampleDirPath.isNotEmpty
      ? Directory(sampleDirPath)
      : null;
  final skipReason = (dir == null || !dir.existsSync())
      ? 'VENERA_SPREAD_SAMPLE_DIR not set or directory does not exist; skipping local sample diagnostics.'
      : null;

  test('Local real sample spread analysis diagnostics', () async {
    final files = dir!.listSync(recursive: true).whereType<File>().where((f) {
      final lower = f.path.toLowerCase();
      return lower.endsWith('.jpg') ||
          lower.endsWith('.jpeg') ||
          lower.endsWith('.png') ||
          lower.endsWith('.webp');
    }).toList()..sort((a, b) => a.path.compareTo(b.path));

    // ignore: avoid_print
    print('SampleDir: ${dir.path}, files: ${files.length}');
    // ignore: avoid_print
    print(
      'file | origSize | strategy | tol | class | cand(L,R) | final(L,R) | fallback | '
      'signal | conf | risk | reason | leftInner(status,reason,x,bands,offs) | '
      'rightInner(status,reason,cand,pre,exp,cols,dir,start,end,mergedB,bands,line,segments,finalOverlap,overlapBands,conflictL,conflictR,delta,preOverlap,bands,offs) | ms',
    );

    String fmtInner(InnerBlackLineSideDiagnostics s) {
      final xStr = s.candidateX != null
          ? s.candidateX!.toStringAsFixed(3)
          : '-';
      final offs = s.bandOffsets.isEmpty
          ? '-'
          : s.bandOffsets.map((o) => o?.toString() ?? 'x').join(',');
      final preX = s.preExpansionX?.toStringAsFixed(3) ?? '-';
      final expX = s.expandedX?.toStringAsFixed(3) ?? '-';
      final extCols = s.expansionCols?.toString() ?? '-';
      final direction = s.expansionDirection?.toString() ?? '-';
      final startCol = s.expansionStartCol?.toString() ?? '-';
      final endCol = s.expansionEndCol?.toString() ?? '-';
      final bands = s.bandAnnotationExtents.isEmpty
          ? '-'
          : s.bandAnnotationExtents.join(';');
      final mergedBand = s.mergedFromBandIndex?.toString() ?? '-';
      final conflictL = s.conflictLEnd?.toStringAsFixed(3) ?? '-';
      final conflictR = s.conflictRStart?.toStringAsFixed(3) ?? '-';
      final conflictDelta = s.conflictDifference?.toStringAsFixed(3) ?? '-';
      final preOverlap = s.conflictPreexistingOverlap?.toString() ?? '-';
      final lineStart = s.lineStart?.toString() ?? '-';
      final lineEnd = s.lineEnd?.toString() ?? '-';
      final segmentDetails = s.bandSegmentDetails.isEmpty
          ? '-'
          : s.bandSegmentDetails.join(';');
      final finalOverlap = s.finalIntervalOverlap?.toString() ?? '-';
      final overlapBands = s.overlappingBandCount?.toString() ?? '-';
      return '${s.status.name}/${s.rejectionReason.name}/cand=$xStr/pre=$preX/exp=$expX/cols=$extCols/dir=$direction/start=$startCol/end=$endCol/mergedB=$mergedBand/bands=[$bands]/line=[$lineStart,$lineEnd]/segments=[$segmentDetails]/finalOverlap=$finalOverlap/overlapBands=$overlapBands/conflictL=$conflictL/conflictR=$conflictR/delta=$conflictDelta/preOverlap=$preOverlap/matched=${s.matchedBands}/${s.totalBands}/offs=[$offs]';
    }

    for (final file in files) {
      final bytes = await file.readAsBytes();
      final probeCodec = await ui.instantiateImageCodec(bytes);
      final probeFrame = await probeCodec.getNextFrame();
      final origW = probeFrame.image.width;
      final origH = probeFrame.image.height;
      probeFrame.image.dispose();
      probeCodec.dispose();

      final targetW = origW > 320 ? 320 : origW;
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: targetW);
      final frame = await codec.getNextFrame();
      final smallImg = frame.image;
      final w = smallImg.width;
      final h = smallImg.height;
      final byteData = await smallImg.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      smallImg.dispose();
      codec.dispose();

      final rgba = byteData!.buffer.asUint8List();
      final name = file.uri.pathSegments.last;

      for (final strategy in [
        SpreadPixelStrategy.verticalAnchor,
        SpreadPixelStrategy.smart,
      ]) {
        for (final tol in SpreadAnchorTolerance.values) {
          final sw = Stopwatch()..start();
          final res = analyzeSpreadRgba(
            rgba: rgba,
            width: w,
            height: h,
            strategy: strategy,
            config: SpreadAnalyzeConfig(anchorTolerance: tol),
          );
          sw.stop();
          final d = res.diagnostics;
          final candStr = d.candidateLeftEndX != null
              ? '(${d.candidateLeftEndX!.toStringAsFixed(3)},${d.candidateRightStartX!.toStringAsFixed(3)})'
              : '-';
          final finalStr = res.shouldSplit
              ? '(${res.leftEndX!.toStringAsFixed(3)},${res.rightStartX!.toStringAsFixed(3)})'
              : '-';
          final fallbackType = !res.shouldSplit
              ? 'keepOriginal'
              : (d.leftInnerLineDiagnostics.status ==
                        InnerBlackLineCandidateStatus.selected ||
                    d.rightInnerLineDiagnostics.status ==
                        InnerBlackLineCandidateStatus.selected)
              ? 'innerLine'
              : 'fallbackAnchor(${d.primarySignal.wireName})';
          // ignore: avoid_print
          print(
            '$name | ${origW}x$origH | ${strategy.name} | ${tol.name} | '
            '${d.structureClass.name} | $candStr | $finalStr | $fallbackType | '
            '${d.primarySignal.wireName} | ${d.confidence.toStringAsFixed(2)} | '
            '${d.spreadContinuityRisk.toStringAsFixed(2)} | ${d.rejectionReason.name} | '
            '${fmtInner(d.leftInnerLineDiagnostics)} | ${fmtInner(d.rightInnerLineDiagnostics)} | '
            '${(sw.elapsedMicroseconds / 1000.0).toStringAsFixed(2)}',
          );
        }
      }
    }
  }, skip: skipReason);
}
