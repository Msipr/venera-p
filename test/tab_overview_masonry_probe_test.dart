import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_test/flutter_test.dart';

enum _Strategy { maxExtentWithRecover, viewportStep, firstCardEstimateControl }

enum _Phase { jumpMax, sweepBack, stepFwd, estJump, estSweepFwd, estSweepBack }

class _MountStats {
  final Set<int> liveIndices = <int>{};
  int mountEvents = 0;
  int disposeEvents = 0;

  String describe() {
    if (liveIndices.isEmpty) {
      return 'live=[] n=0 contig=true mounts=$mountEvents disposes=$disposeEvents';
    }
    final minM = liveIndices.reduce(math.min);
    final maxM = liveIndices.reduce(math.max);
    final contig = (maxM - minM + 1) == liveIndices.length;
    return 'live=[$minM..$maxM] n=${liveIndices.length} contig=$contig '
        'mounts=$mountEvents disposes=$disposeEvents';
  }
}

class _MountedTracker extends StatefulWidget {
  const _MountedTracker({
    super.key,
    required this.index,
    required this.stats,
    required this.child,
  });

  final int index;
  final _MountStats stats;
  final Widget child;

  @override
  State<_MountedTracker> createState() => _MountedTrackerState();
}

class _MountedTrackerState extends State<_MountedTracker> {
  @override
  void initState() {
    super.initState();
    widget.stats.liveIndices.add(widget.index);
    widget.stats.mountEvents++;
  }

  @override
  void didUpdateWidget(covariant _MountedTracker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index || oldWidget.stats != widget.stats) {
      oldWidget.stats.liveIndices.remove(oldWidget.index);
      widget.stats.liveIndices.add(widget.index);
    }
  }

  @override
  void dispose() {
    widget.stats.liveIndices.remove(widget.index);
    widget.stats.disposeEvents++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

RenderBox? _attachedBoxOf(GlobalKey key) {
  final ctx = key.currentContext;
  if (ctx == null || !ctx.mounted) return null;
  final ro = ctx.findRenderObject();
  if (ro is RenderBox && ro.hasSize && ro.attached) return ro;
  return null;
}

Future<void> _runProbe(
  WidgetTester tester, {
  required String name,
  required _Strategy strategy,
  required Size viewportSize,
  required int crossAxisCount,
  required int itemCount,
  required int targetIndex,
  required double Function(int index) heightOf,
  double spacing = 8.0,
  double padding = 12.0,
}) async {
  tester.view.physicalSize = viewportSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final controller = ScrollController();
  addTearDown(controller.dispose);

  final int lastIndex = itemCount - 1;
  final targetKey = GlobalKey();
  final firstKey = targetIndex == 0 ? targetKey : GlobalKey();
  final lastKey = targetIndex == lastIndex
      ? targetKey
      : (lastIndex == 0 ? firstKey : GlobalKey());
  final stats = _MountStats();

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: viewportSize.width,
          height: viewportSize.height,
          child: MasonryGridView.count(
            controller: controller,
            padding: EdgeInsets.all(padding),
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
            itemCount: itemCount,
            itemBuilder: (context, index) {
              final Key itemKey;
              if (index == targetIndex) {
                itemKey = targetKey;
              } else if (index == 0) {
                itemKey = firstKey;
              } else if (index == lastIndex) {
                itemKey = lastKey;
              } else {
                itemKey = ValueKey('probe_$index');
              }
              return _MountedTracker(
                key: itemKey,
                index: index,
                stats: stats,
                child: SizedBox(
                  height: heightOf(index),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: index == targetIndex
                          ? Colors.orange
                          : Colors.blueGrey,
                    ),
                    child: Center(child: Text('$index')),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pump();

  final pos = controller.position;
  bool found = _attachedBoxOf(targetKey) != null;
  bool lastItemEverHasBox = _attachedBoxOf(lastKey) != null;
  _Phase phase = switch (strategy) {
    _Strategy.maxExtentWithRecover => _Phase.jumpMax,
    _Strategy.viewportStep => _Phase.stepFwd,
    _Strategy.firstCardEstimateControl => _Phase.estJump,
  };
  String phaseAtFound = found ? 'init' : 'none';

  debugPrint(
    '[PROBE][$name] init strategy=${strategy.name} '
    'pixels=${pos.pixels.toStringAsFixed(1)} '
    'max=${pos.maxScrollExtent.toStringAsFixed(1)} '
    'vp=${pos.viewportDimension.toStringAsFixed(1)} '
    '${stats.describe()} targetMounted=${targetKey.currentContext?.mounted == true} '
    'targetHasBox=$found lastItemHasBox=$lastItemEverHasBox',
  );

  // Diagnostic telemetry only; minM/maxM never drive scroll direction.
  bool overshot = false;
  bool recoveredAfterOvershoot = false;
  int? firstOvershootHop;
  bool? estHitOnFirstJump;
  int? extentPlateauHop;
  double? extentAtPlateau;
  bool? lastItemHasBoxAtPlateau;

  int hops = 0;
  int stallCount = 0;
  double lastMax = pos.maxScrollExtent;
  const int maxHops = 120;

  while (!found && hops < maxHops) {
    hops++;
    final double cur = pos.pixels;
    final double minE = pos.minScrollExtent;
    final double maxE = pos.maxScrollExtent;
    final double vp = pos.viewportDimension;
    final _Phase currentPhase = phase;

    double nextOffset;
    if (currentPhase == _Phase.jumpMax) {
      nextOffset = maxE;
    } else if (currentPhase == _Phase.sweepBack ||
        currentPhase == _Phase.estSweepBack) {
      nextOffset = math.max(minE, cur - vp * 0.85);
    } else if (currentPhase == _Phase.stepFwd ||
        currentPhase == _Phase.estSweepFwd) {
      nextOffset = math.min(maxE, cur + vp * 0.85);
    } else {
      // _Phase.estJump (single uniform-height estimate control jump)
      final firstRo = _attachedBoxOf(firstKey);
      if (firstRo != null) {
        final double cardH = firstRo.size.height;
        final int targetRow = targetIndex ~/ crossAxisCount;
        final double estTop = padding + targetRow * (cardH + spacing);
        nextOffset = math.max(minE, math.min(maxE, estTop - vp * 0.25));
      } else {
        estHitOnFirstJump = false;
        phase = _Phase.estSweepFwd;
        nextOffset = math.min(maxE, cur + vp * 0.85);
      }
    }

    controller.jumpTo(nextOffset);
    await tester.pump();

    found = _attachedBoxOf(targetKey) != null;
    final bool lastHasBox = _attachedBoxOf(lastKey) != null;
    if (lastHasBox) {
      lastItemEverHasBox = true;
    }

    final double actual = pos.pixels;
    final double newMax = pos.maxScrollExtent;
    final int afterMin = stats.liveIndices.isEmpty
        ? -1
        : stats.liveIndices.reduce(math.min);
    final bool observedMinGtTarget = !found && afterMin > targetIndex;

    if (observedMinGtTarget && !overshot) {
      overshot = true;
      firstOvershootHop = hops;
    }

    if (currentPhase == _Phase.estJump && estHitOnFirstJump == null) {
      estHitOnFirstJump = found;
    }

    debugPrint(
      '[PROBE][$name] hop=$hops(${currentPhase.name}) '
      'req=${nextOffset.toStringAsFixed(1)} '
      'actual=${actual.toStringAsFixed(1)} max=${newMax.toStringAsFixed(1)} '
      '${stats.describe()} obsMinGtTarget=$observedMinGtTarget '
      'targetMounted=${targetKey.currentContext?.mounted == true} '
      'targetHasBox=$found lastItemHasBox=$lastHasBox',
    );

    if (found) {
      phaseAtFound = currentPhase.name;
      final bool isBackSweep = currentPhase == _Phase.sweepBack ||
          currentPhase == _Phase.estSweepBack;
      recoveredAfterOvershoot = overshot && isBackSweep;
      break;
    }

    if (currentPhase == _Phase.estJump) {
      // Estimate missed; switch to position-only forward sweep then backward sweep.
      phase = _Phase.estSweepFwd;
      stallCount = 0;
      lastMax = newMax;
      continue;
    }

    if ((newMax - lastMax).abs() < 0.5 && (actual - cur).abs() < 0.5) {
      stallCount++;
    } else {
      stallCount = 0;
    }
    lastMax = newMax;

    if (stallCount >= 2) {
      if (currentPhase == _Phase.jumpMax) {
        extentPlateauHop = hops;
        extentAtPlateau = newMax;
        lastItemHasBoxAtPlateau = lastHasBox;
        debugPrint(
          '[PROBE][$name] estimated maxScrollExtent temporarily converged at hop=$hops '
          '(max=${newMax.toStringAsFixed(1)}, lastItemHasBox=$lastHasBox); '
          'this does NOT prove true list end; switching to sweepBack',
        );
        phase = _Phase.sweepBack;
        stallCount = 0;
      } else if (currentPhase == _Phase.estSweepFwd) {
        extentPlateauHop = hops;
        extentAtPlateau = newMax;
        lastItemHasBoxAtPlateau = lastHasBox;
        debugPrint(
          '[PROBE][$name] estimated maxScrollExtent temporarily converged in estSweepFwd at hop=$hops '
          '(max=${newMax.toStringAsFixed(1)}, lastItemHasBox=$lastHasBox); '
          'switching to estSweepBack',
        );
        phase = _Phase.estSweepBack;
        stallCount = 0;
      } else {
        debugPrint(
          '[PROBE][$name] STOPPED (estimated extent/offset temporarily converged in ${currentPhase.name}) at hop=$hops',
        );
        break;
      }
    }
  }

  double? relTopVp;
  double? relBottomVp;
  double? vpRatio;
  double? topRatioErr;
  double? gridVsVpDelta;
  bool inViewport = false;
  bool inPaddedContentBand = false;
  bool nearTarget25 = false;
  bool clampedByMin = false;
  bool clampedByMax = false;
  int calibSteps = 0;

  final bool foundBeforeCalibration = found;
  double? preCalibrationTop;
  double? preCalibrationRatio;
  double? preCalibrationError;
  bool preCalibrationInViewport = false;

  if (foundBeforeCalibration) {
    final preRo = _attachedBoxOf(targetKey);
    if (preRo != null) {
      final preVp = RenderAbstractViewport.maybeOf(preRo);
      if (preVp != null) {
        final double vp = pos.viewportDimension;
        preCalibrationTop =
            preRo.localToGlobal(Offset.zero, ancestor: preVp).dy;
        preCalibrationRatio = preCalibrationTop / vp;
        preCalibrationError = (preCalibrationRatio - 0.25).abs();
        preCalibrationInViewport = preCalibrationTop >= -0.5 &&
            (preCalibrationTop + preRo.size.height) <= vp + 0.5;
      }
    }
  }

  // Option A calibration: align target top to 25% of viewport height.
  if (found) {
    final gridBox = tester.renderObject<RenderBox>(find.byType(MasonryGridView));
    for (int i = 0; i < 5; i++) {
      final targetRo = _attachedBoxOf(targetKey);
      if (targetRo == null) break;
      final abstractVp = RenderAbstractViewport.maybeOf(targetRo);
      if (abstractVp == null) break;

      final double vp = pos.viewportDimension;
      final double revealedTop =
          abstractVp.getOffsetToReveal(targetRo, 0.0).offset;
      final double desired = math.max(
        pos.minScrollExtent,
        math.min(pos.maxScrollExtent, revealedTop - vp * 0.25),
      );
      if ((desired - pos.pixels).abs() <= 0.5) {
        break;
      }
      calibSteps++;
      controller.jumpTo(desired);
      await tester.pump();
    }

    final refreshedRo = _attachedBoxOf(targetKey);
    if (refreshedRo != null) {
      final abstractVp = RenderAbstractViewport.maybeOf(refreshedRo);
      if (abstractVp != null) {
        final double vp = pos.viewportDimension;
        final double finalRevealedTop =
            abstractVp.getOffsetToReveal(refreshedRo, 0.0).offset;
        final double desiredRaw = finalRevealedTop - vp * 0.25;
        clampedByMin = desiredRaw < pos.minScrollExtent - 0.5;
        clampedByMax = desiredRaw > pos.maxScrollExtent + 0.5;

        relTopVp =
            refreshedRo.localToGlobal(Offset.zero, ancestor: abstractVp).dy;
        relBottomVp = relTopVp + refreshedRo.size.height;
        vpRatio = relTopVp / vp;
        topRatioErr = (vpRatio - 0.25).abs();
        nearTarget25 = topRatioErr <= 0.01;
        gridVsVpDelta =
            gridBox.localToGlobal(Offset.zero, ancestor: abstractVp).dy;
        inViewport = relTopVp >= -0.5 && relBottomVp <= vp + 0.5;
        inPaddedContentBand =
            relTopVp >= padding - 0.5 && relBottomVp <= vp - padding + 0.5;
      }
    }
  }

  debugPrint(
    '[PROBE][$name] RESULT strategy=${strategy.name} found=$found '
    'phaseAtFound=$phaseAtFound hops=$hops overshot=$overshot '
    'firstOvershootHop=$firstOvershootHop '
    'recoveredAfterOvershoot=$recoveredAfterOvershoot '
    'estHitOnFirstJump=$estHitOnFirstJump '
    'extentPlateauHop=$extentPlateauHop '
    'extentAtPlateau=${extentAtPlateau?.toStringAsFixed(1)} '
    'lastItemHasBoxAtPlateau=$lastItemHasBoxAtPlateau '
    'lastItemEverHasBox=$lastItemEverHasBox '
    'calibSteps=$calibSteps finalPixels=${pos.pixels.toStringAsFixed(1)} '
    'finalMax=${pos.maxScrollExtent.toStringAsFixed(1)} '
    'relTopVp=${relTopVp?.toStringAsFixed(1)} '
    'relBottomVp=${relBottomVp?.toStringAsFixed(1)} '
    'inViewport=$inViewport inPaddedContentBand=$inPaddedContentBand '
    'vpRatio=${vpRatio?.toStringAsFixed(3)} '
    'topRatioErr=${topRatioErr?.toStringAsFixed(3)} '
    'foundBeforeCalibration=$foundBeforeCalibration '
    'preCalTop=${preCalibrationTop?.toStringAsFixed(1)} '
    'preCalRatio=${preCalibrationRatio?.toStringAsFixed(3)} '
    'preCalErr=${preCalibrationError?.toStringAsFixed(3)} '
    'preCalInVp=$preCalibrationInViewport '
    'nearTarget25AfterCalibration=$nearTarget25 '
    'clampedByMin=$clampedByMin clampedByMax=$clampedByMax '
    'gridVsVpDelta=${gridVsVpDelta?.toStringAsFixed(1)} '
    '${stats.describe()}',
  );
}

void main() {
  testWidgets('1. maxExtent+recover uniform 200 items 2 cols target=96', (tester) async {
    await _runProbe(
      tester,
      name: 'maxExtent_recover_uniform_2c_t96',
      strategy: _Strategy.maxExtentWithRecover,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 96,
      heightOf: (_) => 265.0,
    );
  });

  testWidgets('2. maxExtent+recover uniform 200 items 2 cols target=195', (tester) async {
    await _runProbe(
      tester,
      name: 'maxExtent_recover_uniform_2c_t195',
      strategy: _Strategy.maxExtentWithRecover,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 195,
      heightOf: (_) => 265.0,
    );
  });

  testWidgets('3. maxExtent+recover mixed 200 items 2 cols target=96', (tester) async {
    await _runProbe(
      tester,
      name: 'maxExtent_recover_mixed_2c_t96',
      strategy: _Strategy.maxExtentWithRecover,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 96,
      heightOf: (i) => 120.0 + (i % 5) * 70.0,
    );
  });

  testWidgets('4. maxExtent+recover mixed 200 items 2 cols target=180', (tester) async {
    await _runProbe(
      tester,
      name: 'maxExtent_recover_mixed_2c_t180',
      strategy: _Strategy.maxExtentWithRecover,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 180,
      heightOf: (i) => 120.0 + (i % 5) * 70.0,
    );
  });

  testWidgets('5. maxExtent+recover uniform 200 items 5 cols (800x600) target=180', (tester) async {
    await _runProbe(
      tester,
      name: 'maxExtent_recover_uniform_5c_t180',
      strategy: _Strategy.maxExtentWithRecover,
      viewportSize: const Size(800, 600),
      crossAxisCount: 5,
      itemCount: 200,
      targetIndex: 180,
      heightOf: (_) => 227.0,
      spacing: 12.0,
      padding: 14.0,
    );
  });

  testWidgets('6. maxExtent+recover uniform 200 items 8 cols (1440x900) target=180', (tester) async {
    await _runProbe(
      tester,
      name: 'maxExtent_recover_uniform_8c_t180',
      strategy: _Strategy.maxExtentWithRecover,
      viewportSize: const Size(1440, 900),
      crossAxisCount: 8,
      itemCount: 200,
      targetIndex: 180,
      heightOf: (_) => 260.0,
      spacing: 12.0,
      padding: 14.0,
    );
  });

  testWidgets('7. viewportStep mixed 200 items 2 cols target=96', (tester) async {
    await _runProbe(
      tester,
      name: 'viewportStep_mixed_2c_t96',
      strategy: _Strategy.viewportStep,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 96,
      heightOf: (i) => 120.0 + (i % 5) * 70.0,
    );
  });

  // Control group only: tests uniform-height estimate; allowed to miss without blaming Masonry.
  testWidgets('8. [control] firstCardEstimate uniform 200 items 2 cols target=96', (tester) async {
    await _runProbe(
      tester,
      name: 'firstCardEstimate_control_uniform_2c_t96',
      strategy: _Strategy.firstCardEstimateControl,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 96,
      heightOf: (_) => 265.0,
    );
  });

  // Control group only: uniform-height comparison.
  testWidgets('9. [control] firstCardEstimate uniform 200 items 2 cols target=195', (tester) async {
    await _runProbe(
      tester,
      name: 'firstCardEstimate_control_uniform_2c_t195',
      strategy: _Strategy.firstCardEstimateControl,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 195,
      heightOf: (_) => 265.0,
    );
  });

  testWidgets('13. [tail] viewportStep mixed 200 items 2 cols target=180', (tester) async {
    await _runProbe(
      tester,
      name: 'viewportStep_mixed_2c_t180',
      strategy: _Strategy.viewportStep,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 180,
      heightOf: (i) => 120.0 + (i % 5) * 70.0,
    );
  });

  testWidgets('14. [tail] viewportStep mixed 200 items 2 cols target=195', (tester) async {
    await _runProbe(
      tester,
      name: 'viewportStep_mixed_2c_t195',
      strategy: _Strategy.viewportStep,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 195,
      heightOf: (i) => 120.0 + (i % 5) * 70.0,
    );
  });

  // Applicability experiment: tests how uniform first-card estimate behaves on mixed heights.
  // First-jump misses here are expected characteristics of the estimate, not Masonry defects.
  testWidgets('15. [mixed_applicability] firstCardEstimate mixed 200 items 2 cols target=96', (tester) async {
    await _runProbe(
      tester,
      name: 'firstCardEstimate_mixed_applicability_96',
      strategy: _Strategy.firstCardEstimateControl,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 96,
      heightOf: (i) => 120.0 + (i % 5) * 70.0,
    );
  });

  testWidgets('16. [mixed_applicability] firstCardEstimate mixed 200 items 2 cols target=180', (tester) async {
    await _runProbe(
      tester,
      name: 'firstCardEstimate_mixed_applicability_180',
      strategy: _Strategy.firstCardEstimateControl,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 180,
      heightOf: (i) => 120.0 + (i % 5) * 70.0,
    );
  });

  testWidgets('17. [mixed_applicability] firstCardEstimate mixed 200 items 2 cols target=195', (tester) async {
    await _runProbe(
      tester,
      name: 'firstCardEstimate_mixed_applicability_195',
      strategy: _Strategy.firstCardEstimateControl,
      viewportSize: const Size(375, 812),
      crossAxisCount: 2,
      itemCount: 200,
      targetIndex: 195,
      heightOf: (i) => 120.0 + (i % 5) * 70.0,
    );
  });
}
