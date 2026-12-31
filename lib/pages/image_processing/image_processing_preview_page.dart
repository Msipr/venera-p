import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/image_processing/halftone_matrices.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';

/// Localized display label for a [GrayscaleMode].
String translateGrayscaleModeLabel(GrayscaleMode mode) => switch (mode) {
  GrayscaleMode.bt601 => 'BT.601 (Default)'.tl,
  GrayscaleMode.bt709 => 'BT.709 (HDTV)'.tl,
  GrayscaleMode.maxChannel => 'Max Channel'.tl,
  GrayscaleMode.minChannel => 'Min Channel'.tl,
};

/// Generates the built-in 480×640 synthetic sample sheet with aged paper base,
/// grayscale gradient, saturated color swatches & hue strip, screentone dot circle,
/// and manga panel linework.
@visibleForTesting
ImageRgbaData buildBuiltInPreviewSampleRgba() {
  const w = 480;
  const h = 640;
  final rgba = Uint8List(w * h * 4);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final p = (y * w + x) * 4;
      // Off-white aged paper base
      int r = 242;
      int g = 238;
      int b = 228;

      // Top gradient bar for testing dithering & levels
      if (y >= 32 && y < 140 && x >= 32 && x < w - 32) {
        final t = ((x - 32) / (w - 64)).clamp(0.0, 1.0);
        final v = (t * 255).round();
        r = v;
        g = v;
        b = v;
      }
      // Manga panel frame
      final inPanel = x >= 36 && x < w - 36 && y >= 170 && y < h - 40;
      final onBorder =
          inPanel && (x < 41 || x >= w - 41 || y < 175 || y >= h - 45);
      if (onBorder) {
        r = 18;
        g = 18;
        b = 20;
      } else if (inPanel) {
        // High-saturation color swatches (RGB, CMY, skin & warm tones):
        // x in [48, 432), y in [186, 224)
        if (x >= 48 && x < 432 && y >= 186 && y < 224) {
          if (x < 102) {
            r = 240;
            g = 24;
            b = 24;
          } else if (x < 156) {
            r = 24;
            g = 220;
            b = 32;
          } else if (x < 210) {
            r = 24;
            g = 48;
            b = 245;
          } else if (x < 264) {
            r = 20;
            g = 220;
            b = 235;
          } else if (x < 318) {
            r = 235;
            g = 24;
            b = 210;
          } else if (x < 372) {
            r = 248;
            g = 224;
            b = 20;
          } else if (y < 205) {
            // Warm peach skin tone
            r = 236;
            g = 184;
            b = 148;
          } else {
            // Warm amber tone
            r = 210;
            g = 126;
            b = 62;
          }
        } else if (x >= 48 && x < 432 && y >= 230 && y < 268) {
          // Continuous high-saturation rainbow spectrum bar:
          // x in [48, 432), y in [230, 268)
          final hue = ((x - 48) / (432 - 48)) * 360.0;
          final vNorm = 0.98 - 0.18 * ((y - 230) / 38.0);
          final sector = (hue / 60.0).floor() % 6;
          final f = (hue / 60.0) - (hue / 60.0).floor();
          final maxC = (vNorm * 255).round();
          final rising = (vNorm * f * 255).round();
          final falling = (vNorm * (1.0 - f) * 255).round();
          const low = 12;
          switch (sector) {
            case 0:
              r = maxC;
              g = math.max(low, rising);
              b = low;
            case 1:
              r = math.max(low, falling);
              g = maxC;
              b = low;
            case 2:
              r = low;
              g = maxC;
              b = math.max(low, rising);
            case 3:
              r = low;
              g = math.max(low, falling);
              b = maxC;
            case 4:
              r = math.max(low, rising);
              g = low;
              b = maxC;
            default:
              r = maxC;
              g = low;
              b = math.max(low, falling);
          }
        } else {
          // Screentone dot pattern + diagonal shading (below color strip)
          final dx = x - w / 2;
          final dy = y - 410;
          final dist = math.sqrt(dx * dx + dy * dy);
          if (dist < 110 && dist > 103) {
            r = 20;
            g = 20;
            b = 22;
          } else if (dist <= 103) {
            final shade = (120 + (dx + dy) * 0.45).round().clamp(35, 235);
            final dot = ((x % 6 < 2) && (y % 6 < 2)) ? -35 : 0;
            final val = (shade + dot).clamp(0, 255);
            r = val;
            g = val;
            b = val;
          } else if (((x - y).abs() % 28) < 2 && y > 276 && y < 560) {
            r = 175;
            g = 175;
            b = 178;
          }
        }
      }
      rgba[p] = r;
      rgba[p + 1] = g;
      rgba[p + 2] = b;
      rgba[p + 3] = 255;
    }
  }
  return ImageRgbaData(rgba: rgba, width: w, height: h);
}

/// Supported selectable local capability / quality tiers.
const List<AlgorithmCostTier> kSelectableProcessingTiers = <AlgorithmCostTier>[
  AlgorithmCostTier.light,
  AlgorithmCostTier.balanced,
  AlgorithmCostTier.fine,
];

/// Localized label for a processing capability or quality tier.
String translateCostTierLabel(AlgorithmCostTier tier) => switch (tier) {
  AlgorithmCostTier.light => 'Light Tier'.tl,
  AlgorithmCostTier.balanced => 'Balanced Tier'.tl,
  AlgorithmCostTier.fine => 'Fine Tier'.tl,
  AlgorithmCostTier.heavy => 'Heavy Tier'.tl,
};

/// Localized display label for a [DitherAlgorithm].
String translateDitherAlgorithmLabel(DitherAlgorithm algorithm) =>
    switch (algorithm) {
      DitherAlgorithm.none => 'None'.tl,
      DitherAlgorithm.floydSteinberg => 'Floyd-Steinberg'.tl,
      DitherAlgorithm.atkinson => 'Atkinson'.tl,
      DitherAlgorithm.sierraLite => 'Sierra Lite'.tl,
      DitherAlgorithm.burkes => 'Burkes'.tl,
      DitherAlgorithm.stucki => 'Stucki'.tl,
      DitherAlgorithm.jarvis => 'Jarvis'.tl,
      DitherAlgorithm.sierra => 'Sierra'.tl,
      DitherAlgorithm.sierraTwoRow => 'Sierra Two-Row'.tl,
      DitherAlgorithm.bayer2x2 => 'Bayer 2×2'.tl,
      DitherAlgorithm.bayer4x4 => 'Bayer 4×4'.tl,
      DitherAlgorithm.bayer8x8 => 'Bayer 8×8'.tl,
      DitherAlgorithm.bayer16x16 => 'Bayer 16×16'.tl,
      DitherAlgorithm.clusteredDot6x6 => 'Clustered Dot 6×6'.tl,
      DitherAlgorithm.blueNoise64x64 => 'Blue Noise 64×64'.tl,
      DitherAlgorithm.amScreen => 'AM Screen'.tl,
    };

/// Shared confirmation prompt when user picks a quality tier above capability.
Future<bool> confirmExceedCapabilityTierDialog(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Exceed Capability Tier?'.tl),
      content: Text(
        'Selecting a quality tier higher than this device capability tier may noticeably slow down page processing. Continue?'
            .tl,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text('Cancel'.tl),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text('Confirm'.tl),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Notice text displayed when the effective tier clamps the selected algorithm.
String formatEffectiveTierClampedMessage(EffectiveRecipeResolution resolved) {
  return 'Actually Using: @algo (Limited by Tier)'.tlParams({
    'algo': translateDitherAlgorithmLabel(resolved.actualAlgorithm),
  });
}

/// Formats the engine's recorded processing time or "No data yet" placeholder.
String formatLastProcessingTimeLabel(int? elapsedMs) {
  if (elapsedMs == null) return 'No data yet'.tl;
  return '$elapsedMs ms';
}

/// Descriptor for a logical page supplied to [ImageProcessingPreviewPage].
class PreviewLogicalPageSource {
  const PreviewLogicalPageSource({
    required this.label,
    required this.page,
    required this.loadRawBytes,
  });

  final String label;
  final LogicalPageRef page;
  final Future<Uint8List> Function() loadRawBytes;
}

enum _CompareViewMode {
  split,
  sideBySide,
  processedOnly,
}

/// Standalone desktop/local preview and parameter tuning studio.
///
/// Directly reuses [ImageProcessingEngine] and [processRgbaSync] without
/// requiring any LAN collaboration connection.
class ImageProcessingPreviewPage extends StatefulWidget {
  const ImageProcessingPreviewPage({
    super.key,
    required this.initialRecipe,
    this.onSaveRecipe,
    this.pages = const [],
    this.initialPageIndex = 0,
    this.initialRawBytes,
    this.initialCropRect,
    this.engine,
    this.collabButtonBuilder,
    this.initialCapabilityTier,
    this.onCapabilityTierChanged,
  });

  final ImageProcessingRecipe initialRecipe;
  final ValueChanged<ImageProcessingRecipe>? onSaveRecipe;
  final List<PreviewLogicalPageSource> pages;
  final int initialPageIndex;
  final Uint8List? initialRawBytes;
  final NormalizedCropRect? initialCropRect;
  final ImageProcessingEngine? engine;
  final WidgetBuilder? collabButtonBuilder;
  final AlgorithmCostTier? initialCapabilityTier;
  final ValueChanged<AlgorithmCostTier>? onCapabilityTierChanged;

  @override
  State<ImageProcessingPreviewPage> createState() =>
      _ImageProcessingPreviewPageState();
}

class _ImageProcessingPreviewPageState
    extends State<ImageProcessingPreviewPage> {
  late ImageProcessingRecipe _recipe;
  late ImageProcessingEngine _engine;
  late AlgorithmCostTier _capabilityTier;
  int _selectedPageIndex = 0;

  ImageRgbaData? _sourceRgba;
  ui.Image? _originalUiImage;
  ui.Image? _processedUiImage;

  bool _isLoadingSource = false;
  bool _isProcessing = false;
  bool _renderQueued = false;
  String? _errorMessage;
  int _lastElapsedMs = 0;

  _CompareViewMode _compareMode = _CompareViewMode.split;
  double _splitPosition = 0.5;
  bool _holdingOriginal = false;

  @override
  void initState() {
    super.initState();
    _recipe = widget.initialRecipe.normalized();
    _engine = widget.engine ?? ImageProcessingEngine.instance;
    _capabilityTier =
        widget.initialCapabilityTier ??
        appdata.settings.getProcessingCapabilityTier();
    if (_capabilityTier == AlgorithmCostTier.heavy) {
      _capabilityTier = AlgorithmCostTier.fine;
    }
    if (widget.pages.isNotEmpty) {
      _selectedPageIndex =
          widget.initialPageIndex.clamp(0, widget.pages.length - 1);
    }
    _loadInitialSource();
  }

  @override
  void dispose() {
    _originalUiImage?.dispose();
    _processedUiImage?.dispose();
    super.dispose();
  }

  Future<void> _loadInitialSource() async {
    if (widget.pages.isNotEmpty) {
      await _loadLogicalPageAt(_selectedPageIndex);
    } else if (widget.initialRawBytes != null &&
        widget.initialRawBytes!.isNotEmpty) {
      await _loadRawBytes(
        widget.initialRawBytes!,
        cropRect: widget.initialCropRect,
      );
    } else {
      await _loadBuiltInSample();
    }
  }

  Future<void> _loadLogicalPageAt(int index) async {
    if (index < 0 || index >= widget.pages.length) return;
    setState(() {
      _selectedPageIndex = index;
      _isLoadingSource = true;
      _errorMessage = null;
    });
    try {
      final src = widget.pages[index];
      final raw = await src.loadRawBytes();
      await _loadRawBytes(raw, cropRect: src.page.cropRect);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingSource = false;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _loadRawBytes(
    Uint8List rawBytes, {
    NormalizedCropRect? cropRect,
  }) async {
    setState(() {
      _isLoadingSource = true;
      _errorMessage = null;
    });
    try {
      final decoded = await _engine.decodeRawBytes(rawBytes);
      final cropped = cropRgbaData(decoded, cropRect);
      final origImg = await _rgbaToUiImage(cropped);
      if (!mounted) {
        origImg.dispose();
        return;
      }
      _originalUiImage?.dispose();
      _originalUiImage = origImg;
      _sourceRgba = cropped;
      setState(() {
        _isLoadingSource = false;
      });
      await _triggerPreviewRender();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingSource = false;
        _errorMessage = e.toString();
      });
    }
  }

  /// Generates a synthetic manga test sheet with clean linework, screentone
  /// gradients, high-saturation color patches, midtones, and hatching for offline tuning.
  Future<void> _loadBuiltInSample() async {
    setState(() {
      _isLoadingSource = true;
      _errorMessage = null;
    });
    final sample = buildBuiltInPreviewSampleRgba();
    final origImg = await _rgbaToUiImage(sample);
    if (!mounted) {
      origImg.dispose();
      return;
    }
    _originalUiImage?.dispose();
    _originalUiImage = origImg;
    _sourceRgba = sample;
    setState(() {
      _isLoadingSource = false;
    });
    await _triggerPreviewRender();
  }

  Future<void> _pickLocalImage() async {
    final selected = await selectFile(
      ext: ['png', 'jpg', 'jpeg', 'webp', 'bmp'],
    );
    if (selected == null) return;
    final bytes = await selected.readAsBytes();
    if (bytes.isEmpty) return;
    await _loadRawBytes(bytes);
  }

  Future<ui.Image> _rgbaToUiImage(ImageRgbaData data) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      data.rgba,
      data.width,
      data.height,
      ui.PixelFormat.rgba8888,
      (img) {
        if (!completer.isCompleted) {
          completer.complete(img);
        } else {
          img.dispose();
        }
      },
    );
    return completer.future;
  }

  EffectiveRecipeResolution get _resolvedRecipe => resolveEffectiveRecipe(
    _recipe,
    _capabilityTier,
    _recipe.qualityTier,
    _recipe.allowExceedCapability,
    isLocalExecution: true,
  );

  void _updateRecipe(ImageProcessingRecipe next) {
    setState(() {
      _recipe = next.normalized();
    });
    _triggerPreviewRender();
  }

  Future<void> _selectQualityTier(AlgorithmCostTier nextTier) async {
    if (nextTier.rank > _capabilityTier.rank) {
      final confirmed = await confirmExceedCapabilityTierDialog(context);
      if (!mounted || !confirmed) return;
      _updateRecipe(
        _recipe.copyWith(
          qualityTier: nextTier,
          allowExceedCapability: true,
        ),
      );
      return;
    }
    _updateRecipe(
      _recipe.copyWith(
        qualityTier: nextTier,
        allowExceedCapability: false,
      ),
    );
  }

  Future<void> _triggerPreviewRender() async {
    if (_sourceRgba == null) return;
    if (_isProcessing) {
      _renderQueued = true;
      return;
    }
    _isProcessing = true;
    if (mounted) {
      setState(() {});
    }
    try {
      do {
        _renderQueued = false;
        final src = _sourceRgba;
        if (src == null) break;
        final resolved = _resolvedRecipe;
        final sw = Stopwatch()..start();
        final outRgba = await _engine.processRgbaPreview(
          sourceRgba: src,
          recipe: resolved.effectiveRecipe,
        );
        final outImg = await _rgbaToUiImage(outRgba);
        sw.stop();
        if (!mounted) {
          outImg.dispose();
          return;
        }
        _processedUiImage?.dispose();
        _processedUiImage = outImg;
        setState(() {
          _lastElapsedMs = sw.elapsedMilliseconds;
        });
      } while (_renderQueued && mounted);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
        });
      }
    } finally {
      _isProcessing = false;
      if (mounted) {
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 860;
    return Scaffold(
      appBar: AppBar(
        title: Text('Image Processing Preview'.tl),
        actions: [
          if (widget.collabButtonBuilder != null)
            widget.collabButtonBuilder!(context),
          TextButton.icon(
            onPressed: _pickLocalImage,
            icon: const Icon(Icons.folder_open),
            label: Text('Open Image'.tl),
          ),
          if (widget.pages.isEmpty)
            TextButton.icon(
              onPressed: _loadBuiltInSample,
              icon: const Icon(Icons.auto_awesome),
              label: Text('Sample'.tl),
            ),
          if (widget.onSaveRecipe != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton.icon(
                key: const ValueKey('preview_apply_save_button'),
                onPressed: () {
                  widget.onSaveRecipe!(_recipe);
                  Navigator.of(context).pop(_recipe);
                },
                icon: const Icon(Icons.check),
                label: Text('Apply & Save'.tl),
              ),
            ),
        ],
      ),
      body: isWide
          ? Row(
              children: [
                Expanded(flex: 3, child: _buildPreviewPane(context)),
                const VerticalDivider(width: 1),
                SizedBox(width: 360, child: _buildControlsPane(context)),
              ],
            )
          : Column(
              children: [
                Expanded(flex: 5, child: _buildPreviewPane(context)),
                const Divider(height: 1),
                Expanded(flex: 5, child: _buildControlsPane(context)),
              ],
            ),
    );
  }

  Widget _buildPreviewPane(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.pages.isNotEmpty) ...[
                IconButton(
                  tooltip: 'Previous Page'.tl,
                  onPressed: _selectedPageIndex > 0
                      ? () => _loadLogicalPageAt(_selectedPageIndex - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  widget.pages[_selectedPageIndex].label,
                  style: theme.textTheme.labelLarge,
                ),
                IconButton(
                  tooltip: 'Next Page'.tl,
                  onPressed: _selectedPageIndex + 1 < widget.pages.length
                      ? () => _loadLogicalPageAt(_selectedPageIndex + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
                const SizedBox(width: 8),
              ],
              SegmentedButton<_CompareViewMode>(
                segments: [
                  ButtonSegment(
                    value: _CompareViewMode.split,
                    label: Text('Split'.tl),
                    icon: const Icon(Icons.compare),
                  ),
                  ButtonSegment(
                    value: _CompareViewMode.sideBySide,
                    label: Text('Side-by-Side'.tl),
                    icon: const Icon(Icons.view_column),
                  ),
                  ButtonSegment(
                    value: _CompareViewMode.processedOnly,
                    label: Text('Result'.tl),
                    icon: const Icon(Icons.image),
                  ),
                ],
                selected: {_compareMode},
                onSelectionChanged: (sel) {
                  setState(() {
                    _compareMode = sel.first;
                  });
                },
              ),
              if (_compareMode == _CompareViewMode.processedOnly)
                Listener(
                  onPointerDown: (_) =>
                      setState(() => _holdingOriginal = true),
                  onPointerUp: (_) =>
                      setState(() => _holdingOriginal = false),
                  onPointerCancel: (_) =>
                      setState(() => _holdingOriginal = false),
                  child: OutlinedButton.icon(
                    onPressed: () {},
                    icon: const Icon(Icons.visibility),
                    label: Text('Hold for Original'.tl),
                  ),
                ),
              if (_sourceRgba != null)
                Chip(
                  key: const ValueKey('preview_status_chip'),
                  label: Text(
                    '${_sourceRgba!.width}×${_sourceRgba!.height} • ${_lastElapsedMs}ms • #${_resolvedRecipe.pixelRecipeHash.substring(0, 6)}',
                  ),
                ),
              if (_isProcessing)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: _buildPreviewCanvas(context),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewCanvas(BuildContext context) {
    if (_isLoadingSource) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_errorMessage!, textAlign: TextAlign.center),
        ),
      );
    }
    final orig = _originalUiImage;
    final proc = _processedUiImage ?? orig;
    if (orig == null || proc == null) {
      return const Center(child: Text('No image loaded'));
    }

    switch (_compareMode) {
      case _CompareViewMode.processedOnly:
        return Center(
          child: RawImage(
            image: _holdingOriginal ? orig : proc,
            fit: BoxFit.contain,
          ),
        );
      case _CompareViewMode.sideBySide:
        return Row(
          children: [
            Expanded(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text('Original'.tl),
                  ),
                  Expanded(
                    child: Center(
                      child: RawImage(image: orig, fit: BoxFit.contain),
                    ),
                  ),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text('Processed'.tl),
                  ),
                  Expanded(
                    child: Center(
                      child: RawImage(image: proc, fit: BoxFit.contain),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      case _CompareViewMode.split:
        return LayoutBuilder(
          builder: (context, constraints) {
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (details) {
                if (constraints.maxWidth <= 0) return;
                setState(() {
                  _splitPosition = (_splitPosition +
                          details.delta.dx / constraints.maxWidth)
                      .clamp(0.02, 0.98);
                });
              },
              onTapDown: (details) {
                if (constraints.maxWidth <= 0) return;
                setState(() {
                  _splitPosition = (details.localPosition.dx /
                          constraints.maxWidth)
                      .clamp(0.02, 0.98);
                });
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(child: RawImage(image: proc, fit: BoxFit.contain)),
                  ClipRect(
                    clipper: _FractionLeftClipper(_splitPosition),
                    child: Center(
                      child: RawImage(image: orig, fit: BoxFit.contain),
                    ),
                  ),
                  Positioned(
                    left: constraints.maxWidth * _splitPosition - 1,
                    top: 0,
                    bottom: 0,
                    child: Container(
                      width: 2,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  Positioned(
                    left: 12,
                    top: 12,
                    child: _tag(context, 'Original'.tl),
                  ),
                  Positioned(
                    right: 12,
                    top: 12,
                    child: _tag(context, 'Processed'.tl),
                  ),
                ],
              ),
            );
          },
        );
    }
  }

  Widget _tag(BuildContext context, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withAlpha(210),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: Theme.of(context).textTheme.labelSmall),
    );
  }

  Widget _buildControlsPane(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SwitchListTile(
          key: const ValueKey('preview_enable_switch'),
          title: Text('Enable Image Processing'.tl),
          subtitle: Text('Applies locally or via LAN server'.tl),
          value: _recipe.enabled,
          onChanged: (v) => _updateRecipe(_recipe.copyWith(enabled: v)),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ActionChip(
              label: Text('Original'.tl),
              onPressed: () => _updateRecipe(ImageProcessingRecipe.passthrough),
            ),
            ActionChip(
              label: Text('E-Ink Crisp B&W'.tl),
              onPressed: () =>
                  _updateRecipe(ImageProcessingRecipe.presetEinkCrispBw),
            ),
            ActionChip(
              label: Text('E-Ink Gray 16'.tl),
              onPressed: () =>
                  _updateRecipe(ImageProcessingRecipe.presetEinkGray16),
            ),
            ActionChip(
              label: Text('High Contrast'.tl),
              onPressed: () =>
                  _updateRecipe(ImageProcessingRecipe.presetMangaHighContrast),
            ),
          ],
        ),
        const Divider(height: 20),
        SwitchListTile(
          key: const ValueKey('preview_grayscale_switch'),
          title: Text('Grayscale'.tl),
          value: _recipe.grayscale,
          onChanged: (v) => _updateRecipe(_recipe.copyWith(grayscale: v)),
        ),
        if (_recipe.grayscale)
          _dropdownRow<GrayscaleMode>(
            key: const ValueKey('preview_grayscale_mode_tile'),
            dropdownKey: const ValueKey('preview_grayscale_mode_dropdown'),
            label: 'Grayscale Mode'.tl,
            value: _recipe.grayscaleMode,
            onChanged: (v) {
              if (v != null && v != _recipe.grayscaleMode) {
                _updateRecipe(_recipe.copyWith(grayscaleMode: v));
              }
            },
            items: GrayscaleMode.values
                .map(
                  (mode) => DropdownMenuItem<GrayscaleMode>(
                    value: mode,
                    child: Text(
                      translateGrayscaleModeLabel(mode),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(growable: false),
          ),
        SwitchListTile(
          title: Text('Brightness & Contrast'.tl),
          value: _recipe.enableBrightnessContrast,
          onChanged: (v) =>
              _updateRecipe(_recipe.copyWith(enableBrightnessContrast: v)),
        ),
        if (_recipe.enableBrightnessContrast) ...[
          _sliderRow(
            label: 'Brightness'.tl,
            valueText: _recipe.brightness.toStringAsFixed(2),
            value: _recipe.brightness,
            min: -0.6,
            max: 0.6,
            divisions: 60,
            onChanged: (v) => _updateRecipe(_recipe.copyWith(brightness: v)),
          ),
          _sliderRow(
            label: 'Contrast'.tl,
            valueText: _recipe.contrast.toStringAsFixed(2),
            value: _recipe.contrast,
            min: 0.4,
            max: 2.5,
            divisions: 42,
            onChanged: (v) => _updateRecipe(_recipe.copyWith(contrast: v)),
          ),
        ],
        SwitchListTile(
          title: Text('Gamma'.tl),
          value: _recipe.enableGamma,
          onChanged: (v) => _updateRecipe(_recipe.copyWith(enableGamma: v)),
        ),
        if (_recipe.enableGamma)
          _sliderRow(
            label: 'Gamma'.tl,
            valueText: _recipe.gamma.toStringAsFixed(2),
            value: _recipe.gamma,
            min: 0.3,
            max: 2.5,
            divisions: 44,
            onChanged: (v) => _updateRecipe(_recipe.copyWith(gamma: v)),
          ),
        SwitchListTile(
          title: Text('Levels & Curve'.tl),
          value: _recipe.enableLevels,
          onChanged: (v) => _updateRecipe(_recipe.copyWith(enableLevels: v)),
        ),
        if (_recipe.enableLevels) ...[
          _sliderRow(
            label: 'Black Point'.tl,
            valueText: _recipe.blackPoint.toStringAsFixed(2),
            value: _recipe.blackPoint,
            min: 0.0,
            max: 0.5,
            divisions: 50,
            onChanged: (v) => _updateRecipe(_recipe.copyWith(blackPoint: v)),
          ),
          _sliderRow(
            label: 'White Point'.tl,
            valueText: _recipe.whitePoint.toStringAsFixed(2),
            value: _recipe.whitePoint,
            min: 0.5,
            max: 1.0,
            divisions: 50,
            onChanged: (v) => _updateRecipe(_recipe.copyWith(whitePoint: v)),
          ),
          _sliderRow(
            label: 'Midtone Curve'.tl,
            valueText: _recipe.midtoneCurve.toStringAsFixed(2),
            value: _recipe.midtoneCurve,
            min: -0.8,
            max: 0.8,
            divisions: 32,
            onChanged: (v) => _updateRecipe(_recipe.copyWith(midtoneCurve: v)),
          ),
        ],
        const Divider(height: 20),
        _dropdownRow<AlgorithmCostTier>(
          key: const ValueKey('preview_capability_tier_tile'),
          dropdownKey: const ValueKey('preview_capability_tier_dropdown'),
          label: 'Device Capability Tier'.tl,
          value: kSelectableProcessingTiers.contains(_capabilityTier)
              ? _capabilityTier
              : AlgorithmCostTier.balanced,
          onChanged: (v) {
            if (v == null || v == _capabilityTier) return;
            setState(() {
              _capabilityTier = v;
              if (_recipe.qualityTier.rank <= v.rank &&
                  _recipe.allowExceedCapability) {
                _recipe = _recipe.copyWith(allowExceedCapability: false);
              }
            });
            if (widget.onCapabilityTierChanged != null) {
              widget.onCapabilityTierChanged!(v);
            } else {
              appdata.settings.setProcessingCapabilityTier(v);
              appdata.saveData();
            }
            _triggerPreviewRender();
          },
          items: kSelectableProcessingTiers
              .map(
                (tier) => DropdownMenuItem<AlgorithmCostTier>(
                  value: tier,
                  child: Text(
                    translateCostTierLabel(tier),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
        ),
        _dropdownRow<AlgorithmCostTier>(
          key: const ValueKey('preview_quality_tier_tile'),
          dropdownKey: const ValueKey('preview_quality_tier_dropdown'),
          label: 'Processing Quality Tier'.tl,
          value: kSelectableProcessingTiers.contains(_recipe.qualityTier)
              ? _recipe.qualityTier
              : AlgorithmCostTier.balanced,
          onChanged: (v) {
            if (v != null && v != _recipe.qualityTier) {
              _selectQualityTier(v);
            }
          },
          items: kSelectableProcessingTiers
              .map(
                (tier) => DropdownMenuItem<AlgorithmCostTier>(
                  value: tier,
                  child: Text(
                    translateCostTierLabel(tier),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(growable: false),
        ),
        ListTile(
          key: const ValueKey('preview_last_timing_tile'),
          title: Text('Last Processing Time'.tl),
          trailing: Text(
            formatLastProcessingTimeLabel(_engine.lastProcessingElapsedMs),
          ),
        ),
        const Divider(height: 20),
        _dropdownRow<DitherAlgorithm>(
          dropdownKey: const ValueKey('preview_dither_dropdown'),
          label: 'Dithering'.tl,
          value: _recipe.ditherAlgorithm,
          onChanged: (v) {
            if (v != null) {
              _updateRecipe(
                _recipe.copyWith(
                  ditherAlgorithm: v,
                  enableThreshold: v != DitherAlgorithm.none
                      ? false
                      : _recipe.enableThreshold,
                ),
              );
            }
          },
          items: _buildGroupedDitherMenuItems(context),
        ),
        if (_resolvedRecipe.isTierClamped)
          _noticeCard(
            context,
            key: const ValueKey('preview_tier_clamped_notice'),
            icon: Icons.info_outline,
            text: formatEffectiveTierClampedMessage(_resolvedRecipe),
          ),
        if (_recipe.ditherAlgorithm == DitherAlgorithm.blueNoise64x64 ||
            _resolvedRecipe.actualAlgorithm == DitherAlgorithm.blueNoise64x64)
          _noticeCard(
            context,
            key: const ValueKey('preview_blue_noise_warning'),
            icon: Icons.warning_amber_rounded,
            text:
                'Experimental: Blue noise combined with other settings may not produce expected results (for example, when limited by tier or scaled on display). Switch to another dithering algorithm if issues occur.'
                    .tl,
          ),
        if (_recipe.ditherAlgorithm != DitherAlgorithm.none) ...[
          ListTile(
            title: Text('Dither Levels'.tl),
            trailing: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 2, label: Text('2')),
                ButtonSegment(value: 4, label: Text('4')),
                ButtonSegment(value: 16, label: Text('16')),
              ],
              selected: {
                [2, 4, 16].contains(_recipe.ditherLevels)
                    ? _recipe.ditherLevels
                    : 2,
              },
              onSelectionChanged: (s) {
                _updateRecipe(_recipe.copyWith(ditherLevels: s.first));
              },
            ),
          ),
          if (_recipe.ditherAlgorithm.isErrorDiffusion)
            _sliderRow(
              sliderKey: const ValueKey('preview_error_strength_slider'),
              label: 'Error Diffusion Strength'.tl,
              valueText: _recipe.errorStrength.toStringAsFixed(2),
              value: _recipe.errorStrength,
              min: 0.0,
              max: 1.0,
              divisions: 20,
              onChanged: (v) =>
                  _updateRecipe(_recipe.copyWith(errorStrength: v)),
            ),
          if (_recipe.ditherAlgorithm.isAmScreen) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AM Screen Period'.tl,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 6),
                  SegmentedButton<int>(
                    key: const ValueKey('preview_am_period_selector'),
                    segments: [
                      for (final period in kSupportedAmPeriods)
                        ButtonSegment<int>(
                          value: period,
                          label: Text('$period'),
                        ),
                    ],
                    selected: {
                      OrderedThresholdMatrices.snapAmPeriod(_recipe.amPeriod),
                    },
                    onSelectionChanged: (s) {
                      _updateRecipe(_recipe.copyWith(amPeriod: s.first));
                    },
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AM Screen Angle'.tl,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 6),
                  SegmentedButton<AmScreenAngle>(
                    key: const ValueKey('preview_am_angle_selector'),
                    segments: const [
                      ButtonSegment<AmScreenAngle>(
                        value: AmScreenAngle.deg0,
                        label: Text('0°'),
                      ),
                      ButtonSegment<AmScreenAngle>(
                        value: AmScreenAngle.deg45,
                        label: Text('45°'),
                      ),
                    ],
                    selected: {_recipe.amAngle},
                    onSelectionChanged: (s) {
                      _updateRecipe(_recipe.copyWith(amAngle: s.first));
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
        SwitchListTile(
          key: const ValueKey('preview_threshold_switch'),
          title: Text('B&W Threshold'.tl),
          subtitle: _recipe.ditherAlgorithm != DitherAlgorithm.none
              ? Text(
                  'Dithering is enabled; B&W threshold does not take effect.'.tl,
                  key: const ValueKey('preview_threshold_disabled_notice'),
                )
              : null,
          value: _recipe.ditherAlgorithm != DitherAlgorithm.none
              ? false
              : _recipe.enableThreshold,
          onChanged: _recipe.ditherAlgorithm != DitherAlgorithm.none
              ? null
              : (v) => _updateRecipe(_recipe.copyWith(enableThreshold: v)),
        ),
        if (_recipe.ditherAlgorithm != DitherAlgorithm.none ||
            _recipe.enableThreshold)
          _sliderRow(
            sliderKey: const ValueKey('preview_threshold_slider'),
            label: 'Threshold'.tl,
            valueText: _recipe.threshold.toString(),
            value: _recipe.threshold.toDouble(),
            min: 0,
            max: 255,
            divisions: 51,
            onChanged: _recipe.ditherAlgorithm != DitherAlgorithm.none
                ? null
                : (v) => _updateRecipe(_recipe.copyWith(threshold: v.round())),
          ),
      ],
    );
  }

  List<DropdownMenuItem<DitherAlgorithm>> _buildGroupedDitherMenuItems(
    BuildContext context,
  ) {
    final headerStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: Theme.of(context).colorScheme.primary,
      fontWeight: FontWeight.bold,
    );
    DropdownMenuItem<DitherAlgorithm> header(String label) {
      return DropdownMenuItem<DitherAlgorithm>(
        enabled: false,
        value: null,
        child: Text(label, style: headerStyle),
      );
    }

    DropdownMenuItem<DitherAlgorithm> algoItem(DitherAlgorithm algo) {
      return DropdownMenuItem<DitherAlgorithm>(
        value: algo,
        child: Text(
          translateDitherAlgorithmLabel(algo),
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    return <DropdownMenuItem<DitherAlgorithm>>[
      algoItem(DitherAlgorithm.none),
      header('Tier: Light'.tl),
      algoItem(DitherAlgorithm.bayer2x2),
      algoItem(DitherAlgorithm.bayer4x4),
      algoItem(DitherAlgorithm.bayer8x8),
      algoItem(DitherAlgorithm.bayer16x16),
      algoItem(DitherAlgorithm.clusteredDot6x6),
      algoItem(DitherAlgorithm.amScreen),
      header('Tier: Balanced'.tl),
      algoItem(DitherAlgorithm.floydSteinberg),
      algoItem(DitherAlgorithm.sierraLite),
      algoItem(DitherAlgorithm.atkinson),
      header('Tier: Fine'.tl),
      algoItem(DitherAlgorithm.burkes),
      algoItem(DitherAlgorithm.sierraTwoRow),
      algoItem(DitherAlgorithm.sierra),
      algoItem(DitherAlgorithm.stucki),
      algoItem(DitherAlgorithm.jarvis),
      header('Experimental'.tl),
      algoItem(DitherAlgorithm.blueNoise64x64),
    ];
  }

  Widget _dropdownRow<T>({
    Key? key,
    Key? dropdownKey,
    required String label,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodyLarge),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 175,
            child: DropdownButton<T>(
              key: dropdownKey,
              isExpanded: true,
              value: value,
              onChanged: onChanged,
              items: items,
            ),
          ),
        ],
      ),
    );
  }

  Widget _noticeCard(
    BuildContext context, {
    Key? key,
    required IconData icon,
    required String text,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: key,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer.withAlpha(140),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: scheme.onSecondaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sliderRow({
    Key? sliderKey,
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double>? onChanged,
  }) {
    final disabledStyle = onChanged == null
        ? TextStyle(color: Theme.of(context).disabledColor)
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: disabledStyle)),
              Text(valueText, style: disabledStyle),
            ],
          ),
          Slider(
            key: sliderKey,
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _FractionLeftClipper extends CustomClipper<Rect> {
  _FractionLeftClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) {
    return Rect.fromLTWH(0, 0, size.width * fraction.clamp(0.0, 1.0), size.height);
  }

  @override
  bool shouldReclip(covariant _FractionLeftClipper oldClipper) {
    return oldClipper.fraction != fraction;
  }
}
