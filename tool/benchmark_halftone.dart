import 'dart:io';
import 'dart:typed_data';

import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';

ImageRgbaData _buildSyntheticMangaPage({
  int width = 1200,
  int height = 1700,
}) {
  final rgba = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    final rowBase = y * width;
    for (var x = 0; x < width; x++) {
      final p = (rowBase + x) * 4;
      final grad = ((x * 255) ~/ (width - 1) + (y * 255) ~/ (height - 1)) >> 1;
      final screentone = ((x % 12 < 6) ^ (y % 12 < 6)) ? 14 : -14;
      final inkLine = (x % 97 == 0 || y % 131 == 0) ? -90 : 0;
      final v = (grad + screentone + inkLine).clamp(0, 255);
      rgba[p] = v;
      rgba[p + 1] = v;
      rgba[p + 2] = v;
      rgba[p + 3] = 255;
    }
  }
  return ImageRgbaData(rgba: rgba, width: width, height: height);
}

int _medianUs(List<int> samplesUs) {
  final sorted = List<int>.from(samplesUs)..sort();
  final mid = sorted.length ~/ 2;
  if (sorted.length.isOdd) {
    return sorted[mid];
  }
  return (sorted[mid - 1] + sorted[mid]) ~/ 2;
}

void main(List<String> args) {
  const width = 1200;
  const height = 1700;
  const warmupRuns = 2;
  const timedRuns = 10;

  final modeLabel = args.contains('--aot') ? 'AOT' : 'JIT';
  final sample = _buildSyntheticMangaPage(width: width, height: height);

  stdout.writeln(
    'Halftone Benchmark ($modeLabel) | ${width}x$height grayscale | '
    'warmup=$warmupRuns, runs=$timedRuns (median)',
  );
  stdout.writeln(
    'Env: os=${Platform.operatingSystem} (${Platform.operatingSystemVersion}), '
    'cpus=${Platform.numberOfProcessors}, dart=${Platform.version}',
  );

  final resultsUs = <DitherAlgorithm, int>{};
  for (final algo in DitherAlgorithm.values) {
    final recipe = ImageProcessingRecipe(
      enabled: true,
      grayscale: true,
      ditherAlgorithm: algo,
      ditherLevels: 2,
      amPeriod: 8,
      amAngle: AmScreenAngle.deg45,
    );
    final req = PixelKernelRequest(
      rgba: sample.rgba,
      width: sample.width,
      height: sample.height,
      recipe: recipe,
    );

    for (var i = 0; i < warmupRuns; i++) {
      processRgbaSync(req);
    }

    final samplesUs = <int>[];
    for (var i = 0; i < timedRuns; i++) {
      final sw = Stopwatch()..start();
      processRgbaSync(req);
      sw.stop();
      samplesUs.add(sw.elapsedMicroseconds);
    }
    resultsUs[algo] = _medianUs(samplesUs);
  }

  final baselineUs = resultsUs[DitherAlgorithm.none] ?? 0;
  stdout.writeln(
    'algorithm                | tier     | median_ms | net_vs_none_ms',
  );
  stdout.writeln(
    '-------------------------|----------|-----------|---------------',
  );
  for (final algo in DitherAlgorithm.values) {
    final us = resultsUs[algo]!;
    final netUs = us - baselineUs;
    final nameCol = algo.wireName.padRight(24);
    final tierCol = algo.costTier.wireName.padRight(8);
    final medCol = (us / 1000.0).toStringAsFixed(2).padLeft(9);
    final netCol = (netUs / 1000.0).toStringAsFixed(2).padLeft(14);
    stdout.writeln('$nameCol | $tierCol | $medCol | $netCol');
  }
}
