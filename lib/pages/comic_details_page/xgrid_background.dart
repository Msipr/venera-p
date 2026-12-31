import 'dart:io';

import 'package:flutter/material.dart';
import 'package:venera/components/ken_burns.dart';
import 'package:venera/foundation/comic_background.dart';

/// Background layout types for comics.
enum ComicBackgroundLayoutType { xGrid }

ComicBackgroundLayoutType parseComicBackgroundLayoutType(dynamic value) {
  try {
    if (value is String) {
      final s = value.toLowerCase();
      if (s == 'xgrid') return ComicBackgroundLayoutType.xGrid;
    }
  } catch (_) {}
  return ComicBackgroundLayoutType.xGrid;
}

/// X Grid background widget extracted from original _GeometricArtCollage.
class XGridBackground extends StatelessWidget {
  const XGridBackground({
    super.key,
    required this.items,
    required this.height,
    required this.isImmersive,
  });

  final List<ComicBackgroundItem> items;
  final double height;
  final bool isImmersive;

  @override
  Widget build(BuildContext context) {
    final visibleItems = items.take(4).toList();

    if (visibleItems.isEmpty) {
      return const SizedBox.shrink();
    }

    Widget buildTile(ComicBackgroundItem item) {
      final rawFile = File(item.getFilePath());
      final cacheFile = item.getCacheFilePath();
      final resolvedFile = (cacheFile != null && File(cacheFile).existsSync())
          ? File(cacheFile)
          : rawFile;
      final alignment = item.alignment;
      final scaleValue = item.scale.clamp(0.85, 2.0);

      final image = resolvedFile.existsSync()
          ? Image.file(
              resolvedFile,
              // Decode sized for the banner viewport x DPR x max
              // Ken Burns scale: sharp while zooming, bounded memory.
              cacheWidth: CoreReadingKenBurns.decodeWidthFor(
                Size(MediaQuery.sizeOf(context).width, height),
                MediaQuery.devicePixelRatioOf(context),
              ),
              fit: BoxFit.cover,
              alignment: alignment,
              width: double.infinity,
              height: double.infinity,
            )
          : const SizedBox.shrink();

      return ClipRect(
        child: Transform.scale(
          scale: scaleValue,
          alignment: alignment,
          child: SizedBox.expand(child: image),
        ),
      );
    }

    Widget seamVertical = const SizedBox(
      width: 2,
      child: DecoratedBox(decoration: BoxDecoration(color: Color(0xFF1E1E1E))),
    );
    Widget seamHorizontal = const SizedBox(
      height: 2,
      child: DecoratedBox(decoration: BoxDecoration(color: Color(0xFF1E1E1E))),
    );

    final content = switch (visibleItems.length) {
      1 => buildTile(visibleItems.first),
      2 => Row(
        children: [
          Expanded(child: buildTile(visibleItems[0])),
          seamVertical,
          Expanded(child: buildTile(visibleItems[1])),
        ],
      ),
      3 => Row(
        children: [
          Expanded(flex: 3, child: buildTile(visibleItems[0])),
          seamVertical,
          Expanded(
            flex: 2,
            child: Column(
              children: [
                Expanded(child: buildTile(visibleItems[1])),
                seamHorizontal,
                Expanded(child: buildTile(visibleItems[2])),
              ],
            ),
          ),
        ],
      ),
      _ => Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(child: buildTile(visibleItems[0])),
                seamVertical,
                Expanded(child: buildTile(visibleItems[1])),
              ],
            ),
          ),
          seamHorizontal,
          Expanded(
            child: Row(
              children: [
                Expanded(child: buildTile(visibleItems[2])),
                seamVertical,
                Expanded(
                  child: visibleItems.length > 3
                      ? buildTile(visibleItems[3])
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      ),
    };

    return SizedBox(height: height, child: content);
  }
}
