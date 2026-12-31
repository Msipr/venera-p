import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

enum QuickNavPane { left, right, single }

enum QuickNavScrollDirection { up, down }

enum QuickNavMode { browse, reading }

enum QuickNavActionType { reader, scroll, none }

class QuickNavResolvedState {
  final QuickNavActionType actionType;
  final QuickNavReaderTarget? readerTarget;
  final QuickNavPane? scrollPane;
  final bool canUp;
  final bool canDown;
  final bool canExit;
  final String? upLabel;
  final String? downLabel;
  final QuickNavComicDetailTarget? comicTarget;
  final bool canReadComic;
  final String? readLabel;
  final String? readerModeKey;

  const QuickNavResolvedState({
    required this.actionType,
    this.readerTarget,
    this.scrollPane,
    required this.canUp,
    required this.canDown,
    required this.canExit,
    this.upLabel,
    this.downLabel,
    this.comicTarget,
    this.canReadComic = false,
    this.readLabel,
    this.readerModeKey,
  });
}

typedef QuickNavScrollCallback =
    void Function(QuickNavScrollDirection direction);

typedef QuickNavStepCallback =
    double Function(ScrollMetrics metrics, QuickNavScrollDirection direction);

class QuickNavExclude extends InheritedWidget {
  const QuickNavExclude({super.key, required super.child});

  static bool isExcluded(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<QuickNavExclude>() !=
        null;
  }

  @override
  bool updateShouldNotify(covariant InheritedWidget oldWidget) => false;
}

bool _isPageScrollPhysics(ScrollPhysics? physics) {
  ScrollPhysics? current = physics;
  while (current != null) {
    if (current is PageScrollPhysics) return true;
    current = current.parent;
  }
  return false;
}

bool _isContextActive(BuildContext context) {
  if (!context.mounted) return false;
  if (context is Element) {
    bool active = true;
    assert(() {
      active = context.debugIsActive;
      return true;
    }());
    if (!active) return false;

    try {
      final ro = context.renderObject;
      if (ro == null || !ro.attached) {
        return false;
      }
    } catch (_) {
      return false;
    }
  }
  return true;
}

bool _isExcluded(BuildContext context, ScrollPosition? position) {
  if (!_isContextActive(context)) {
    return true;
  }
  try {
    if (context.findAncestorWidgetOfExactType<EditableText>() != null) {
      return true;
    }
    if (context.findAncestorWidgetOfExactType<QuickNavExclude>() != null) {
      return true;
    }
    if (context.findAncestorWidgetOfExactType<PageView>() != null) {
      return true;
    }
  } catch (_) {
    return true;
  }
  if (position != null && _isPageScrollPhysics(position.physics)) {
    return true;
  }
  return false;
}

class _QuickNavTarget {
  final Object token;
  final QuickNavScrollCallback scrollPage;
  final bool Function() canScroll;
  final QuickNavStepCallback? customStep;
  final VoidCallback? afterScroll;
  final bool Function()? canDown;
  final bool Function()? canUp;
  final String? Function()? downLabel;
  final String? Function()? upLabel;
  final bool Function()? isHorizontalList;

  _QuickNavTarget({
    required this.token,
    required this.scrollPage,
    bool Function()? canScroll,
    this.customStep,
    this.afterScroll,
    this.canDown,
    this.canUp,
    this.downLabel,
    this.upLabel,
    this.isHorizontalList,
  }) : canScroll = canScroll ?? (() => true);
}

class QuickNavReaderTarget {
  final Object token;
  final QuickNavPane pane;
  final BuildContext context;
  final VoidCallback toNextPage;
  final VoidCallback toPrevPage;
  final VoidCallback exit;
  final bool fullContent;
  final String? Function()? modeKeyOf;

  QuickNavReaderTarget({
    required this.token,
    required this.pane,
    required this.context,
    required this.toNextPage,
    required this.toPrevPage,
    required this.exit,
    this.fullContent = false,
    this.modeKeyOf,
  });

  bool get isValid {
    if (!_isContextActive(context)) return false;
    bool tickerActive = true;
    try {
      tickerActive = TickerMode.valuesOf(context).enabled;
    } catch (_) {
      tickerActive = true;
    }
    if (!tickerActive) return false;

    final route = _safeModalRoute(context);
    if (route != null && (!route.isCurrent || route.offstage)) {
      return false;
    }

    if (_isRenderObjectOffstageOrHidden(context)) {
      return false;
    }
    return true;
  }
}

class QuickNavComicDetailTarget {
  final Object token;
  final QuickNavPane pane;
  final BuildContext context;
  final bool Function() canRead;
  final bool Function() hasHistory;
  final void Function({required bool keepSidebar}) read;

  QuickNavComicDetailTarget({
    required this.token,
    required this.pane,
    required this.context,
    required this.canRead,
    required this.hasHistory,
    required this.read,
  });

  bool get isValid {
    if (!_isContextActive(context)) return false;
    bool tickerActive = true;
    try {
      tickerActive = TickerMode.valuesOf(context).enabled;
    } catch (_) {
      tickerActive = true;
    }
    if (!tickerActive) return false;

    final route = _safeModalRoute(context);
    if (route != null && (!route.isCurrent || route.offstage)) {
      return false;
    }

    if (_isRenderObjectOffstageOrHidden(context)) {
      return false;
    }
    return true;
  }
}

ModalRoute<dynamic>? _safeModalRoute(BuildContext? ctx) {
  final element = ctx as Element?;
  if (element == null || !element.mounted) return null;
  try {
    return ModalRoute.of(element);
  } catch (_) {
    return null;
  }
}

bool _isRenderObjectOffstageOrHidden(BuildContext context) {
  try {
    final offstage = context.findAncestorRenderObjectOfType<RenderOffstage>();
    if (offstage != null && offstage.offstage) {
      return true;
    }
    final stack = context.findAncestorRenderObjectOfType<RenderIndexedStack>();
    if (stack != null && stack.index != null) {
      RenderBox? target;
      if (context is Element) {
        target = context.renderObject as RenderBox?;
      } else {
        target = context.findRenderObject() as RenderBox?;
      }
      if (target != null) {
        RenderBox? directChild = target;
        while (directChild != null && directChild.parent != stack) {
          final parent = directChild.parent;
          if (parent is RenderBox) {
            directChild = parent;
          } else {
            break;
          }
        }
        if (directChild != null && directChild.parent == stack) {
          int childIdx = 0;
          RenderBox? curr = stack.firstChild;
          while (curr != null && curr != directChild) {
            final parentData = curr.parentData;
            if (parentData is StackParentData) {
              curr = parentData.nextSibling;
            } else {
              curr = null;
            }
            childIdx++;
          }
          if (curr == directChild && childIdx != stack.index) {
            return true;
          }
        }
      }
    }
  } catch (_) {}
  return false;
}

class _AutoCandidate {
  final BuildContext context;
  final ScrollPosition position;
  double viewportDimension;
  int lastNotificationTime;
  bool isDeactivated = false;

  _AutoCandidate({
    required this.context,
    required this.position,
    required this.viewportDimension,
    required this.lastNotificationTime,
  });

  bool get isPositionAlive {
    try {
      if (!position.hasPixels) return false;
      if (position.maxScrollExtent < 0) return false;
      return true;
    } catch (_) {
      return false;
    }
  }

  bool get isValid {
    if (isDeactivated) return false;
    if (!context.mounted) return false;
    if (!_isContextActive(context)) return false;
    if (!isPositionAlive) return false;
    if (_isExcluded(context, position)) return false;

    bool tickerActive = true;
    try {
      tickerActive = TickerMode.valuesOf(context).enabled;
    } catch (_) {
      tickerActive = false;
    }
    if (!tickerActive) return false;

    final route = _safeModalRoute(context);
    if (route != null && (!route.isCurrent || route.offstage)) {
      return false;
    }

    if (_isRenderObjectOffstageOrHidden(context)) {
      return false;
    }

    try {
      if (position.maxScrollExtent <= 0) return false;
    } catch (_) {
      return false;
    }
    return true;
  }
}

class _DesktopQuickNavState {
  QuickNavPane activePane = QuickNavPane.left;
  bool isDualPaneActive = false;
  final Map<QuickNavPane, _QuickNavTarget> targets = {};
  final Map<QuickNavPane, List<_AutoCandidate>> autoCandidates = {};
  final List<QuickNavReaderTarget> readerTargets = [];
  final List<QuickNavComicDetailTarget> comicTargets = [];
  final Map<QuickNavPane, Offset> lastPointerPositions = {};
}

class QuickNavController extends ChangeNotifier {
  QuickNavController._() {
    TabletDualPaneController.activePanelReaderKeys.addListener(
      _notifyListenersPostFrame,
    );
  }

  static final QuickNavController instance = QuickNavController._();

  QuickNavMode _mode = QuickNavMode.browse;

  QuickNavMode get mode => _mode;

  void setMode(QuickNavMode newMode) {
    if (_mode != newMode) {
      _mode = newMode;
      notifyListeners();
    }
  }

  String? _activeDesktopId;
  String? get activeDesktopId => _activeDesktopId;

  final Map<String?, _DesktopQuickNavState> _desktopStates = {};

  static String? _normalizeDesktopId(String? desktopId) {
    if (desktopId == null || desktopId.isEmpty) return null;
    return desktopId;
  }

  _DesktopQuickNavState _stateFor(String? desktopId) {
    final normalized = _normalizeDesktopId(desktopId);
    return _desktopStates.putIfAbsent(
      normalized,
      () => _DesktopQuickNavState(),
    );
  }

  _DesktopQuickNavState get _activeState => _stateFor(_activeDesktopId);

  bool _isActiveScope(String? desktopId) {
    final normalized = _normalizeDesktopId(desktopId);
    return normalized == null ||
        _activeDesktopId == null ||
        normalized == _activeDesktopId;
  }

  void setActiveDesktop(String? desktopId, {bool? isDualPaneActive}) {
    final normalized = _normalizeDesktopId(desktopId);
    final changed = _activeDesktopId != normalized;
    _activeDesktopId = normalized;
    if (isDualPaneActive != null) {
      _activeState.isDualPaneActive = isDualPaneActive;
    }
    if (changed) {
      _notifyListenersPostFrame();
    }
  }

  void clearDesktop(String desktopId) {
    final normalized = _normalizeDesktopId(desktopId);
    if (normalized == null) return;
    _desktopStates.remove(normalized);
    if (_activeDesktopId == normalized) {
      _activeDesktopId = null;
    }
    _notifyListenersPostFrame();
  }

  QuickNavPane get activePane => _activeState.activePane;

  Map<QuickNavPane, _QuickNavTarget> get _targets => _activeState.targets;
  Map<QuickNavPane, List<_AutoCandidate>> get _autoCandidates =>
      _activeState.autoCandidates;
  List<QuickNavReaderTarget> get _readerTargets => _activeState.readerTargets;
  List<QuickNavComicDetailTarget> get _comicTargets =>
      _activeState.comicTargets;
  Map<QuickNavPane, Offset> get _lastPointerPositions =>
      _activeState.lastPointerPositions;

  bool get isDualPaneActive => _activeState.isDualPaneActive;

  bool _pendingNotifyListeners = false;

  @override
  bool get hasListeners => super.hasListeners;

  void _notifyListenersPostFrame() {
    if (_pendingNotifyListeners) return;
    _pendingNotifyListeners = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingNotifyListeners = false;
      if (hasListeners) {
        notifyListeners();
      }
    });
  }

  void setDualPaneActive(bool active, {String? desktopId}) {
    final normalized = _normalizeDesktopId(desktopId);
    if (normalized != null &&
        _activeDesktopId != null &&
        normalized != _activeDesktopId) {
      _stateFor(normalized).isDualPaneActive = active;
      return;
    }
    final state = _stateFor(normalized ?? _activeDesktopId);
    if (state.isDualPaneActive == active) return;
    state.isDualPaneActive = active;
    _notifyListenersPostFrame();
  }

  void setActivePane(QuickNavPane pane, {String? desktopId}) {
    final normalized = _normalizeDesktopId(desktopId);
    if (normalized != null &&
        _activeDesktopId != null &&
        normalized != _activeDesktopId) {
      return;
    }
    final state = _stateFor(normalized ?? _activeDesktopId);
    if (state.activePane != pane) {
      state.activePane = pane;
      notifyListeners();
    }
  }

  void toggleActivePane() {
    if (activePane == QuickNavPane.right) {
      setActivePane(QuickNavPane.left, desktopId: _activeDesktopId);
    } else {
      setActivePane(QuickNavPane.right, desktopId: _activeDesktopId);
    }
  }

  /// Previous/next tab in the active pane (trio floating buttons).
  void handlePrevTab() => _stepTab(-1);
  void handleNextTab() => _stepTab(1);
  void _stepTab(int delta) {
    final ctrl = activePane == QuickNavPane.right
        ? TabletDualPaneController.rightTabController
        : TabletDualPaneController.leftTabController;
    if (ctrl == null || ctrl.tabs.length < 2) return;
    final next = (ctrl.activeIndex + delta) % ctrl.tabs.length;
    ctrl.selectTab(next < 0 ? next + ctrl.tabs.length : next);
  }

  void recordPointer(QuickNavPane pane, Offset position, {String? desktopId}) {
    final normalized = _normalizeDesktopId(desktopId);
    if (normalized != null &&
        _activeDesktopId != null &&
        normalized != _activeDesktopId) {
      return;
    }
    _stateFor(normalized ?? _activeDesktopId).lastPointerPositions[pane] =
        position;
  }

  void registerReader(
    Object token,
    QuickNavPane pane,
    BuildContext context, {
    required VoidCallback toNextPage,
    required VoidCallback toPrevPage,
    required VoidCallback exit,
    bool fullContent = false,
    String? Function()? modeKeyOf,
    String? desktopId,
  }) {
    final state = _stateFor(desktopId ?? _activeDesktopId);
    state.readerTargets.removeWhere((t) => t.token == token);
    state.readerTargets.add(
      QuickNavReaderTarget(
        token: token,
        pane: pane,
        context: context,
        toNextPage: toNextPage,
        toPrevPage: toPrevPage,
        exit: exit,
        fullContent: fullContent,
        modeKeyOf: modeKeyOf,
      ),
    );
    if (_isActiveScope(desktopId)) {
      notifyListeners();
    }
  }

  void unregisterReader(Object token, {String? desktopId}) {
    if (desktopId != null) {
      final state = _desktopStates[_normalizeDesktopId(desktopId)];
      if (state == null) return;
      final count = state.readerTargets.length;
      state.readerTargets.removeWhere((t) => t.token == token);
      if (state.readerTargets.length != count && _isActiveScope(desktopId)) {
        _notifyListenersPostFrame();
      }
      return;
    }
    var removedFromActive = false;
    for (final entry in _desktopStates.entries) {
      final count = entry.value.readerTargets.length;
      entry.value.readerTargets.removeWhere((t) => t.token == token);
      if (entry.value.readerTargets.length != count &&
          entry.key == _activeDesktopId) {
        removedFromActive = true;
      }
    }
    if (removedFromActive) {
      _notifyListenersPostFrame();
    }
  }

  void registerComicDetail(
    QuickNavComicDetailTarget target, {
    String? desktopId,
  }) {
    final state = _stateFor(desktopId ?? _activeDesktopId);
    state.comicTargets.removeWhere((t) => t.token == target.token);
    state.comicTargets.add(target);
    if (_isActiveScope(desktopId)) {
      notifyListeners();
    }
  }

  void unregisterComicDetail(Object token, {String? desktopId}) {
    if (desktopId != null) {
      final state = _desktopStates[_normalizeDesktopId(desktopId)];
      if (state == null) return;
      final count = state.comicTargets.length;
      state.comicTargets.removeWhere((t) => t.token == token);
      if (state.comicTargets.length != count && _isActiveScope(desktopId)) {
        _notifyListenersPostFrame();
      }
      return;
    }
    var removedFromActive = false;
    for (final entry in _desktopStates.entries) {
      final count = entry.value.comicTargets.length;
      entry.value.comicTargets.removeWhere((t) => t.token == token);
      if (entry.value.comicTargets.length != count &&
          entry.key == _activeDesktopId) {
        removedFromActive = true;
      }
    }
    if (removedFromActive) {
      _notifyListenersPostFrame();
    }
  }

  QuickNavComicDetailTarget? _getValidComicDetailTarget(QuickNavPane pane) {
    _comicTargets.removeWhere((t) => !t.context.mounted);
    for (int i = _comicTargets.length - 1; i >= 0; i--) {
      final target = _comicTargets[i];
      if (target.pane == pane && target.isValid) {
        return target;
      }
    }
    return null;
  }

  QuickNavComicDetailTarget? getActiveComicDetailTarget() {
    if (isDualPaneActive) {
      final right = _getValidComicDetailTarget(QuickNavPane.right);
      final left = _getValidComicDetailTarget(QuickNavPane.left);
      if (right != null) return right;
      if (left != null) return left;
      return null;
    } else {
      final single = _getValidComicDetailTarget(QuickNavPane.single);
      if (single != null) return single;
      final active = _getValidComicDetailTarget(activePane);
      if (active != null) return active;
      return null;
    }
  }

  void handleReadComic() {
    final res = resolve();
    if (res.comicTarget != null &&
        res.comicTarget!.isValid &&
        res.comicTarget!.canRead()) {
      final keepSidebar = appdata.settings['quickNavReadKeepSidebar'] != false;
      res.comicTarget!.read(keepSidebar: keepSidebar);
    }
  }

  QuickNavReaderTarget? _getValidReaderTarget(QuickNavPane pane) {
    _readerTargets.removeWhere((t) => !t.context.mounted);
    for (int i = _readerTargets.length - 1; i >= 0; i--) {
      final target = _readerTargets[i];
      if (target.pane == pane && target.isValid) {
        return target;
      }
    }
    return null;
  }

  QuickNavReaderTarget? getValidReaderTarget([QuickNavPane? pane]) {
    final targetPane = pane ?? activePane;
    final reader = _getValidReaderTarget(targetPane);
    if (reader != null) return reader;
    if (pane != null) return null;
    if (targetPane != QuickNavPane.single) {
      final single = _getValidReaderTarget(QuickNavPane.single);
      if (single != null) return single;
    }
    // Floating/docked pair click: the visible reader may be in the other
    // pane (activePane still points at the nav side) or registered under a
    // different desktop scope. Fall back to the most recent valid reader
    // anywhere instead of eating the click.
    for (final state in _desktopStates.values) {
      for (int i = state.readerTargets.length - 1; i >= 0; i--) {
        final t = state.readerTargets[i];
        if (t.context.mounted && t.isValid) return t;
      }
    }
    return null;
  }

  /// Most relevant valid reader right now, regardless of quick-nav
  /// settings gates: full-content first, then active pane, then any
  /// pane/desktop (dual-pane reader may sit opposite the nav side).
  /// The floating gesture pair binds to this immediately on reader entry.
  QuickNavReaderTarget? get activeReaderTarget {
    for (final state in _desktopStates.values) {
      for (int i = state.readerTargets.length - 1; i >= 0; i--) {
        final t = state.readerTargets[i];
        if (t.fullContent && t.context.mounted && t.isValid) return t;
      }
    }
    return getValidReaderTarget();
  }

  String? get activeReaderModeKey => activeReaderTarget?.modeKeyOf?.call();

  /// Reader mode for gesture-button styling/icons. When reader settings
  /// are open over the reader its route may no longer be current, so
  /// fall back to any still-mounted reader instead of home styling.
  String? get displayReaderModeKey {
    final active = activeReaderModeKey;
    if (active != null) return active;
    for (final state in _desktopStates.values) {
      for (int i = state.readerTargets.length - 1; i >= 0; i--) {
        final t = state.readerTargets[i];
        if (t.context.mounted) return t.modeKeyOf?.call();
      }
    }
    for (int i = _readerTargets.length - 1; i >= 0; i--) {
      final t = _readerTargets[i];
      if (t.context.mounted) return t.modeKeyOf?.call();
    }
    return null;
  }

  /// Horizontal list in the active pane (reader takes priority at icon
  /// mapping sites, which check activeReaderModeKey first).
  bool get activeListHorizontal {
    final t =
        _targets[activePane] ??
        (activePane != QuickNavPane.single
            ? _targets[QuickNavPane.single]
            : null);
    return t?.isHorizontalList?.call() ?? false;
  }

  void notifyReaderModeChanged() => notifyListeners();

  /// Floating/docked gesture pair dispatch: in a reader always page
  /// (prev/next, chapter switch at boundaries via the reader callbacks),
  /// even if quick-nav paging settings are off; otherwise scroll.
  void handleGestureUp() {
    final reader = activeReaderTarget;
    if (reader != null) {
      reader.toPrevPage();
      return;
    }
    handleUp();
  }

  void handleGestureDown() {
    final reader = activeReaderTarget;
    if (reader != null) {
      reader.toNextPage();
      return;
    }
    handleDown();
  }

  @visibleForTesting
  int get readerTargetsCount => _readerTargets.length;

  void notifyListenersPostFrame() {
    _notifyListenersPostFrame();
  }

  void register(
    QuickNavPane pane,
    Object token,
    QuickNavScrollCallback scrollPage, {
    bool Function()? canScroll,
    QuickNavStepCallback? customStep,
    VoidCallback? afterScroll,
    bool Function()? canDown,
    bool Function()? canUp,
    String? Function()? downLabel,
    String? Function()? upLabel,
    bool Function()? isHorizontalList,
    String? desktopId,
  }) {
    final state = _stateFor(desktopId ?? _activeDesktopId);
    state.targets[pane] = _QuickNavTarget(
      token: token,
      scrollPage: scrollPage,
      canScroll: canScroll,
      customStep: customStep,
      afterScroll: afterScroll,
      canDown: canDown,
      canUp: canUp,
      downLabel: downLabel,
      upLabel: upLabel,
      isHorizontalList: isHorizontalList,
    );
    if (_isActiveScope(desktopId)) {
      notifyListeners();
    }
  }

  void unregister(QuickNavPane pane, Object token, {String? desktopId}) {
    if (desktopId != null) {
      final state = _desktopStates[_normalizeDesktopId(desktopId)];
      if (state == null) return;
      if (state.targets[pane]?.token == token) {
        state.targets.remove(pane);
        if (_isActiveScope(desktopId)) {
          _notifyListenersPostFrame();
        }
      }
      return;
    }
    for (final entry in _desktopStates.entries) {
      if (entry.value.targets[pane]?.token == token) {
        entry.value.targets.remove(pane);
        if (entry.key == _activeDesktopId) {
          _notifyListenersPostFrame();
        }
      }
    }
  }

  void unregisterScrollable({
    required QuickNavPane pane,
    ScrollPosition? position,
    BuildContext? context,
    String? desktopId,
  }) {
    final state =
        _desktopStates[_normalizeDesktopId(desktopId ?? _activeDesktopId)];
    if (state == null) return;
    final list = state.autoCandidates[pane];
    if (list != null) {
      list.removeWhere((c) {
        final match =
            (position != null && c.position == position) ||
            (context != null && c.context == context);
        if (match) {
          c.isDeactivated = true;
        }
        return match;
      });
      if (list.isEmpty) {
        state.autoCandidates.remove(pane);
      }
      if (_isActiveScope(desktopId)) {
        _notifyListenersPostFrame();
      }
    }
  }

  void cleanupInactiveCandidates(QuickNavPane pane, {String? desktopId}) {
    final state =
        _desktopStates[_normalizeDesktopId(desktopId ?? _activeDesktopId)];
    if (state == null) return;
    final list = state.autoCandidates[pane];
    if (list != null) {
      list.removeWhere(
        (c) =>
            !c.context.mounted ||
            !_isContextActive(c.context) ||
            !c.isPositionAlive,
      );
      if (list.isEmpty) {
        state.autoCandidates.remove(pane);
      }
    }
  }

  void clearAutoCandidates(QuickNavPane pane, {String? desktopId}) {
    final state =
        _desktopStates[_normalizeDesktopId(desktopId ?? _activeDesktopId)];
    if (state == null) return;
    if (state.autoCandidates.remove(pane) != null &&
        _isActiveScope(desktopId)) {
      _notifyListenersPostFrame();
    }
  }

  void reportScrollable({
    required QuickNavPane pane,
    required BuildContext context,
    required ScrollPosition position,
    required double viewportDimension,
    String? desktopId,
  }) {
    final normalized = _normalizeDesktopId(desktopId);
    if (normalized != null &&
        _activeDesktopId != null &&
        normalized != _activeDesktopId) {
      return;
    }
    if (_isExcluded(context, position)) {
      return;
    }

    final state = _stateFor(normalized ?? _activeDesktopId);
    final oldCandidate = _getBestCandidate(pane);
    final oldCanScroll = canScroll(pane);

    final list = state.autoCandidates.putIfAbsent(pane, () => []);
    list.removeWhere(
      (c) =>
          !c.context.mounted ||
          !_isContextActive(c.context) ||
          !c.isPositionAlive,
    );

    final now = DateTime.now().microsecondsSinceEpoch;
    final existingIndex = list.indexWhere((c) => c.position == position);
    if (existingIndex >= 0) {
      final existing = list[existingIndex];
      existing.viewportDimension = viewportDimension;
      existing.lastNotificationTime = now;
    } else {
      list.add(
        _AutoCandidate(
          context: context,
          position: position,
          viewportDimension: viewportDimension,
          lastNotificationTime: now,
        ),
      );
    }

    final newCandidate = _getBestCandidate(pane);
    final newCanScroll = canScroll(pane);

    if (oldCandidate != newCandidate || oldCanScroll != newCanScroll) {
      notifyListeners();
    }
  }

  _AutoCandidate? _getBestCandidate(QuickNavPane pane) {
    if (_mode == QuickNavMode.reading) {
      return null;
    }
    final list = _autoCandidates[pane];
    if (list == null || list.isEmpty) {
      return null;
    }

    list.removeWhere(
      (c) =>
          !c.context.mounted ||
          !_isContextActive(c.context) ||
          !c.isPositionAlive,
    );
    final valids = list.where((c) => c.isValid).toList();
    if (valids.isEmpty) {
      return null;
    }
    if (valids.length == 1) {
      return valids.first;
    }

    // Disambiguate multiple candidates in the same pane:
    // 1. Pointer position hit test
    final pointer = _lastPointerPositions[pane];
    if (pointer != null) {
      final hitCandidates = valids.where((c) {
        if (!_isContextActive(c.context)) return false;
        try {
          final renderObject = c.context is Element
              ? (c.context as Element).renderObject
              : c.context.findRenderObject();
          if (renderObject is RenderBox && renderObject.hasSize) {
            final local = renderObject.globalToLocal(pointer);
            return renderObject.paintBounds.contains(local);
          }
        } catch (_) {}
        return false;
      }).toList();
      if (hitCandidates.length == 1) {
        return hitCandidates.first;
      }
      if (hitCandidates.length > 1) {
        hitCandidates.sort((a, b) {
          final timeCmp = b.lastNotificationTime.compareTo(
            a.lastNotificationTime,
          );
          if (timeCmp != 0) return timeCmp;
          return b.viewportDimension.compareTo(a.viewportDimension);
        });
        return hitCandidates.first;
      }
    }

    // 2. Most recent notification
    valids.sort((a, b) {
      final timeCmp = b.lastNotificationTime.compareTo(a.lastNotificationTime);
      if (timeCmp != 0) return timeCmp;
      // 3. Largest viewport dimension
      return b.viewportDimension.compareTo(a.viewportDimension);
    });
    return valids.first;
  }

  bool canScroll([QuickNavPane? pane]) {
    final targetPane = pane ?? activePane;
    final explicitTarget =
        _targets[targetPane] ??
        (pane == null ? _targets[QuickNavPane.single] : null);
    if (explicitTarget != null) {
      return explicitTarget.canScroll();
    }

    final candidate =
        _getBestCandidate(targetPane) ??
        (pane == null ? _getBestCandidate(QuickNavPane.single) : null);
    if (candidate != null) {
      return candidate.isValid && candidate.position.maxScrollExtent > 0;
    }
    return false;
  }

  QuickNavResolvedState resolve() {
    if (appdata.settings['quickNavEnabled'] != true) {
      return const QuickNavResolvedState(
        actionType: QuickNavActionType.none,
        canUp: false,
        canDown: false,
        canExit: false,
      );
    }

    // 1. Check for valid fullContent reader (covers entire content area)
    _readerTargets.removeWhere((t) => !t.context.mounted);
    QuickNavReaderTarget? fullContentReader;
    for (int i = _readerTargets.length - 1; i >= 0; i--) {
      final t = _readerTargets[i];
      if (t.fullContent && t.isValid) {
        fullContentReader = t;
        break;
      }
    }
    if (fullContentReader != null) {
      final readerPagingEnabled =
          appdata.settings['quickNavReaderPagingEnabled'] != false;
      if (readerPagingEnabled) {
        return QuickNavResolvedState(
          actionType: QuickNavActionType.reader,
          readerTarget: fullContentReader,
          readerModeKey: fullContentReader.modeKeyOf?.call(),
          canUp: true,
          canDown: true,
          canExit: true,
        );
      } else {
        return const QuickNavResolvedState(
          actionType: QuickNavActionType.none,
          canUp: false,
          canDown: false,
          canExit: false,
        );
      }
    }

    // 2. Check for valid foreground reader in active pane (or single pane)
    final activeReader = getValidReaderTarget();
    if (activeReader != null) {
      final readerPagingEnabled =
          appdata.settings['quickNavReaderPagingEnabled'] != false;
      if (readerPagingEnabled) {
        return QuickNavResolvedState(
          actionType: QuickNavActionType.reader,
          readerTarget: activeReader,
          readerModeKey: activeReader.modeKeyOf?.call(),
          canUp: true,
          canDown: true,
          canExit: true,
        );
      } else {
        // Reader paging setting is disabled.
        // Active reader does not provide any target.
        // If dual pane and other pane has a scroll target, scroll other pane; otherwise none.
        if (TabletDualPaneController.enabled) {
          final otherPane = activePane == QuickNavPane.left
              ? QuickNavPane.right
              : QuickNavPane.left;
          if (canScroll(otherPane)) {
            return QuickNavResolvedState(
              actionType: QuickNavActionType.scroll,
              scrollPane: otherPane,
              canUp: true,
              canDown: true,
              canExit: false,
            );
          }
        }
        return const QuickNavResolvedState(
          actionType: QuickNavActionType.none,
          canUp: false,
          canDown: false,
          canExit: false,
        );
      }
    }

    // 3. Otherwise, browse mode: resolve comic target and scroll target
    final comicTarget = getActiveComicDetailTarget();
    final canReadComic = comicTarget != null && comicTarget.canRead();
    final readLabel = comicTarget != null
        ? (comicTarget.hasHistory() ? "Continue reading".tl : "Read".tl)
        : "Read".tl;

    final explicitTarget =
        _targets[activePane] ??
        (activePane != QuickNavPane.single
            ? _targets[QuickNavPane.single]
            : null);
    if (explicitTarget != null) {
      if (explicitTarget.canScroll()) {
        final targetPane = _targets[activePane] != null
            ? activePane
            : QuickNavPane.single;
        final canDown = explicitTarget.canDown?.call() ?? true;
        final canUp = explicitTarget.canUp?.call() ?? true;
        final downLabel = explicitTarget.downLabel?.call();
        final upLabel = explicitTarget.upLabel?.call();
        return QuickNavResolvedState(
          actionType: QuickNavActionType.scroll,
          scrollPane: targetPane,
          canUp: canUp,
          canDown: canDown,
          canExit: false,
          upLabel: upLabel,
          downLabel: downLabel,
          comicTarget: comicTarget,
          canReadComic: canReadComic,
          readLabel: readLabel,
        );
      }
    } else if (canScroll(activePane)) {
      return QuickNavResolvedState(
        actionType: QuickNavActionType.scroll,
        scrollPane: activePane,
        canUp: true,
        canDown: true,
        canExit: false,
        comicTarget: comicTarget,
        canReadComic: canReadComic,
        readLabel: readLabel,
      );
    } else if (canScroll(QuickNavPane.single)) {
      return QuickNavResolvedState(
        actionType: QuickNavActionType.scroll,
        scrollPane: QuickNavPane.single,
        canUp: true,
        canDown: true,
        canExit: false,
        comicTarget: comicTarget,
        canReadComic: canReadComic,
        readLabel: readLabel,
      );
    }

    return QuickNavResolvedState(
      actionType: QuickNavActionType.none,
      canUp: false,
      canDown: false,
      canExit: false,
      comicTarget: comicTarget,
      canReadComic: canReadComic,
      readLabel: readLabel,
    );
  }

  bool get canScrollCurrent =>
      resolve().actionType == QuickNavActionType.scroll;
  bool get canUpCurrent => resolve().canUp;
  bool get canDownCurrent => resolve().canDown;
  bool get canExitCurrent => resolve().canExit;

  void handleUp() {
    final res = resolve();
    if (res.actionType == QuickNavActionType.reader) {
      if (res.readerTarget != null && res.readerTarget!.isValid) {
        res.readerTarget!.toPrevPage();
      }
    } else if (res.actionType == QuickNavActionType.scroll &&
        res.scrollPane != null) {
      scrollPane(res.scrollPane!, QuickNavScrollDirection.up);
    }
  }

  void handleDown() {
    final res = resolve();
    if (res.actionType == QuickNavActionType.reader) {
      if (res.readerTarget != null && res.readerTarget!.isValid) {
        res.readerTarget!.toNextPage();
      }
    } else if (res.actionType == QuickNavActionType.scroll &&
        res.scrollPane != null) {
      scrollPane(res.scrollPane!, QuickNavScrollDirection.down);
    }
  }

  void handleExit() {
    final res = resolve();
    if (res.actionType == QuickNavActionType.reader) {
      if (res.readerTarget != null && res.readerTarget!.isValid) {
        res.readerTarget!.exit();
      }
    }
  }

  void scrollCurrent(QuickNavScrollDirection direction) {
    if (direction == QuickNavScrollDirection.up) {
      handleUp();
    } else {
      handleDown();
    }
  }

  void scrollPane(QuickNavPane pane, QuickNavScrollDirection direction) {
    final explicitTarget =
        _targets[pane] ??
        (pane == activePane ? _targets[QuickNavPane.single] : null);
    if (explicitTarget != null) {
      if (explicitTarget.canScroll()) {
        explicitTarget.scrollPage(direction);
        explicitTarget.afterScroll?.call();
        _notifyListenersPostFrame();
      }
      return;
    }

    final candidate =
        _getBestCandidate(pane) ??
        (pane == activePane ? _getBestCandidate(QuickNavPane.single) : null);
    if (candidate != null && candidate.isValid) {
      final provider = candidate.context
          .findAncestorStateOfType<SmoothScrollProviderState>();
      if (provider != null) {
        provider.jumpByViewport(direction);
      } else {
        final target = calculateSnappedScrollOffset(
          position: candidate.position,
          context: candidate.context,
          direction: direction,
        );
        final clamped = target.clamp(
          candidate.position.minScrollExtent,
          candidate.position.maxScrollExtent,
        );
        candidate.position.jumpTo(clamped);
      }
    }
  }

  @visibleForTesting
  void resetForTest() {
    _mode = QuickNavMode.browse;
    _activeDesktopId = null;
    _desktopStates.clear();
    _pendingNotifyListeners = false;
  }

  @override
  void notifyListeners() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        super.notifyListeners();
      });
    } else {
      super.notifyListeners();
    }
  }
}

class _InheritedPaneScope extends InheritedWidget {
  const _InheritedPaneScope({
    required this.pane,
    this.desktopId,
    this.vertical,
    required super.child,
  });

  final QuickNavPane pane;
  final String? desktopId;

  /// Dual-pane orientation: true = top-bottom, false = left-right,
  /// null = single pane / unknown.
  final bool? vertical;

  @override
  InheritedElement createElement() => _InheritedPaneScopeElement(this);

  @override
  bool updateShouldNotify(covariant _InheritedPaneScope oldWidget) =>
      oldWidget.pane != pane ||
      oldWidget.desktopId != desktopId ||
      oldWidget.vertical != vertical;
}

class _InheritedPaneScopeElement extends InheritedElement {
  _InheritedPaneScopeElement(super.widget);

  @override
  void removeDependent(Element dependent) {
    super.removeDependent(dependent);
    final scope = widget as _InheritedPaneScope;
    QuickNavController.instance.unregisterScrollable(
      pane: scope.pane,
      context: dependent,
      desktopId: scope.desktopId,
    );
  }

  @override
  void unmount() {
    final scope = widget as _InheritedPaneScope;
    QuickNavController.instance.clearAutoCandidates(
      scope.pane,
      desktopId: scope.desktopId,
    );
    super.unmount();
  }
}

class PaneScope extends StatefulWidget {
  const PaneScope({
    super.key,
    required this.pane,
    this.vertical,
    required this.child,
  });

  final QuickNavPane pane;

  /// Dual-pane orientation: true = top-bottom, false = left-right,
  /// null = single pane / unknown.
  final bool? vertical;
  final Widget child;

  static QuickNavPane of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_InheritedPaneScope>();
    return scope?.pane ?? QuickNavPane.single;
  }

  static QuickNavPane? maybeOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_InheritedPaneScope>();
    return scope?.pane;
  }

  /// Dual-pane orientation of the enclosing pane, if any.
  static bool? verticalOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_InheritedPaneScope>();
    return scope?.vertical;
  }

  @override
  State<PaneScope> createState() => _PaneScopeState();
}

class _PaneScopeState extends State<PaneScope> {
  String? _desktopId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktopId = DesktopScope.maybeOf(context);
    QuickNavController.instance.notifyListeners();
  }

  @override
  void didUpdateWidget(PaneScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pane != widget.pane) {
      QuickNavController.instance.clearAutoCandidates(
        oldWidget.pane,
        desktopId: _desktopId,
      );
      QuickNavController.instance.notifyListeners();
    }
  }

  @override
  void deactivate() {
    QuickNavController.instance.cleanupInactiveCandidates(
      widget.pane,
      desktopId: _desktopId,
    );
    super.deactivate();
  }

  @override
  void dispose() {
    QuickNavController.instance.clearAutoCandidates(
      widget.pane,
      desktopId: _desktopId,
    );
    super.dispose();
  }

  void _onNotification(Notification notification) {
    if (notification is ScrollNotification) {
      if (notification.depth == 0 &&
          notification.metrics.axis == Axis.vertical) {
        final ctx = notification.context;
        if (ctx != null) {
          final pos = Scrollable.maybeOf(ctx)?.position;
          if (pos != null && !_isExcluded(ctx, pos)) {
            ctx.dependOnInheritedWidgetOfExactType<_InheritedPaneScope>();
            QuickNavController.instance.reportScrollable(
              pane: widget.pane,
              context: ctx,
              position: pos,
              viewportDimension: notification.metrics.viewportDimension,
              desktopId: _desktopId,
            );
          }
        }
      }
    } else if (notification is ScrollMetricsNotification) {
      if (notification.depth == 0 &&
          notification.metrics.axis == Axis.vertical) {
        final ctx = notification.context;
        final pos = Scrollable.maybeOf(ctx)?.position;
        if (pos != null && !_isExcluded(ctx, pos)) {
          ctx.dependOnInheritedWidgetOfExactType<_InheritedPaneScope>();
          QuickNavController.instance.reportScrollable(
            pane: widget.pane,
            context: ctx,
            position: pos,
            viewportDimension: notification.metrics.viewportDimension,
            desktopId: _desktopId,
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _desktopId = DesktopScope.maybeOf(context);
    // Pane activation (click/wheel) must work even when quick-nav is
    // off: gesture buttons key off the active pane. Only scrollable
    // reporting below is quick-nav specific.
    return _InheritedPaneScope(
      pane: widget.pane,
      desktopId: _desktopId,
      vertical: widget.vertical,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) {
          QuickNavController.instance.recordPointer(
            widget.pane,
            event.position,
            desktopId: _desktopId,
          );
          QuickNavController.instance.setActivePane(
            widget.pane,
            desktopId: _desktopId,
          );
        },
        // Desktop mouse hover must NOT activate the pane: only real
        // interaction (pointer down / wheel scroll) does. Hover only
        // records the pointer position for gesture-button placement.
        onPointerHover: (event) {
          QuickNavController.instance.recordPointer(
            widget.pane,
            event.position,
            desktopId: _desktopId,
          );
        },
        onPointerSignal: (event) {
          if (event is PointerScrollEvent) {
            QuickNavController.instance.setActivePane(
              widget.pane,
              desktopId: _desktopId,
            );
          }
        },
        child: NotificationListener<Notification>(
          onNotification: (notification) {
            if (appdata.settings['quickNavEnabled'] == true) {
              _onNotification(notification);
            }
            return false;
          },
          child: widget.child,
        ),
      ),
    );
  }
}
