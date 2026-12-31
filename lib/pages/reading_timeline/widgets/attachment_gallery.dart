import 'dart:io';
import 'package:venera/utils/translations.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:photo_view/photo_view.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';

/// Threshold above which an image is treated as a webtoon / tall strip preview (`height / width >= 2.2`).
const double kLongImageAspectRatioThreshold = 2.2;

/// Unified view model for displaying both saved attachments and staged drafts without touching disk files.
class TimelineMediaItem {
  final String id;
  final String? resolvedAbsPath;
  final int width;
  final int height;
  final String mimeType;
  final int? sourcePage;
  final AttachmentSide? sourceSide;

  const TimelineMediaItem({
    required this.id,
    required this.resolvedAbsPath,
    required this.width,
    required this.height,
    required this.mimeType,
    this.sourcePage,
    this.sourceSide,
  });

  bool get isExtremeLongImage =>
      width > 0 && (height / width) >= kLongImageAspectRatioThreshold;

  double get safeAspectRatio =>
      (width > 0 && height > 0) ? (width / height) : 1.0;

  static TimelineMediaItem fromAttachment(
    ReadingAttachment attachment,
    ReadingTimelineManager manager,
  ) {
    return TimelineMediaItem(
      id: attachment.attachmentId,
      resolvedAbsPath: _safeResolve(manager, attachment.relativePath),
      width: attachment.width,
      height: attachment.height,
      mimeType: attachment.mimeType,
      sourcePage: attachment.sourcePage,
      sourceSide: attachment.sourceSide,
    );
  }

  static TimelineMediaItem fromStagedDraft(
    StagedAttachmentDraft draft,
    ReadingTimelineManager manager,
  ) {
    return TimelineMediaItem(
      id: draft.attachmentId,
      resolvedAbsPath: _safeResolve(manager, draft.stagedRelativePath),
      width: draft.width,
      height: draft.height,
      mimeType: draft.mimeType,
      sourcePage: draft.sourcePage,
      sourceSide: draft.sourceSide,
    );
  }

  static String? _safeResolve(
    ReadingTimelineManager manager,
    String relativePath,
  ) {
    if (!manager.isInitialized) return null;
    try {
      return manager.storage.resolveSafeMediaPath(relativePath);
    } catch (_) {
      return null;
    }
  }
}

/// Renders single full-fit image, webtoon long-strip top preview, or multi-image horizontal strip.
class TimelineAttachmentPreview extends StatelessWidget {
  final List<TimelineMediaItem> items;
  final void Function(int index)? onImageTap;

  const TimelineAttachmentPreview({
    super.key,
    required this.items,
    this.onImageTap,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    if (items.length == 1) {
      return _buildSingleImage(context, items.first);
    }
    return _buildMultiImageGrid(context);
  }

  Widget _buildSingleImage(BuildContext context, TimelineMediaItem item) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxPreviewHeight = math.min(340.0, math.max(180.0, screenHeight * 0.45));

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 320.0;
        final ratio = item.safeAspectRatio;
        final naturalHeight = maxWidth / ratio;
        final displayHeight = math.min(naturalHeight, maxPreviewHeight);
        final displayWidth = math.min(
          maxWidth,
          displayHeight * ratio,
        );
        return Align(
          alignment: Alignment.centerLeft,
          child: _buildTappableImageCard(
            context: context,
            item: item,
            width: math.max(36.0, displayWidth),
            height: math.max(36.0, displayHeight),
            fit: BoxFit.contain,
            alignment: Alignment.center,
            showLongBanner: item.isExtremeLongImage,
            onTap: () => onImageTap?.call(0),
          ),
        );
      },
    );
  }

  Widget _buildMultiImageGrid(BuildContext context) {
    const double gap = 6.0;
    const double minSingleRowTileWidth = 84.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 320.0;

        if (items.length <= 3) {
          final availWidth = math.max(48.0, maxWidth - gap * (items.length - 1));
          final sumRatios = items.fold<double>(
            0.0,
            (sum, item) => sum + item.safeAspectRatio,
          );
          if (sumRatios > 0) {
            final sharedHeight = (availWidth / sumRatios).clamp(48.0, 220.0);
            final rowWidths = [
              for (final item in items) sharedHeight * item.safeAspectRatio,
            ];
            final totalRowWidth = rowWidths.fold<double>(0.0, (a, b) => a + b);
            final minWidthInRow = rowWidths.reduce(math.min);
            if (totalRowWidth <= availWidth + 0.5 &&
                minWidthInRow >= minSingleRowTileWidth) {
              return Wrap(
                key: const ValueKey('attachment_multi_grid'),
                spacing: gap,
                runSpacing: gap,
                children: List.generate(items.length, (index) {
                  final item = items[index];
                  return _buildTappableImageCard(
                    context: context,
                    item: item,
                    width: rowWidths[index],
                    height: sharedHeight,
                    fit: BoxFit.contain,
                    alignment: Alignment.center,
                    showLongBanner: item.isExtremeLongImage,
                    compactLongLabel: true,
                    onTap: () => onImageTap?.call(index),
                  );
                }),
              );
            }
          }
        }

        final targetCols = maxWidth < 380.0 ? 2 : 3;
        final baseRowHeight =
            ((maxWidth - gap * (targetCols - 1)) / targetCols * 1.15)
                .clamp(84.0, 156.0);

        return Wrap(
          key: const ValueKey('attachment_multi_grid'),
          spacing: gap,
          runSpacing: gap,
          children: List.generate(items.length, (index) {
            final item = items[index];
            final ratio = item.safeAspectRatio;
            var w = baseRowHeight * ratio;
            var h = baseRowHeight;
            if (w > maxWidth) {
              w = maxWidth;
              h = maxWidth / ratio;
            }
            if (h > 220.0) {
              h = 220.0;
              w = 220.0 * ratio;
            }
            return _buildTappableImageCard(
              context: context,
              item: item,
              width: math.max(36.0, w),
              height: math.max(36.0, h),
              fit: BoxFit.contain,
              alignment: Alignment.center,
              showLongBanner: item.isExtremeLongImage,
              compactLongLabel: true,
              onTap: () => onImageTap?.call(index),
            );
          }),
        );
      },
    );
  }

  Widget _buildTappableImageCard({
    required BuildContext context,
    required TimelineMediaItem item,
    required double width,
    required double height,
    required BoxFit fit,
    required Alignment alignment,
    required bool showLongBanner,
    bool compactLongLabel = false,
    VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = (width * dpr).ceil().clamp(64, 2400);
    final path = item.resolvedAbsPath;
    final file = path != null ? File(path) : null;
    final fileExists = file != null && file.existsSync();

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('attachment_card_${item.id}'),
        onTap: onTap,
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (fileExists)
                Image.file(
                  file,
                  fit: fit,
                  alignment: alignment,
                  cacheWidth: cacheWidth,
                  errorBuilder: (_, _, _) => _MissingAttachmentPlaceholder(
                    scheme: scheme,
                  ),
                )
              else
                _MissingAttachmentPlaceholder(scheme: scheme),
              if (showLongBanner)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: compactLongLabel ? 6 : 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.72),
                        ],
                      ),
                    ),
                    child: Text(
                      '长图 · 点击查看完整图片'.tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MissingAttachmentPlaceholder extends StatelessWidget {
  final ColorScheme scheme;

  const _MissingAttachmentPlaceholder({required this.scheme});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: scheme.surfaceContainerHigh,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, color: scheme.outline, size: 28),
          const SizedBox(height: 4),
          Text(
            '图片不可用'.tl,
            style: TextStyle(fontSize: 11, color: scheme.outline),
          ),
        ],
      ),
    );
  }
}

/// Full-screen gallery viewer supporting normal zoomable photos and scrollable width-fit long strips.
class TimelinePhotoViewerPage extends StatefulWidget {
  final List<TimelineMediaItem> items;
  final int initialIndex;

  const TimelinePhotoViewerPage({
    super.key,
    required this.items,
    this.initialIndex = 0,
  });

  @override
  State<TimelinePhotoViewerPage> createState() =>
      _TimelinePhotoViewerPageState();
}

class _TimelinePhotoViewerPageState extends State<TimelinePhotoViewerPage> {
  late final PageController _pageController;
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(
      0,
      math.max(0, widget.items.length - 1),
    );
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.items.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.72),
        foregroundColor: Colors.white,
        title: Text('${_currentIndex + 1} / $total'),
      ),
      body: Stack(
        children: [
          PageView.builder(
            controller: _pageController,
            itemCount: total,
            onPageChanged: (idx) {
              setState(() {
                _currentIndex = idx;
              });
            },
            itemBuilder: (context, index) {
              final item = widget.items[index];
              final path = item.resolvedAbsPath;
              final file = path != null ? File(path) : null;
              if (file == null || !file.existsSync()) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white54,
                        size: 48,
                      ),
                      SizedBox(height: 8),
                      Text(
                        '图片文件丢失'.tl,
                        style: TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                );
              }

              if (item.isExtremeLongImage) {
                return _LongStripFullscreenView(file: file);
              }

              return PhotoView(
                key: ValueKey('photo_view_${item.id}'),
                imageProvider: FileImage(file),
                minScale: PhotoViewComputedScale.contained * 1.0,
                maxScale: PhotoViewComputedScale.covered * 4.0,
                backgroundDecoration: const BoxDecoration(color: Colors.black),
                errorBuilder: (_, _, _, _) => Center(
                  child: Text(
                    '无法解码图片'.tl,
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
              );
            },
          ),
          if (total > 1) ...[
            if (_currentIndex > 0)
              Positioned(
                left: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: IconButton.filledTonal(
                    tooltip: '上一张'.tl,
                    onPressed: () {
                      _pageController.previousPage(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOut,
                      );
                    },
                    icon: const Icon(Icons.chevron_left),
                  ),
                ),
              ),
            if (_currentIndex < total - 1)
              Positioned(
                right: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: IconButton.filledTonal(
                    tooltip: '下一张'.tl,
                    onPressed: () {
                      _pageController.nextPage(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOut,
                      );
                    },
                    icon: const Icon(Icons.chevron_right),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _LongStripFullscreenView extends StatelessWidget {
  final File file;

  const _LongStripFullscreenView({required this.file});

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    return InteractiveViewer(
      key: const ValueKey('long_strip_interactive_viewer'),
      minScale: 1.0,
      maxScale: 4.0,
      child: SingleChildScrollView(
        key: const ValueKey('long_strip_scroll_view'),
        child: SizedBox(
          width: screenWidth,
          child: Image.file(
            file,
            width: screenWidth,
            fit: BoxFit.fitWidth,
            errorBuilder: (_, _, _) => SizedBox(
              height: 240,
              child: Center(
                child: Text(
                  '无法解码长图'.tl,
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
