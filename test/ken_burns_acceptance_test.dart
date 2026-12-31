import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/ken_burns.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/theme_system.dart';

const _key = ValueKey('core_reading_ken_burns_transform');

Widget kb({
  bool enabled = true,
  LauncherKenBurnsStyle style = LauncherKenBurnsStyle.auto,
  LauncherKenBurnsSpeed speed = LauncherKenBurnsSpeed.standard,
  bool breathing = true,
  int variant = 0,
  bool disableAnimations = false,
  bool tickerMode = true,
  VoidCallback? onSweepComplete,
  Widget child = const ColoredBox(color: Colors.red),
}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: disableAnimations),
    child: TickerMode(
      enabled: tickerMode,
      child: Scaffold(
        body: SizedBox(
          width: 400,
          height: 300,
          child: CoreReadingKenBurns(
            enabled: enabled,
            style: style,
            speed: speed,
            breathing: breathing,
            variant: variant,
            onSweepComplete: onSweepComplete,
            child: child,
          ),
        ),
      ),
    ),
  ),
);

Matrix4? matrix(WidgetTester t) {
  final f = find.byKey(_key);
  if (f.evaluate().isEmpty) return null;
  return t.widget<Transform>(f).transform;
}

void main() {
  setUp(() {
    appdata.settings[themeSystemPrefsKey] = ThemeSystemConfig(
      preset: ThemePreset.eink,
    ).toMap();
  });
  tearDown(() {
    appdata.settings[themeSystemPrefsKey] = ThemeSystemConfig().toMap();
  });

  test('defaults: sweep auto, HD on, first image off', () {
    expect(
      const LauncherHomeConfig().heroKenBurnsStyle,
      LauncherKenBurnsStyle.auto,
    );
    expect(const LauncherHomeConfig().heroHighResCover, isTrue);
    expect(const LauncherHomeConfig().heroFirstChapterImage, isFalse);
    final round = LauncherHomeConfig.fromJson(
      const LauncherHomeConfig(heroFirstChapterImage: true).toJson(),
    );
    expect(round.heroHighResCover, isTrue);
    expect(round.heroFirstChapterImage, isTrue);
    // Carousel timing defaults to auto (after sweep).
    expect(
      const LauncherHomeConfig().heroCarouselTiming,
      LauncherHeroCarouselTiming.auto,
    );
    final manual = LauncherHomeConfig.fromJson(
      const LauncherHomeConfig(
        heroCarouselAuto: true,
        heroKenBurns: true,
        heroCarouselTiming: LauncherHeroCarouselTiming.manual,
      ).toJson(),
    );
    expect(manual.heroCarouselTiming, LauncherHeroCarouselTiming.manual);
    expect(manual.heroCarouselSyncToKenBurns, isFalse);
    expect(
      const LauncherHomeConfig(
        heroCarouselAuto: true,
        heroKenBurns: true,
      ).heroCarouselSyncToKenBurns,
      isTrue,
    );
    // Old config (pre-timing key) keeps fixed-interval manual;
    // no hero keys at all keeps new auto default.
    expect(
      LauncherHomeConfig.fromJson({
        'heroCarouselAuto': true,
        'heroCarouselIntervalSec': 30,
      }).heroCarouselTiming,
      LauncherHeroCarouselTiming.manual,
    );
    expect(
      LauncherHomeConfig.fromJson({}).heroCarouselTiming,
      LauncherHeroCarouselTiming.auto,
    );
    // Auto without Ken Burns falls back to manual interval.
    expect(
      const LauncherHomeConfig(
        heroCarouselAuto: true,
      ).heroCarouselSyncToKenBurns,
      isFalse,
    );
  });

  test('sweep: tall cover in wide hero travels whole cover', () {
    const size = Size(700, 300); // 21:9-ish hero
    const aspect = 0.7; // vertical comic cover
    final child = CoreReadingKenBurns.childSizeFor(size, aspect);
    expect(child.height, greaterThan(size.height * 3));
    var minDy = double.infinity, maxDy = -double.infinity;
    var minScale = double.infinity, maxScale = 0.0;
    for (var i = 0; i <= 40; i++) {
      final tr = CoreReadingKenBurns.transformAt(
        i / 40,
        size,
        LauncherKenBurnsStyle.auto,
        0,
        childAspectRatio: aspect,
      );
      minDy = tr.offset.dy < minDy ? tr.offset.dy : minDy;
      maxDy = tr.offset.dy > maxDy ? tr.offset.dy : maxDy;
      minScale = tr.scale < minScale ? tr.scale : minScale;
      maxScale = tr.scale > maxScale ? tr.scale : maxScale;
      // No blank: scaled full image always covers viewport.
      expect(
        child.width * tr.scale - size.width,
        greaterThanOrEqualTo(tr.offset.dx.abs() * 2 - 0.01),
      );
      expect(
        child.height * tr.scale - size.height,
        greaterThanOrEqualTo(tr.offset.dy.abs() * 2 - 0.01),
      );
    }
    // Vertical sweep covers most of the full cover height excess,
    // far beyond the old middle-slice pan (~40px).
    expect(maxDy - minDy, greaterThan(400));
    expect(maxScale, greaterThanOrEqualTo(1.35));
    expect(maxScale - minScale, greaterThan(0.3));
  });

  test('defaults: e-ink launcher ken burns off by default', () {
    expect(const LauncherHomeConfig().heroKenBurns, isFalse);
    expect(appdata.settings['detailKenBurns'] ?? false, isFalse);
  });

  testWidgets('e-ink preset: off static, explicit on moves (LCD same)', (
    t,
  ) async {
    await t.pumpWidget(kb(enabled: false));
    await t.pump(const Duration(seconds: 2));
    expect(matrix(t), isNull);
    // Explicit enable must not be silently overridden by e-ink preset.
    await t.pumpWidget(kb(enabled: true));
    await t.pump(const Duration(seconds: 1));
    final m1 = matrix(t)!.clone();
    await t.pump(const Duration(seconds: 3));
    expect(matrix(t)!.storage, isNot(equals(m1.storage)));
    // LCD (standard preset) explicit on also moves.
    appdata.settings[themeSystemPrefsKey] = ThemeSystemConfig().toMap();
    await t.pumpWidget(kb(enabled: false));
    await t.pumpWidget(kb(enabled: true));
    await t.pump(const Duration(seconds: 1));
    final m2 = matrix(t)!.clone();
    await t.pump(const Duration(seconds: 3));
    expect(matrix(t)!.storage, isNot(equals(m2.storage)));
    // Off truly stops: no transform, no scheduled frames from ticker.
    await t.pumpWidget(kb(enabled: false));
    await t.pump(const Duration(seconds: 2));
    expect(matrix(t), isNull);
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('explicit enable overrides system reduce-motion (e-ink '
      'animator scale 0)', (t) async {
    await t.pumpWidget(kb(enabled: true, disableAnimations: true));
    await t.pump(const Duration(seconds: 1));
    final m1 = matrix(t)!.clone();
    await t.pump(const Duration(seconds: 3));
    expect(matrix(t)!.storage, isNot(equals(m1.storage)));
    // Default-off still protects: disabled + reduce-motion static.
    await t.pumpWidget(kb(enabled: false, disableAnimations: true));
    await t.pump(const Duration(seconds: 1));
    expect(matrix(t), isNull);
  });

  for (final style in LauncherKenBurnsStyle.values) {
    testWidgets('style $style: scale and offset both change over time', (
      t,
    ) async {
      await t.pumpWidget(kb(style: style, variant: 1));
      // Sample the whole first leg: near min scale the safe pan range
      // is tiny, so a short early window can show ~no offset change.
      var minScale = double.infinity, maxScale = 0.0;
      var minDx = double.infinity, maxDx = -double.infinity;
      var minDy = double.infinity, maxDy = -double.infinity;
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(seconds: 1));
        final m = matrix(t)!;
        minScale = m.storage[0] < minScale ? m.storage[0] : minScale;
        maxScale = m.storage[0] > maxScale ? m.storage[0] : maxScale;
        minDx = m.storage[12] < minDx ? m.storage[12] : minDx;
        maxDx = m.storage[12] > maxDx ? m.storage[12] : maxDx;
        minDy = m.storage[13] < minDy ? m.storage[13] : minDy;
        maxDy = m.storage[13] > maxDy ? m.storage[13] : maxDy;
      }
      if (style == LauncherKenBurnsStyle.panOnly) {
        // Pan-only: constant scale, no breathing zoom.
        expect(maxScale - minScale, lessThan(0.001), reason: '$style scale');
      } else {
        expect(maxScale - minScale, greaterThan(0.05), reason: '$style scale');
      }
      expect(
        (maxDx - minDx) + (maxDy - minDy),
        greaterThan(10),
        reason: '$style offset',
      );
    });
  }

  testWidgets('speed changes real period', (t) async {
    Future<double> scaleAfter(LauncherKenBurnsSpeed s, int secs) async {
      await t.pumpWidget(kb(enabled: false));
      await t.pumpWidget(
        kb(
          style: LauncherKenBurnsStyle.zoomIn,
          speed: s,
          variant: s.index + 10,
        ),
      );
      await t.pump(Duration(seconds: secs));
      return matrix(t)!.storage[0];
    }

    // zoomIn scale rises with t; after 9s standard(18s) is halfway,
    // slow(30s) only 30% -> smaller scale.
    final standard = await scaleAfter(LauncherKenBurnsSpeed.standard, 9);
    final slow = await scaleAfter(LauncherKenBurnsSpeed.slow, 9);
    final gentle = await scaleAfter(LauncherKenBurnsSpeed.gentle, 9);
    expect(standard, greaterThan(gentle));
    expect(gentle, greaterThan(slow));
    // Changing speed mid-flight takes effect.
    await t.pumpWidget(kb(enabled: false));
    await t.pumpWidget(
      kb(
        style: LauncherKenBurnsStyle.zoomIn,
        speed: LauncherKenBurnsSpeed.slow,
      ),
    );
    await t.pump(const Duration(seconds: 3));
    final before = matrix(t)!.storage[0];
    await t.pumpWidget(
      kb(
        style: LauncherKenBurnsStyle.zoomIn,
        speed: LauncherKenBurnsSpeed.standard,
      ),
    );
    await t.pump(const Duration(seconds: 6));
    expect(matrix(t)!.storage[0], greaterThan(before + 0.02));
  });

  testWidgets('lifecycle: pause stops, resume continues, bg enable no run', (
    t,
  ) async {
    await t.pumpWidget(kb());
    await t.pump(const Duration(seconds: 1));
    final m1 = matrix(t)!.clone();
    // inactive (unfocused but visible) keeps moving.
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump(const Duration(seconds: 3));
    expect(matrix(t)!.storage, isNot(equals(m1.storage)));
    final m1b = matrix(t)!.clone();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(seconds: 3));
    expect(matrix(t)!.storage, equals(m1b.storage));
    // Rebuilding/enabling while backgrounded must not restart ticker.
    await t.pumpWidget(kb(enabled: false));
    await t.pumpWidget(kb(enabled: true));
    await t.pump(const Duration(seconds: 3));
    final bg = matrix(t)?.clone();
    await t.pump(const Duration(seconds: 3));
    if (bg != null) expect(matrix(t)!.storage, equals(bg.storage));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(seconds: 1));
    final r1 = matrix(t)!.clone();
    await t.pump(const Duration(seconds: 3));
    expect(matrix(t)!.storage, isNot(equals(r1.storage)));
  });

  testWidgets('tickerMode invisible pauses, visible resumes', (t) async {
    await t.pumpWidget(kb());
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(kb(tickerMode: false));
    await t.pump(const Duration(milliseconds: 100));
    final m1 = matrix(t)!.clone();
    await t.pump(const Duration(seconds: 3));
    expect(matrix(t)!.storage, equals(m1.storage));
    await t.pumpWidget(kb(tickerMode: true));
    await t.pump(const Duration(seconds: 3));
    expect(matrix(t)!.storage, isNot(equals(m1.storage)));
  });

  testWidgets('switch comic (variant+child) restarts, error recovery moves', (
    t,
  ) async {
    await t.pumpWidget(kb(variant: 0));
    await t.pump(const Duration(seconds: 6));
    final oldM = matrix(t)!.clone();
    await t.pumpWidget(
      kb(
        variant: 1,
        child: const ColoredBox(key: ValueKey('cover_b'), color: Colors.blue),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('cover_b')), findsOneWidget);
    // New comic starts near its path start, not old comic's progress.
    final start = CoreReadingKenBurns.transformAt(
      0,
      const Size(400, 300),
      LauncherKenBurnsStyle.auto,
      1,
    );
    expect((matrix(t)!.storage[0] - start.scale).abs(), lessThan(0.05));
    expect(matrix(t)!.storage, isNot(equals(oldM.storage)));
    // Error placeholder child -> recovered cover: animation present/moving.
    await t.pumpWidget(
      kb(
        variant: 1,
        child: const Icon(Icons.broken_image, key: ValueKey('err')),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(
      kb(
        variant: 1,
        child: const ColoredBox(key: ValueKey('cover_ok'), color: Colors.green),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    final e1 = matrix(t)!.clone();
    await t.pump(const Duration(seconds: 3));
    expect(matrix(t)!.storage, isNot(equals(e1.storage)));
    expect(t.takeException(), isNull);
  });

  testWidgets('sweep complete fires only after full sweep, once', (t) async {
    var done = 0;
    await t.pumpWidget(kb(onSweepComplete: () => done++));
    // Mid-sweep (standard auto full-scan = 27s): no switch yet.
    await t.pump(const Duration(seconds: 9));
    expect(done, 0);
    await t.pump(const Duration(seconds: 17));
    expect(done, 0);
    // Past full sweep: fires exactly once, no ping-pong repeat.
    await t.pump(const Duration(seconds: 2));
    expect(done, 1);
    await t.pump(const Duration(seconds: 20));
    expect(done, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets('hidden (TickerMode off) sweep does not fast-forward', (t) async {
    var done = 0;
    await t.pumpWidget(
      kb(
        speed: LauncherKenBurnsSpeed.ultraFast,
        tickerMode: false,
        onSweepComplete: () => done++,
      ),
    );
    // Hidden far longer than the 5s sweep: muted-ticker wall
    // clock must not complete it behind the user's back.
    await t.pump(const Duration(seconds: 20));
    expect(done, 0);
    await t.pumpWidget(
      kb(
        speed: LauncherKenBurnsSpeed.ultraFast,
        tickerMode: true,
        onSweepComplete: () => done++,
      ),
    );
    await t.pump(const Duration(seconds: 2));
    expect(done, 0);
    // ultraFast auto full-scan effective duration 5s x 1.5.
    await t.pump(const Duration(seconds: 6));
    expect(done, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets('dispose leaves no ticker/frame', (t) async {
    await t.pumpWidget(kb());
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(const MaterialApp(home: SizedBox()));
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.hasScheduledFrame, isFalse);
    expect(t.takeException(), isNull);
  });

  test('breathing toggle: config default on, roundtrips, independent', () {
    expect(const LauncherHomeConfig().heroKenBurnsBreathing, isTrue);
    final off = LauncherHomeConfig.fromJson(
      const LauncherHomeConfig(
        heroKenBurns: true,
        heroKenBurnsStyle: LauncherKenBurnsStyle.auto,
        heroKenBurnsBreathing: false,
      ).toJson(),
    );
    expect(off.heroKenBurnsBreathing, isFalse);
    expect(off.heroKenBurnsStyle, LauncherKenBurnsStyle.auto);
    // Old configs without the key default to breathing on.
    final old = LauncherHomeConfig.fromJson(
      const LauncherHomeConfig().toJson()..remove('heroKenBurnsBreathing'),
    );
    expect(old.heroKenBurnsBreathing, isTrue);
  });

  test('breathing off: constant scale, still sweeps, every style', () {
    for (final style in LauncherKenBurnsStyle.values) {
      var minDx = double.infinity, maxDx = -double.infinity;
      var minDy = double.infinity, maxDy = -double.infinity;
      for (var i = 0; i <= 20; i++) {
        final tr = CoreReadingKenBurns.transformAt(
          i / 20,
          const Size(700, 300),
          style,
          1,
          childAspectRatio: 0.7,
          breathing: false,
        );
        expect(tr.scale, closeTo(1.22, 0.0001), reason: '$style');
        minDx = tr.offset.dx < minDx ? tr.offset.dx : minDx;
        maxDx = tr.offset.dx > maxDx ? tr.offset.dx : maxDx;
        minDy = tr.offset.dy < minDy ? tr.offset.dy : minDy;
        maxDy = tr.offset.dy > maxDy ? tr.offset.dy : maxDy;
      }
      expect(
        (maxDx - minDx) + (maxDy - minDy),
        greaterThan(100),
        reason: '$style sweep',
      );
    }
  });

  testWidgets('breathing off widget: scale constant while offset moves', (
    t,
  ) async {
    await t.pumpWidget(kb(breathing: false));
    await t.pump(const Duration(seconds: 1));
    final m1 = matrix(t)!.clone();
    await t.pump(const Duration(seconds: 5));
    final m2 = matrix(t)!;
    expect(m2.storage[0], closeTo(m1.storage[0], 0.0001));
    expect(
      (m2.storage[12] - m1.storage[12]).abs() +
          (m2.storage[13] - m1.storage[13]).abs(),
      greaterThan(5),
    );
  });

  testWidgets('auto sweep: speed setting governs, mid-sweep change applies', (
    t,
  ) async {
    var done = 0;
    // Slow (30s): not done at 10s.
    await t.pumpWidget(
      kb(speed: LauncherKenBurnsSpeed.slow, onSweepComplete: () => done++),
    );
    await t.pump(const Duration(seconds: 10));
    expect(done, 0);
    // Switch to ultraFast mid-sweep: remaining fraction of the
    // new effective duration, not the old slow schedule.
    await t.pumpWidget(
      kb(speed: LauncherKenBurnsSpeed.ultraFast, onSweepComplete: () => done++),
    );
    await t.pump(const Duration(seconds: 7));
    expect(done, 1);
  });

  testWidgets('auto sweep: switching to slow mid-sweep slows completion', (
    t,
  ) async {
    var done = 0;
    await t.pumpWidget(
      kb(speed: LauncherKenBurnsSpeed.ultraFast, onSweepComplete: () => done++),
    );
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(
      kb(speed: LauncherKenBurnsSpeed.slow, onSweepComplete: () => done++),
    );
    // Slow auto full-scan is 45s effective; still running at
    // +10s, done after the remaining fraction elapses.
    await t.pump(const Duration(seconds: 10));
    expect(done, 0);
    await t.pump(const Duration(seconds: 35));
    expect(done, 1);
  });

  test('multi-cover config default off, count 2, roundtrip clamp', () {
    const c = LauncherHomeConfig();
    expect(c.heroMultiCover, isFalse);
    expect(c.heroMultiCoverCount, 2);
    final back = LauncherHomeConfig.fromJson(
      c.copyWith(heroMultiCover: true, heroMultiCoverCount: 9).toJson(),
    );
    expect(back.heroMultiCover, isTrue);
    expect(back.heroMultiCoverCount, 3);
  });

  test('coverage targets: every path hits all fx/fy extremes', () {
    for (final style in LauncherKenBurnsStyle.values) {
      for (var v = 0; v < 6; v++) {
        for (final breathing in [true, false]) {
          final path = CoreReadingKenBurns.pathFor(
            style,
            v,
            breathing: breathing,
          );
          final fxs = path.map((k) => k.fx);
          final fys = path.map((k) => k.fy);
          expect(fxs.reduce((a, b) => a < b ? a : b), -1.0, reason: '$style');
          expect(fxs.reduce((a, b) => a > b ? a : b), 1.0, reason: '$style');
          expect(fys.reduce((a, b) => a < b ? a : b), -1.0, reason: '$style');
          expect(fys.reduce((a, b) => a > b ? a : b), 1.0, reason: '$style');
        }
      }
    }
    // Multi-cover has its own gentle monotonic trajectory
    // (2026-12-23): at handoffStart its scale is inside the
    // capped multi range; single-cover path is unchanged.
    const size = Size(700, 400);
    final hs = MultiCoverKenBurns.handoffStartFor(0.72);
    final m = MultiCoverKenBurns.transformAt(
      hs,
      size,
      0.72,
      style: LauncherKenBurnsStyle.panLeft,
    );
    final end = CoreReadingKenBurns.transformAt(
      1,
      const Size(700 * 0.72, 520),
      LauncherKenBurnsStyle.panLeft,
      0,
    );
    final range = MultiCoverKenBurns.zoomRangeFor(size, 0.72);
    expect(m.scale, inInclusiveRange(range.min, range.max));
    expect(range.max, lessThanOrEqualTo(1.45));
    expect(end.scale, inInclusiveRange(1.02, 1.55)); // single unchanged
  });

  test('multi-cover gentle monotonic styles, handoff continuous', () {
    const size = Size(700, 400);
    for (final f in [0.72, 0.60]) {
      expect(f, inInclusiveRange(0.60, 0.75));
      // Before handoff: dedicated multi trajectory, scale
      // inside the capped range for every style; focal centre
      // drifts monotonically (no serpentine reversal) and
      // variant does not mirror direction.
      final hs = MultiCoverKenBurns.handoffStartFor(f);
      final range = MultiCoverKenBurns.zoomRangeFor(size, f);
      for (final style in LauncherKenBurnsStyle.values) {
        final m = MultiCoverKenBurns.transformAt(
          0.4,
          size,
          f,
          style: style,
          variant: 2,
          nextVariant: 3,
          mainAspect: 0.7,
          nextAspect: 0.7,
          providerCount: f >= 0.72 ? 3 : 4,
        );
        expect(
          m.scale,
          inInclusiveRange(range.min, range.max),
          reason: '$style',
        );
      }
      // Monotonic centre drift, same for every variant.
      for (final variant in [0, 1, 2, 3]) {
        var prev = double.negativeInfinity;
        for (var i = 0; i <= 20; i++) {
          final tr = MultiCoverKenBurns.transformAt(
            hs * i / 20,
            size,
            f,
            variant: variant,
            nextVariant: variant + 1,
            mainAspect: 0.7,
            nextAspect: 0.7,
            providerCount: f >= 0.72 ? 3 : 4,
          );
          final center = tr.offset.dx + tr.scale * 700 * f / 2;
          expect(
            center,
            greaterThanOrEqualTo(prev - 0.001),
            reason: 'variant $variant i=$i',
          );
          prev = center;
        }
      }
      // Styles are NOT one fixed left-to-right track: zoom and
      // pan styles differ in scale/dy at the same t.
      final zoom = MultiCoverKenBurns.transformAt(
        0.5,
        size,
        f,
        style: LauncherKenBurnsStyle.zoomIn,
      );
      final pan = MultiCoverKenBurns.transformAt(
        0.5,
        size,
        f,
        style: LauncherKenBurnsStyle.panDown,
      );
      expect(
        (zoom.scale - pan.scale).abs() + (zoom.offset.dy - pan.offset.dy).abs(),
        greaterThan(0.05),
      );
      // Breathing off: constant scale, still sweeps.
      final nb0 = MultiCoverKenBurns.transformAt(
        0.1,
        size,
        f,
        breathing: false,
      );
      final nb1 = MultiCoverKenBurns.transformAt(
        0.6,
        size,
        f,
        breathing: false,
      );
      expect(nb1.scale, closeTo(nb0.scale, 0.001));
      expect((nb1.offset - nb0.offset).distance, greaterThan(5));
      // Handoff end frame == next comic start frame: next tile
      // screen left at t=1 equals main tile left at t=0 of next.
      final end = MultiCoverKenBurns.transformAt(
        1,
        size,
        f,
        style: LauncherKenBurnsStyle.auto,
        variant: 2,
        nextVariant: 3,
      );
      final nextStart = MultiCoverKenBurns.transformAt(
        0,
        size,
        f,
        style: LauncherKenBurnsStyle.auto,
        variant: 3,
        nextVariant: 4,
      );
      final tileW = 700 * f;
      expect(end.scale, closeTo(nextStart.scale, 0.001));
      expect(
        end.offset.dx + end.scale * tileW,
        closeTo(nextStart.offset.dx, 0.001),
      );
      expect(end.offset.dy, closeTo(nextStart.offset.dy, 0.001));
      // No blank left edge at any sampled t.
      for (var i = 0; i <= 20; i++) {
        final tr = MultiCoverKenBurns.transformAt(
          i / 20,
          size,
          f,
          variant: 1,
          nextVariant: 2,
        );
        expect(tr.offset.dx, lessThanOrEqualTo(1), reason: 't=${i / 20}');
        expect(tr.offset.dy, lessThanOrEqualTo(1), reason: 't=${i / 20}');
      }
    }
  });

  testWidgets('multi-cover canvas sweeps and completes once', (t) async {
    var done = 0;
    // 1x1 transparent png
    final img = MemoryImage(
      Uri.parse(
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
      ).data!.contentAsBytes(),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 400,
            child: MultiCoverKenBurns(
              enabled: true,
              providers: [img, img, img],
              speed: LauncherKenBurnsSpeed.ultraFast,
              onSweepComplete: () { done++; return true; },
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('multi_cover_tile_0')), findsOneWidget);
    expect(find.byKey(const ValueKey('multi_cover_tile_2')), findsOneWidget);
    double dx() => t
        .widget<Transform>(
          find.byKey(const ValueKey('multi_cover_ken_burns_transform')),
        )
        .transform
        .getTranslation()
        .x;
    final start = dx();
    await t.pump(const Duration(seconds: 3));
    expect(
      (dx() - start).abs(),
      greaterThan(8),
    ); // gentle monotonic motion pre-handoff
    expect(done, 0);
    // Track model: ultraFast auto = one cover per 5s at
    // constant velocity; advance exactly at the phase wrap.
    await t.pump(const Duration(seconds: 1));
    expect(done, 0);
    await t.pump(const Duration(milliseconds: 1500));
    expect(done, 1);
    // After wrap the band restarted from phase ~0 (providers
    // shift in the real carousel); no handoff offset remains.
    expect(dx(), greaterThan(-150));
  });

  testWidgets('multi-cover tiles not rebuilt per frame, raster isolated', (
    t,
  ) async {
    final img = MemoryImage(
      Uri.parse(
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
      ).data!.contentAsBytes(),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 700,
            height: 400,
            child: MultiCoverKenBurns(
              enabled: true,
              providers: [img, img, img],
              speed: LauncherKenBurnsSpeed.ultraFast,
              cacheWidth: 0, // must clamp, never assert
              onSweepComplete: () => true,
            ),
          ),
        ),
      ),
    );
    expect(t.takeException(), isNull);
    final imageBefore = t.widget<Image>(
      find
          .descendant(
            of: find.byKey(const ValueKey('multi_cover_tile_1')),
            matching: find.byType(Image),
          )
          .first,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('multi_cover_ken_burns_transform')),
        matching: find.byType(RepaintBoundary),
      ),
      findsOneWidget,
    );
    await t.pump(const Duration(seconds: 2));
    // Composite layers rebuild only Transform wrappers per
    // frame; the Image widgets themselves are cached outside
    // the frame builder (no re-decode / re-layout per frame).
    expect(
      identical(
        imageBefore,
        t.widget<Image>(
          find
              .descendant(
                of: find.byKey(const ValueKey('multi_cover_tile_1')),
                matching: find.byType(Image),
              )
              .first,
        ),
      ),
      isTrue,
    );
    expect(CoreReadingKenBurns.decodeWidthFor(Size.zero, 0), greaterThan(0));
  });

  test('full-cover scan: visible rect union covers whole cover', () {
    // Portrait cover in wide hero: the complaint was only the
    // middle slice was ever shown, then zoom to next middle.
    const size = Size(700, 300);
    const aspect = 0.7;
    Set<int> coveredCells(Rect Function(double t) visibleFraction) {
      final cells = <int>{};
      for (var i = 0; i <= 400; i++) {
        final r = visibleFraction(i / 400);
        for (var gy = 0; gy < 12; gy++) {
          for (var gx = 0; gx < 12; gx++) {
            final cx = (gx + 0.5) / 12, cy = (gy + 0.5) / 12;
            if (cx >= r.left &&
                cx <= r.right &&
                cy >= r.top &&
                cy <= r.bottom) {
              cells.add(gy * 12 + gx);
            }
          }
        }
      }
      return cells;
    }

    Rect fractionOf(Rect imageScreen) {
      final vis = imageScreen.intersect(Offset.zero & size);
      return Rect.fromLTRB(
        (vis.left - imageScreen.left) / imageScreen.width,
        (vis.top - imageScreen.top) / imageScreen.height,
        (vis.right - imageScreen.left) / imageScreen.width,
        (vis.bottom - imageScreen.top) / imageScreen.height,
      );
    }

    for (final breathing in [true, false]) {
      for (final (style, variant) in [
        (LauncherKenBurnsStyle.auto, 0),
        (LauncherKenBurnsStyle.auto, 1),
        (LauncherKenBurnsStyle.auto, 2),
        (LauncherKenBurnsStyle.auto, 3),
        (LauncherKenBurnsStyle.panOnly, 0),
        (LauncherKenBurnsStyle.panOnly, 1),
      ]) {
        // Single cover.
        final child = CoreReadingKenBurns.childSizeFor(size, aspect);
        final single = coveredCells((t) {
          final tr = CoreReadingKenBurns.transformAt(
            t,
            size,
            style,
            variant,
            childAspectRatio: aspect,
            breathing: breathing,
          );
          final center = Offset(size.width / 2, size.height / 2) + tr.offset;
          return fractionOf(
            Rect.fromCenter(
              center: center,
              width: child.width * tr.scale,
              height: child.height * tr.scale,
            ),
          );
        });
        expect(
          single.length,
          144,
          reason:
              'single $style v$variant breathing=$breathing '
              'missing=${[for (var i = 0; i < 144; i++)
                if (!single.contains(i)) i]}',
        );
        // Multi-cover main tile (coverage phase t in 0..handoffStart).
        const tileFraction = 0.72;
        final tile = Size(size.width * tileFraction, size.height * 1.3);
        final tileChild = CoreReadingKenBurns.childSizeFor(tile, aspect);
        final multi = coveredCells((u) {
          final tr = MultiCoverKenBurns.transformAt(
            u * MultiCoverKenBurns.handoffStartFor(tileFraction),
            size,
            tileFraction,
            style: style,
            variant: variant,
            nextVariant: variant + 1,
            breathing: breathing,
            mainAspect: aspect,
            nextAspect: aspect,
          );
          final center = Offset(
            tr.offset.dx + tr.scale * tile.width / 2,
            tr.offset.dy + tr.scale * tile.height / 2,
          );
          return fractionOf(
            Rect.fromCenter(
              center: center,
              width: tileChild.width * tr.scale,
              height: tileChild.height * tr.scale,
            ),
          );
        });
        // Multi-cover intentionally does NOT serpentine-scan
        // the whole cover (2026-12-23): gentle monotonic drift
        // covers a substantial subset, never the full grid.
        expect(
          multi.length,
          greaterThan(40),
          reason: 'multi $style v$variant breathing=$breathing',
        );
        expect(
          multi.length,
          lessThan(144),
          reason: 'multi $style v$variant breathing=$breathing',
        );
      }
    }
  });

  test('quantified coverage: full path complete, fixed tick partial', () {
    const size = Size(700, 300);
    for (final breathing in [true, false]) {
      for (final style in [
        LauncherKenBurnsStyle.auto,
        LauncherKenBurnsStyle.panOnly,
      ]) {
        final full = CoreReadingKenBurns.coverageAt(
          size: size,
          style: style,
          breathing: breathing,
          childAspectRatio: 0.7,
        );
        // True union area (not grid-centre hits): >=0.99,
        // honestly below 1.0 at the safety-clamped edges.
        expect(
          full.coverageRatio,
          greaterThanOrEqualTo(0.99),
          reason: '$style $breathing',
        );
        expect(full.horizontalCoverage, greaterThan(0.99));
        expect(full.verticalCoverage, greaterThan(0.99));
        expect(
          full.uncoveredRegions.length,
          lessThanOrEqualTo(4),
          reason: '$style $breathing uncovered=${full.uncoveredRegions}',
        );
        expect(full.coverageCompleted, isTrue);
      }
    }
    // Fixed 6s interval with slow auto (45s path): coverage is
    // honestly partial at the tick, not faked complete; the
    // same 6s at ultraFast (7.5s path) covers strictly more.
    // Speed changes path progress only, never the interval.
    final slowAtTick = CoreReadingKenBurns.coverageForElapsed(
      elapsed: const Duration(seconds: 6),
      size: size,
      speed: LauncherKenBurnsSpeed.slow,
      childAspectRatio: 0.7,
    );
    final fastAtTick = CoreReadingKenBurns.coverageForElapsed(
      elapsed: const Duration(seconds: 6),
      size: size,
      speed: LauncherKenBurnsSpeed.ultraFast,
      childAspectRatio: 0.7,
    );
    expect(slowAtTick.coverageCompleted, isFalse);
    expect(slowAtTick.uncoveredRegions, isNotEmpty);
    expect(fastAtTick.coverageRatio, greaterThan(slowAtTick.coverageRatio));
    expect(
      CoreReadingKenBurns.progressForElapsed(
        const Duration(seconds: 6),
        LauncherKenBurnsStyle.auto,
        LauncherKenBurnsSpeed.slow,
      ),
      closeTo(6 / 45, 0.001),
    );
    // Path geometry is speed-invariant: same t, same camera.
    final cam = CoreReadingKenBurns.cameraAt(
      0.5,
      size,
      LauncherKenBurnsStyle.auto,
      0,
      childAspectRatio: 0.7,
    );
    final rect = CoreReadingKenBurns.visibleCoverRectAt(
      0.5,
      size,
      LauncherKenBurnsStyle.auto,
      0,
      childAspectRatio: 0.7,
    );
    expect(cam.zoom, inInclusiveRange(1.02, 1.55));
    expect(rect.contains(Offset(cam.x, cam.y)), isTrue);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(1));
  });

  test('fullScan: every style truly covers, handoff capped', () {
    const size = Size(700, 300);
    for (final style in LauncherKenBurnsStyle.values) {
      for (final breathing in [true, false]) {
        final cov = CoreReadingKenBurns.coverageAt(
          size: size,
          style: style,
          breathing: breathing,
          childAspectRatio: 0.7,
          fullScan: true,
        );
        expect(
          cov.coverageRatio,
          greaterThanOrEqualTo(0.99),
          reason: '$style breathing=$breathing ratio=${cov.coverageRatio}',
        );
        expect(cov.coverageCompleted, isTrue, reason: '$style $breathing');
      }
      // Full-scan duration is the 1.5x serpentine duration.
      expect(
        CoreReadingKenBurns.sweepDuration(
          style,
          LauncherKenBurnsSpeed.standard,
          fullScan: true,
        ),
        const Duration(seconds: 27),
      );
    }
    // Default 6s interval + auto/standard: natural handoff
    // ~7.4s must cap to land before the next tick (<=6s).
    final capped = MultiCoverKenBurns.handoffDuration(
      LauncherKenBurnsStyle.auto,
      LauncherKenBurnsSpeed.standard,
      0.72,
      fullScan: true,
      cap: const Duration(seconds: 6),
    );
    expect(capped, lessThanOrEqualTo(const Duration(seconds: 6)));
    expect(capped.inMilliseconds, 4800);
    // Slow speed cannot stretch it past the interval either.
    expect(
      MultiCoverKenBurns.handoffDuration(
        LauncherKenBurnsStyle.auto,
        LauncherKenBurnsSpeed.slow,
        0.72,
        fullScan: true,
        cap: const Duration(seconds: 6),
      ),
      capped,
    );
  });

  test('unified timeline: speed governs coverage AND handoff', () {
    for (final style in LauncherKenBurnsStyle.values) {
      for (final speed in LauncherKenBurnsSpeed.values) {
        // Coverage = full single-cover duration at this speed,
        // never compressed to fit the handoff.
        expect(
          MultiCoverKenBurns.coverageDuration(style, speed),
          CoreReadingKenBurns.sweepDuration(style, speed),
        );
        final h72 = MultiCoverKenBurns.handoffDuration(style, speed, 0.72);
        final h60 = MultiCoverKenBurns.handoffDuration(style, speed, 0.60);
        // Handoff path longer (wider tile) takes longer at the
        // same speed; slower speed takes proportionally longer.
        expect(h72, greaterThan(h60));
        expect(
          MultiCoverKenBurns.timelineDuration(style, speed, 0.72),
          MultiCoverKenBurns.coverageDuration(style, speed) + h72,
        );
      }
      final slow = MultiCoverKenBurns.handoffDuration(
        style,
        LauncherKenBurnsSpeed.slow,
        0.72,
      );
      final fast = MultiCoverKenBurns.handoffDuration(
        style,
        LauncherKenBurnsSpeed.ultraFast,
        0.72,
      );
      expect(slow.inMilliseconds / fast.inMilliseconds, closeTo(6, 0.01));
    }
    // Concrete: auto+slow = 45s coverage + ~12.3s handoff.
    expect(
      MultiCoverKenBurns.coverageDuration(
        LauncherKenBurnsStyle.auto,
        LauncherKenBurnsSpeed.slow,
      ),
      const Duration(seconds: 45),
    );
    expect(
      MultiCoverKenBurns.handoffDuration(
        LauncherKenBurnsStyle.auto,
        LauncherKenBurnsSpeed.slow,
        0.72,
      ).inMilliseconds,
      closeTo(12312, 2),
    );
  });

  test('dynamic zoom: wide composite, mid, close detail, no blank', () {
    const size = Size(700, 300);
    final r72 = MultiCoverKenBurns.zoomRangeFor(size, 0.72, providerCount: 3);
    final r60 = MultiCoverKenBurns.zoomRangeFor(size, 0.60, providerCount: 4);
    expect(r72.min, lessThan(1.0)); // wide: composite visible
    // Close end capped: multi is a wide canvas, not close-up.
    expect(r72.max, lessThanOrEqualTo(1.45));
    expect(r60.max, greaterThanOrEqualTo(r72.max));
    // Only main+next (no following): wide end must rise so the
    // handoff end state cannot expose blank right edge.
    final r2 = MultiCoverKenBurns.zoomRangeFor(size, 0.72, providerCount: 2);
    expect(r2.min, greaterThan(1.3));
    // Auto starts wide, zooms to detail mid-scan, returns wide.
    double scaleAt(double t, LauncherKenBurnsStyle style) =>
        MultiCoverKenBurns.transformAt(
          t,
          size,
          0.72,
          style: style,
          mainAspect: 0.7,
          nextAspect: 0.7,
        ).scale;
    final hs = MultiCoverKenBurns.handoffStartFor(0.72);
    expect(scaleAt(0, LauncherKenBurnsStyle.auto), lessThan(1.0)); // wide start
    // Mild breathing: mid-scan scale rises only gently.
    expect(
      scaleAt(hs * 0.5, LauncherKenBurnsStyle.auto),
      greaterThan(r72.min + 0.1),
    );
    expect(
      scaleAt(hs * 0.5, LauncherKenBurnsStyle.auto),
      lessThan(r72.min + 0.45),
    );
    expect(scaleAt(hs, LauncherKenBurnsStyle.zoomIn), lessThanOrEqualTo(1.45));
    // Painted canvas (tiles + child overflow) covers viewport
    // at every sampled t, aspects, fractions, styles.
    for (final (f, n) in [(0.72, 3), (0.60, 4)]) {
      for (final aspect in [0.7, 1.0, 1.6]) {
        final tile = Size(size.width * f, size.height * 1.3);
        final child = CoreReadingKenBurns.childSizeFor(tile, aspect);
        final extraX = (child.width - tile.width) / 2;
        final extraY = (child.height - tile.height) / 2;
        for (final style in [
          LauncherKenBurnsStyle.auto,
          LauncherKenBurnsStyle.zoomIn,
          LauncherKenBurnsStyle.panDown,
          LauncherKenBurnsStyle.panOnly,
        ]) {
          for (var i = 0; i <= 40; i++) {
            final tr = MultiCoverKenBurns.transformAt(
              i / 40,
              size,
              f,
              style: style,
              variant: 1,
              nextVariant: 2,
              mainAspect: aspect,
              nextAspect: aspect,
              providerCount: n,
            );
            final left = tr.offset.dx - extraX * tr.scale;
            final right = tr.offset.dx + tr.scale * (n * tile.width + extraX);
            final top = tr.offset.dy - extraY * tr.scale;
            final bottom = tr.offset.dy + tr.scale * (tile.height + extraY);
            expect(
              left,
              lessThanOrEqualTo(1.5),
              reason: 'f$f a$aspect $style t${i / 40} left',
            );
            expect(
              right,
              greaterThanOrEqualTo(size.width - 1.5),
              reason: 'f$f a$aspect $style t${i / 40} right',
            );
            expect(
              top,
              lessThanOrEqualTo(1.5),
              reason: 'f$f a$aspect $style t${i / 40} top',
            );
            expect(
              bottom,
              greaterThanOrEqualTo(size.height - 1.5),
              reason: 'f$f a$aspect $style t${i / 40} bottom',
            );
          }
        }
      }
    }
  });

  testWidgets('speed change mid-track rescales remaining phase', (t) async {
    var done = 0;
    final img = MemoryImage(
      Uri.parse(
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
      ).data!.contentAsBytes(),
    );
    Widget w(LauncherKenBurnsSpeed speed) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 700,
          height: 400,
          child: MultiCoverKenBurns(
            enabled: true,
            providers: [img, img, img],
            speed: speed,
            onSweepComplete: () { done++; return true; },
          ),
        ),
      ),
    );
    await t.pumpWidget(w(LauncherKenBurnsSpeed.ultraFast));
    // Track phase 4/5 at 4s (ultraFast period 5s).
    await t.pump(const Duration(seconds: 4));
    expect(done, 0);
    await t.pumpWidget(w(LauncherKenBurnsSpeed.slow));
    // Remaining phase 1/5 rescaled to slow period 30s = 6s:
    // speed change never restarts the track.
    await t.pump(const Duration(seconds: 5));
    expect(done, 0);
    await t.pump(const Duration(seconds: 2));
    expect(done, 1);
  });

  testWidgets('fixed interval: title lead fires, advance at cycle end', (
    t,
  ) async {
    var done = 0;
    var coverage = 0;
    final img = MemoryImage(
      Uri.parse(
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
      ).data!.contentAsBytes(),
    );
    Widget w(int signal) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 700,
          height: 400,
          child: MultiCoverKenBurns(
            enabled: true,
            providers: [img, img, img],
            speed: LauncherKenBurnsSpeed.ultraFast,
            autoHandoff: false,
            handoffSignal: signal,
            onCoverageComplete: () {
              coverage++;
              return false; // manual: coverage never drives advance
            },
            onSweepComplete: () { done++; return true; },
          ),
        ),
      ),
    );
    await t.pumpWidget(w(0));
    // Benchmark C cycle (ultraFast period 5s): coverage
    // 1.0s (20%), title lead fires at handoff start before
    // any slide, slide completes exactly at the cycle
    // end. The legacy fixed signal no longer interrupts
    // the cycle mid-way.
    await t.pump(const Duration(milliseconds: 900));
    expect(coverage, 0); // still in coverage
    expect(done, 0);
    await t.pump(const Duration(milliseconds: 200)); // t=1.1s, lead began
    expect(coverage, 1);
    expect(done, 0);
    await t.pumpWidget(w(1)); // legacy signal: no interruption
    await t.pump(const Duration(seconds: 1));
    expect(done, 0);
    await t.pump(const Duration(seconds: 3)); // past 5s cycle end
    expect(done, 1);
  });
}
