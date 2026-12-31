import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/ken_burns.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';

/// Benchmark C left-aligned whole-band tests: left main
/// always wider than preview, 7b 1.2s/4.8s rhythm at 6s,
/// consistent top reveal every cycle, formal visible-
/// window projection assertions (coverAspect 0.70).
void main() {
  const size = Size(800, 500); // 16/10 hero
  const f3 = 0.60; // count>=3
  const f2 = 0.72; // count==2

  group('rhythm presets and period closure', () {
    test('classic7b 6s = coverage 1.2 + handoff 4.8', () {
      final seg = MultiCoverKenBurns.cycleSegments(const Duration(seconds: 6));
      expect(seg.coverage, const Duration(milliseconds: 1200));
      expect(seg.handoff, const Duration(milliseconds: 4800));
      expect(seg.coverage + seg.handoff, const Duration(seconds: 6));
    });
    test('longDisplay 6s = coverage 2.2 + handoff 3.8', () {
      final seg = MultiCoverKenBurns.cycleSegments(
        const Duration(seconds: 6),
        preset: MultiCoverRhythmPreset.longDisplay,
      );
      expect(seg.coverage, const Duration(milliseconds: 2200));
      expect(seg.handoff, const Duration(milliseconds: 3800));
    });
    test('6/12/60s close exactly, 60s handoff capped 5.5s', () {
      for (final preset in MultiCoverRhythmPreset.values) {
        for (final sec in [6, 12, 60]) {
          final period = Duration(seconds: sec);
          final seg = MultiCoverKenBurns.cycleSegments(period, preset: preset);
          expect(seg.coverage + seg.handoff, period);
          expect(
            seg.handoff,
            lessThanOrEqualTo(MultiCoverKenBurns.maxHandoffDuration),
          );
        }
        final seg60 = MultiCoverKenBurns.cycleSegments(
          const Duration(seconds: 60),
          preset: preset,
        );
        if (preset == MultiCoverRhythmPreset.classic7b) {
          expect(seg60.handoff, const Duration(milliseconds: 5500));
          expect(seg60.coverage, const Duration(milliseconds: 54500));
        } else {
          expect(seg60.handoff, const Duration(milliseconds: 3800));
          expect(seg60.coverage, const Duration(milliseconds: 56200));
        }
      }
      // 12s classic: handoff would be 9s, capped to 5.5s.
      final seg12 = MultiCoverKenBurns.cycleSegments(
        const Duration(seconds: 12),
      );
      expect(seg12.handoff, const Duration(milliseconds: 5500));
      expect(seg12.coverage, const Duration(milliseconds: 6500));
    });
    test('longDisplay cap 3.8s: 6/9/12/18/60s closed, differs', () {
      const table = <int, (int, int)>{
        6: (2200, 3800),
        9: (5200, 3800),
        12: (8200, 3800),
        18: (14200, 3800),
        60: (56200, 3800),
      };
      table.forEach((sec, expected) {
        final period = Duration(seconds: sec);
        final seg = MultiCoverKenBurns.cycleSegments(
          period,
          preset: MultiCoverRhythmPreset.longDisplay,
        );
        expect(seg.coverage, Duration(milliseconds: expected.$1));
        expect(seg.handoff, Duration(milliseconds: expected.$2));
        expect(seg.coverage + seg.handoff, period);
        final classic = MultiCoverKenBurns.cycleSegments(period);
        expect(
          seg.coverage,
          isNot(classic.coverage),
          reason: 'longDisplay must differ at ${sec}s',
        );
        // Margins/seamless under longDisplay geometry.
        final hStart = MultiCoverKenBurns.handoffStartFraction(
          period,
          preset: MultiCoverRhythmPreset.longDisplay,
        );
        for (var i = 0; i <= 100; i++) {
          final fr = MultiCoverKenBurns.bandFrame(
            i / 100,
            size,
            f3,
            period: period,
            preset: MultiCoverRhythmPreset.longDisplay,
          );
          final tileW = size.width * f3 * fr.scale;
          final bandW = tileW * 3;
          expect(fr.offset.dx, lessThanOrEqualTo(0.001));
          expect(fr.offset.dx + bandW, greaterThanOrEqualTo(size.width - 0.001));
          expect(fr.offset.dy, lessThanOrEqualTo(0.001));
          expect(
            fr.offset.dy + size.height * 1.3 * fr.scale,
            greaterThanOrEqualTo(size.height - 0.001),
          );
        }
        final f0 = MultiCoverKenBurns.bandFrame(
          0,
          size,
          f3,
          period: period,
          preset: MultiCoverRhythmPreset.longDisplay,
        );
        final f1 = MultiCoverKenBurns.bandFrame(
          1,
          size,
          f3,
          period: period,
          preset: MultiCoverRhythmPreset.longDisplay,
        );
        expect(f1.scale, closeTo(f0.scale, 1e-9));
        expect(f1.offset.dy, closeTo(f0.offset.dy, 1e-9));
        expect(f1.offset.dx, closeTo(-size.width * f3 * f0.scale, 1e-6));
        expect(hStart, closeTo(expected.$1 / (sec * 1000), 1e-9));
      });
    });
    test('period semantics: manual interval, auto speed', () {
      expect(
        MultiCoverKenBurns.trackPeriod(
          autoHandoff: false,
          speed: LauncherKenBurnsSpeed.standard,
          interval: const Duration(seconds: 6),
        ),
        const Duration(seconds: 6),
      );
      expect(
        MultiCoverKenBurns.trackPeriod(
          autoHandoff: true,
          speed: LauncherKenBurnsSpeed.standard,
          interval: const Duration(seconds: 6),
        ),
        const Duration(seconds: 18),
      );
    });
  });

  group('left-aligned composition', () {
    test('count3 left main 51.6%->56.4%W, always >50% and > preview', () {
      final hStart = MultiCoverKenBurns.handoffStartFraction(
        const Duration(seconds: 6),
      );
      expect(hStart, closeTo(0.20, 1e-12));
      final seam0 = MultiCoverKenBurns.bandTileScreenX(0, 1, size, f3);
      final seamEnd = MultiCoverKenBurns.bandTileScreenX(hStart, 1, size, f3);
      expect(seam0 / size.width, closeTo(0.516, 1e-9));
      expect(seamEnd / size.width, closeTo(0.564, 1e-9));
      for (var i = 0; i <= 50; i++) {
        final u = hStart * i / 50;
        final seam = MultiCoverKenBurns.bandTileScreenX(u, 1, size, f3);
        expect(seam, greaterThan(size.width * 0.5));
        expect(seam, greaterThan(size.width - seam));
        // Left edge pinned during coverage.
        expect(MultiCoverKenBurns.bandTileScreenX(u, 0, size, f3), 0);
      }
    });
    test('count2 left main 61.9%->67.7%W', () {
      final hStart = MultiCoverKenBurns.handoffStartFraction(
        const Duration(seconds: 6),
      );
      expect(
        MultiCoverKenBurns.bandTileScreenX(0, 1, size, f2) / size.width,
        closeTo(0.6192, 1e-9),
      );
      expect(
        MultiCoverKenBurns.bandTileScreenX(hStart, 1, size, f2) / size.width,
        closeTo(0.6768, 1e-9),
      );
    });
    test('coverage scale pulls in 0.86->0.94, breathing off fixed 0.88', () {
      final hStart = MultiCoverKenBurns.handoffStartFraction(
        const Duration(seconds: 6),
      );
      expect(MultiCoverKenBurns.bandFrame(0, size, f3).scale, 0.86);
      expect(MultiCoverKenBurns.bandFrame(hStart, size, f3).scale, 0.94);
      expect(MultiCoverKenBurns.bandFrame(1, size, f3).scale, 0.86);
      for (var i = 0; i <= 100; i++) {
        final fr = MultiCoverKenBurns.bandFrame(
          i / 100,
          size,
          f3,
          breathing: false,
        );
        expect(fr.scale, 0.88);
      }
    });
  });

  group('zero horizontal oscillation', () {
    test('ox==0 in coverage, monotonic left in handoff, all modes', () {
      for (final preset in MultiCoverRhythmPreset.values) {
        for (final breathing in [true, false]) {
          for (final period in [
            const Duration(seconds: 6), // manual 6s
            const Duration(seconds: 18), // auto standard
            const Duration(seconds: 8), // fast
          ]) {
            final hStart = MultiCoverKenBurns.handoffStartFraction(
              period,
              preset: preset,
            );
            var prev = 0.0;
            for (var i = 0; i <= 200; i++) {
              final u = i / 200;
              final ox = MultiCoverKenBurns.bandFrame(
                u,
                size,
                f3,
                breathing: breathing,
                preset: preset,
                period: period,
              ).offset.dx;
              if (u < hStart) {
                expect(ox, 0, reason: 'coverage ox preset=$preset u=$u');
              }
              expect(
                ox,
                lessThanOrEqualTo(prev + 1e-9),
                reason: 'monotonic preset=$preset breathing=$breathing u=$u',
              );
              prev = ox;
            }
            final wide = breathing ? 0.86 : 0.88;
            expect(prev, closeTo(-wide * size.width * f3, 1e-9));
          }
        }
      }
    });
  });

  group('wrap and no blank edges', () {
    test('u=1 tile1 exactly at x=0, frame equals next u=0', () {
      for (final f in [f3, f2]) {
        for (final breathing in [true, false]) {
          final end = MultiCoverKenBurns.bandFrame(
            1,
            size,
            f,
            breathing: breathing,
            variant: 0,
            nextVariant: 1,
          );
          final next = MultiCoverKenBurns.bandFrame(
            0,
            size,
            f,
            breathing: breathing,
            variant: 1,
            nextVariant: 2,
          );
          expect(end.scale, closeTo(next.scale, 1e-12));
          expect(end.offset.dy, closeTo(next.offset.dy, 1e-9));
          expect(
            MultiCoverKenBurns.bandTileScreenX(
              1,
              1,
              size,
              f,
              breathing: breathing,
              variant: 0,
              nextVariant: 1,
            ),
            closeTo(0, 1e-9),
          );
          expect(
            MultiCoverKenBurns.bandTileScreenX(
              1,
              2,
              size,
              f,
              breathing: breathing,
              variant: 0,
              nextVariant: 1,
            ),
            closeTo(
              MultiCoverKenBurns.bandTileScreenX(
                0,
                1,
                size,
                f,
                breathing: breathing,
                variant: 1,
                nextVariant: 2,
              ),
              1e-9,
            ),
          );
        }
      }
    });
    test('four edges covered count2/3 at 16/10, 16/9, capped wide', () {
      for (final s in [
        const Size(800, 500), // 16/10
        const Size(800, 450), // 16/9
        const Size(1100, 440), // capped wide
        const Size(360, 225),
      ]) {
        for (final (f, providers) in [(f3, 4), (f2, 3)]) {
          for (final breathing in [true, false]) {
            for (var i = 0; i <= 100; i++) {
              final u = i / 100;
              final fr = MultiCoverKenBurns.bandFrame(
                u,
                s,
                f,
                breathing: breathing,
                variant: 0,
                nextVariant: 1,
              );
              final tileW = s.width * f;
              final tileH = s.height * MultiCoverKenBurns.tileHeightFactor;
              expect(
                fr.offset.dx,
                lessThanOrEqualTo(1e-9),
                reason: 'left u=$u',
              );
              expect(
                fr.offset.dx + fr.scale * providers * tileW,
                greaterThanOrEqualTo(s.width - 1e-9),
                reason: 'right u=$u f=$f s=$s',
              );
              expect(fr.offset.dy, lessThanOrEqualTo(1e-9), reason: 'top u=$u');
              expect(
                fr.offset.dy + fr.scale * tileH,
                greaterThanOrEqualTo(s.height - 1e-9),
                reason: 'bottom u=$u f=$f s=$s',
              );
            }
          }
        }
      }
    });
  });

  group('visible-window projection (Benchmark C+)', () {
    // Exact projection of tile + inner Image rect
    // (coverAspect 0.70, BoxFit.cover, Alignment.topCenter)
    // into the viewport [0,W]x[0,H].
    const coverAspect = 0.70;
    const period6 = Duration(seconds: 6);
    double clampD(double v, double lo, double hi) =>
        v < lo ? lo : (v > hi ? hi : v);

    ({
      double seamMain,
      double mainVis,
      double nextVis,
      double thirdVis,
      double topCrop,
      double bottomCrop,
      double visH,
      double scale,
      double ox,
      double oy,
      double marginMin,
    })
    project(
      double u,
      Size s,
      double f, {
      bool breathing = true,
      int variant = 0,
      int nextVariant = 1,
      int mainIndex = 0,
      Duration period = period6,
    }) {
      final fr = MultiCoverKenBurns.bandFrame(
        u,
        s,
        f,
        breathing: breathing,
        variant: variant,
        nextVariant: nextVariant,
        period: period,
      );
      final tileW = s.width * f;
      final tileH = s.height * MultiCoverKenBurns.tileHeightFactor;
      var imgW = tileW;
      var imgH = tileW / coverAspect;
      if (imgH < tileH) {
        imgH = tileH;
        imgW = tileH * coverAspect;
      }
      final imgXInTile = (tileW - imgW) / 2; // topCenter
      double tileVis(int i) {
        final x = fr.offset.dx + fr.scale * i * tileW;
        final w = fr.scale * tileW;
        final lo = clampD(x, 0, s.width);
        final hi = clampD(x + w, 0, s.width);
        return (hi - lo) / s.width;
      }

      final seamX = fr.offset.dx + fr.scale * (mainIndex + 1) * tileW;
      final iy = fr.offset.dy; // imgYInTile = 0 (topCenter)
      final ih = fr.scale * imgH;
      final vy0 = clampD(iy, 0, s.height);
      final vy1 = clampD(iy + ih, 0, s.height);
      final providers = f == f3 ? 4 : 3;
      final margins = <double>[
        -fr.offset.dx / s.width,
        (fr.offset.dx + fr.scale * providers * tileW - s.width) / s.width,
        -fr.offset.dy / s.height,
        (fr.offset.dy + fr.scale * tileH - s.height) / s.height,
      ];
      // imgXInTile kept for geometry completeness: portrait
      // covers fill tile width, so it is 0 at aspect 0.70.
      expect(imgXInTile, closeTo(0, 1e-9));
      return (
        seamMain: seamX / s.width,
        mainVis: tileVis(mainIndex),
        nextVis: tileVis(mainIndex + 1),
        thirdVis: tileVis(mainIndex + 2),
        topCrop: (vy0 - iy) / ih,
        bottomCrop: (iy + ih - vy1) / ih,
        visH: (vy1 - vy0) / ih,
        scale: fr.scale,
        ox: fr.offset.dx,
        oy: fr.offset.dy,
        marginMin: margins.reduce((a, b) => a < b ? a : b),
      );
    }

    test('main > next, third never peeks, seam ranges c3/c2', () {
      final hStart = MultiCoverKenBurns.handoffStartFraction(period6);
      expect(hStart, closeTo(0.20, 1e-12));
      for (final s in [const Size(576, 360), const Size(900, 440)]) {
        for (final (f, lo, hi) in [(f3, 0.51, 0.57), (f2, 0.61, 0.68)]) {
          for (var i = 0; i <= 40; i++) {
            final u = hStart * i / 40; // coverage incl arrival u=0
            final m = project(u, s, f);
            expect(
              m.seamMain,
              inInclusiveRange(lo, hi),
              reason: 's=$s f=$f u=$u',
            );
            expect(m.mainVis, greaterThan(m.nextVis), reason: 's=$s f=$f u=$u');
            expect(m.thirdVis, 0, reason: 'third s=$s f=$f u=$u');
          }
          // Arrival frame of incoming cover (u=1, main=tile1).
          final arr = project(1, s, f, mainIndex: 1);
          expect(arr.seamMain, inInclusiveRange(lo, hi));
          expect(arr.mainVis, greaterThan(arr.nextVis));
          expect(arr.thirdVis, 0);
        }
      }
    });

    test('rhythm: slow start <=2%W in 0.5s, 10-90% slide 2.7-3.2s', () {
      final hStart = MultiCoverKenBurns.handoffStartFraction(period6);
      for (final s in [const Size(576, 360), const Size(900, 440)]) {
        for (final f in [f3, f2]) {
          final ox0 = project(hStart, s, f).ox;
          final oxHalf = project(hStart + 0.5 / 6, s, f).ox;
          expect(
            (oxHalf - ox0).abs() / s.width,
            lessThanOrEqualTo(0.02),
            reason: 'slow start s=$s f=$f',
          );
          double uAtProgress(double target) {
            var lo = hStart, hi = 1.0;
            for (var i = 0; i < 60; i++) {
              final mid = (lo + hi) / 2;
              final p =
                  -project(mid, s, f).ox /
                  (MultiCoverKenBurns.wideScale * s.width * f);
              if (p < target) {
                lo = mid;
              } else {
                hi = mid;
              }
            }
            return (lo + hi) / 2;
          }

          final slideSec = (uAtProgress(0.9) - uAtProgress(0.1)) * 6;
          expect(slideSec, inInclusiveRange(2.7, 3.2), reason: 's=$s f=$f');
        }
      }
    });

    test('consistent top reveal across adjacent cycles 0->1->2->0', () {
      final hStart = MultiCoverKenBurns.handoffStartFraction(period6);
      for (final s in [const Size(576, 360), const Size(900, 440)]) {
        for (final f in [f3, f2]) {
          for (final (v, nv) in [(0, 1), (1, 2), (2, 0)]) {
            final close = project(
              hStart,
              s,
              f,
              variant: v,
              nextVariant: nv,
              mainIndex: 1,
            );
            final arr = project(
              1,
              s,
              f,
              variant: v,
              nextVariant: nv,
              mainIndex: 1,
            );
            expect(arr.scale, lessThan(close.scale), reason: 'pull-back v=$v');
            expect(
              arr.oy - close.oy,
              greaterThanOrEqualTo(0.07 * s.height),
              reason: 'oy down v=$v s=$s f=$f',
            );
            expect(
              close.topCrop - arr.topCrop,
              greaterThanOrEqualTo(0.04),
              reason: 'topCrop drop v=$v s=$s f=$f',
            );
            expect(arr.topCrop, lessThanOrEqualTo(0.01), reason: 'arrival top');
            if (s == const Size(576, 360) && f == f3) {
              expect(arr.visH, greaterThanOrEqualTo(0.82));
            }
            // Variant parity must not change the frame.
            final other = project(
              hStart,
              s,
              f,
              variant: v + 1,
              nextVariant: nv + 1,
              mainIndex: 1,
            );
            expect(other.oy, closeTo(close.oy, 1e-9));
            expect(other.scale, closeTo(close.scale, 1e-12));
          }
        }
      }
    });

    test('edge margins >=0 all cycle, u=1/u=0 seamless', () {
      for (final s in [const Size(576, 360), const Size(900, 440)]) {
        for (final f in [f3, f2]) {
          for (final breathing in [true, false]) {
            for (var i = 0; i <= 200; i++) {
              final m = project(i / 200, s, f, breathing: breathing);
              expect(
                m.marginMin,
                greaterThanOrEqualTo(-1e-9),
                reason: 'margin s=$s f=$f breathing=$breathing u=${i / 200}',
              );
            }
            final end = project(1, s, f, breathing: breathing, mainIndex: 1);
            final next = project(0, s, f, breathing: breathing);
            expect(end.scale, closeTo(next.scale, 1e-12));
            expect(end.oy, closeTo(next.oy, 1e-9));
            expect(end.seamMain, closeTo(next.seamMain, 1e-9));
            expect(end.topCrop, closeTo(next.topCrop, 1e-9));
          }
        }
      }
    });

    test('auto 18s adaptive depth: close 1.00, seam 60%, few quasi-static',
        () {
      const period18 = Duration(seconds: 18);
      final hStart = MultiCoverKenBurns.handoffStartFraction(period18);
      expect(hStart, closeTo(12.5 / 18, 1e-12));
      const s = Size(576, 360);
      final close = project(hStart, s, f3, period: period18, mainIndex: 1);
      expect(close.scale, closeTo(1.00, 1e-12));
      expect(close.oy, closeTo(-0.155 * s.height, 1e-9));
      // Seam of the outgoing main at closest approach.
      final seamClose = project(hStart, s, f3, period: period18);
      expect(seamClose.seamMain, closeTo(0.60, 1e-9));
      expect(seamClose.mainVis, greaterThan(seamClose.nextVis));
      final arr = project(1, s, f3, period: period18, mainIndex: 1);
      expect(
        close.topCrop - arr.topCrop,
        greaterThanOrEqualTo(0.09),
        reason: 'handoff top reveal deepens on long cycles',
      );
      expect(arr.topCrop, lessThanOrEqualTo(0.01));
      for (var i = 0; i <= 360; i++) {
        final m = project(i / 360, s, f3, period: period18);
        expect(m.marginMin, greaterThanOrEqualTo(-1e-9), reason: 'u=${i / 360}');
      }
      final start = project(0, s, f3, period: period18);
      expect(arr.scale, closeTo(start.scale, 1e-12));
      expect(arr.oy, closeTo(start.oy, 1e-9));
      expect(arr.seamMain, closeTo(start.seamMain, 1e-9));
      // Quasi-static coverage frames at 0.5s steps:
      // Benchmark C had 25/25; C+ must be <= 8/25.
      var quasi = 0;
      var prev = project(0, s, f3, period: period18);
      for (var k = 1; k <= 25; k++) {
        final m = project(k * 0.5 / 18, s, f3, period: period18);
        if ((m.scale - prev.scale).abs() < 0.005 &&
            ((m.ox - prev.ox) / s.width).abs() < 0.005 &&
            ((m.oy - prev.oy) / s.height).abs() < 0.005) {
          quasi++;
        }
        prev = m;
      }
      expect(quasi, lessThanOrEqualTo(8), reason: 'quasi-static $quasi/25');
    });

    test('breathing off: scale 0.88, oy -0.005H const, top revealed', () {
      for (final s in [const Size(576, 360), const Size(900, 440)]) {
        for (final f in [f3, f2]) {
          for (var i = 0; i <= 100; i++) {
            final m = project(i / 100, s, f, breathing: false);
            expect(m.scale, 0.88);
            expect(m.oy, closeTo(-0.005 * s.height, 1e-9));
          }
          final arr = project(1, s, f, breathing: false, mainIndex: 1);
          expect(arr.topCrop, lessThanOrEqualTo(0.01));
        }
      }
    });
  });

  group('band widget', () {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
    );
    ImageProvider provider() => MemoryImage(png);
    Widget app({
      required bool enabled,
      required int tiles,
      required void Function() onAdvance,
      required void Function() onLead,
      double tileFraction = f3,
    }) => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 800,
            height: 500,
            child: MultiCoverKenBurns(
              enabled: enabled,
              providers: [for (var i = 0; i < tiles; i++) provider()],
              tileFraction: tileFraction,
              breathing: true,
              autoHandoff: false,
              handoffCap: const Duration(seconds: 6),
              onSweepComplete: () {
                onAdvance();
                return true;
              },
              onCoverageComplete: () {
                onLead();
                return true;
              },
            ),
          ),
        ),
      ),
    );
    Transform bandTransform(WidgetTester tester) => tester.widget<Transform>(
      find.byKey(const ValueKey('multi_cover_ken_burns_transform')),
    );
    double bandX(WidgetTester tester) =>
        bandTransform(tester).transform.storage[12];
    double bandScale(WidgetTester tester) =>
        bandTransform(tester).transform.storage[0];

    testWidgets('coverage ox=0 scale grows, title at handoff, advance 6s', (
      tester,
    ) async {
      var advances = 0;
      var leads = 0;
      await tester.pumpWidget(
        app(
          enabled: true,
          tiles: 4,
          onAdvance: () => advances++,
          onLead: () => leads++,
        ),
      );
      // Single whole-band transform; no strip/per-tile keys.
      expect(
        find.byKey(const ValueKey('multi_cover_strip_transform')),
        findsNothing,
      );
      expect(bandX(tester), closeTo(0, 0.01));
      expect(bandScale(tester), closeTo(0.86, 0.001));
      // Tile images are top-anchored so the cover top
      // is revealed at arrival (Benchmark C/C+).
      final tileImages = tester.widgetList<Image>(
        find.descendant(
          of: find.byKey(const ValueKey('multi_cover_ken_burns_transform')),
          matching: find.byType(Image),
        ),
      );
      expect(tileImages, isNotEmpty);
      for (final img in tileImages) {
        expect(img.alignment, Alignment.topCenter);
        expect(img.fit, BoxFit.cover);
      }
      // Tile height = 1.3H.
      final tileSize = tester.getSize(
        find.byKey(const ValueKey('multi_cover_tile_0')),
      );
      expect(tileSize.width, closeTo(480, 0.01));
      expect(tileSize.height, closeTo(650, 0.01));
      await tester.pump(const Duration(milliseconds: 1000));
      expect(bandX(tester), closeTo(0, 0.01));
      expect(bandScale(tester), greaterThan(0.86));
      expect(leads, 0);
      await tester.pump(const Duration(milliseconds: 600));
      expect(leads, 1, reason: 'title switches at handoff start 1.2s');
      expect(bandX(tester), lessThan(0));
      await tester.pump(const Duration(milliseconds: 2900));
      expect(bandX(tester), lessThan(-200));
      expect(advances, 0);
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump();
      expect(advances, 1);
      expect(bandX(tester), closeTo(0, 1));
      await tester.pump(const Duration(milliseconds: 6100));
      await tester.pump();
      expect(advances, 2);
      expect(leads, 2);
    });

    testWidgets('two-cover modulo buffer tiles render and advance', (
      tester,
    ) async {
      var advances = 0;
      await tester.pumpWidget(
        app(
          enabled: true,
          tiles: 3,
          tileFraction: f2,
          onAdvance: () => advances++,
          onLead: () {},
        ),
      );
      expect(find.byKey(const ValueKey('multi_cover_tile_2')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 4500));
      expect(bandX(tester), lessThan(0));
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump();
      expect(advances, 1);
    });

    testWidgets('disabled freezes, resumes, dispose clean', (tester) async {
      var advances = 0;
      Widget w(bool enabled) => app(
        enabled: enabled,
        tiles: 3,
        onAdvance: () => advances++,
        onLead: () {},
      );
      await tester.pumpWidget(w(true));
      await tester.pump(const Duration(milliseconds: 4000));
      final frozen = bandX(tester);
      expect(frozen, lessThan(0));
      await tester.pumpWidget(w(false));
      await tester.pump(const Duration(seconds: 3));
      expect(bandX(tester), closeTo(frozen, 0.01));
      expect(advances, 0);
      await tester.pumpWidget(w(true));
      await tester.pump(const Duration(milliseconds: 500));
      expect(bandX(tester), lessThan(frozen));
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    });

    testWidgets('park at u=1 when advance refused, release via reset signal', (
      tester,
    ) async {
      var advances = 0;
      var leads = 0;
      var allowWrap = false;
      var resetSignal = 0;
      Widget w() => MaterialApp(
        home: SizedBox(
          width: 800,
          height: 500,
          child: MultiCoverKenBurns(
            enabled: true,
            providers: [provider(), provider(), provider(), provider()],
            tileFraction: f3,
            breathing: true,
            autoHandoff: false,
            handoffCap: const Duration(seconds: 6),
            cycleResetSignal: resetSignal,
            onSweepComplete: () {
              advances++;
              return allowWrap;
            },
            onCoverageComplete: () {
              leads++;
              return true;
            },
          ),
        ),
      );
      await tester.pumpWidget(w());
      await tester.pump(const Duration(milliseconds: 6100));
      await tester.pump();
      expect(advances, 1);
      expect(leads, 1);
      // Parked at end frame ox=-0.86*480, no replay.
      expect(bandX(tester), closeTo(-412.8, 0.01));
      await tester.pump(const Duration(seconds: 7));
      await tester.pump();
      expect(bandX(tester), closeTo(-412.8, 0.01));
      expect(advances, 1, reason: 'parked cycle must not replay');
      expect(leads, 1, reason: 'lead must not re-fire while parked');
      allowWrap = true;
      resetSignal++;
      await tester.pumpWidget(w());
      await tester.pump();
      expect(bandX(tester), closeTo(0, 0.01));
      await tester.pump(const Duration(milliseconds: 6100));
      await tester.pump();
      expect(advances, 2);
      expect(leads, 2);
    });

    testWidgets('reset signal mid-handoff returns to coverage atomically', (
      tester,
    ) async {
      var resetSignal = 0;
      var leads = 0;
      Widget w() => MaterialApp(
        home: SizedBox(
          width: 800,
          height: 500,
          child: MultiCoverKenBurns(
            enabled: true,
            providers: [provider(), provider(), provider()],
            tileFraction: f3,
            breathing: true,
            autoHandoff: false,
            handoffCap: const Duration(seconds: 6),
            cycleResetSignal: resetSignal,
            onSweepComplete: () => true,
            onCoverageComplete: () {
              leads++;
              return true;
            },
          ),
        ),
      );
      await tester.pumpWidget(w());
      await tester.pump(const Duration(milliseconds: 4500));
      expect(bandX(tester), lessThan(-300));
      expect(leads, 1);
      resetSignal++;
      await tester.pumpWidget(w());
      await tester.pump();
      expect(bandX(tester), closeTo(0, 0.01));
      await tester.pump(const Duration(milliseconds: 1600));
      expect(leads, 2, reason: 'lead re-fires for the new content cycle');
    });

    testWidgets('TickerMode off freezes phase, resume continues', (
      tester,
    ) async {
      var advances = 0;
      var leads = 0;
      Widget w(bool ticker) => MaterialApp(
        home: TickerMode(
          enabled: ticker,
          child: SizedBox(
            width: 800,
            height: 500,
            child: MultiCoverKenBurns(
              enabled: true,
              providers: [provider(), provider(), provider()],
              tileFraction: f3,
              breathing: true,
              autoHandoff: false,
              handoffCap: const Duration(seconds: 6),
              onSweepComplete: () {
                advances++;
                return true;
              },
              onCoverageComplete: () {
                leads++;
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpWidget(w(true));
      await tester.pump(const Duration(milliseconds: 4000));
      final frozen = bandX(tester);
      await tester.pumpWidget(w(false));
      await tester.pump(const Duration(seconds: 10));
      expect(bandX(tester), closeTo(frozen, 0.01));
      expect(advances, 0);
      await tester.pumpWidget(w(true));
      await tester.pump(const Duration(milliseconds: 2200));
      await tester.pump();
      expect(advances, 1);
      expect(leads, 1, reason: 'no duplicate lead after resume');
    });

    testWidgets(
      'hot-switch handoffCap/preset without reset still fires lead once',
      (tester) async {
        var leads = 0;
        var advances = 0;
        Widget w({
          required Duration cap,
          MultiCoverRhythmPreset preset = MultiCoverRhythmPreset.classic7b,
        }) => MaterialApp(
          home: SizedBox(
            width: 800,
            height: 500,
            child: MultiCoverKenBurns(
              enabled: true,
              providers: [provider(), provider(), provider(), provider()],
              tileFraction: f3,
              breathing: true,
              autoHandoff: false,
              handoffCap: cap,
              rhythmPreset: preset,
              // cycleResetSignal deliberately never changes.
              onSweepComplete: () {
                advances++;
                return true;
              },
              onCoverageComplete: () {
                leads++;
                return true;
              },
            ),
          ),
        );
        // Cap shrink 12s -> 6s at phase 0.3: new hStart 0.20
        // is already behind the phase; lead must still fire
        // exactly once this cycle.
        await tester.pumpWidget(w(cap: const Duration(seconds: 12)));
        await tester.pump(const Duration(milliseconds: 3600));
        expect(leads, 0);
        await tester.pumpWidget(w(cap: const Duration(seconds: 6)));
        await tester.pump(const Duration(milliseconds: 200));
        expect(leads, 1, reason: 'cap shrink lead not skipped');
        await tester.pump(const Duration(seconds: 1));
        expect(leads, 1, reason: 'lead not duplicated');
        // Preset switch longDisplay -> classic7b at phase
        // 0.3 of 6s: hStart moves 0.367 -> 0.20 behind the
        // phase; lead must fire exactly once.
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        await tester.pump();
        leads = 0;
        advances = 0;
        await tester.pumpWidget(
          w(
            cap: const Duration(seconds: 6),
            preset: MultiCoverRhythmPreset.longDisplay,
          ),
        );
        await tester.pump(const Duration(milliseconds: 1800));
        expect(leads, 0);
        await tester.pumpWidget(w(cap: const Duration(seconds: 6)));
        await tester.pump(const Duration(milliseconds: 200));
        expect(leads, 1, reason: 'preset switch lead not skipped');
        await tester.pump(const Duration(seconds: 1));
        expect(leads, 1, reason: 'preset lead not duplicated');
        expect(advances, 0);
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        await tester.pump();
      },
    );

    testWidgets('image widgets not rebuilt per frame', (tester) async {
      await tester.pumpWidget(
        app(enabled: true, tiles: 3, onAdvance: () {}, onLead: () {}),
      );
      Image img() => tester.widget<Image>(
        find
            .descendant(
              of: find.byKey(const ValueKey('multi_cover_tile_1')),
              matching: find.byType(Image),
            )
            .first,
      );
      final before = img();
      await tester.pump(const Duration(milliseconds: 4000));
      expect(identical(before, img()), isTrue);
    });
  });

  group('presentation modes (Stage 3A)', () {
    test('enum roundtrip and fallback', () {
      for (final v in MultiCoverLayoutMode.values) {
        expect(MultiCoverLayoutMode.fromString(v.toValue()), v);
      }
      for (final v in MultiCoverBreathingIntensity.values) {
        expect(MultiCoverBreathingIntensity.fromString(v.toValue()), v);
      }
      for (final v in MultiCoverSideDim.values) {
        expect(MultiCoverSideDim.fromString(v.toValue()), v);
      }
      expect(
        MultiCoverLayoutMode.fromString('bogus'),
        MultiCoverLayoutMode.leftAligned,
      );
      expect(MultiCoverLayoutMode.fromString(null),
          MultiCoverLayoutMode.leftAligned);
      expect(
        MultiCoverBreathingIntensity.fromString(42),
        MultiCoverBreathingIntensity.standard,
      );
      expect(MultiCoverSideDim.fromString(''), MultiCoverSideDim.off);
    });

    test('centered 4-slot geometry, seamless wrap, margins', () {
      for (final sz in [const Size(576, 360), const Size(900, 440)]) {
        for (final f in [0.60, 0.72]) {
          for (final intensity in MultiCoverBreathingIntensity.values) {
            for (final breathing in [true, false]) {
              for (final sec in [6, 18]) {
                final period = Duration(seconds: sec);
                ({double scale, Offset offset}) frame(double u) =>
                    MultiCoverKenBurns.bandFrame(
                      u,
                      sz,
                      f,
                      breathing: breathing,
                      period: period,
                      layoutMode: MultiCoverLayoutMode.centeredPeek,
                      breathingIntensity: intensity,
                    );
                double x(double u, int i) => MultiCoverKenBurns.bandTileScreenX(
                  u,
                  i,
                  sz,
                  f,
                  breathing: breathing,
                  period: period,
                  layoutMode: MultiCoverLayoutMode.centeredPeek,
                  breathingIntensity: intensity,
                );
                // u=0 tile1 strictly centered: symmetric peek.
                final leftPeek = x(0, 1);
                final rightPeek = sz.width - x(0, 2);
                expect((leftPeek - rightPeek).abs(), lessThan(1e-9),
                    reason: '$sz f=$f $intensity b=$breathing ${sec}s');
                expect(leftPeek, greaterThan(0));
                // u=1 slots [1,2,3] == next u=0 slots [0,1,2].
                for (var j = 0; j < 3; j++) {
                  expect((x(1, j + 1) - x(0, j)).abs(), lessThan(1e-9));
                }
                expect(frame(1).scale, frame(0).scale);
                expect(frame(1).offset.dy, closeTo(frame(0).offset.dy, 1e-9));
                // Handoff ox and tile2 left strictly decrease.
                final hStart = MultiCoverKenBurns.handoffStartFraction(period);
                var prevOx = frame(hStart).offset.dx;
                var prevX2 = x(hStart, 2);
                for (var i = 1; i <= 50; i++) {
                  final u = hStart + (1 - hStart) * i / 50;
                  expect(frame(u).offset.dx, lessThan(prevOx));
                  expect(x(u, 2), lessThan(prevX2));
                  prevOx = frame(u).offset.dx;
                  prevX2 = x(u, 2);
                }
                // 200-point four-edge margins >= 0.
                for (var i = 0; i <= 200; i++) {
                  final fr = frame(i / 200);
                  final tileW = sz.width * f;
                  expect(-fr.offset.dx, greaterThanOrEqualTo(0));
                  expect(
                    fr.offset.dx + fr.scale * 4 * tileW - sz.width,
                    greaterThanOrEqualTo(0),
                  );
                  expect(-fr.offset.dy, greaterThanOrEqualTo(0));
                  expect(
                    fr.offset.dy +
                        fr.scale *
                            MultiCoverKenBurns.tileHeightFactor *
                            sz.height -
                        sz.height,
                    greaterThanOrEqualTo(0),
                  );
                }
              }
            }
          }
        }
      }
    });

    test('strong breathing close/oyClose and Auto quasi-static 0/25', () {
      const sz = Size(576, 360);
      final f6 = MultiCoverKenBurns.bandFrame(
        MultiCoverKenBurns.handoffStartFraction(
          const Duration(seconds: 6),
        ),
        sz,
        0.60,
        period: const Duration(seconds: 6),
        breathingIntensity: MultiCoverBreathingIntensity.strong,
      );
      expect(f6.scale, closeTo(1.04, 1e-9));
      expect(f6.offset.dy, closeTo(-0.120 * 360, 1e-9));
      final h18 = MultiCoverKenBurns.handoffStartFraction(
        const Duration(seconds: 18),
      );
      final f18 = MultiCoverKenBurns.bandFrame(
        h18,
        sz,
        0.60,
        period: const Duration(seconds: 18),
        breathingIntensity: MultiCoverBreathingIntensity.strong,
      );
      expect(f18.scale, closeTo(1.14, 1e-9));
      expect(f18.offset.dy, closeTo(-0.200 * 360, 1e-9));
      // Coverage quasi-static frames at 0.5s steps: 0/25.
      var quasi = 0;
      ({double scale, Offset offset}) at(double tSec) =>
          MultiCoverKenBurns.bandFrame(
            tSec / 18,
            sz,
            0.60,
            period: const Duration(seconds: 18),
            breathingIntensity: MultiCoverBreathingIntensity.strong,
          );
      for (var i = 0; i < 25; i++) {
        final a = at(i * 0.5);
        final b = at((i + 1) * 0.5);
        if ((b.scale - a.scale).abs() < 0.005 &&
            (b.offset.dx - a.offset.dx).abs() / sz.width < 0.005 &&
            (b.offset.dy - a.offset.dy).abs() / sz.height < 0.005) {
          quasi++;
        }
      }
      expect(quasi, 0);
    });

    test('asymmetric dim curve, no double half-dark, wrap exact', () {
      const period = Duration(seconds: 6);
      final hStart = MultiCoverKenBurns.handoffStartFraction(period);
      for (final mode in MultiCoverLayoutMode.values) {
        final mainIdx = mode == MultiCoverLayoutMode.centeredPeek ? 1 : 0;
        final nextIdx = mainIdx + 1;
        for (final dim in [MultiCoverSideDim.soft, MultiCoverSideDim.medium]) {
          final maxAlpha = dim == MultiCoverSideDim.soft ? 0.22 : 0.32;
          double op(double u, int i) => MultiCoverKenBurns.tileDimOpacity(
            u,
            i,
            period: period,
            layoutMode: mode,
            sideDim: dim,
          );
          expect(op(0, mainIdx), 0);
          expect(op(0, nextIdx), maxAlpha);
          expect(op(hStart, mainIdx), 0);
          expect(op(hStart, nextIdx), maxAlpha);
          final u30 = hStart + 0.30 * (1 - hStart);
          final brighter = op(u30, mainIdx) < op(u30, nextIdx)
              ? op(u30, mainIdx)
              : op(u30, nextIdx);
          expect(brighter, lessThanOrEqualTo(0.12 * maxAlpha));
          // u=1 slots shift to next cycle u=0 exactly:
          // old next is new main (clear), old main is
          // new prev/other (full dim).
          expect(op(1, nextIdx), op(0, mainIdx));
          expect(op(1, mainIdx), maxAlpha);
          expect(op(1, mainIdx), op(0, nextIdx));
        }
        expect(
          MultiCoverKenBurns.tileDimOpacity(
            0.5,
            0,
            period: period,
            layoutMode: mode,
            sideDim: MultiCoverSideDim.off,
          ),
          0,
        );
      }
    });

    testWidgets('dim overlay nodes, Image identity, 3-provider degrade', (
      tester,
    ) async {
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
      );
      Widget app({
        required int tiles,
        required MultiCoverSideDim dim,
        MultiCoverLayoutMode mode = MultiCoverLayoutMode.centeredPeek,
      }) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 576,
              height: 360,
              child: MultiCoverKenBurns(
                enabled: true,
                providers: [for (var i = 0; i < tiles; i++) MemoryImage(png)],
                tileFraction: 0.60,
                autoHandoff: false,
                handoffCap: const Duration(seconds: 6),
                layoutMode: mode,
                sideDim: dim,
                onSweepComplete: () => true,
                onCoverageComplete: () => true,
              ),
            ),
          ),
        ),
      );
      Finder dimNodes() => find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('multi_cover_dim_'),
      );
      // off: zero overlay nodes.
      await tester.pumpWidget(app(tiles: 4, dim: MultiCoverSideDim.off));
      expect(dimNodes(), findsNothing);
      // soft + centered: dim renders, Images not rebuilt.
      await tester.pumpWidget(app(tiles: 4, dim: MultiCoverSideDim.soft));
      expect(dimNodes(), findsWidgets);
      Image img() => tester.widget<Image>(
        find
            .descendant(
              of: find.byKey(const ValueKey('multi_cover_tile_1')),
              matching: find.byType(Image),
            )
            .first,
      );
      final before = img();
      await tester.pump(const Duration(milliseconds: 2000));
      expect(dimNodes(), findsWidgets);
      expect(identical(before, img()), isTrue);
      await tester.pump(const Duration(milliseconds: 2000));
      expect(identical(before, img()), isTrue);
      // Centered with only 3 providers degrades safely.
      await tester.pumpWidget(app(tiles: 3, dim: MultiCoverSideDim.soft));
      await tester.pump(const Duration(milliseconds: 1500));
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('multi_cover_ken_burns_transform')),
        findsOneWidget,
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();
    });
  });
}
