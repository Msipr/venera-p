import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:venera/foundation/appdata.dart';

const gestureButtonsPrefsKey = 'gestureButtonsPrefs';
const gesturePairDragData = 'gesture-pair';

enum GestureButtonStyle {
  frosted,
  invert,
  custom,
  transparent,
  iconTint,
  backgroundTint,
}

extension GestureButtonStyleX on GestureButtonStyle {
  /// Styles tinted by [GestureButtonsState.customColor].
  bool get usesCustomColor =>
      this == GestureButtonStyle.custom ||
      this == GestureButtonStyle.iconTint ||
      this == GestureButtonStyle.backgroundTint;
}

enum GestureOrientation { auto, horizontal, vertical }

enum GestureButtonShape { circle, rectangle }

const gestureTrioDragData = 'gesture-trio';

/// Where the real navigation bar currently is (measured, not assumed
/// left-edge): side bars may be left/right/expanded/overlay, or the
/// bar may be at the bottom on narrow screens.
enum NavDockSide { left, right, bottom }

const gestureReadDragData = 'gesture-read';
const trioButtonIds = ['panel', 'prevTab', 'nextTab'];
List<String> trioIdsForMode(String mode) => switch (mode) {
  'panelOnly' => ['panel'],
  'tabPair' => ['prevTab', 'nextTab'],
  'prevOnly' => ['prevTab'],
  'nextOnly' => ['nextTab'],
  _ => trioButtonIds,
};

enum GestureButtonSize { small, medium, large }

extension GestureButtonSizeX on GestureButtonSize {
  double get diameter => switch (this) {
    GestureButtonSize.small => 44,
    GestureButtonSize.medium => 56,
    GestureButtonSize.large => 72,
  };
}

Offset _clamp01(Offset o) => Offset(o.dx.clamp(0, 1), o.dy.clamp(0, 1));

/// The ^/v buttons are one combined pair slot: either docked in the nav bar
/// at [navIndex] (insertion index between individual nav icon slots;
/// -1 = default, just before the read/switch slot) or floating together at
/// [floatingPair] (normalized 0..1 center of the pair). Never separated.
class GestureButtonsState {
  GestureButtonsState({
    List<String>? order,
    this.floatingPair,
    this.navIndex = -1,
    this.size = GestureButtonSize.medium,
    this.style = GestureButtonStyle.frosted,
    this.customColor = 0xFF2196F3,
    this.customOpacity = 0.85,
    this.pairCombined = true,
    this.shape = GestureButtonShape.circle,
    this.buttonWidth = 56,
    this.buttonHeight = 56,
    Map<String, Offset>? floatingSingles,
    this.orientation = GestureOrientation.auto,
    this.trioFloating,
    this.trioMode = 'trio',
    this.trioCombined = true,
    Map<String, Offset>? trioSingles,
    this.readFloating,
    this.readAttachedTo,
    this.autoMergeDock = true,
    this.autoHideInReaderSettings = true,
    this.autoHideInOverview = true,
    this.autoHideInSinglePane = true,
  }) : floatingSingles = floatingSingles ?? {},
       trioSingles = trioSingles ?? {},
       order = order ?? ['up', 'down'];
  List<String> order; // internal pair order, up=prev, down=next
  Offset? floatingPair;
  int navIndex;
  GestureButtonSize size;
  GestureButtonStyle style;
  int customColor; // ARGB, used by GestureButtonStyle.custom
  double customOpacity; // 0.1..1, used by GestureButtonStyle.custom
  bool pairCombined;
  GestureButtonShape shape;
  double buttonWidth; // rectangle only, 36..200
  double buttonHeight; // rectangle only, 36..600 (large side strip)
  double get effectiveWidth =>
      shape == GestureButtonShape.rectangle ? buttonWidth : size.diameter;
  double get effectiveHeight =>
      shape == GestureButtonShape.rectangle ? buttonHeight : size.diameter;

  /// Per-button size capped so a group of [count] stays on screen:
  /// vertical group height and horizontal pair width fit 92% screen.
  Size cappedSize(Size screen, {int count = 1, bool horizontal = false}) {
    // Safe clamp: pane MediaQuery sizes can be tiny/zero during layout
    // (e.g. a collapsed dual pane), making the upper bound < 36 and
    // double.clamp throw "Invalid value: 36". Never throw in build.
    double cap(double v, double upper) {
      final safeUpper = upper.isFinite && upper > 0 ? upper : 36.0;
      final lo = safeUpper < 36.0 ? safeUpper : 36.0;
      return v.isFinite ? v.clamp(lo, safeUpper) : lo;
    }

    final n = count < 1 ? 1 : count;
    var w = effectiveWidth, h = effectiveHeight;
    if (horizontal) {
      w = cap(w, ((screen.width * 0.92 - 8 * (n - 1)) / n).clamp(0.0, 400.0));
      h = cap(h, screen.height * 0.92);
    } else {
      h = cap(h, ((screen.height * 0.92 - 8 * (n - 1)) / n).clamp(0.0, 800.0));
      w = cap(w, screen.width * 0.6);
    }
    return Size(w, h);
  }

  /// Actual feedback/unit size of the combined pair for [screen]:
  /// capped per-button size, orientation and shape included. Drag
  /// centre maths must use this, never an assumed vertical circle
  /// (rectangle strips and horizontal pairs centre elsewhere).
  Size pairUnitSize(Size screen, String? modeKey) {
    final horizontal = pairHorizontal(modeKey);
    final pc = cappedSize(screen, count: 2, horizontal: horizontal);
    return horizontal
        ? Size(pc.width * 2 + 8, pc.height)
        : Size(pc.width, pc.height * 2 + 8);
  }

  /// Actual feedback/unit size of the panel/tab trio for [screen].
  Size trioUnitSize(Size screen) {
    final n = trioIdsForMode(trioMode).length;
    final pc = cappedSize(screen, count: n);
    return Size(pc.width, pc.height * n + 8 * (n - 1));
  }

  Map<String, Offset> floatingSingles;
  GestureOrientation orientation;
  Offset? trioFloating;
  String trioMode;
  bool trioCombined;
  Map<String, Offset> trioSingles;
  Offset? readFloating; // sidebar reading button dragged out
  String? readAttachedTo; // 'pair' | 'trio' when overlap-combined
  bool autoMergeDock; // overlap auto-merge + drag-to-nav dock (default on)
  bool autoHideInReaderSettings;
  bool autoHideInOverview;
  bool autoHideInSinglePane;
  bool get isFloating => floatingPair != null;
  bool get trioIsFloating => trioFloating != null || trioSingles.isNotEmpty;
  bool pairHorizontal(String? modeKey) => switch (orientation) {
    GestureOrientation.horizontal => true,
    GestureOrientation.vertical => false,
    GestureOrientation.auto =>
      modeKey != null &&
          (modeKey.contains('LeftToRight') || modeKey.contains('RightToLeft')),
  };
  Map<String, dynamic> encode() => {
    'version': 3,
    'order': order,
    'floatingPair': floatingPair == null
        ? null
        : [floatingPair!.dx, floatingPair!.dy],
    'navIndex': navIndex,
    'size': size.name,
    'style': style.name,
    'customColor': customColor,
    'customOpacity': customOpacity,
    'pairCombined': pairCombined,
    'orientation': orientation.name,
    'shape': shape.name,
    'buttonWidth': buttonWidth,
    'buttonHeight': buttonHeight,
    'floatingSingles': {
      for (final e in floatingSingles.entries) e.key: [e.value.dx, e.value.dy],
    },
    'trioFloating': trioFloating == null
        ? null
        : [trioFloating!.dx, trioFloating!.dy],
    'trioMode': trioMode,
    'trioCombined': trioCombined,
    'trioSingles': {
      for (final e in trioSingles.entries) e.key: [e.value.dx, e.value.dy],
    },
    'readFloating': readFloating == null
        ? null
        : [readFloating!.dx, readFloating!.dy],
    'readAttachedTo': readAttachedTo,
    'autoMergeDock': autoMergeDock,
    'autoHideInReaderSettings': autoHideInReaderSettings,
    'autoHideInOverview': autoHideInOverview,
    'autoHideInSinglePane': autoHideInSinglePane,
  };
  static Offset? _parseOffset(dynamic v) {
    if (v is List &&
        v.length == 2 &&
        v[0] is num &&
        v[1] is num &&
        (v[0] as num).isFinite &&
        (v[1] as num).isFinite) {
      return _clamp01(
        Offset((v[0] as num).toDouble(), (v[1] as num).toDouble()),
      );
    }
    return null;
  }

  static GestureButtonsState parse(dynamic raw) {
    try {
      if (raw is! Map) return GestureButtonsState();
      final order = <String>[];
      if (raw['order'] is List) {
        for (final e in raw['order'] as List) {
          if ((e == 'up' || e == 'down') && !order.contains(e))
            order.add(e as String);
        }
      }
      for (final id in ['up', 'down']) {
        if (!order.contains(id)) order.add(id);
      }
      Offset? floatingPair = _parseOffset(raw['floatingPair']);
      if (floatingPair == null && raw['floating'] is Map) {
        // v1 migration: buttons could float separately; combine into one
        // pair at the average of whichever were floating.
        final pts = <Offset>[];
        for (final id in ['up', 'down']) {
          final p = _parseOffset((raw['floating'] as Map)[id]);
          if (p != null) pts.add(p);
        }
        if (pts.isNotEmpty) {
          floatingPair = _clamp01(
            Offset(
              pts.map((p) => p.dx).reduce((a, b) => a + b) / pts.length,
              pts.map((p) => p.dy).reduce((a, b) => a + b) / pts.length,
            ),
          );
        }
      }
      final navIndex = raw['navIndex'] is int
          ? (raw['navIndex'] as int).clamp(-1, 999)
          : -1;
      Map<String, Offset> singles(dynamic v, List<String> ids) {
        final m = <String, Offset>{};
        if (v is Map)
          for (final id in ids) {
            final o = _parseOffset(v[id]);
            if (o != null) m[id] = o;
          }
        return m;
      }

      return GestureButtonsState(
        order: order,
        floatingPair: floatingPair,
        navIndex: navIndex,
        pairCombined: raw['pairCombined'] != false,
        floatingSingles: singles(raw['floatingSingles'], ['up', 'down']),
        orientation:
            GestureOrientation.values
                .where((e) => e.name == raw['orientation'])
                .firstOrNull ??
            GestureOrientation.auto,
        trioFloating: _parseOffset(raw['trioFloating']),
        trioMode:
            const [
              'trio',
              'panelOnly',
              'tabPair',
              'prevOnly',
              'nextOnly',
            ].contains(raw['trioMode'])
            ? raw['trioMode'] as String
            : 'trio',
        trioCombined: raw['trioCombined'] != false,
        trioSingles: singles(raw['trioSingles'], trioButtonIds),
        readFloating: _parseOffset(raw['readFloating']),
        readAttachedTo: const ['pair', 'trio'].contains(raw['readAttachedTo'])
            ? raw['readAttachedTo'] as String
            : null,
        autoMergeDock: raw['autoMergeDock'] != false,
        autoHideInReaderSettings: raw['autoHideInReaderSettings'] != false,
        autoHideInOverview: raw['autoHideInOverview'] != false,
        autoHideInSinglePane: raw['autoHideInSinglePane'] != false,
        size:
            GestureButtonSize.values
                .where((e) => e.name == raw['size'])
                .firstOrNull ??
            GestureButtonSize.medium,
        style:
            GestureButtonStyle.values
                .where((e) => e.name == raw['style'])
                .firstOrNull ??
            GestureButtonStyle.frosted,
        customColor: raw['customColor'] is int
            ? (raw['customColor'] as int) & 0xFFFFFFFF
            : 0xFF2196F3,
        customOpacity:
            raw['customOpacity'] is num &&
                (raw['customOpacity'] as num).isFinite
            ? (raw['customOpacity'] as num).toDouble().clamp(0.1, 1.0)
            : 0.85,
        shape:
            GestureButtonShape.values
                .where((e) => e.name == raw['shape'])
                .firstOrNull ??
            GestureButtonShape.circle,
        buttonWidth:
            raw['buttonWidth'] is num && (raw['buttonWidth'] as num).isFinite
            ? (raw['buttonWidth'] as num).toDouble().clamp(36.0, 200.0)
            : 56,
        buttonHeight:
            raw['buttonHeight'] is num && (raw['buttonHeight'] as num).isFinite
            ? (raw['buttonHeight'] as num).toDouble().clamp(36.0, 600.0)
            : 56,
      );
    } catch (_) {
      return GestureButtonsState();
    }
  }
}

class GestureButtonsController extends ChangeNotifier {
  GestureButtonsController._();
  static final instance = GestureButtonsController._();
  GestureButtonsState state = GestureButtonsState();
  bool _loaded = false;
  // Transient pair-drag state for live insertion placeholder in the nav bar.
  bool pairDragging = false;
  bool suppressNextDrop = false; // stationary menu opened during a drag
  int? hoverNavIndex;

  /// Acceptor flag: set by a nav-bar drop slot's onAccept, consumed by
  /// the pair draggable's onDragEnd. `DragEndDetails.wasAccepted` alone
  /// cannot distinguish a nav slot from a foreign target (e.g. a panel
  /// accepting the drag, which must float), and geometry cannot either:
  /// an edge grab / large rectangle button can be accepted by a slot
  /// while its feedback centre lies outside the nav inflate tolerance.
  /// When this is set the slot already docked the pair; onDragEnd must
  /// not revert it to floating by centre geometry.
  bool _navSlotAcceptedPairDrag = false;
  void markNavSlotAcceptedPairDrag() => _navSlotAcceptedPairDrag = true;
  bool consumeNavSlotAcceptedPairDrag() {
    final accepted = _navSlotAcceptedPairDrag;
    _navSlotAcceptedPairDrag = false;
    return accepted;
  }

  /// Whether a nav slot will accept the pair drag currently in flight:
  /// a floating pair only with autoMergeDock on, a docked pair always
  /// (in-bar reorder must keep working with autoMergeDock off).
  /// Rejected drags must not show the insertion placeholder.
  bool get navSlotWillAcceptPairDrag =>
      state.autoMergeDock || !state.isFloating;
  Rect? navDockRect;
  NavDockSide? navDockSide;
  void registerNavDock(Rect rect, NavDockSide side) {
    final sideChanged = navDockSide != side;
    navDockRect = rect;
    navDockSide = side;
    // G-2: sidebar<->bottom switch must immediately rebuild the
    // floating layer (trio hides in bottom mode, restores wide).
    if (sideChanged) notifyListeners();
  }

  void clearNavDock(Rect rect, {bool notify = true}) {
    if (navDockRect == rect) {
      final hadSide = navDockSide != null;
      navDockRect = null;
      navDockSide = null;
      if (notify && hadSide) notifyListeners();
    }
  }

  /// Deferred notification after a dock reporter unmounted without a
  /// successor taking over (pure unmount, e.g. fullscreen). Callers
  /// must invoke this outside dispose/build (post-frame).
  void notifyNavDockChanged() {
    if (navDockSide == null) notifyListeners();
  }

  /// Drop center (physical px) over the real nav bar, with a small
  /// tolerance toward the content so near-bar drops still dock.
  bool isInNavDock(Offset centerPx) {
    final r = navDockRect;
    if (r == null) return false;
    return r.inflate(24).contains(centerPx);
  }

  void ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    state = GestureButtonsState.parse(appdata.settings[gestureButtonsPrefsKey]);
  }

  void _save() {
    appdata.settings[gestureButtonsPrefsKey] = state.encode();
    appdata.saveData(false);
    notifyListeners();
  }

  void setFloatingPair(Offset normalized) {
    final old = state.floatingPair;
    state.floatingPair = _clamp01(normalized);
    if (old != null &&
        state.readAttachedTo == 'pair' &&
        state.readFloating != null) {
      state.readFloating = _clamp01(
        state.readFloating! + (state.floatingPair! - old),
      );
    }
    _save();
  }

  void dockPair({int? navIndex}) {
    state.floatingPair = null;
    if (navIndex != null) state.navIndex = navIndex.clamp(0, 999);
    _save();
  }

  void setSize(GestureButtonSize s) {
    state.size = s;
    _save();
  }

  void setStyle(GestureButtonStyle s) {
    state.style = s;
    _save();
  }

  void setCustomColor(int argb) {
    state.customColor = argb & 0xFFFFFFFF;
    if (!state.style.usesCustomColor) state.style = GestureButtonStyle.custom;
    _save();
  }

  void setCustomOpacity(double v) {
    state.customOpacity = v.clamp(0.1, 1.0);
    _save();
  }

  void setShape(GestureButtonShape v) {
    state.shape = v;
    _save();
  }

  void setAutoMergeDock(bool v) {
    state.autoMergeDock = v;
    _save();
  }

  void setButtonWidth(double v) {
    state.buttonWidth = v.clamp(36.0, 200.0);
    _save();
  }

  void setButtonHeight(double v) {
    state.buttonHeight = v.clamp(36.0, 600.0);
    _save();
  }

  void setPairDragging(bool v) {
    if (v) _navSlotAcceptedPairDrag = false; // fresh drag, no acceptor yet
    if (pairDragging == v && (v || hoverNavIndex == null)) return;
    pairDragging = v;
    if (!v) hoverNavIndex = null;
    notifyListeners();
  }

  void swapPairOrder() {
    state.order = state.order.reversed.toList();
    _save();
  }

  void setOrientation(GestureOrientation o) {
    state.orientation = o;
    _save();
  }

  void dissolvePair(Offset center, {double dy = 0.06}) {
    state.pairCombined = false;
    state.floatingSingles = {
      state.order[0]: _clamp01(center + Offset(0, -dy)),
      state.order[1]: _clamp01(center + Offset(0, dy)),
    };
    state.floatingPair = null;
    _save();
  }

  void combinePair(Offset center) {
    state.pairCombined = true;
    state.floatingSingles = {};
    state.floatingPair = _clamp01(center);
    _save();
  }

  /// Overlap in physical pixels when [screenSize] is known: normalized
  /// distance is anisotropic (dy scaled by height, dx by width), so on
  /// wide screens a normalized threshold made vertical overlap nearly
  /// impossible and auto-merge silently stopped working.
  bool _overlaps(Offset a, Offset b, double overlapDist, Size? screenSize) {
    if (screenSize == null) return (a - b).distance < overlapDist;
    final dx = (a.dx - b.dx) * screenSize.width;
    final dy = (a.dy - b.dy) * screenSize.height;
    return Offset(dx, dy).distance < overlapDist;
  }

  /// Returns true if the drop overlapped the other single and combined.
  bool setSinglePos(
    String id,
    Offset pos,
    double overlapDist, {
    Size? screenSize,
  }) {
    final other = id == 'up' ? 'down' : 'up';
    final o = state.floatingSingles[other];
    if (state.autoMergeDock &&
        o != null &&
        _overlaps(o, pos, overlapDist, screenSize)) {
      combinePair(pos);
      return true;
    }
    state.floatingSingles[id] = _clamp01(pos);
    _save();
    return false;
  }

  void setTrioFloating(Offset pos) {
    final old = state.trioFloating;
    state.trioFloating = _clamp01(pos);
    state.trioSingles = {};
    state.trioCombined = true;
    if (old != null &&
        state.readAttachedTo == 'trio' &&
        state.readFloating != null) {
      state.readFloating = _clamp01(
        state.readFloating! + (state.trioFloating! - old),
      );
    }
    _save();
  }

  /// Drop the reading button: substantial overlap with the floating pair
  /// or trio free-combines it (attached, moves with that group).
  bool setReadFloating(Offset pos, double overlapDist, {Size? screenSize}) {
    pos = _clamp01(pos);
    for (final (name, center) in [
      ('pair', state.floatingPair),
      ('trio', state.trioFloating),
    ]) {
      if (state.autoMergeDock &&
          center != null &&
          _overlaps(center, pos, overlapDist, screenSize)) {
        state.readAttachedTo = name;
        state.readFloating = _clamp01(
          center +
              Offset(
                0,
                screenSize == null
                    ? 0.11
                    : (state.cappedSize(screenSize).height + 8) /
                          screenSize.height,
              ),
        );
        _save();
        return true;
      }
    }
    state.readAttachedTo = null;
    state.readFloating = pos;
    _save();
    return false;
  }

  void dockRead() {
    state.readFloating = null;
    state.readAttachedTo = null;
    _save();
  }

  void detachRead() {
    state.readAttachedTo = null;
    _save();
  }

  void dockTrio() {
    state.trioFloating = null;
    state.trioSingles = {};
    state.trioCombined = true;
    _save();
  }

  void setTrioMode(String mode) {
    state.trioMode = mode;
    _save();
  }

  void dissolveTrio(Offset center, {double dy = 0.09}) {
    state.trioCombined = false;
    final ids = trioIdsForMode(state.trioMode);
    state.trioSingles = {
      for (var i = 0; i < ids.length; i++)
        ids[i]: _clamp01(center + Offset(0, (i - (ids.length - 1) / 2) * dy)),
    };
    state.trioFloating = null;
    _save();
  }

  bool setTrioSinglePos(
    String id,
    Offset pos,
    double overlapDist, {
    Size? screenSize,
  }) {
    for (final e in state.trioSingles.entries) {
      if (state.autoMergeDock &&
          e.key != id &&
          _overlaps(e.value, pos, overlapDist, screenSize)) {
        state.trioCombined = true;
        state.trioSingles = {};
        state.trioFloating = _clamp01(pos);
        _save();
        return true;
      }
    }
    state.trioSingles[id] = _clamp01(pos);
    _save();
    return false;
  }

  void setAutoHideInReaderSettings(bool v) {
    state.autoHideInReaderSettings = v;
    _save();
  }

  void setAutoHideInOverview(bool v) {
    state.autoHideInOverview = v;
    _save();
  }

  void setAutoHideInSinglePane(bool v) {
    state.autoHideInSinglePane = v;
    _save();
  }

  // --- G-1 auto-hide scene state (transient, per desktop|pane) ---
  final Map<String, bool> _overviewOpenByScope = {};
  final Map<String, Set<Object>> _readerSettingsTokens = {};
  final Set<Object> _fullscreenReaderSettingsTokens = {};
  bool dualPaneReported = false;
  double? splitXNorm;
  final Set<String> draggingUnitKeys = {};
  static String sceneKey(String? desktopId, String pane) =>
      '${desktopId ?? ''}|$pane';
  bool isOverviewOpen(String? desktopId, String pane) =>
      _overviewOpenByScope[sceneKey(desktopId, pane)] ?? false;
  bool isReaderSettingsOpen(String? desktopId, String pane) =>
      (_readerSettingsTokens[sceneKey(desktopId, pane)]?.isNotEmpty) ?? false;
  int readerSettingsCount(String? desktopId, String pane) =>
      _readerSettingsTokens[sceneKey(desktopId, pane)]?.length ?? 0;
  void reportOverviewOpen(String? desktopId, String pane, bool open) {
    final k = sceneKey(desktopId, pane);
    if (_overviewOpenByScope[k] == open) return;
    _overviewOpenByScope[k] = open;
    notifyListeners();
  }

  void reportPaneLayout({required bool dualPane, double? splitXNorm}) {
    if (dualPaneReported == dualPane && this.splitXNorm == splitXNorm) return;
    dualPaneReported = dualPane;
    this.splitXNorm = splitXNorm;
    notifyListeners();
  }

  Object acquireReaderSettings(String? desktopId, String pane) {
    final token = Object();
    _readerSettingsTokens
        .putIfAbsent(sceneKey(desktopId, pane), () => {})
        .add(token);
    notifyListeners();
    return token;
  }

  void releaseReaderSettings(String? desktopId, String pane, Object token) {
    final set = _readerSettingsTokens[sceneKey(desktopId, pane)];
    if (set == null || !set.remove(token)) return;
    if (set.isEmpty) _readerSettingsTokens.remove(sceneKey(desktopId, pane));
    notifyListeners();
  }

  // G-3: root-Navigator fullscreen reader settings cover the whole window,
  // so they are tracked separately from per-(desktop,pane) tokens.
  bool get isFullscreenReaderSettingsOpen =>
      _fullscreenReaderSettingsTokens.isNotEmpty;
  int get fullscreenReaderSettingsCount =>
      _fullscreenReaderSettingsTokens.length;
  Object acquireFullscreenReaderSettings() {
    final token = Object();
    _fullscreenReaderSettingsTokens.add(token);
    notifyListeners();
    return token;
  }

  void releaseFullscreenReaderSettings(Object token) {
    if (!_fullscreenReaderSettingsTokens.remove(token)) return;
    notifyListeners();
  }

  void setUnitDragging(String key, bool dragging) {
    final changed = dragging
        ? draggingUnitKeys.add(key)
        : draggingUnitKeys.remove(key);
    if (changed) notifyListeners();
  }

  @visibleForTesting
  void resetAutoHideSceneForTest() {
    _overviewOpenByScope.clear();
    _readerSettingsTokens.clear();
    _fullscreenReaderSettingsTokens.clear();
    draggingUnitKeys.clear();
    dualPaneReported = false;
    splitXNorm = null;
    notifyListeners();
  }

  void setHoverNavIndex(int? v) {
    if (hoverNavIndex == v) return;
    hoverNavIndex = v;
    notifyListeners();
  }
}

/// Visual arrow for logical prev(up)/next(down) by reader mode key.
String gestureArrowDirection(String id, String? modeKey) {
  final prev = id == 'up';
  return switch (modeKey) {
    'galleryLeftToRight' || 'continuousLeftToRight' => prev ? 'left' : 'right',
    'galleryRightToLeft' || 'continuousRightToLeft' => prev ? 'right' : 'left',
    _ => prev ? 'up' : 'down', // gallery/continuous top-to-bottom + non-reader
  };
}

enum GesturePaneSide { left, right, single }

/// G-1 pure auto-hide判定 for one floating unit.
bool shouldAutoHideGestureUnit({
  required GestureButtonsState state,
  required double centerNormX,
  required bool isDualPane,
  required GesturePaneSide activePane,
  required bool overviewOpenLeft,
  required bool overviewOpenRight,
  required bool overviewOpenSingle,
  required bool readerSettingsOpenLeft,
  required bool readerSettingsOpenRight,
  required bool readerSettingsOpenSingle,
  double? splitXNorm,
  bool dragging = false,
  bool fullscreenReaderSettingsOpen = false,
}) {
  if (dragging) return false;
  bool scene(bool overview, bool settings) =>
      (state.autoHideInOverview && overview) ||
      (state.autoHideInReaderSettings && settings);
  if (!isDualPane || activePane == GesturePaneSide.single) {
    if (!state.autoHideInSinglePane) return false;
    return scene(
      overviewOpenSingle,
      readerSettingsOpenSingle || fullscreenReaderSettingsOpen,
    );
  }
  // Fullscreen reader settings cover the whole window: hide on both halves.
  if (state.autoHideInReaderSettings && fullscreenReaderSettingsOpen) {
    return true;
  }
  final split = splitXNorm ?? 0.5;
  final side = centerNormX < split
      ? GesturePaneSide.left
      : GesturePaneSide.right;
  if (side != activePane) return false;
  return side == GesturePaneSide.left
      ? scene(overviewOpenLeft, readerSettingsOpenLeft)
      : scene(overviewOpenRight, readerSettingsOpenRight);
}
