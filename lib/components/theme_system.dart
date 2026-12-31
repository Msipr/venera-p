import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/components/custom_icon.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/theme_system.dart';

/// Never let corrupt persisted theme prefs brick startup: any
/// unexpected shape/error falls back to the original standard theme.
ThemeSystemConfig parseThemeSystemConfigSafely(dynamic raw) {
  try {
    return ThemeSystemConfig.parse(raw);
  } catch (_) {
    return ThemeSystemConfig();
  }
}

ThemeSystemConfig loadThemeSystemConfig() {
  try {
    return parseThemeSystemConfigSafely(appdata.settings[themeSystemPrefsKey]);
  } catch (_) {
    return ThemeSystemConfig();
  }
}

const themeCustomFontFamily = 'VeneraThemeCustomFont';
String? _loadedFontPath;

/// Loads the imported font file so it truly renders; safe to call
/// repeatedly. Returns the family name when available.
Future<String?> ensureThemeFontLoaded() async {
  final path = loadThemeSystemConfig().customFontPath;
  if (path == null || !File(path).existsSync()) return null;
  if (_loadedFontPath == path) return themeCustomFontFamily;
  try {
    final bytes = await File(path).readAsBytes();
    final loader = FontLoader(themeCustomFontFamily)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
    _loadedFontPath = path;
    return themeCustomFontFamily;
  } catch (_) {
    return null;
  }
}

void saveThemeSystemConfig(ThemeSystemConfig config) {
  appdata.settings[themeSystemPrefsKey] = config.toMap();
  appdata.saveData(false);
}

ResolvedTheme resolveThemeSystem([DateTime? now]) =>
    loadThemeSystemConfig().resolve(now);

/// Holiday icon set for main navigation (index-stable pane items).
({IconData icon, IconData active})? holidayNavIcon(
  HolidayTheme holiday,
  int index,
) {
  return switch (holiday) {
    HolidayTheme.christmas => switch (index) {
      0 => (icon: Icons.park_outlined, active: Icons.park),
      1 => (icon: Icons.card_giftcard_outlined, active: Icons.card_giftcard),
      2 => (icon: Icons.ac_unit_outlined, active: Icons.ac_unit),
      3 => (icon: Icons.star_border, active: Icons.star),
      4 => (icon: Icons.celebration_outlined, active: Icons.celebration),
      _ => null,
    },
    HolidayTheme.halloween => switch (index) {
      0 => (icon: Icons.home_outlined, active: Icons.castle),
      1 => (icon: Icons.favorite_border, active: Icons.favorite),
      2 => (icon: Icons.nightlight_outlined, active: Icons.nightlight),
      3 => (icon: Icons.visibility_outlined, active: Icons.visibility),
      4 => (icon: Icons.bug_report_outlined, active: Icons.bug_report),
      _ => null,
    },
    HolidayTheme.newYear => switch (index) {
      0 => (icon: Icons.celebration_outlined, active: Icons.celebration),
      1 => (icon: Icons.card_giftcard_outlined, active: Icons.card_giftcard),
      2 => (icon: Icons.schedule_outlined, active: Icons.schedule),
      3 => (icon: Icons.auto_awesome_outlined, active: Icons.auto_awesome),
      4 => (
        icon: Icons.local_fire_department_outlined,
        active: Icons.local_fire_department,
      ),
      _ => null,
    },
    HolidayTheme.none => null,
  };
}

class ThemeBackgroundLayer extends StatelessWidget {
  const ThemeBackgroundLayer({super.key, this.pageId, required this.child});
  final String? pageId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final config = loadThemeSystemConfig();
    final bg = config.backgroundForPage(pageId);
    final resolved = config.resolve();
    final path = bg.path;
    final isVideo =
        path != null &&
        (path.toLowerCase().endsWith('.mp4') ||
            path.toLowerCase().endsWith('.webm'));
    return Stack(
      fit: StackFit.expand,
      children: [
        if (path != null && !isVideo && File(path).existsSync())
          Opacity(
            opacity: bg.opacity.clamp(0.0, 1.0),
            child: Image.file(
              File(path),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        if (path != null && bg.blur > 0)
          BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: bg.blur, sigmaY: bg.blur),
            child: const SizedBox.expand(),
          ),
        // Wallpaper layers: extra image/GIF layers composited over
        // the base background, cover-cropped, fading opacity.
        for (var i = 0; i < config.extraBackgroundPaths.length; i++)
          if (File(config.extraBackgroundPaths[i]).existsSync())
            Opacity(
              opacity: (0.55 - i * 0.12).clamp(0.15, 0.55),
              child: Image.file(
                File(config.extraBackgroundPaths[i]),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
        if (config.gradientOverlay)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(resolved.colors.primary).withValues(alpha: 0.18),
                    Colors.transparent,
                    Color(resolved.colors.background).withValues(alpha: 0.22),
                  ],
                ),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        child,
        if (config.dynamicEffects && resolved.isHoliday)
          Positioned.fill(
            child: IgnorePointer(
              child: HolidayDynamicOverlay(holiday: resolved.holiday),
            ),
          ),
      ],
    );
  }
}

/// Lightweight falling particles: snow (christmas), embers/leaves
/// (halloween), sparks (new year). Only built when dynamic enabled.
class HolidayDynamicOverlay extends StatefulWidget {
  const HolidayDynamicOverlay({super.key, required this.holiday});
  final HolidayTheme holiday;
  @override
  State<HolidayDynamicOverlay> createState() => _HolidayDynamicOverlayState();
}

class _HolidayDynamicOverlayState extends State<HolidayDynamicOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  )..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = switch (widget.holiday) {
      HolidayTheme.christmas => Colors.white,
      HolidayTheme.halloween => Colors.orange,
      HolidayTheme.newYear => Colors.amber,
      HolidayTheme.none => Colors.transparent,
    };
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) =>
          CustomPaint(painter: _ParticlePainter(_c.value, color)),
    );
  }
}

class _ParticlePainter extends CustomPainter {
  _ParticlePainter(this.t, this.color);
  final double t;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color.withValues(alpha: 0.55);
    final rng = math.Random(42);
    for (var i = 0; i < 60; i++) {
      final seedX = rng.nextDouble();
      final speed = 0.5 + rng.nextDouble();
      final radius = 1.5 + rng.nextDouble() * 2.5;
      final y = ((rng.nextDouble() + t * speed) % 1.0) * size.height;
      final x = (seedX + math.sin((t * 6.28) + i) * 0.01) * size.width;
      canvas.drawCircle(Offset(x, y), radius, paint);
    }
  }

  @override
  bool shouldRepaint(_ParticlePainter old) => old.t != t;
}

/// E-ink preset or system reduce-motion: loading/Ken Burns style
/// animations must stay static.
bool themeReduceMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ||
    loadThemeSystemConfig().preset == ThemePreset.eink;

bool _loadingImageRenderable(ThemeSystemConfig cfg) =>
    cfg.loadingImagePaths.any((p) => File(p).existsSync());

bool _loadingIconRenderable() =>
    customIconSpecRenderable(loadCustomIconsConfig().specFor('loading'));

/// True when a custom loading display (image and/or icon, per
/// [ThemeSystemConfig.loadingDisplayMode]) should replace the
/// default loading placeholder in detail/reader loading. Missing
/// files do not count, so the original placeholder survives.
bool hasThemeLoadingDisplay() {
  final cfg = loadThemeSystemConfig();
  final hasImage = _loadingImageRenderable(cfg);
  final hasIcon = _loadingIconRenderable();
  // Cross-mode fallback: an imported loading icon must show
  // even if display mode still says image (and vice versa).
  return hasImage || hasIcon;
}

/// Animated centered custom loading icon (Icon Studio `loading`
/// slot: PNG/emoji/Material/SVG, transparent PNG preserved).
/// Static under e-ink/reduce-motion; visual size capped at 160
/// regardless of icon style scale.
class ThemeLoadingIcon extends StatefulWidget {
  const ThemeLoadingIcon({super.key, this.config});
  final ThemeSystemConfig? config;
  @override
  State<ThemeLoadingIcon> createState() => _ThemeLoadingIconState();
}

class _ThemeLoadingIconState extends State<ThemeLoadingIcon>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  ThemeSystemConfig get _config => widget.config ?? loadThemeSystemConfig();

  void _syncAnimation() {
    final animate =
        _config.loadingIconAnimation != LoadingIconAnimation.none &&
        !(mounted && themeReduceMotion(context)) &&
        TickerMode.valuesOf(context).enabled;
    if (animate) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  void _onSettings() {
    if (mounted) setState(_syncAnimation);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    appdata.settings.addListener(_onSettings);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(ThemeLoadingIcon old) {
    super.didUpdateWidget(old);
    _syncAnimation();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncAnimation();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_onSettings);
    WidgetsBinding.instance.removeObserver(this);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _config;
    final icon = SizedBox(
      width: 160,
      height: 160,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: CustomSlotIcon(
          slot: 'loading',
          fallback: Icons.hourglass_empty,
          size: cfg.loadingIconSize.clamp(24.0, 160.0),
        ),
      ),
    );
    if (cfg.loadingIconAnimation == LoadingIconAnimation.none ||
        themeReduceMotion(context)) {
      return icon;
    }
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final t = _c.value;
        return switch (cfg.loadingIconAnimation) {
          LoadingIconAnimation.spin => Transform.rotate(
            angle: t * 6.283185307179586,
            child: child,
          ),
          LoadingIconAnimation.pulse => Transform.scale(
            scale: 0.9 + 0.2 * (0.5 - 0.5 * math.cos(t * 6.283185307179586)),
            child: child,
          ),
          LoadingIconAnimation.bounce => Transform.translate(
            offset: Offset(0, -10 * math.sin(t * 3.141592653589793).abs()),
            child: child,
          ),
          LoadingIconAnimation.none => child!,
        };
      },
      child: icon,
    );
  }
}

/// Custom loading display: full image background and/or a small
/// centered custom icon; falls back to spinner when neither set.
/// Exactly one progress indicator is shown (determinate when
/// [progressValue] is provided); static under e-ink/reduce-motion.
class ThemeLoadingCarousel extends StatefulWidget {
  const ThemeLoadingCarousel({
    super.key,
    this.size = 160,
    this.fullscreen = false,
    this.progressValue,
  });
  final double size;

  /// Fill available area, zoom+crop (BoxFit.cover), never stretch.
  final bool fullscreen;

  /// Determinate progress 0–1 when known (reader page load).
  final double? progressValue;
  @override
  State<ThemeLoadingCarousel> createState() => _ThemeLoadingCarouselState();
}

class _ThemeLoadingCarouselState extends State<ThemeLoadingCarousel>
    with WidgetsBindingObserver {
  int _index = 0;
  Timer? _timer;
  bool _resumed = true;

  ThemeSystemConfig get _config => loadThemeSystemConfig();

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    final cfg = _config;
    final paths = cfg.loadingImagePaths.where((p) => File(p).existsSync());
    if (!_resumed ||
        paths.length <= 1 ||
        (mounted && themeReduceMotion(context)) ||
        (mounted && !TickerMode.valuesOf(context).enabled)) {
      return;
    }
    _timer = Timer.periodic(Duration(milliseconds: cfg.loadingIntervalMs), (_) {
      if (mounted) {
        setState(() => _index = _config.nextLoadingIndex(_index));
      }
    });
  }

  void _onSettings() {
    if (mounted) setState(_syncTimer);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    appdata.settings.addListener(_onSettings);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _syncTimer();
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_onSettings);
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _config;
    final mode = cfg.loadingDisplayMode;
    // First renderable image at/after the carousel index.
    String? path;
    for (var i = 0; i < cfg.loadingImagePaths.length; i++) {
      final candidate =
          cfg.loadingImagePaths[(_index + i) % cfg.loadingImagePaths.length];
      if (File(candidate).existsSync()) {
        path = candidate;
        break;
      }
    }
    final iconRenderable = _loadingIconRenderable();
    final showImage =
        path != null && (mode != LoadingDisplayMode.icon || !iconRenderable);
    final showIcon =
        iconRenderable && (mode != LoadingDisplayMode.image || path == null);
    final reduce = themeReduceMotion(context);
    final progress = reduce
        ? const Icon(Icons.hourglass_empty, size: 28)
        : SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 3,
              value: widget.progressValue?.clamp(0.0, 1.0),
            ),
          );
    if (!showImage && !showIcon) {
      return widget.fullscreen ? Center(child: progress) : progress;
    }
    final center = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showIcon) ThemeLoadingIcon(config: cfg),
        if (showIcon) const SizedBox(height: 16),
        progress,
      ],
    );
    if (widget.fullscreen) {
      return Stack(
        fit: StackFit.expand,
        children: [
          if (showImage)
            Image.file(
              File(path),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          Center(child: center),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showImage)
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.file(
              File(path),
              width: widget.size,
              height: widget.size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        if (showImage) const SizedBox(height: 12),
        center,
      ],
    );
  }
}

ComicAppearance? comicAppearanceOf(String sourceKey, String id) =>
    loadThemeSystemConfig().comicAppearanceFor(sourceKey, id);

String comicDisplayTitle(String sourceKey, String id, String fallback) =>
    comicAppearanceOf(sourceKey, id)?.name ?? fallback;

Color readerToolbarBackground(BuildContext context) {
  final cfg = loadThemeSystemConfig();
  if (cfg.readerToolbarMode == ReaderToolbarColorMode.independent &&
      cfg.readerToolbarColor != null) {
    return Color(cfg.readerToolbarColor!).withValues(alpha: 0.92);
  }
  return Theme.of(context).colorScheme.surface.withValues(alpha: 0.92);
}
