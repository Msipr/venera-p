import 'dart:async';
import 'dart:ui';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/gesture_buttons.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/components/reader_badges.dart';
import 'package:venera/components/custom_icon.dart';
import 'package:venera/utils/translations.dart';

IconData gestureIcon(
  String id,
  String? modeKey, {
  bool horizontalList = false,
}) => (modeKey == null && horizontalList && (id == 'up' || id == 'down'))
    ? (id == 'up' ? Icons.keyboard_arrow_left : Icons.keyboard_arrow_right)
    : switch (id) {
        'read' => Icons.auto_stories,
        'panel' => Icons.view_column_outlined,
        'prevTab' => Icons.skip_previous,
        'nextTab' => Icons.skip_next,
        _ => switch (gestureArrowDirection(id, modeKey)) {
          'left' => Icons.keyboard_arrow_left,
          'right' => Icons.keyboard_arrow_right,
          'up' => Icons.keyboard_arrow_up,
          _ => Icons.keyboard_arrow_down,
        },
      };

/// Reports the real nav-bar rect (left/right/bottom, expanded or
/// overlay drawer) so drag-to-dock geometry follows the actual bar
/// instead of an assumed 96px left edge.
class NavDockReporter extends StatefulWidget {
  const NavDockReporter({required this.side, required this.child, super.key});
  final NavDockSide side;
  final Widget child;
  @override
  State<NavDockReporter> createState() => _NavDockReporterState();
}

class _NavDockReporterState extends State<NavDockReporter> {
  Rect? _rect;
  void _report() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      _rect = box.localToGlobal(Offset.zero) & box.size;
      GestureButtonsController.instance.registerNavDock(_rect!, widget.side);
    });
  }

  @override
  void initState() {
    super.initState();
    _report();
  }

  @override
  void didUpdateWidget(NavDockReporter old) {
    super.didUpdateWidget(old);
    _report();
  }

  @override
  void dispose() {
    if (_rect != null) {
      // Never notify synchronously in dispose (tree locked). A
      // successor reporter registers post-frame and notifies itself;
      // only a pure unmount needs this deferred notification.
      GestureButtonsController.instance.clearNavDock(_rect!, notify: false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        GestureButtonsController.instance.notifyNavDockChanged();
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _report();
    return widget.child;
  }
}

/// Explicit, visible auto-merge toggle for long-press menus: label
/// says what tapping does (cancel when on, enable when off).
PopupMenuItem<String> autoMergeMenuItem(GestureButtonsController c) =>
    PopupMenuItem(
      value: 'autoMergeDock',
      child: Text(
        c.state.autoMergeDock
            ? 'Disable auto-merge to navigation bar'.tl
            : 'Enable auto-merge to navigation bar'.tl,
      ),
    );

void _tap(String id) {
  final q = QuickNavController.instance;
  switch (id) {
    case 'up':
      q.handleGestureUp();
    case 'down':
      q.handleGestureDown();
    case 'read':
      if (q.resolve().actionType == QuickNavActionType.reader) {
        q.handleExit();
      } else {
        q.handleReadComic();
      }
    case 'panel':
      q.toggleActivePane();
    case 'prevTab':
      q.handlePrevTab();
    case 'nextTab':
      q.handleNextTab();
  }
}

Widget _disc(
  BuildContext context,
  String id,
  String? modeKey, {
  bool tappable = true,
  Size? sizeOverride,
}) {
  final c = GestureButtonsController.instance;
  final w = sizeOverride?.width ?? c.state.effectiveWidth;
  final h = sizeOverride?.height ?? c.state.effectiveHeight;
  final rect = c.state.shape == GestureButtonShape.rectangle;
  final radius = BorderRadius.circular(rect ? 14 : w / 2);
  final custom = Color(c.state.customColor);
  final style = c.state.style;
  final iconSize = (w < h ? w : h) * 0.55;
  final iconColor = switch (style) {
    GestureButtonStyle.invert => Colors.white,
    GestureButtonStyle.custom =>
      custom.computeLuminance() > 0.5 ? Colors.black : Colors.white,
    GestureButtonStyle.iconTint => custom.withValues(
      alpha: c.state.customOpacity,
    ),
    _ =>
      modeKey != null ? Colors.white : Theme.of(context).colorScheme.onSurface,
  };
  final icon = Center(
    child: CustomSlotIcon(
      slot:
          'gesture_floating_${id == 'prevTab'
              ? 'prev_tab'
              : id == 'nextTab'
              ? 'next_tab'
              : id}',
      fallbackSlot:
          'gesture_${id == 'prevTab'
              ? 'prev_tab'
              : id == 'nextTab'
              ? 'next_tab'
              : id}',
      fallback: gestureIcon(
        id,
        modeKey,
        horizontalList: QuickNavController.instance.activeListHorizontal,
      ),
      size: iconSize > 48 ? 48 : iconSize,
      color: iconColor,
    ),
  );
  // Full w x h box is the hit area (large side-strip paging), icon centered.
  final disc =
      style == GestureButtonStyle.transparent ||
          style == GestureButtonStyle.iconTint
      ? SizedBox(width: w, height: h, child: icon)
      : style == GestureButtonStyle.custom ||
            style == GestureButtonStyle.backgroundTint
      ? Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            borderRadius: radius,
            color: custom.withValues(alpha: c.state.customOpacity),
            border: style == GestureButtonStyle.custom
                ? Border.all(color: Colors.white.withValues(alpha: 0.35))
                : null,
          ),
          child: icon,
        )
      : style == GestureButtonStyle.frosted
      ? ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: Container(
              width: w,
              height: h,
              decoration: BoxDecoration(
                borderRadius: radius,
                color: modeKey != null
                    ? Colors.black.withValues(alpha: 0.35)
                    : Theme.of(
                        context,
                      ).colorScheme.surface.withValues(alpha: 0.35),
                border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
              ),
              child: icon,
            ),
          ),
        )
      : ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: const ColorFilter.matrix([
              -1,
              0,
              0,
              0,
              255,
              0,
              -1,
              0,
              0,
              255,
              0,
              0,
              -1,
              0,
              255,
              0,
              0,
              0,
              1,
              0,
            ]),
            child: Container(
              width: w,
              height: h,
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: Colors.grey.withValues(alpha: 0.5),
                  width: 0.5,
                ),
              ),
              child: icon,
            ),
          ),
        );
  if (!tappable) return disc;
  return GestureDetector(
    key: ValueKey('floating-gesture-$id'),
    behavior: HitTestBehavior.opaque,
    onTap: () => _tap(id),
    child: disc,
  );
}

/// Combined ^/v pair, horizontal or vertical per orientation setting
/// (auto: horizontal in LTR/RTL reading, vertical otherwise).
Widget gesturePairColumn(
  BuildContext context,
  String? modeKey, {
  bool tappable = true,
}) {
  final c = GestureButtonsController.instance;
  final capped = c.state.cappedSize(
    MediaQuery.sizeOf(context),
    count: 2,
    horizontal: c.state.pairHorizontal(modeKey),
  );
  final children = <Widget>[
    for (final id in c.state.order) ...[
      _disc(context, id, modeKey, tappable: tappable, sizeOverride: capped),
      if (id != c.state.order.last) const SizedBox(width: 8, height: 8),
    ],
  ];
  return c.state.pairHorizontal(modeKey)
      ? Row(mainAxisSize: MainAxisSize.min, children: children)
      : Column(mainAxisSize: MainAxisSize.min, children: children);
}

Widget gestureTrioColumn(BuildContext context, {bool tappable = true}) {
  final c = GestureButtonsController.instance;
  final ids = trioIdsForMode(c.state.trioMode);
  final capped = c.state.cappedSize(
    MediaQuery.sizeOf(context),
    count: ids.length,
  );
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final id in ids) ...[
        _disc(context, id, null, tappable: tappable, sizeOverride: capped),
        if (id != ids.last) const SizedBox(height: 8),
      ],
    ],
  );
}

/// Stationary long-press (~800ms, move <=12px cancels) or right-click menu,
/// while the 300ms LongPressDraggable inside still handles drag on move.
/// Menu opening suppresses the in-progress drag's drop.
class StationaryMenu extends StatefulWidget {
  const StationaryMenu({
    required this.onMenu,
    required this.child,
    this.claimLongPressArena = false,
    super.key,
  });
  final void Function(Offset globalPos) onMenu;
  final Widget child;

  /// Claim the gesture arena with an 800ms long-press recognizer.
  /// Required where the child is a plain tap target with no draggable
  /// of its own (bottom-bar IconButtons): the Listener below never
  /// joins the arena, so without this the tap recognizer also fires
  /// on release after the menu long-press. Leave off around
  /// LongPressDraggables, whose own recognizer already wins the arena.
  final bool claimLongPressArena;
  @override
  State<StationaryMenu> createState() => _StationaryMenuState();
}

class _StationaryMenuState extends State<StationaryMenu> {
  Timer? _timer;
  Offset? _downPos;
  bool _menuReady = false;
  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final listener = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        if (e.buttons & kSecondaryMouseButton != 0) {
          GestureButtonsController.instance.suppressNextDrop = true;
          widget.onMenu(e.position);
          return;
        }
        _downPos = e.position;
        _menuReady = false;
        _timer?.cancel();
        _timer = Timer(const Duration(milliseconds: 800), () {
          // Do not showMenu while the pointer is still down: the drag
          // avatar is active and the eventual pointer-up lands on the
          // menu barrier, dismissing it instantly on a real device
          // (perceived as "long-press does nothing"). Mark ready and
          // open on release instead; suppress the drag drop meanwhile.
          _menuReady = true;
          GestureButtonsController.instance.suppressNextDrop = true;
        });
      },
      onPointerMove: (e) {
        // Touch jitter on a real device easily exceeds 12px; only a
        // deliberate drag (>28px) cancels the stationary menu.
        if (!_menuReady &&
            _downPos != null &&
            (e.position - _downPos!).distance > 28) {
          _timer?.cancel();
        }
      },
      onPointerUp: (e) {
        _timer?.cancel();
        if (_menuReady) {
          _menuReady = false;
          final pos = _downPos ?? e.position;
          // After drag-end processing of this same pointer-up.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onMenu(pos);
          });
        }
        _downPos = null;
      },
      onPointerCancel: (_) {
        _timer?.cancel();
        _menuReady = false;
        _downPos = null;
      },
      child: widget.child,
    );
    if (!widget.claimLongPressArena) return listener;
    // Same 800ms as the stationary timer: winning the arena rejects
    // the child's tap recognizer, so releasing after the menu
    // long-press cannot also page/exit/switch. Menu opening itself
    // still happens on release via the Listener above.
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                duration: const Duration(milliseconds: 800),
              ),
              (recognizer) {
                recognizer.onLongPressStart = (details) {
                  _downPos ??= details.globalPosition;
                  _menuReady = true;
                  GestureButtonsController.instance.suppressNextDrop = true;
                };
              },
            ),
      },
      child: listener,
    );
  }
}

/// Menu rendered in the nearest Overlay instead of via [showMenu].
///
/// The floating layer is mounted in `MaterialApp.builder`, OUTSIDE the
/// Navigator, so `showMenu` (which pushes a route) throws
/// "Navigator operation requested with a context that does not include
/// a Navigator" and no menu ever appears on device. Inserting into the
/// floating layer's own Overlay also keeps the menu above the reader
/// and above the floating buttons themselves. Docked (in-nav) callers
/// get the Navigator's Overlay, which works the same way.
Future<String?> _showGestureMenu(
  BuildContext context,
  Offset pos,
  List<PopupMenuEntry<String>> items,
) {
  final overlay = Overlay.of(context);
  final completer = Completer<String?>();
  late OverlayEntry entry;
  void close(String? value) {
    if (completer.isCompleted) return;
    entry.remove();
    // Right-click opens the menu with no drag-end to consume the
    // drop suppression; clear it so the next real drag still drops.
    GestureButtonsController.instance.suppressNextDrop = false;
    completer.complete(value);
  }

  entry = OverlayEntry(
    builder: (ctx) {
      final size = MediaQuery.sizeOf(ctx);
      final width = size.width < 296 ? size.width - 16 : 280.0;
      var estHeight = 0.0;
      for (final item in items) {
        estHeight += item is PopupMenuDivider ? 17 : 48;
      }
      final left = pos.dx.clamp(
        8.0,
        (size.width - width - 8).clamp(8.0, size.width),
      );
      final top = pos.dy.clamp(
        8.0,
        (size.height - estHeight - 8).clamp(8.0, size.height),
      );
      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => close(null),
              child: const ColoredBox(color: Colors.transparent),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            width: width,
            child: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: size.height - 16),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final item in items)
                        if (item is PopupMenuDivider)
                          const Divider(height: 17)
                        else if (item is PopupMenuItem<String>)
                          InkWell(
                            onTap: item.enabled
                                ? () => close(item.value)
                                : null,
                            child: SizedBox(
                              height: 48,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: item.child,
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
  overlay.insert(entry);
  return completer.future;
}

Future<void> showGesturePairMenu(
  BuildContext context,
  Offset pos,
  Offset centerNorm,
) async {
  final c = GestureButtonsController.instance;
  final choice = await _showGestureMenu(context, pos, [
    if (c.state.pairCombined)
      PopupMenuItem(value: 'dissolve', child: Text('Split gesture pair'.tl))
    else
      PopupMenuItem(value: 'combine', child: Text('Combine gesture pair'.tl)),
    PopupMenuItem(value: 'swap', child: Text('Swap button positions'.tl)),
    if (c.state.isFloating || !c.state.pairCombined)
      PopupMenuItem(
        value: 'dock',
        child: Text('Dock back to navigation bar'.tl),
      ),
    PopupMenuItem(value: 'horizontal', child: Text('Horizontal layout'.tl)),
    PopupMenuItem(value: 'vertical', child: Text('Vertical layout'.tl)),
    PopupMenuItem(value: 'auto', child: Text('Auto orientation'.tl)),
    autoMergeMenuItem(c),
    PopupMenuItem(value: 'settings', child: Text('Gesture button settings'.tl)),
  ]);
  switch (choice) {
    case 'autoMergeDock':
      c.setAutoMergeDock(!c.state.autoMergeDock);
    case 'dissolve':
      c.dissolvePair(
        centerNorm,
        dy:
            (c.state.cappedSize(MediaQuery.sizeOf(context), count: 2).height +
                8) /
            MediaQuery.sizeOf(context).height /
            2,
      );
    case 'combine':
      c.combinePair(centerNorm);
    case 'swap':
      c.swapPairOrder();
    case 'dock':
      c.combinePair(centerNorm);
      c.dockPair();
    case 'horizontal':
      c.setOrientation(GestureOrientation.horizontal);
    case 'vertical':
      c.setOrientation(GestureOrientation.vertical);
    case 'auto':
      c.setOrientation(GestureOrientation.auto);
    case 'settings':
      if (context.mounted) showGestureButtonsSettings(context);
  }
}

Future<void> showGestureTrioMenu(
  BuildContext context,
  Offset pos,
  Offset centerNorm,
) async {
  final c = GestureButtonsController.instance;
  PopupMenuItem<String> mode(String v, String label) => PopupMenuItem(
    value: 'mode:$v',
    child: Row(
      children: [
        if (c.state.trioMode == v)
          const Icon(Icons.check, size: 18)
        else
          const SizedBox(width: 18),
        const SizedBox(width: 8),
        Flexible(child: Text(label)),
      ],
    ),
  );
  final choice = await _showGestureMenu(context, pos, [
    mode('trio', 'Panel + tab buttons'.tl),
    mode('panelOnly', 'Panel button only'.tl),
    mode('tabPair', 'Tab buttons only'.tl),
    mode('prevOnly', 'Previous tab only'.tl),
    mode('nextOnly', 'Next tab only'.tl),
    const PopupMenuDivider(),
    if (c.state.trioCombined)
      PopupMenuItem(value: 'dissolve', child: Text('Split button group'.tl))
    else
      PopupMenuItem(value: 'combine', child: Text('Combine button group'.tl)),
    PopupMenuItem(value: 'dock', child: Text('Dock back to navigation bar'.tl)),
    autoMergeMenuItem(c),
    PopupMenuItem(value: 'settings', child: Text('Gesture button settings'.tl)),
  ]);
  if (choice == null) return;
  if (choice == 'autoMergeDock') {
    c.setAutoMergeDock(!c.state.autoMergeDock);
    return;
  }
  if (choice.startsWith('mode:')) {
    c.setTrioMode(choice.substring(5));
  } else if (choice == 'dissolve') {
    c.dissolveTrio(centerNorm);
  } else if (choice == 'combine') {
    c.setTrioFloating(centerNorm);
  } else if (choice == 'dock') {
    c.dockTrio();
  } else if (choice == 'settings' && context.mounted) {
    showGestureButtonsSettings(context);
  }
}

Future<void> showGestureReadMenu(BuildContext context, Offset pos) async {
  final c = GestureButtonsController.instance;
  final choice = await _showGestureMenu(context, pos, [
    if (c.state.readAttachedTo != null)
      PopupMenuItem(value: 'detach', child: Text('Detach button'.tl)),
    PopupMenuItem(value: 'dock', child: Text('Dock back to navigation bar'.tl)),
    autoMergeMenuItem(c),
    PopupMenuItem(value: 'settings', child: Text('Gesture button settings'.tl)),
  ]);
  switch (choice) {
    case 'autoMergeDock':
      c.setAutoMergeDock(!c.state.autoMergeDock);
    case 'detach':
      c.detachRead();
    case 'dock':
      c.dockRead();
    case 'settings':
      if (context.mounted) showGestureButtonsSettings(context);
  }
}

/// Single shared gesture-button settings tiles, used by both the
/// floating sheet and Reader settings (same controller, same
/// `gestureButtonsPrefs` key, same control set incl. trio mode/combine).
/// [onChanged] is called after every mutation so the host can rebuild.
List<Widget> gestureButtonSettingTiles({
  required void Function() onChanged,
  bool includeHeader = true,
}) {
  GestureButtonsController.instance.ensureLoaded();
  final c = GestureButtonsController.instance;
  void update(void Function() f) {
    f();
    onChanged();
  }

  return [
    if (includeHeader)
      Builder(
        builder: (context) => ListTile(
          key: const ValueKey('reader-gesture-settings-header'),
          title: Text(
            'Gesture button settings'.tl,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          subtitle: Text('${c.state.style.name} · ${c.state.size.name}'.tl),
        ),
      ),
    ListTile(
      key: const ValueKey('reader-gesture-size'),
      title: Text('Floating gesture button size'.tl),
      trailing: SegmentedButton<GestureButtonSize>(
        segments: const [
          ButtonSegment(value: GestureButtonSize.small, label: Text('S')),
          ButtonSegment(value: GestureButtonSize.medium, label: Text('M')),
          ButtonSegment(value: GestureButtonSize.large, label: Text('L')),
        ],
        selected: {c.state.size},
        onSelectionChanged: (v) => update(() => c.setSize(v.first)),
      ),
    ),
    ListTile(
      key: const ValueKey('reader-gesture-shape'),
      title: Text('Floating gesture button shape'.tl),
      trailing: SegmentedButton<GestureButtonShape>(
        segments: [
          ButtonSegment(
            value: GestureButtonShape.circle,
            label: Text('Circle'.tl),
          ),
          ButtonSegment(
            value: GestureButtonShape.rectangle,
            label: Text('Rectangle'.tl),
          ),
        ],
        selected: {c.state.shape},
        onSelectionChanged: (v) => update(() => c.setShape(v.first)),
      ),
    ),
    if (c.state.shape == GestureButtonShape.rectangle) ...[
      ListTile(
        key: const ValueKey('reader-gesture-width'),
        title: Text('Button width'.tl),
        trailing: SizedBox(
          width: 160,
          child: Slider(
            value: c.state.buttonWidth,
            min: 36,
            max: 200,
            onChanged: (v) => update(() => c.setButtonWidth(v)),
          ),
        ),
      ),
      ListTile(
        key: const ValueKey('reader-gesture-height'),
        title: Text('Button height'.tl),
        trailing: SizedBox(
          width: 160,
          child: Slider(
            value: c.state.buttonHeight,
            min: 36,
            max: 600,
            onChanged: (v) => update(() => c.setButtonHeight(v)),
          ),
        ),
      ),
    ],
    ListTile(
      key: const ValueKey('reader-gesture-style'),
      title: Text('Floating gesture button style'.tl),
      subtitle: Wrap(
        spacing: 8,
        children: [
          for (final (style, label) in const [
            (GestureButtonStyle.frosted, 'Frosted'),
            (GestureButtonStyle.invert, 'Invert'),
            (GestureButtonStyle.custom, 'Custom'),
            (GestureButtonStyle.transparent, 'Transparent'),
            (GestureButtonStyle.iconTint, 'Icon tint'),
            (GestureButtonStyle.backgroundTint, 'Background tint'),
          ])
            ChoiceChip(
              label: Text(label.tl),
              selected: c.state.style == style,
              onSelected: (_) => update(() => c.setStyle(style)),
            ),
        ],
      ),
    ),
    if (c.state.style.usesCustomColor) ...[
      Builder(
        builder: (context) => ListTile(
          title: Text('Floating gesture button color'.tl),
          trailing: Wrap(
            spacing: 8,
            children: [
              for (final argb in const [
                0xFF2196F3,
                0xFFE91E63,
                0xFF4CAF50,
                0xFFFF9800,
                0xFF9C27B0,
                0xFF000000,
                0xFFFFFFFF,
              ])
                GestureDetector(
                  key: ValueKey('gesture-color-$argb'),
                  onTap: () => update(() => c.setCustomColor(argb)),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(argb),
                      border: Border.all(
                        color: c.state.customColor == argb
                            ? Theme.of(context).colorScheme.primary
                            : Colors.grey,
                        width: c.state.customColor == argb ? 3 : 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      ListTile(
        title: Text('Floating gesture button opacity'.tl),
        trailing: SizedBox(
          width: 160,
          child: Slider(
            value: c.state.customOpacity,
            min: 0.1,
            max: 1.0,
            onChanged: (v) => update(() => c.setCustomOpacity(v)),
          ),
        ),
      ),
    ],
    ListTile(
      key: const ValueKey('reader-gesture-orientation'),
      title: Text('Gesture pair orientation'.tl),
      subtitle: Wrap(
        spacing: 8,
        children: [
          for (final (o, label) in const [
            (GestureOrientation.auto, 'Auto orientation'),
            (GestureOrientation.horizontal, 'Horizontal layout'),
            (GestureOrientation.vertical, 'Vertical layout'),
          ])
            ChoiceChip(
              label: Text(label.tl),
              selected: c.state.orientation == o,
              onSelected: (_) => update(() => c.setOrientation(o)),
            ),
        ],
      ),
    ),
    SwitchListTile(
      key: const ValueKey('reader-gesture-combine'),
      title: Text('Combine gesture pair'.tl),
      value: c.state.pairCombined,
      onChanged: (v) => update(
        () => v
            ? c.combinePair(c.state.floatingPair ?? const Offset(0.85, 0.5))
            : c.dissolvePair(c.state.floatingPair ?? const Offset(0.85, 0.5)),
      ),
    ),
    ListTile(
      key: const ValueKey('reader-gesture-trio-mode'),
      title: Text('Panel button group'.tl),
      // Subtitle (not trailing) so narrow 360dp tiles cannot overflow.
      subtitle: Align(
        alignment: Alignment.centerLeft,
        child: OverlayMenuButton<String>(
          value: c.state.trioMode,
          items: const ['trio', 'panelOnly', 'tabPair', 'prevOnly', 'nextOnly'],
          labelOf: (v) => switch (v) {
            'panelOnly' => 'Panel button only'.tl,
            'tabPair' => 'Tab buttons only'.tl,
            'prevOnly' => 'Previous tab only'.tl,
            'nextOnly' => 'Next tab only'.tl,
            _ => 'Panel + tab buttons'.tl,
          },
          onChanged: (v) => update(() => c.setTrioMode(v)),
        ),
      ),
    ),
    SwitchListTile(
      key: const ValueKey('reader-gesture-trio-combined'),
      title: Text('Combine button group'.tl),
      value: c.state.trioCombined,
      onChanged: (v) => update(
        () => v
            ? c.setTrioFloating(c.state.trioFloating ?? const Offset(0.85, 0.3))
            : c.dissolveTrio(c.state.trioFloating ?? const Offset(0.85, 0.3)),
      ),
    ),
    SwitchListTile(
      key: const ValueKey('reader-gesture-auto-merge-dock'),
      title: Text('Auto-merge / dock to navigation bar'.tl),
      value: c.state.autoMergeDock,
      onChanged: (v) => update(() => c.setAutoMergeDock(v)),
    ),
    SwitchListTile(
      key: const ValueKey('gesture_autohide_reader_settings'),
      title: Text('Auto-hide in reader settings'.tl),
      value: c.state.autoHideInReaderSettings,
      onChanged: (v) => update(() => c.setAutoHideInReaderSettings(v)),
    ),
    SwitchListTile(
      key: const ValueKey('gesture_autohide_overview'),
      title: Text('Auto-hide in tab overview'.tl),
      value: c.state.autoHideInOverview,
      onChanged: (v) => update(() => c.setAutoHideInOverview(v)),
    ),
    SwitchListTile(
      key: const ValueKey('gesture_autohide_single_pane'),
      title: Text('Auto-hide in single-pane mode'.tl),
      value: c.state.autoHideInSinglePane,
      onChanged: (v) => update(() => c.setAutoHideInSinglePane(v)),
    ),
  ];
}

/// Style/size/combination settings sheet (also from long-pressing the
/// sidebar settings button).
Future<void> showGestureButtonsSettings(BuildContext context) {
  GestureButtonsController.instance.ensureLoaded();
  // Overlay entry, not showModalBottomSheet: floating callers live
  // outside the Navigator (see _showGestureMenu).
  final overlay = Overlay.of(context);
  final completer = Completer<void>();
  late OverlayEntry entry;
  void close() {
    if (completer.isCompleted) return;
    entry.remove();
    completer.complete();
  }

  entry = OverlayEntry(
    builder: (context) => Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: close,
            child: const ColoredBox(color: Colors.black54),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.85,
              ),
              child: StatefulBuilder(
                builder: (context, setState) {
                  return SafeArea(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ...gestureButtonSettingTiles(
                            onChanged: () => setState(() {}),
                          ),
                          ...readerBadgeSettingTiles(
                            onChanged: () => setState(() {}),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    ),
  );
  overlay.insert(entry);
  return completer.future;
}

/// Persistent floating layer at app shell root: gesture pair (combined or
/// split singles) and panel/tab trio (hidden while reading).
class FloatingGestureLayer extends StatelessWidget {
  const FloatingGestureLayer({super.key});
  @override
  Widget build(BuildContext context) {
    // Mounted in MaterialApp.builder, OUTSIDE the Navigator: without an
    // Overlay ancestor LongPressDraggable cannot start a drag at all.
    return Overlay(initialEntries: [OverlayEntry(builder: _buildLayer)]);
  }

  Widget _unit(
    BuildContext context, {
    required Key key,
    required String dragData,
    required Offset centerNorm,
    required Size unitSize,
    required Widget Function() childBuilder,
    required Widget feedback,
    required void Function(Offset centerNorm, bool wasAccepted) onDrop,
    required void Function(Offset globalPos) onMenu,
  }) {
    final c = GestureButtonsController.instance;

    // G-1 per-unit auto-hide.
    final q = QuickNavController.instance;
    final desktopId = q.activeDesktopId;
    bool ov(String pane) => c.isOverviewOpen(desktopId, pane);
    bool rs(String pane) => c.isReaderSettingsOpen(desktopId, pane);
    final hide = shouldAutoHideGestureUnit(
      state: c.state,
      centerNormX: centerNorm.dx,
      isDualPane: q.isDualPaneActive || c.dualPaneReported,
      activePane: switch (q.activePane) {
        QuickNavPane.left => GesturePaneSide.left,
        QuickNavPane.right => GesturePaneSide.right,
        QuickNavPane.single => GesturePaneSide.single,
      },
      overviewOpenLeft: ov('left'),
      overviewOpenRight: ov('right'),
      overviewOpenSingle: ov('single'),
      readerSettingsOpenLeft: rs('left'),
      readerSettingsOpenRight: rs('right'),
      readerSettingsOpenSingle: rs('single'),
      splitXNorm: c.splitXNorm,
      fullscreenReaderSettingsOpen: c.isFullscreenReaderSettingsOpen,
      dragging: c.draggingUnitKeys.contains(key.toString()),
    );
    if (hide) return const SizedBox.shrink();
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final center = Offset(
      centerNorm.dx * size.width,
      centerNorm.dy * size.height,
    );
    double clampCenter(double v, double lo, double hi) =>
        hi < lo ? (lo + hi) / 2 : v.clamp(lo, hi);
    final left =
        clampCenter(
          center.dx,
          padding.left + unitSize.width / 2,
          size.width - padding.right - unitSize.width / 2,
        ) -
        unitSize.width / 2;
    final top =
        clampCenter(
          center.dy,
          padding.top + unitSize.height / 2,
          size.height - padding.bottom - unitSize.height / 2,
        ) -
        unitSize.height / 2;
    return Positioned(
      left: left,
      top: top,
      child: StationaryMenu(
        onMenu: onMenu,
        child: LongPressDraggable<String>(
          key: key,
          delay: const Duration(milliseconds: 300),
          data: dragData,
          feedback: Material(type: MaterialType.transparency, child: feedback),
          childWhenDragging: Opacity(opacity: 0.35, child: childBuilder()),
          onDragStarted: () {
            c.setPairDragging(true);
            c.setUnitDragging(key.toString(), true);
          },
          onDraggableCanceled: (_, __) {
            c.setPairDragging(false);
            c.setUnitDragging(key.toString(), false);
          },
          onDragEnd: (details) {
            c.setPairDragging(false);
            c.setUnitDragging(key.toString(), false);
            if (c.suppressNextDrop) {
              c.suppressNextDrop = false;
              c.consumeNavSlotAcceptedPairDrag(); // no stale acceptor flag
              return;
            }
            final fbCenter =
                details.offset +
                Offset(unitSize.width / 2, unitSize.height / 2);
            onDrop(
              Offset(fbCenter.dx / size.width, fbCenter.dy / size.height),
              details.wasAccepted,
            );
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: unitSize.width,
              height: unitSize.height,
              child: childBuilder(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLayer(BuildContext context) {
    GestureButtonsController.instance.ensureLoaded();
    return ListenableBuilder(
      listenable: Listenable.merge([
        GestureButtonsController.instance,
        QuickNavController.instance,
      ]),
      builder: (context, _) {
        final c = GestureButtonsController.instance;
        final modeKey = QuickNavController.instance.displayReaderModeKey;
        final screen = MediaQuery.sizeOf(context);
        final single = c.state.cappedSize(screen);
        final d = single.width;
        final dh = single.height;
        final mergeDist = (d < dh ? d : dh) * 0.9; // physical px
        final units = <Widget>[];
        // Gesture pair / singles.
        if (c.state.pairCombined && c.state.floatingPair != null) {
          final unitSize = c.state.pairUnitSize(screen, modeKey);
          units.add(
            _unit(
              context,
              key: const ValueKey('floating-gesture-pair'),
              dragData: gesturePairDragData,
              centerNorm: c.state.floatingPair!,
              unitSize: unitSize,
              childBuilder: () => gesturePairColumn(context, modeKey),
              feedback: gesturePairColumn(context, modeKey, tappable: false),
              onMenu: (pos) =>
                  showGesturePairMenu(context, pos, c.state.floatingPair!),
              onDrop: (center, _) {
                // Acceptor flag, not wasAccepted/geometry: a nav slot
                // already docked the pair there. Edge grab / large
                // rectangle feedback centre can lie outside the nav
                // inflate, and a panel target accepting the drag
                // (wasAccepted) must still float below.
                if (c.consumeNavSlotAcceptedPairDrag()) return;
                final centerPx = Offset(
                  center.dx * screen.width,
                  center.dy * screen.height,
                );
                if (c.state.autoMergeDock && c.isInNavDock(centerPx)) {
                  c.dockPair();
                } else {
                  c.setFloatingPair(center);
                }
              },
            ),
          );
        } else if (!c.state.pairCombined) {
          for (final id in c.state.order) {
            final pos = c.state.floatingSingles[id];
            if (pos == null) continue;
            units.add(
              _unit(
                context,
                key: ValueKey('floating-gesture-single-$id'),
                dragData: 'gesture-single-$id',
                centerNorm: pos,
                unitSize: Size(d, dh),
                childBuilder: () => _disc(context, id, modeKey),
                feedback: _disc(context, id, modeKey, tappable: false),
                onMenu: (p) => showGesturePairMenu(context, p, pos),
                onDrop: (center, _) {
                  if (c.state.autoMergeDock &&
                      c.isInNavDock(
                        Offset(
                          center.dx * screen.width,
                          center.dy * screen.height,
                        ),
                      )) {
                    // Dragged back to the nav bar: restore combined pair.
                    c.combinePair(center);
                    c.dockPair();
                    return;
                  }
                  // Overlap with the other single re-combines the pair.
                  c.setSinglePos(id, center, mergeDist, screenSize: screen);
                },
              ),
            );
          }
        }
        // Sidebar reading button dragged out (may be overlap-attached).
        if (c.state.readFloating != null) {
          units.add(
            _unit(
              context,
              key: const ValueKey('floating-gesture-read'),
              dragData: gestureReadDragData,
              centerNorm: c.state.readFloating!,
              unitSize: Size(d, dh),
              childBuilder: () => _disc(context, 'read', modeKey),
              feedback: _disc(context, 'read', modeKey, tappable: false),
              onMenu: (pos) => showGestureReadMenu(context, pos),
              onDrop: (center, _) {
                if (c.state.autoMergeDock &&
                    c.isInNavDock(
                      Offset(
                        center.dx * screen.width,
                        center.dy * screen.height,
                      ),
                    )) {
                  c.dockRead();
                } else {
                  c.setReadFloating(center, mergeDist, screenSize: screen);
                }
              },
            ),
          );
        }
        // Panel/tab trio: never shown while reading, and wholly
        // auto-hidden in bottom-nav mode (G-2). Persisted trio
        // coordinates are untouched, so widening restores them.
        // A read button attached to the trio renders as its own
        // unit above and is unaffected.
        if (modeKey == null && c.navDockSide != NavDockSide.bottom) {
          if (c.state.trioCombined && c.state.trioFloating != null) {
            units.add(
              _unit(
                context,
                key: const ValueKey('floating-gesture-trio'),
                dragData: gestureTrioDragData,
                centerNorm: c.state.trioFloating!,
                unitSize: c.state.trioUnitSize(screen),
                childBuilder: () => gestureTrioColumn(context),
                feedback: gestureTrioColumn(context, tappable: false),
                onMenu: (pos) =>
                    showGestureTrioMenu(context, pos, c.state.trioFloating!),
                onDrop: (center, _) {
                  if (c.state.autoMergeDock &&
                      c.isInNavDock(
                        Offset(
                          center.dx * screen.width,
                          center.dy * screen.height,
                        ),
                      )) {
                    c.dockTrio(); // dragged back to the nav bar: restore
                  } else {
                    c.setTrioFloating(center);
                  }
                },
              ),
            );
          } else if (!c.state.trioCombined) {
            for (final id in trioIdsForMode(c.state.trioMode)) {
              final pos = c.state.trioSingles[id];
              if (pos == null) continue;
              units.add(
                _unit(
                  context,
                  key: ValueKey('floating-gesture-trio-single-$id'),
                  dragData: 'gesture-trio-single-$id',
                  centerNorm: pos,
                  unitSize: Size(d, dh),
                  childBuilder: () => _disc(context, id, null),
                  feedback: _disc(context, id, null, tappable: false),
                  onMenu: (p) => showGestureTrioMenu(context, p, pos),
                  onDrop: (center, _) {
                    if (c.state.autoMergeDock &&
                        c.isInNavDock(
                          Offset(
                            center.dx * screen.width,
                            center.dy * screen.height,
                          ),
                        )) {
                      c.dockTrio();
                    } else {
                      // Overlap with another single re-combines the group.
                      c.setTrioSinglePos(
                        id,
                        center,
                        mergeDist,
                        screenSize: screen,
                      );
                    }
                  },
                ),
              );
            }
          }
        }
        if (units.isEmpty) return const SizedBox.shrink();
        return Stack(children: units);
      },
    );
  }
}
