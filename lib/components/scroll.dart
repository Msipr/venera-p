part of 'components.dart';

const double kQuickNavScrollRatio = 0.9;

int? get preloadScreensSetting {
  if (appdata.settings['quickNavEnabled'] == false) return null;
  final screens = appdata.settings['quickNavPreloadScreens'];
  if (screens is int && screens > 0 && screens <= 3) return screens;
  if (screens is num && screens.toInt() > 0 && screens.toInt() <= 3) {
    return screens.toInt();
  }
  return null;
}

double? computePreloadCacheExtent(double viewportHeight) {
  final screens = preloadScreensSetting;
  if (screens != null) {
    return screens * viewportHeight;
  }
  return null;
}

bool get shouldPreloadComicList {
  return preloadScreensSetting != null;
}

Widget wrapWithPreloadLayout({
  required BuildContext context,
  required Widget Function(BuildContext context, double? cacheExtent) builder,
}) {
  if (!shouldPreloadComicList) {
    return builder(context, null);
  }
  return LayoutBuilder(
    builder: (context, constraints) {
      final viewportHeight = constraints.hasBoundedHeight
          ? constraints.maxHeight
          : MediaQuery.of(context).size.height;
      return builder(context, computePreloadCacheExtent(viewportHeight));
    },
  );
}

class SmoothCustomScrollView extends StatelessWidget {
  const SmoothCustomScrollView(
      {super.key,
      required this.slivers,
      this.controller,
      this.providerKey,
      this.cacheExtent});

  final ScrollController? controller;

  final GlobalKey<SmoothScrollProviderState>? providerKey;

  final List<Widget> slivers;

  final double? cacheExtent;

  @override
  Widget build(BuildContext context) {
    return SmoothScrollProvider(
      key: providerKey,
      controller: controller,
      builder: (context, controller, physics) {
        return CustomScrollView(
          controller: controller,
          physics: physics,
          cacheExtent: cacheExtent,
          slivers: [
            ...slivers,
            SliverPadding(
              padding: EdgeInsets.only(
                bottom: context.padding.bottom,
              ),
            ),
          ],
        );
      },
    );
  }
}

class SmoothScrollProvider extends StatefulWidget {
  const SmoothScrollProvider(
      {super.key, this.controller, required this.builder});

  final ScrollController? controller;

  final Widget Function(BuildContext, ScrollController, ScrollPhysics) builder;

  static bool get isMouseScroll => SmoothScrollProviderState._isMouseScroll;

  @override
  State<SmoothScrollProvider> createState() => SmoothScrollProviderState();
}

class SmoothScrollProviderState extends State<SmoothScrollProvider> {
  late final ScrollController _controller;

  double? _futurePosition;

  static bool _isMouseScroll = App.isDesktop;

  late int id;

  static int _id = 0;

  var activeChildren = <int>{};

  ScrollState? parent;

  void jumpByViewport(QuickNavScrollDirection direction) {
    _futurePosition = null;
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (!position.hasContentDimensions) return;
    final target = calculateSnappedScrollOffset(
      position: position,
      context: context,
      direction: direction,
    );
    final clamped = target.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _controller.jumpTo(clamped);
  }

  ScrollPosition? get position =>
      _controller.hasClients ? _controller.position : null;

  ScrollController get controller => _controller;


  @override
  void initState() {
    _controller = widget.controller ?? ScrollController();
    super.initState();
    id = _id;
    _id++;
  }

  @override
  void didChangeDependencies() {
    parent = ScrollState.maybeOf(context);
    super.didChangeDependencies();
  }

  @override
  void dispose() {
    parent?.onChildInactive(id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (App.isMacOS) {
      return widget.builder(
        context,
        _controller,
        const ClampingScrollPhysics(),
      );
    }
    var child = Listener(
      onPointerDown: (event) {
        _futurePosition = null;
        if (_isMouseScroll) {
          setState(() {
            _isMouseScroll = false;
          });
        }
      },
      onPointerSignal: (pointerSignal) {
        if (activeChildren.isNotEmpty) {
          return;
        }
        if (pointerSignal is PointerScrollEvent) {
          if (HardwareKeyboard.instance.isShiftPressed) {
            return;
          }
          if (pointerSignal.kind == PointerDeviceKind.mouse &&
              !_isMouseScroll) {
            setState(() {
              _isMouseScroll = true;
            });
          }
          if (!_isMouseScroll) return;
          var currentLocation = _controller.position.pixels;
          var old = _futurePosition;
          _futurePosition ??= currentLocation;
          double k = (_futurePosition! - currentLocation).abs() / 1600 + 1;
          _futurePosition = _futurePosition! + pointerSignal.scrollDelta.dy * k;
          var beforeOffset = (_futurePosition! - currentLocation).abs();
          _futurePosition = _futurePosition!.clamp(
            _controller.position.minScrollExtent,
            _controller.position.maxScrollExtent,
          );
          var afterOffset = (_futurePosition! - currentLocation).abs();
          if (_futurePosition == old) return;
          var target = _futurePosition!;
          var duration = _fastAnimationDuration;
          if (afterOffset < beforeOffset) {
            duration = duration * (afterOffset / beforeOffset);
            if (duration < Duration(milliseconds: 10)) {
              duration = Duration(milliseconds: 10);
            }
          }
          _controller
              .animateTo(
            _futurePosition!,
            duration: duration,
            curve: Curves.linear,
          )
              .then((_) {
            var current = _controller.position.pixels;
            if (current == target && current == _futurePosition) {
              _futurePosition = null;
            }
          });
        }
      },
      child: ScrollState._(
        controller: _controller,
        jumpByViewport: jumpByViewport,
        onChildActive: (id) {
          activeChildren.add(id);
        },
        onChildInactive: (id) {
          activeChildren.remove(id);
        },
          child: widget.builder(
          context,
          _controller,
          _isMouseScroll
              ? const NeverScrollableScrollPhysics()
              : const ClampingScrollPhysics(),
        ),
      ),
    );

    if (parent != null) {
      return MouseRegion(
        onEnter: (_) {
          parent!.onChildActive(id);
        },
        onExit: (_) {
          parent!.onChildInactive(id);
        },
        child: child,
      );
    }

    return child;
  }
}

class ScrollState extends InheritedWidget {
  const ScrollState._({
    required this.controller,
    required super.child,
    required this.onChildActive,
    required this.onChildInactive,
    this.jumpByViewport,
  });

  final ScrollController controller;

  final void Function(int id) onChildActive;

  final void Function(int id) onChildInactive;

  final void Function(QuickNavScrollDirection direction)? jumpByViewport;

  static ScrollState of(BuildContext context) {
    final ScrollState? provider =
        context.dependOnInheritedWidgetOfExactType<ScrollState>();
    return provider!;
  }

  static ScrollState? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ScrollState>();
  }

  @override
  bool updateShouldNotify(ScrollState oldWidget) {
    return oldWidget.controller != controller;
  }
}

class AppScrollBar extends StatefulWidget {
  const AppScrollBar({
    super.key,
    required this.controller,
    required this.child,
    this.topPadding = 0,
  });

  final ScrollController controller;

  final Widget child;

  final double topPadding;

  @override
  State<AppScrollBar> createState() => _AppScrollBarState();
}

class _AppScrollBarState extends State<AppScrollBar> {
  late final ScrollController _scrollController;

  double minExtent = 0;
  double maxExtent = 0;
  double position = 0;

  double viewHeight = 0;

  final _scrollIndicatorSize = App.isDesktop ? 36.0 : 54.0;

  late final VerticalDragGestureRecognizer _dragGestureRecognizer;

  bool _isVisible = false;
  Timer? _hideTimer;
  static const _hideDuration = Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    _scrollController = widget.controller;
    _scrollController.addListener(onChanged);
    Future.microtask(onChanged);
    _dragGestureRecognizer = VerticalDragGestureRecognizer()
      ..onUpdate = onUpdate
      ..onStart = (_) {
        _showScrollbar();
      }
      ..onEnd = (_) {
        _scheduleHide();
      };
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _scrollController.removeListener(onChanged);
    _dragGestureRecognizer.dispose();
    super.dispose();
  }

  void _showScrollbar() {
    if (!_isVisible && mounted) {
      setState(() {
        _isVisible = true;
      });
    }
    _hideTimer?.cancel();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideDuration, () {
      if (mounted && _isVisible) {
        setState(() {
          _isVisible = false;
        });
      }
    });
  }

  void onUpdate(DragUpdateDetails details) {
    if (maxExtent - minExtent <= 0 ||
        viewHeight == 0 ||
        details.primaryDelta == null) {
      return;
    }
    var offset = details.primaryDelta!;
    var positionOffset =
        offset / (viewHeight - _scrollIndicatorSize) * (maxExtent - minExtent);
    _scrollController.jumpTo((position + positionOffset).clamp(
      minExtent,
      maxExtent,
    ));
  }

  void onChanged() {
    if (_scrollController.positions.isEmpty) return;
    var position = _scrollController.position;

    bool hasChanged = false;
    if (position.minScrollExtent != minExtent ||
        position.maxScrollExtent != maxExtent ||
        position.pixels != this.position) {
      hasChanged = true;
      minExtent = position.minScrollExtent;
      maxExtent = position.maxScrollExtent;
      this.position = position.pixels;
    }

    if (hasChanged) {
      _showScrollbar();
      _scheduleHide();
    }

    if (hasChanged && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constrains) {
        var scrollHeight = (maxExtent - minExtent);
        var height = constrains.maxHeight - widget.topPadding;
        viewHeight = height;
        var top = scrollHeight == 0
            ? 0.0
            : (position - minExtent) /
                scrollHeight *
                (height - _scrollIndicatorSize);
        return Stack(
          children: [
            Positioned.fill(
              child: widget.child,
            ),
            Positioned(
              top: top + widget.topPadding,
              right: 0,
              child: AnimatedOpacity(
                opacity: _isVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 200),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) => _showScrollbar(),
                  onExit: (_) => _scheduleHide(),
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (event) {
                      _dragGestureRecognizer.addPointer(event);
                    },
                    child: SizedBox(
                      width: _scrollIndicatorSize / 2,
                      height: _scrollIndicatorSize,
                      child: CustomPaint(
                        painter: _ScrollIndicatorPainter(
                          backgroundColor: context.colorScheme.surface,
                          shadowColor: context.colorScheme.shadow,
                        ),
                        child: Column(
                          children: [
                            const Spacer(),
                            Icon(Icons.arrow_drop_up, size: 18),
                            Icon(Icons.arrow_drop_down, size: 18),
                            const Spacer(),
                          ],
                        ).paddingLeft(4),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ScrollIndicatorPainter extends CustomPainter {
  final Color backgroundColor;

  final Color shadowColor;

  const _ScrollIndicatorPainter({
    required this.backgroundColor,
    required this.shadowColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    var path = Path()
      ..moveTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..arcToPoint(
        Offset(size.width, 0),
        radius: Radius.circular(size.width),
      );
    canvas.drawShadow(path, shadowColor, 2, true);
    var backgroundPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.fill;
    path = Path()
      ..moveTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..arcToPoint(
        Offset(size.width, 0),
        radius: Radius.circular(size.width),
      );
    canvas.drawPath(path, backgroundPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return oldDelegate is! _ScrollIndicatorPainter ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.shadowColor != shadowColor;
  }
}

class _ItemRange {
  final double start;
  final double end;
  final double extent;

  const _ItemRange({
    required this.start,
    required this.end,
    required this.extent,
  });
}

double _measurePinnedHeaderHeight({
  required RenderViewportBase? viewport,
  required RenderSliverMultiBoxAdaptor? firstAdaptor,
  required BuildContext? context,
  required Axis axis,
}) {
  double maxPinned = 0.0;

  // 1. Traverse preceding slivers in viewport
  if (viewport != null) {
    RenderSliver? sliver = viewport.firstChild;
    while (sliver != null && sliver != firstAdaptor) {
      final isPinned = sliver is RenderSliverPinnedPersistentHeader ||
          sliver is RenderSliverFloatingPinnedPersistentHeader ||
          (sliver.geometry != null &&
              sliver.geometry!.maxScrollObstructionExtent > 0.0);
      if (isPinned) {
        double sliverPinnedHeight = 0.0;
        if (sliver is RenderSliverPersistentHeader &&
            sliver.child != null &&
            sliver.child!.hasSize &&
            viewport.hasSize) {
          try {
            final headerChild = sliver.child!;
            if (axis == Axis.vertical) {
              final headerBottomGlobal = headerChild.localToGlobal(
                Offset(0.0, headerChild.size.height),
              );
              final viewportTopGlobal = viewport.localToGlobal(Offset.zero);
              sliverPinnedHeight = headerBottomGlobal.dy - viewportTopGlobal.dy;
            } else {
              final headerBottomGlobal = headerChild.localToGlobal(
                Offset(headerChild.size.width, 0.0),
              );
              final viewportTopGlobal = viewport.localToGlobal(Offset.zero);
              sliverPinnedHeight = headerBottomGlobal.dx - viewportTopGlobal.dx;
            }
          } catch (_) {}
        }
        if (sliverPinnedHeight <= 0.0 && sliver.geometry != null) {
          sliverPinnedHeight = sliver.geometry!.maxScrollObstructionExtent > 0.0
              ? sliver.geometry!.maxScrollObstructionExtent
              : sliver.geometry!.paintExtent;
        }
        if (sliverPinnedHeight > maxPinned) {
          maxPinned = sliverPinnedHeight;
        }
      }
      sliver = viewport.childAfter(sliver);
    }
  }

  // 2. Also check adaptor's constraints.overlap if larger
  if (firstAdaptor != null && firstAdaptor.constraints.overlap > maxPinned) {
    maxPinned = firstAdaptor.constraints.overlap;
  }

  // 3. Check for Scaffold with extendBodyBehindAppBar
  if (context != null && context.mounted) {
    try {
      final scaffoldState = context.findAncestorStateOfType<ScaffoldState>();
      if (scaffoldState != null &&
          scaffoldState.widget.extendBodyBehindAppBar &&
          scaffoldState.widget.appBar != null) {
        RenderBox? appBarBox;
        void visitor(Element element) {
          if (element.widget == scaffoldState.widget.appBar) {
            final ro = element.findRenderObject();
            if (ro is RenderBox && ro.hasSize) {
              appBarBox = ro;
            }
            return;
          }
          element.visitChildren(visitor);
        }

        (scaffoldState.context as Element).visitChildren(visitor);

        if (appBarBox != null && appBarBox!.hasSize && viewport != null && viewport.hasSize) {
          final appBarBottomGlobal = appBarBox!.localToGlobal(
            axis == Axis.vertical
                ? Offset(0.0, appBarBox!.size.height)
                : Offset(appBarBox!.size.width, 0.0),
          );
          final viewportTopGlobal = viewport.localToGlobal(Offset.zero);
          final occlusion = axis == Axis.vertical
              ? appBarBottomGlobal.dy - viewportTopGlobal.dy
              : appBarBottomGlobal.dx - viewportTopGlobal.dx;
          if (occlusion > maxPinned) {
            maxPinned = occlusion;
          }
        } else {
          final fallbackHeight =
              scaffoldState.widget.appBar!.preferredSize.height;
          if (fallbackHeight > maxPinned) {
            maxPinned = fallbackHeight;
          }
        }
      }
    } catch (_) {}
  }

  return maxPinned;
}

/// Calculates the snapped scroll offset for [direction] based on currently built item edges
/// in [RenderSliverMultiBoxAdaptor] slivers.
///
/// Rules:
/// - Down: newTop = max(itemStart) for itemStart <= visibleBottom and itemStart > visibleTop,
///   aligned to pinned header bottom (newOffset = itemStart - pinnedHeaderHeight).
/// - Up: newBottom = min(itemEnd) for itemEnd >= visibleTop and itemEnd < visibleBottom,
///   aligned to viewport bottom (newOffset = itemEnd - viewportDimension).
/// - Fallback: If no suitable items, no progress, or item taller than viewport, falls back
///   to [fallbackRatio] * viewport.
/// - Result is clamped to [position.minScrollExtent, position.maxScrollExtent].
double calculateSnappedScrollOffset({
  required ScrollPosition position,
  required BuildContext? context,
  required QuickNavScrollDirection direction,
  double fallbackRatio = kQuickNavScrollRatio,
}) {
  if (!position.hasContentDimensions || position.viewportDimension <= 0) {
    return position.pixels;
  }

  final currentTop = position.pixels;
  final viewportDimension = position.viewportDimension;
  final fallbackDelta = viewportDimension * fallbackRatio;
  final minExtent = position.minScrollExtent;
  final maxExtent = position.maxScrollExtent;

  if (context == null || !context.mounted) {
    final fallbackTarget = direction == QuickNavScrollDirection.down
        ? currentTop + fallbackDelta
        : currentTop - fallbackDelta;
    return fallbackTarget.clamp(minExtent, maxExtent);
  }

  final root = context.findRenderObject();
  if (root == null || !root.attached) {
    final fallbackTarget = direction == QuickNavScrollDirection.down
        ? currentTop + fallbackDelta
        : currentTop - fallbackDelta;
    return fallbackTarget.clamp(minExtent, maxExtent);
  }

  // 1. Locate RenderViewportBase and RenderSliverMultiBoxAdaptors
  RenderViewportBase? viewport =
      context.findAncestorRenderObjectOfType<RenderViewportBase>();
  viewport ??= _findRenderViewport(root);

  final adaptors = <RenderSliverMultiBoxAdaptor>[];
  if (viewport != null) {
    _collectAdaptors(viewport, adaptors);
  } else {
    _collectAdaptors(root, adaptors);
  }

  if (adaptors.isEmpty) {
    final fallbackTarget = direction == QuickNavScrollDirection.down
        ? currentTop + fallbackDelta
        : currentTop - fallbackDelta;
    return fallbackTarget.clamp(minExtent, maxExtent);
  }

  final firstAdaptor = adaptors.first;
  final rawPinnedHeight = _measurePinnedHeaderHeight(
    viewport: viewport,
    firstAdaptor: firstAdaptor,
    context: context,
    axis: position.axis,
  );
  // Ensure pinned bar does not exceed half viewport
  final pinnedHeaderHeight =
      rawPinnedHeight.clamp(0.0, math.max(0.0, viewportDimension * 0.5));

  // 2. Collect item ranges
  final items = <_ItemRange>[];
  for (final adaptor in adaptors) {
    final preceding = adaptor.constraints.precedingScrollExtent;
    final sliverStart = preceding.isFinite ? preceding : 0.0;

    RenderBox? child = adaptor.firstChild;
    while (child != null) {
      if (child.hasSize) {
        final extent = position.axis == Axis.vertical
            ? child.size.height
            : child.size.width;
        // Ignore 1px/hairline dividers or spacers so they don't corrupt item snapping
        if (extent <= 8.0) {
          child = adaptor.childAfter(child);
          continue;
        }
        final childOffset = adaptor.childScrollOffset(child);
        if (childOffset != null) {
          final startEdge = sliverStart + childOffset;
          final endEdge = startEdge + extent;
          items.add(_ItemRange(
            start: startEdge,
            end: endEdge,
            extent: extent,
          ));
        }
      }
      child = adaptor.childAfter(child);
    }
  }

  if (items.isEmpty) {
    final fallbackTarget = direction == QuickNavScrollDirection.down
        ? currentTop + fallbackDelta
        : currentTop - fallbackDelta;
    return fallbackTarget.clamp(minExtent, maxExtent);
  }

  // Effective visible band: below any pinned/overlay header and above the
  // bottom safe area. The first item after scrolling down and the last item
  // after scrolling up must fit entirely inside this band, so item extent
  // is compared against the band height, not the raw viewport dimension
  // (an item taller than the band but shorter than the viewport used to be
  // aligned to the header and then cut off at the bottom).
  final bottomObstruction = position.axis == Axis.vertical
      ? context.padding.bottom.clamp(0.0, viewportDimension * 0.25)
      : 0.0;
  final visibleHeight =
      viewportDimension - pinnedHeaderHeight - bottomObstruction;
  final visibleTop = currentTop + pinnedHeaderHeight;
  final visibleBottom = currentTop + viewportDimension - bottomObstruction;

  if (direction == QuickNavScrollDirection.down) {
    // Down: largest itemStart <= visibleBottom and > visibleTop whose item
    // fits the visible band, aligned to the pinned header bottom so the
    // first comic is fully visible.
    final starts = items
        .where((it) =>
            it.start <= visibleBottom + 0.5 && it.start > visibleTop + 0.5)
        .map((it) => it.start)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));

    for (final start in starts) {
      final rowItems =
          items.where((it) => (it.start - start).abs() <= 0.5);
      if (rowItems.any((it) => it.extent > visibleHeight + 0.5)) {
        continue;
      }
      final targetPixels = start - pinnedHeaderHeight;
      if (targetPixels <= currentTop + 0.5) {
        break;
      }
      return targetPixels.clamp(minExtent, maxExtent);
    }
    // No row fits the visible band: align the cut row's start to the
    // header instead of an arbitrary viewport fraction cutting both ends.
    if (starts.isNotEmpty) {
      final targetPixels = starts.first - pinnedHeaderHeight;
      if (targetPixels > currentTop + 0.5) {
        return targetPixels.clamp(minExtent, maxExtent);
      }
    }
    return (currentTop + fallbackDelta).clamp(minExtent, maxExtent);
  } else {
    // Up: smallest itemEnd >= visibleTop and < visibleBottom whose item
    // fits the visible band, aligned to the effective viewport bottom so
    // the last comic is fully visible (not truncated).
    final ends = items
        .where((it) =>
            it.end >= visibleTop - 0.5 && it.end < visibleBottom - 0.5)
        .map((it) => it.end)
        .toSet()
        .toList()
      ..sort();

    for (final end in ends) {
      final rowItems = items.where((it) => (it.end - end).abs() <= 0.5);
      if (rowItems.any((it) => it.extent > visibleHeight + 0.5)) {
        continue;
      }
      final targetPixels = end - (viewportDimension - bottomObstruction);
      if (targetPixels >= currentTop - 0.5) {
        break;
      }
      return targetPixels.clamp(minExtent, maxExtent);
    }
    if (ends.isNotEmpty) {
      final targetPixels =
          ends.first - (viewportDimension - bottomObstruction);
      if (targetPixels < currentTop - 0.5) {
        return targetPixels.clamp(minExtent, maxExtent);
      }
    }
    return (currentTop - fallbackDelta).clamp(minExtent, maxExtent);
  }
}

RenderViewportBase? _findRenderViewport(RenderObject root) {
  if (root is RenderViewportBase) return root;
  RenderViewportBase? result;
  root.visitChildren((child) {
    result ??= _findRenderViewport(child);
  });
  return result;
}

void _collectAdaptors(
  RenderObject node,
  List<RenderSliverMultiBoxAdaptor> adaptors,
) {
  if (node is RenderSliverMultiBoxAdaptor) {
    adaptors.add(node);
  }
  node.visitChildren((child) {
    _collectAdaptors(child, adaptors);
  });
}

