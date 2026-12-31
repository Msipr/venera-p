import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'halftone_matrices.dart';
import 'logical_page.dart';

/// Algorithm version included in processed cache keys so pixel-kernel changes
/// cleanly invalidate stale processed disk artifacts.
const int kImageProcessingAlgorithmVersion = 2;

/// Pure-data computational cost classification for dithering/halftone algorithms
/// and device/recipe tiering.
enum AlgorithmCostTier {
  light('light', 'Light'),
  balanced('balanced', 'Balanced'),
  fine('fine', 'Fine'),
  heavy('heavy', 'Heavy');

  const AlgorithmCostTier(this.wireName, this.displayLabel);

  final String wireName;
  final String displayLabel;

  int get rank => index;

  static AlgorithmCostTier minTier(AlgorithmCostTier a, AlgorithmCostTier b) =>
      a.index <= b.index ? a : b;

  static AlgorithmCostTier fromWireName(
    dynamic raw, {
    AlgorithmCostTier fallback = AlgorithmCostTier.balanced,
  }) {
    if (raw is String) {
      final lower = raw.trim().toLowerCase();
      for (final value in values) {
        if (value.wireName == lower || value.name.toLowerCase() == lower) {
          return value;
        }
      }
    }
    return fallback;
  }
}

/// Default device capability tier (`Fine` on desktop, `Balanced` on mobile/e-ink).
AlgorithmCostTier defaultCapabilityTierForPlatform({required bool isDesktop}) {
  return isDesktop ? AlgorithmCostTier.fine : AlgorithmCostTier.balanced;
}

/// Supported screen angles for integer-period AM halftone screening.
enum AmScreenAngle {
  deg0(0, '0'),
  deg45(45, '45');

  const AmScreenAngle(this.degrees, this.wireName);

  final int degrees;
  final String wireName;

  static AmScreenAngle fromWire(dynamic raw) {
    if (raw is num && raw.isFinite) {
      return raw.toInt() == 45 ? AmScreenAngle.deg45 : AmScreenAngle.deg0;
    }
    if (raw is String) {
      final s = raw.trim().toLowerCase();
      if (s == '45' || s == 'deg45' || s == '45deg') {
        return AmScreenAngle.deg45;
      }
    }
    return AmScreenAngle.deg0;
  }
}

/// Channel-weighting mode used when converting RGB pixels to grayscale.
enum GrayscaleMode {
  bt601('bt601', 'BT.601 (Default)'),
  bt709('bt709', 'BT.709 (HDTV)'),
  maxChannel('max_channel', 'Max Channel'),
  minChannel('min_channel', 'Min Channel');

  const GrayscaleMode(this.wireName, this.displayLabel);

  final String wireName;
  final String displayLabel;

  static GrayscaleMode fromWire(dynamic raw) {
    if (raw is String) {
      final s = raw.trim().toLowerCase();
      for (final value in values) {
        if (value.wireName == s || value.name.toLowerCase() == s) {
          return value;
        }
      }
    }
    return GrayscaleMode.bt601;
  }
}

/// Dithering and halftone algorithms supported by the image processing engine.
enum DitherAlgorithm {
  none('none', AlgorithmCostTier.light),
  // Error diffusion (8)
  floydSteinberg('floyd_steinberg', AlgorithmCostTier.balanced),
  atkinson('atkinson', AlgorithmCostTier.balanced),
  sierraLite('sierra_lite', AlgorithmCostTier.balanced),
  burkes('burkes', AlgorithmCostTier.fine),
  stucki('stucki', AlgorithmCostTier.fine),
  jarvis('jarvis', AlgorithmCostTier.fine),
  sierra('sierra', AlgorithmCostTier.fine),
  sierraTwoRow('sierra_two_row', AlgorithmCostTier.fine),
  // Ordered dithering (6)
  bayer2x2('bayer_2x2', AlgorithmCostTier.light),
  bayer4x4('bayer_4x4', AlgorithmCostTier.light),
  bayer8x8('bayer_8x8', AlgorithmCostTier.light),
  bayer16x16('bayer_16x16', AlgorithmCostTier.light),
  clusteredDot6x6('clustered_dot_6x6', AlgorithmCostTier.light),
  blueNoise64x64('blue_noise_64x64', AlgorithmCostTier.balanced),
  // Integer-period AM screening
  amScreen('am_screen', AlgorithmCostTier.light);

  /// Legacy Dart identifier compatibility aliases.
  static const DitherAlgorithm atkinsonReserved = atkinson;
  static const DitherAlgorithm orderedBayerReserved = bayer4x4;

  const DitherAlgorithm(this.wireName, this.costTier);

  final String wireName;
  final AlgorithmCostTier costTier;

  bool get isMvpImplemented => true;

  bool get isErrorDiffusion => switch (this) {
    floydSteinberg ||
    atkinson ||
    sierraLite ||
    burkes ||
    stucki ||
    jarvis ||
    sierra ||
    sierraTwoRow => true,
    _ => false,
  };

  bool get isOrdered => switch (this) {
    bayer2x2 ||
    bayer4x4 ||
    bayer8x8 ||
    bayer16x16 ||
    clusteredDot6x6 ||
    blueNoise64x64 => true,
    _ => false,
  };

  bool get isAmScreen => this == DitherAlgorithm.amScreen;

  /// Translation key label shown in UI dropdowns and clamp notices.
  String get displayLabel => switch (this) {
    none => 'None',
    floydSteinberg => 'Floyd-Steinberg',
    atkinson => 'Atkinson',
    sierraLite => 'Sierra Lite',
    burkes => 'Burkes',
    stucki => 'Stucki',
    jarvis => 'Jarvis',
    sierra => 'Sierra',
    sierraTwoRow => 'Sierra Two-Row',
    bayer2x2 => 'Bayer 2×2',
    bayer4x4 => 'Bayer 4×4',
    bayer8x8 => 'Bayer 8×8',
    bayer16x16 => 'Bayer 16×16',
    clusteredDot6x6 => 'Clustered Dot 6×6',
    blueNoise64x64 => 'Blue Noise 64×64',
    amScreen => 'AM Screen',
  };

  static DitherAlgorithm fromWireName(dynamic raw) {
    if (raw is String) {
      if (raw == 'atkinson_reserved' || raw == 'atkinsonReserved') {
        return DitherAlgorithm.atkinson;
      }
      if (raw == 'ordered_bayer_reserved' || raw == 'orderedBayerReserved') {
        return DitherAlgorithm.bayer4x4;
      }
      for (final value in values) {
        if (value.wireName == raw || value.name == raw) return value;
      }
    }
    return DitherAlgorithm.none;
  }
}

/// Reserved extension slots for future image processing stages.
///
/// MVP defines the unified stage contract and registry without implementing
/// complex automatic restoration or AI filters.
enum ImageProcessingExtensionSlot {
  extraDithering,
  einkPaletteQuantization,
  vintageDespeckle,
  halftoneDescreen,
  backgroundPurify,
  lineEnhancement,
}

/// Pure-Dart context passed to optional extension stages operating on RGBA8888.
class ImageStageContext {
  const ImageStageContext({
    required this.rgba,
    required this.width,
    required this.height,
    required this.params,
  });

  final Uint8List rgba;
  final int width;
  final int height;
  final Map<String, dynamic> params;
}

/// Unified extension stage interface for future post-MVP algorithms.
abstract interface class ImageProcessingStage {
  String get id;
  ImageProcessingExtensionSlot get slot;

  /// Processes [context.rgba] in-place or returns a new RGBA8888 buffer of
  /// identical dimensions (`width * height * 4`).
  Uint8List process(ImageStageContext context);
}

/// Registry for optional [ImageProcessingStage] plugins.
class ImageProcessingStageRegistry {
  final Map<String, ImageProcessingStage> _stages = {};

  void register(ImageProcessingStage stage) {
    _stages[stage.id] = stage;
  }

  void unregister(String id) {
    _stages.remove(id);
  }

  ImageProcessingStage? find(String id) => _stages[id];

  List<ImageProcessingStage> bySlot(ImageProcessingExtensionSlot slot) =>
      _stages.values.where((s) => s.slot == slot).toList(growable: false);

  void clear() => _stages.clear();
}

/// Platform- and UI-independent image processing recipe / configuration.
class ImageProcessingRecipe {
  const ImageProcessingRecipe({
    this.enabled = false,
    this.grayscale = true,
    this.grayscaleMode = GrayscaleMode.bt601,
    this.enableBrightnessContrast = true,
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.enableGamma = true,
    this.gamma = 1.0,
    this.enableLevels = false,
    this.blackPoint = 0.0,
    this.whitePoint = 1.0,
    this.midtoneCurve = 0.0,
    this.enableThreshold = false,
    this.threshold = 128,
    this.ditherAlgorithm = DitherAlgorithm.none,
    this.ditherLevels = 2,
    this.errorStrength = 1.0,
    this.amPeriod = 8,
    this.amAngle = AmScreenAngle.deg0,
    this.qualityTier = AlgorithmCostTier.balanced,
    this.allowExceedCapability = false,
    this.extensionParams = const <String, dynamic>{},
  });

  /// Master switch for image processing.
  final bool enabled;

  /// Convert RGB to luminance grayscale.
  final bool grayscale;

  /// Channel weighting formula used when [grayscale] is `true`.
  final GrayscaleMode grayscaleMode;

  /// Step toggle for brightness & contrast adjustment.
  final bool enableBrightnessContrast;

  /// Additive brightness offset in `[-1.0, 1.0]`.
  final double brightness;

  /// Multiplicative contrast factor in `[0.1, 3.0]` (1.0 = neutral).
  final double contrast;

  /// Step toggle for gamma correction.
  final bool enableGamma;

  /// Gamma exponent in `[0.2, 3.0]` (1.0 = neutral).
  final double gamma;

  /// Step toggle for levels & midtone curve adjustment.
  final bool enableLevels;

  /// Normalized input black point in `[0.0, 0.95]`.
  final double blackPoint;

  /// Normalized input white point in `[0.05, 1.0]`, always > [blackPoint].
  final double whitePoint;

  /// Midtone curve bias in `[-1.0, 1.0]` (0.0 = linear).
  final double midtoneCurve;

  /// Step toggle for hard B&W thresholding (ignored when dithering is active
  /// if dithering is applied after tone steps, or applied when dither is none).
  final bool enableThreshold;

  /// Hard B&W threshold in `[0, 255]`.
  final int threshold;

  /// Error diffusion / dithering algorithm.
  final DitherAlgorithm ditherAlgorithm;

  /// Quantization levels for dithering (`2` = pure 1-bit B&W, `4`/`16` = grayscale).
  final int ditherLevels;

  /// Error diffusion attenuation factor in `[0.0, 1.0]` (`1.0` = full error).
  final double errorStrength;

  /// Integer period (`4, 6, 8, 12` px) for [DitherAlgorithm.amScreen].
  final int amPeriod;

  /// Screen angle (`0°` or `45°`) for [DitherAlgorithm.amScreen].
  final AmScreenAngle amAngle;

  /// Quality preference persisted with the recipe (must NOT affect [cacheKey]).
  final AlgorithmCostTier qualityTier;

  /// Whether [qualityTier] may exceed device capability (must NOT affect [cacheKey]).
  final bool allowExceedCapability;

  /// Reserved parameters for future extension stages.
  final Map<String, dynamic> extensionParams;

  static const ImageProcessingRecipe passthrough = ImageProcessingRecipe();

  static const ImageProcessingRecipe presetEinkCrispBw = ImageProcessingRecipe(
    enabled: true,
    grayscale: true,
    enableBrightnessContrast: true,
    brightness: 0.02,
    contrast: 1.2,
    enableGamma: true,
    gamma: 0.92,
    enableLevels: true,
    blackPoint: 0.04,
    whitePoint: 0.95,
    midtoneCurve: 0.05,
    enableThreshold: false,
    threshold: 128,
    ditherAlgorithm: DitherAlgorithm.floydSteinberg,
    ditherLevels: 2,
  );

  static const ImageProcessingRecipe presetEinkGray16 = ImageProcessingRecipe(
    enabled: true,
    grayscale: true,
    enableBrightnessContrast: true,
    brightness: 0.0,
    contrast: 1.15,
    enableGamma: true,
    gamma: 0.9,
    enableLevels: true,
    blackPoint: 0.03,
    whitePoint: 0.96,
    midtoneCurve: 0.0,
    enableThreshold: false,
    threshold: 128,
    ditherAlgorithm: DitherAlgorithm.floydSteinberg,
    ditherLevels: 16,
  );

  static const ImageProcessingRecipe presetMangaHighContrast =
      ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        enableBrightnessContrast: true,
        brightness: 0.0,
        contrast: 1.35,
        enableGamma: true,
        gamma: 0.95,
        enableLevels: true,
        blackPoint: 0.08,
        whitePoint: 0.92,
        midtoneCurve: 0.0,
        enableThreshold: false,
        threshold: 128,
        ditherAlgorithm: DitherAlgorithm.none,
        ditherLevels: 2,
      );

  static const Map<String, ImageProcessingRecipe> builtInPresets = {
    'original': passthrough,
    'eink_crisp_bw': presetEinkCrispBw,
    'eink_gray16': presetEinkGray16,
    'manga_high_contrast': presetMangaHighContrast,
  };

  /// Returns a sanitized copy with all numerical fields clamped to valid bounds.
  ImageProcessingRecipe normalized() {
    final safeBlack = blackPoint.isFinite
        ? blackPoint.clamp(0.0, 0.9)
        : 0.0;
    final minWhite = (safeBlack + 0.05).clamp(0.05, 1.0);
    final safeWhite = whitePoint.isFinite
        ? whitePoint.clamp(minWhite, 1.0)
        : 1.0;
    return ImageProcessingRecipe(
      enabled: enabled,
      grayscale: grayscale,
      grayscaleMode: grayscaleMode,
      enableBrightnessContrast: enableBrightnessContrast,
      brightness: brightness.isFinite ? brightness.clamp(-1.0, 1.0) : 0.0,
      contrast: contrast.isFinite ? contrast.clamp(0.1, 3.0) : 1.0,
      enableGamma: enableGamma,
      gamma: gamma.isFinite ? gamma.clamp(0.2, 3.0) : 1.0,
      enableLevels: enableLevels,
      blackPoint: safeBlack.toDouble(),
      whitePoint: safeWhite.toDouble(),
      midtoneCurve:
          midtoneCurve.isFinite ? midtoneCurve.clamp(-1.0, 1.0) : 0.0,
      enableThreshold: enableThreshold,
      threshold: threshold.clamp(0, 255),
      ditherAlgorithm: ditherAlgorithm,
      ditherLevels: ditherLevels.clamp(2, 16),
      errorStrength:
          errorStrength.isFinite ? errorStrength.clamp(0.0, 1.0) : 1.0,
      amPeriod: OrderedThresholdMatrices.snapAmPeriod(amPeriod),
      amAngle: amAngle,
      qualityTier: qualityTier,
      allowExceedCapability: allowExceedCapability,
      extensionParams: Map<String, dynamic>.unmodifiable(extensionParams),
    );
  }

  /// Whether this recipe actually alters pixels when applied.
  bool get hasPixelChanges {
    if (!enabled) return false;
    final r = normalized();
    final bcActive =
        r.enableBrightnessContrast &&
        (r.brightness.abs() > 1e-4 || (r.contrast - 1.0).abs() > 1e-4);
    final gammaActive = r.enableGamma && (r.gamma - 1.0).abs() > 1e-4;
    final levelsActive =
        r.enableLevels &&
        (r.blackPoint > 1e-4 ||
            (1.0 - r.whitePoint) > 1e-4 ||
            r.midtoneCurve.abs() > 1e-4);
    final thresholdActive = r.enableThreshold;
    final ditherActive = r.ditherAlgorithm != DitherAlgorithm.none;
    return r.grayscale ||
        bcActive ||
        gammaActive ||
        levelsActive ||
        thresholdActive ||
        ditherActive ||
        r.extensionParams.isNotEmpty;
  }

  ImageProcessingRecipe copyWith({
    bool? enabled,
    bool? grayscale,
    GrayscaleMode? grayscaleMode,
    bool? enableBrightnessContrast,
    double? brightness,
    double? contrast,
    bool? enableGamma,
    double? gamma,
    bool? enableLevels,
    double? blackPoint,
    double? whitePoint,
    double? midtoneCurve,
    bool? enableThreshold,
    int? threshold,
    DitherAlgorithm? ditherAlgorithm,
    int? ditherLevels,
    double? errorStrength,
    int? amPeriod,
    AmScreenAngle? amAngle,
    AlgorithmCostTier? qualityTier,
    bool? allowExceedCapability,
    Map<String, dynamic>? extensionParams,
  }) {
    return ImageProcessingRecipe(
      enabled: enabled ?? this.enabled,
      grayscale: grayscale ?? this.grayscale,
      grayscaleMode: grayscaleMode ?? this.grayscaleMode,
      enableBrightnessContrast:
          enableBrightnessContrast ?? this.enableBrightnessContrast,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      enableGamma: enableGamma ?? this.enableGamma,
      gamma: gamma ?? this.gamma,
      enableLevels: enableLevels ?? this.enableLevels,
      blackPoint: blackPoint ?? this.blackPoint,
      whitePoint: whitePoint ?? this.whitePoint,
      midtoneCurve: midtoneCurve ?? this.midtoneCurve,
      enableThreshold: enableThreshold ?? this.enableThreshold,
      threshold: threshold ?? this.threshold,
      ditherAlgorithm: ditherAlgorithm ?? this.ditherAlgorithm,
      ditherLevels: ditherLevels ?? this.ditherLevels,
      errorStrength: errorStrength ?? this.errorStrength,
      amPeriod: amPeriod ?? this.amPeriod,
      amAngle: amAngle ?? this.amAngle,
      qualityTier: qualityTier ?? this.qualityTier,
      allowExceedCapability:
          allowExceedCapability ?? this.allowExceedCapability,
      extensionParams: extensionParams ?? this.extensionParams,
    );
  }

  /// Canonical JSON containing ONLY pixel-affecting fields (excludes tier tags
  /// and inactive threshold / grayscaleMode fields to prevent cache-key splits).
  Map<String, dynamic> toPixelJson() {
    final r = normalized();
    final thresholdEffective =
        r.ditherAlgorithm == DitherAlgorithm.none && r.enableThreshold;
    return <String, dynamic>{
      'enabled': r.enabled,
      'grayscale': r.grayscale,
      if (r.grayscale && r.grayscaleMode != GrayscaleMode.bt601)
        'grayscaleMode': r.grayscaleMode.wireName,
      'enableBrightnessContrast': r.enableBrightnessContrast,
      'brightness': double.parse(r.brightness.toStringAsFixed(4)),
      'contrast': double.parse(r.contrast.toStringAsFixed(4)),
      'enableGamma': r.enableGamma,
      'gamma': double.parse(r.gamma.toStringAsFixed(4)),
      'enableLevels': r.enableLevels,
      'blackPoint': double.parse(r.blackPoint.toStringAsFixed(4)),
      'whitePoint': double.parse(r.whitePoint.toStringAsFixed(4)),
      'midtoneCurve': double.parse(r.midtoneCurve.toStringAsFixed(4)),
      'enableThreshold': thresholdEffective,
      'threshold': thresholdEffective ? r.threshold : 128,
      'ditherAlgorithm': r.ditherAlgorithm.wireName,
      'ditherLevels': r.ditherLevels,
      'errorStrength': double.parse(r.errorStrength.toStringAsFixed(4)),
      'amPeriod': r.amPeriod,
      'amAngle': r.amAngle.wireName,
      if (r.extensionParams.isNotEmpty) 'extensionParams': r.extensionParams,
    };
  }

  /// Full normalized configuration JSON for persistence and transport.
  ///
  /// Intentionally independent of [toPixelJson] so cache-key folding never
  /// discards user-saved threshold or grayscaleMode settings.
  Map<String, dynamic> toJson() {
    final r = normalized();
    return <String, dynamic>{
      'enabled': r.enabled,
      'grayscale': r.grayscale,
      'grayscaleMode': r.grayscaleMode.wireName,
      'enableBrightnessContrast': r.enableBrightnessContrast,
      'brightness': double.parse(r.brightness.toStringAsFixed(4)),
      'contrast': double.parse(r.contrast.toStringAsFixed(4)),
      'enableGamma': r.enableGamma,
      'gamma': double.parse(r.gamma.toStringAsFixed(4)),
      'enableLevels': r.enableLevels,
      'blackPoint': double.parse(r.blackPoint.toStringAsFixed(4)),
      'whitePoint': double.parse(r.whitePoint.toStringAsFixed(4)),
      'midtoneCurve': double.parse(r.midtoneCurve.toStringAsFixed(4)),
      'enableThreshold': r.enableThreshold,
      'threshold': r.threshold,
      'ditherAlgorithm': r.ditherAlgorithm.wireName,
      'ditherLevels': r.ditherLevels,
      'errorStrength': double.parse(r.errorStrength.toStringAsFixed(4)),
      'amPeriod': r.amPeriod,
      'amAngle': r.amAngle.wireName,
      if (r.extensionParams.isNotEmpty) 'extensionParams': r.extensionParams,
      'qualityTier': r.qualityTier.wireName,
      'allowExceedCapability': r.allowExceedCapability,
    };
  }

  factory ImageProcessingRecipe.fromJson(dynamic raw) {
    if (raw is! Map) {
      return ImageProcessingRecipe.passthrough;
    }
    double readDouble(String k, double fallback) {
      final v = raw[k];
      return v is num && v.isFinite ? v.toDouble() : fallback;
    }

    int readInt(String k, int fallback) {
      final v = raw[k];
      return v is num ? v.toInt() : fallback;
    }

    final ext = raw['extensionParams'];
    return ImageProcessingRecipe(
      enabled: raw['enabled'] == true,
      grayscale: raw['grayscale'] != false,
      grayscaleMode: GrayscaleMode.fromWire(raw['grayscaleMode']),
      enableBrightnessContrast: raw['enableBrightnessContrast'] != false,
      brightness: readDouble('brightness', 0.0),
      contrast: readDouble('contrast', 1.0),
      enableGamma: raw['enableGamma'] != false,
      gamma: readDouble('gamma', 1.0),
      enableLevels: raw['enableLevels'] == true,
      blackPoint: readDouble('blackPoint', 0.0),
      whitePoint: readDouble('whitePoint', 1.0),
      midtoneCurve: readDouble('midtoneCurve', 0.0),
      enableThreshold: raw['enableThreshold'] == true,
      threshold: readInt('threshold', 128),
      ditherAlgorithm: DitherAlgorithm.fromWireName(raw['ditherAlgorithm']),
      ditherLevels: readInt('ditherLevels', 2),
      errorStrength: readDouble('errorStrength', 1.0),
      amPeriod: readInt('amPeriod', 8),
      amAngle: AmScreenAngle.fromWire(raw['amAngle']),
      qualityTier: AlgorithmCostTier.fromWireName(
        raw['qualityTier'],
        fallback: AlgorithmCostTier.balanced,
      ),
      allowExceedCapability: raw['allowExceedCapability'] == true,
      extensionParams: ext is Map
          ? Map<String, dynamic>.from(ext)
          : const <String, dynamic>{},
    ).normalized();
  }

  /// Canonical deterministic cache key based solely on pixel-affecting fields.
  /// Tier labels (`qualityTier`, `allowExceedCapability`) are strictly excluded.
  String get cacheKey {
    final canonical = jsonEncode(toPixelJson());
    return sha256.convert(utf8.encode(canonical)).toString().substring(0, 16);
  }

  String get _configEqualityKey => jsonEncode(toJson());

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ImageProcessingRecipe) return false;
    return _configEqualityKey == other._configEqualityKey;
  }

  @override
  int get hashCode => _configEqualityKey.hashCode;
}

DitherAlgorithm _stepDowngradeDitherAlgorithm(DitherAlgorithm algorithm) {
  return switch (algorithm) {
    DitherAlgorithm.burkes ||
    DitherAlgorithm.sierraTwoRow ||
    DitherAlgorithm.sierra ||
    DitherAlgorithm.stucki ||
    DitherAlgorithm.jarvis => DitherAlgorithm.floydSteinberg,
    DitherAlgorithm.blueNoise64x64 ||
    DitherAlgorithm.atkinson ||
    DitherAlgorithm.sierraLite ||
    DitherAlgorithm.floydSteinberg => DitherAlgorithm.bayer8x8,
    DitherAlgorithm.none ||
    DitherAlgorithm.bayer2x2 ||
    DitherAlgorithm.bayer4x4 ||
    DitherAlgorithm.bayer8x8 ||
    DitherAlgorithm.bayer16x16 ||
    DitherAlgorithm.clusteredDot6x6 ||
    DitherAlgorithm.amScreen => algorithm,
  };
}

/// Iteratively downgrades [algorithm] until its cost tier fits [effectiveTier].
DitherAlgorithm downgradeAlgorithmToTier(
  DitherAlgorithm algorithm,
  AlgorithmCostTier effectiveTier,
) {
  var current = algorithm;
  while (current.costTier.rank > effectiveTier.rank) {
    final next = _stepDowngradeDitherAlgorithm(current);
    if (next == current) break;
    current = next;
  }
  return current;
}

/// Result of resolving a recipe against a capability tier and quality settings.
class EffectiveRecipeResolution {
  const EffectiveRecipeResolution({
    required this.effectiveRecipe,
    required this.requestedAlgorithm,
    required this.actualAlgorithm,
    required this.effectiveTier,
    required this.isTierClamped,
    required this.pixelRecipeHash,
  });

  final ImageProcessingRecipe effectiveRecipe;
  final DitherAlgorithm requestedAlgorithm;
  final DitherAlgorithm actualAlgorithm;
  final AlgorithmCostTier effectiveTier;

  /// Tier-clamping flag (`true` if requested algorithm or `Heavy` tier was
  /// clamped down by the effective tier). Distinct from remote fallback degradation.
  final bool isTierClamped;

  /// Canonical pixel-only recipe hash (`effectiveRecipe.cacheKey`).
  final String pixelRecipeHash;
}

/// Dual effective recipes for target execution vs local fallback.
class DualEffectiveRecipes {
  const DualEffectiveRecipes({
    required this.desired,
    required this.localFallback,
  });

  final EffectiveRecipeResolution desired;
  final EffectiveRecipeResolution localFallback;

  bool get hasDistinctFallback =>
      desired.pixelRecipeHash != localFallback.pixelRecipeHash;
}

/// Pure function expanding [baseRecipe] for a target [capability], [quality],
/// and [allowExceed] policy.
EffectiveRecipeResolution resolveEffectiveRecipe(
  ImageProcessingRecipe baseRecipe,
  AlgorithmCostTier capability,
  AlgorithmCostTier quality,
  bool allowExceed, {
  bool isLocalExecution = true,
}) {
  final normalizedBase = baseRecipe.normalized();
  var effectiveTier = allowExceed
      ? quality
      : AlgorithmCostTier.minTier(capability, quality);
  var clampedFromHeavy = false;
  if (isLocalExecution && effectiveTier == AlgorithmCostTier.heavy) {
    effectiveTier = AlgorithmCostTier.fine;
    clampedFromHeavy = true;
  }
  final requestedAlgorithm = normalizedBase.ditherAlgorithm;
  final actualAlgorithm = downgradeAlgorithmToTier(
    requestedAlgorithm,
    effectiveTier,
  );
  final effectiveRecipe = normalizedBase
      .copyWith(
        ditherAlgorithm: actualAlgorithm,
        qualityTier: quality,
        allowExceedCapability: allowExceed,
      )
      .normalized();
  return EffectiveRecipeResolution(
    effectiveRecipe: effectiveRecipe,
    requestedAlgorithm: requestedAlgorithm,
    actualAlgorithm: actualAlgorithm,
    effectiveTier: effectiveTier,
    isTierClamped: clampedFromHeavy || actualAlgorithm != requestedAlgorithm,
    pixelRecipeHash: effectiveRecipe.cacheKey,
  );
}

/// Expands dual effective recipes for remote execution target vs local fallback.
///
/// When [useRemoteTarget] is `false` (pure local mode), both [desired] and
/// [localFallback] resolve to the local effective recipe (`hasDistinctFallback == false`).
/// When [useRemoteTarget] is `true`, [targetCapability] defaults to
/// [AlgorithmCostTier.balanced] if omitted (simulating legacy server profiles).
DualEffectiveRecipes resolveDualEffectiveRecipes({
  required ImageProcessingRecipe baseRecipe,
  required AlgorithmCostTier localCapability,
  AlgorithmCostTier? targetCapability,
  required bool useRemoteTarget,
}) {
  final quality = baseRecipe.qualityTier;
  final allowExceed = baseRecipe.allowExceedCapability;
  final localFallback = resolveEffectiveRecipe(
    baseRecipe,
    localCapability,
    quality,
    allowExceed,
    isLocalExecution: true,
  );
  if (!useRemoteTarget) {
    return DualEffectiveRecipes(
      desired: localFallback,
      localFallback: localFallback,
    );
  }
  final desired = resolveEffectiveRecipe(
    baseRecipe,
    targetCapability ?? AlgorithmCostTier.balanced,
    quality,
    allowExceed,
    isLocalExecution: false,
  );
  return DualEffectiveRecipes(
    desired: desired,
    localFallback: localFallback,
  );
}

/// Normalizes [requestedWidth] for cache keying and scaling according to [effectiveRecipe].
///
/// - Disabled recipes and non-positive/null widths return `null` (original size).
/// - Any dithering/halftone algorithm uses the exact requested pixel width (no bucketing).
/// - Tone-only recipes (`DitherAlgorithm.none`) round up to a 64px multiple.
int? normalizeEffectiveTargetWidth(
  int? requestedWidth,
  ImageProcessingRecipe effectiveRecipe,
) {
  if (!effectiveRecipe.enabled || requestedWidth == null || requestedWidth <= 0) {
    return null;
  }
  if (effectiveRecipe.ditherAlgorithm != DitherAlgorithm.none) {
    return requestedWidth;
  }
  return ((requestedWidth + 63) ~/ 64) * 64;
}

/// Normalizes [requestedBox] for cache keying and display fitting.
///
/// Only enabled recipes with an active dithering/halftone algorithm
/// (`ditherAlgorithm != DitherAlgorithm.none`) use target boxes; tone-only
/// recipes (`none`) continue using [normalizeEffectiveTargetWidth] with 64px
/// bucketing. Target boxes are never bucketed.
DisplayTargetBox? normalizeEffectiveTargetBox(
  DisplayTargetBox? requestedBox,
  ImageProcessingRecipe effectiveRecipe,
) {
  if (!effectiveRecipe.enabled ||
      effectiveRecipe.ditherAlgorithm == DitherAlgorithm.none ||
      requestedBox == null ||
      !requestedBox.isValid) {
    return null;
  }
  return DisplayTargetBox(
    maxWidth: requestedBox.maxWidth,
    maxHeight: requestedBox.maxHeight,
  );
}
