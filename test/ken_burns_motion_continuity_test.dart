import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/ken_burns.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';

// 2026-12-23 motion continuity: multi-cover gentle monotonic
// trajectory + Hermite velocity-matched handoff. Acceptance
// config geometry: count=3 (4 tiles), tileFraction 0.60.
void main() {
  const size = Size(360, 202.5); // 16/9 phone-width hero
  const f = 0.60;
  const n = 4;

  ({double scale, Offset offset}) at(double t, {int variant = 0}) =>
      MultiCoverKenBurns.transformAt(
        t,
        size,
        f,
        variant: variant,
        nextVariant: variant + 1,
        mainAspect: 0.7,
        nextAspect: 0.7,
        providerCount: n,
      );

  test('coverage centre drifts monotonically, scale stays mild', () {
    final hs = MultiCoverKenBurns.handoffStartFor(f);
    for (final variant in [0, 1, 2, 3]) {
      var prevCenter = double.negativeInfinity;
      var minScale = double.infinity, maxScale = 0.0;
      for (var i = 0; i <= 60; i++) {
        final tr = at(hs * i / 60, variant: variant);
        final center = tr.offset.dx + tr.scale * size.width * f / 2;
        expect(center, greaterThanOrEqualTo(prevCenter - 0.01));
        prevCenter = center;
        if (tr.scale < minScale) minScale = tr.scale;
        if (tr.scale > maxScale) maxScale = tr.scale;
      }
      // No large magnification: main tile never exceeds the
      // viewport width, neighbours remain visible.
      expect(maxScale * f, lessThan(0.95));
      expect(maxScale - minScale, lessThan(0.35));
    }
  });

  test('handoff C0 and C1 at both ends (auto timeline)', () {
    final hs = MultiCoverKenBurns.handoffStartFor(f);
    const eps = 0.0005;
    Offset vel(double t0, double t1) =>
        (at(t1).offset - at(t0).offset) / (t1 - t0);
    // Start: coverage velocity == handoff start velocity.
    final vBefore = vel(hs - eps, hs);
    final vAfter = vel(hs, hs + eps);
    expect(
      (vAfter - vBefore).distance,
      lessThan(60),
      reason: 'vBefore=$vBefore vAfter=$vAfter',
    );
    expect(vBefore.distance, greaterThan(1)); // not forced to zero
    // End: handoff end velocity == next coverage start
    // velocity (next tile screen position).
    final tileW = size.width * f;
    Offset nextTilePos(double t) {
      final tr = at(t);
      return Offset(tr.offset.dx + tr.scale * tileW, tr.offset.dy);
    }

    final vEnd = (nextTilePos(1) - nextTilePos(1 - eps)) / eps;
    final nextStart = MultiCoverKenBurns.transformAt(
      eps,
      size,
      f,
      variant: 1,
      nextVariant: 2,
      mainAspect: 0.7,
      nextAspect: 0.7,
      providerCount: n,
    );
    final next0 = MultiCoverKenBurns.transformAt(
      0,
      size,
      f,
      variant: 1,
      nextVariant: 2,
      mainAspect: 0.7,
      nextAspect: 0.7,
      providerCount: n,
    );
    final vNext = (nextStart.offset - next0.offset) / (eps / hs);
    // vEnd is per unified t; vNext converted to per unified t.
    expect(
      (vEnd - vNext).distance,
      lessThan(80),
      reason: 'vEnd=$vEnd vNext=$vNext',
    );
    // C0 end == next start.
    expect(at(1).scale, closeTo(next0.scale, 0.001));
    expect(nextTilePos(1).dx, closeTo(next0.offset.dx, 0.01));
    expect(at(1).offset.dy, closeTo(next0.offset.dy, 0.01));
  });

  test('signal handoff Hermite keeps velocity, no reversal', () {
    // Manual 6s: signal at coverage u=0.044 (steady state),
    // handoff 4.8s, coverage 27s.
    const u = 0.044;
    final from = MultiCoverKenBurns.coverageFrameAt(
      u,
      size,
      f,
      aspect: 0.7,
      providerCount: n,
    );
    final to = at(1);
    const ratio = 4.8 / 27;
    final dFrom = MultiCoverKenBurns.coverageDerivativeAt(
      u,
      size,
      f,
      aspect: 0.7,
      providerCount: n,
    );
    final dNext = MultiCoverKenBurns.coverageDerivativeAt(
      0,
      size,
      f,
      aspect: 0.7,
      providerCount: n,
    );
    final tileW = size.width * f;
    ({double scale, Offset offset}) blend(double p) =>
        MultiCoverKenBurns.hermiteBlend(
          from,
          to,
          (scale: dFrom.scale * ratio, offset: dFrom.offset * ratio),
          (
            scale: dNext.scale * ratio,
            offset: Offset(
              (dNext.offset.dx - dNext.scale * tileW) * ratio,
              dNext.offset.dy * ratio,
            ),
          ),
          p,
        );
    const eps = 0.001;
    final v0 = (blend(eps).offset - blend(0).offset) / eps;
    expect(v0.dx, closeTo(dFrom.offset.dx * ratio, 2));
    expect(v0.dy, closeTo(dFrom.offset.dy * ratio, 2));
    // Canvas slides one way (offset dx monotonic decreasing
    // as next tile enters); no left/right reversal.
    var prev = double.infinity;
    for (var i = 0; i <= 60; i++) {
      final dx = blend(i / 60).offset.dx;
      expect(dx, lessThanOrEqualTo(prev + 0.01));
      prev = dx;
    }
  });

  test('signal handoff reverse leg keeps velocity sign', () {
    // Ping-pong reverse leg: coverage value decreasing, so
    // time velocity is -derivative. Hermite start velocity
    // must match that (not flip, not zero), end velocity is
    // next cover forward start.
    const u = 0.6;
    final from = MultiCoverKenBurns.coverageFrameAt(
      u,
      size,
      f,
      aspect: 0.7,
      providerCount: n,
    );
    final to = at(1);
    const ratio = 4.8 / 27;
    final dFrom = MultiCoverKenBurns.coverageDerivativeAt(
      u,
      size,
      f,
      aspect: 0.7,
      providerCount: n,
    );
    final dNext = MultiCoverKenBurns.coverageDerivativeAt(
      0,
      size,
      f,
      aspect: 0.7,
      providerCount: n,
    );
    final tileW = size.width * f;
    for (final reverse in [false, true]) {
      ({double scale, Offset offset}) blend(double p) =>
          MultiCoverKenBurns.signalHandoffBlend(
            from,
            to,
            dFrom,
            dNext,
            tileW,
            ratio,
            reverse,
            p,
          );
      const eps = 0.001;
      final sign = reverse ? -1.0 : 1.0;
      final v0 = (blend(eps).offset - blend(0).offset) / eps;
      expect(
        v0.dx,
        closeTo(sign * dFrom.offset.dx * ratio, 2),
        reason: 'reverse=$reverse',
      );
      expect(v0.dy, closeTo(sign * dFrom.offset.dy * ratio, 2));
      expect(v0.distance, greaterThan(0.1)); // not forced zero
      // C0 both ends.
      expect(blend(0).offset, from.offset);
      expect(blend(1).offset.dx, closeTo(to.offset.dx, 0.001));
      // End velocity = next forward start (both legs).
      final v1 = (blend(1).offset - blend(1 - eps).offset) / eps;
      expect(
        v1.dx,
        closeTo((dNext.offset.dx - dNext.scale * tileW) * ratio, 3),
      );
    }
  });

  test('single-cover path unchanged (serpentine auto retained)', () {
    final path = CoreReadingKenBurns.pathFor(LauncherKenBurnsStyle.auto, 0);
    expect(path.length, 9);
    expect(path.first.fx, -1.0);
    expect(path[1].fx, 1.0);
  });
}
