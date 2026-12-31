import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/ken_burns.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';

// Historical-experience rollback regression (7b13f12 tree).
//
// This file previously characterized the post-7b13f12 monotonic /
// 900ms-handoff experiment (C0 held, C1 did not). That experiment
// has been rolled back wholesale in favour of the iOS-accepted
// historical implementation, so the old measured assertions no
// longer describe production. These tests instead pin the
// restored historical behaviour so it cannot silently drift
// again: serpentine full-cover paths, ping-pong legs, natural
// handoff duration proportional to coverage with the 80%
// interval cap, and fullScan 1.5x duration for every style.
// Visual smoothness itself is iOS device acceptance, not
// something these tests claim.

void main() {
  test('historical auto path: 9-frame serpentine, scale 1.02..1.35', () {
    final path = CoreReadingKenBurns.pathFor(
      LauncherKenBurnsStyle.auto,
      0,
      breathing: true,
    );
    expect(path.length, 9);
    expect(path.first.scale, 1.020);
    expect(path[4].scale, 1.350);
    expect(path.last.scale, 1.020);
    // Serpentine: fx alternates extremes row by row.
    expect([for (final k in path) k.fx], [-1, 1, -1, 1, -1, 1, -1, 1, -1]);
    expect(
      [for (final k in path) k.fy],
      [1, .75, .5, .25, 0, -.25, -.5, -.75, -1],
    );
  });

  test('historical panOnly: 18-frame constant-scale serpentine', () {
    final path = CoreReadingKenBurns.pathFor(
      LauncherKenBurnsStyle.panOnly,
      0,
      breathing: true,
    );
    expect(path.length, 18);
    expect(path.every((k) => k.scale == 1.22), isTrue);
  });

  test('historical durations: auto/panOnly and fullScan are 1.5x', () {
    const std = LauncherKenBurnsSpeed.standard; // 18s
    expect(
      CoreReadingKenBurns.sweepDuration(LauncherKenBurnsStyle.auto, std),
      const Duration(seconds: 27),
    );
    expect(
      CoreReadingKenBurns.sweepDuration(LauncherKenBurnsStyle.panOnly, std),
      const Duration(seconds: 27),
    );
    expect(
      CoreReadingKenBurns.sweepDuration(LauncherKenBurnsStyle.zoomIn, std),
      const Duration(seconds: 18),
    );
    // Full-scan (auto timing) stretches EVERY style to 1.5x.
    for (final style in LauncherKenBurnsStyle.values) {
      expect(
        CoreReadingKenBurns.sweepDuration(style, std, fullScan: true),
        const Duration(seconds: 27),
        reason: '$style',
      );
    }
  });

  test('historical handoff: natural proportional, 80% interval cap', () {
    const std = LauncherKenBurnsSpeed.standard;
    // Manual 6s / auto / 3-cover (tileFraction 0.60): natural
    // handoff is coverage(27s) * 0.38*0.60 = 6.156s, capped to
    // 80% of the 6s interval so it lands before the next tick.
    final natural = MultiCoverKenBurns.handoffDuration(
      LauncherKenBurnsStyle.auto,
      std,
      0.60,
    );
    expect(natural.inMilliseconds, closeTo(6156, 2));
    final capped = MultiCoverKenBurns.handoffDuration(
      LauncherKenBurnsStyle.auto,
      std,
      0.60,
      cap: const Duration(seconds: 6),
    );
    expect(capped.inMilliseconds, 4800);
    // Not the rolled-back fixed 900ms blend.
    expect(capped, isNot(const Duration(milliseconds: 900)));
  });

  test('historical breathing off: constant 1.22, serpentine kept', () {
    final path = CoreReadingKenBurns.pathFor(
      LauncherKenBurnsStyle.auto,
      0,
      breathing: false,
    );
    expect(path.length, 18);
    expect(path.every((k) => k.scale == 1.22), isTrue);
  });
}
