import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_system.dart';

typedef _SnapshotKey = ({String? desktopId, String tabId});

/// Manages real in-memory page snapshots for tabs, isolated by desktop scope.
class TabSnapshotManager with ChangeNotifier {
  static final TabSnapshotManager instance = TabSnapshotManager._();
  TabSnapshotManager._() {
    _initListener();
  }

  static const int defaultMaxSnapshots = 10;
  int maxSnapshots = defaultMaxSnapshots;

  final Map<_SnapshotKey, ui.Image> _cache = {};
  final Map<_SnapshotKey, Size> _viewportSizes = {};
  final List<_SnapshotKey> _lruKeys = [];
  final Set<_SnapshotKey> _aliveTabKeys = {};
  final Map<_SnapshotKey, Timer> _pendingTimers = {};

  bool _initialized = false;
  void _initListener() {
    if (_initialized) return;
    _initialized = true;
    appdata.settings.addListener(_onSettingsChanged);
  }

  void _onSettingsChanged() {
    if (!appdata.settings.tabPreviewEnabled) {
      clear();
    }
  }

  static String? _normalizeDesktopId(String? desktopId) {
    if (desktopId == null || desktopId.isEmpty) return null;
    return desktopId;
  }

  static _SnapshotKey _keyFor(String tabId, {String? desktopId}) {
    return (desktopId: _normalizeDesktopId(desktopId), tabId: tabId);
  }

  bool hasSnapshot(String tabId, {String? desktopId}) =>
      _cache.containsKey(_keyFor(tabId, desktopId: desktopId));

  ui.Image? getSnapshot(String tabId, {String? desktopId}) {
    final key = _keyFor(tabId, desktopId: desktopId);
    if (!_cache.containsKey(key)) return null;
    // Update LRU
    _lruKeys.remove(key);
    _lruKeys.add(key);
    return _cache[key];
  }

  Size? getViewportSize(String tabId, {String? desktopId}) =>
      _viewportSizes[_keyFor(tabId, desktopId: desktopId)];

  double? getAspectRatio(String tabId, {String? desktopId}) {
    final key = _keyFor(tabId, desktopId: desktopId);
    final size = _viewportSizes[key];
    if (size != null && size.width > 0 && size.height > 0) {
      return size.width / size.height;
    }
    final img = _cache[key];
    if (img != null && img.width > 0 && img.height > 0) {
      return img.width / img.height;
    }
    return null;
  }

  void registerTab(String tabId, {String? desktopId}) {
    _aliveTabKeys.add(_keyFor(tabId, desktopId: desktopId));
  }

  void unregisterTab(String tabId, {String? desktopId}) {
    final key = _keyFor(tabId, desktopId: desktopId);
    _aliveTabKeys.remove(key);
    _viewportSizes.remove(key);
    _pendingTimers[key]?.cancel();
    _pendingTimers.remove(key);

    final old = _cache.remove(key);
    _lruKeys.remove(key);
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        old.dispose();
      });
      notifyListeners();
    }
  }

  void cancelPending(String? tabId, {String? desktopId}) {
    if (tabId == null) return;
    final key = _keyFor(tabId, desktopId: desktopId);
    _pendingTimers[key]?.cancel();
    _pendingTimers.remove(key);
  }

  void setSnapshot(
    String tabId,
    ui.Image image, {
    Size? viewportSize,
    String? desktopId,
  }) {
    final key = _keyFor(tabId, desktopId: desktopId);
    // If tab has already been closed/unregistered during async capture, discard immediately
    if (!_aliveTabKeys.contains(key) || !appdata.settings.tabPreviewEnabled) {
      image.dispose();
      return;
    }

    _viewportSizes[key] =
        viewportSize ?? Size(image.width.toDouble(), image.height.toDouble());

    final old = _cache[key];
    _cache[key] = image;
    _lruKeys.remove(key);
    _lruKeys.add(key);

    if (old != null && old != image) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        old.dispose();
      });
    }

    // Enforce LRU eviction
    while (_cache.length > maxSnapshots && _lruKeys.isNotEmpty) {
      final evictKey = _lruKeys.removeAt(0);
      _viewportSizes.remove(evictKey);
      final evicted = _cache.remove(evictKey);
      if (evicted != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          evicted.dispose();
        });
      }
    }

    notifyListeners();
  }

  /// Schedules a snapshot capture for [tab].
  /// If [immediate] is true, capture is performed on the next frame without 500ms debounce.
  /// If [immediate] is false, a 500ms trailing debounce timer is used so the final stable
  /// state is captured after page transitions/rendering settle.
  void scheduleCapture(
    TabItem tab, {
    bool immediate = false,
    String? desktopId,
  }) {
    if (!appdata.settings.tabPreviewEnabled) return;
    final effectiveDesktopId = _normalizeDesktopId(desktopId ?? tab.desktopId);
    registerTab(tab.id, desktopId: effectiveDesktopId);

    final key = _keyFor(tab.id, desktopId: effectiveDesktopId);
    _pendingTimers[key]?.cancel();

    if (immediate) {
      _pendingTimers.remove(key);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        captureTab(tab, desktopId: effectiveDesktopId);
      });
      return;
    }

    _pendingTimers[key] = Timer(const Duration(milliseconds: 500), () {
      _pendingTimers.remove(key);
      captureTab(tab, desktopId: effectiveDesktopId);
    });
  }

  /// Whether [renderObject] still needs paint before capture.
  ///
  /// `RenderObject.debugNeedsPaint` is debug-only: its body assigns a
  /// `late` local inside `assert(...)`, so in release builds (asserts
  /// stripped) reading it throws
  /// `LateInitializationError: Local 'result' has not been initialized`.
  /// Guarding with [kDebugMode] keeps the diagnostic reschedule in
  /// debug builds and never evaluates the getter in release, where
  /// capture proceeds directly to `toImage` as before.
  @visibleForTesting
  static bool needsPaintForCapture(RenderObject renderObject) =>
      kDebugMode && renderObject.debugNeedsPaint;

  /// Captures the visual frame of [tab] if its repaint boundary is attached and painted.
  Future<void> captureTab(TabItem tab, {String? desktopId}) async {
    if (!appdata.settings.tabPreviewEnabled) return;
    final effectiveDesktopId = _normalizeDesktopId(desktopId ?? tab.desktopId);
    final key = _keyFor(tab.id, desktopId: effectiveDesktopId);
    if (!_aliveTabKeys.contains(key)) return;

    final boundaryKey = tab.repaintBoundaryKey;
    final context = boundaryKey.currentContext;
    if (context == null || !context.mounted) return;

    final renderObject = context.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) return;
    if (!renderObject.attached) return;

    if (needsPaintForCapture(renderObject)) {
      // Re-schedule when repaint boundary is clean
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_aliveTabKeys.contains(key)) {
          captureTab(tab, desktopId: effectiveDesktopId);
        }
      });
      return;
    }

    final size = renderObject.size;
    if (size.isEmpty || size.width < 2 || size.height < 2) return;

    _viewportSizes[key] = size;

    try {
      // Downsample so neither width nor height exceeds 400px (max 160k px / 640KB RAM)
      final scaleX = 400.0 / size.width;
      final scaleY = 400.0 / size.height;
      final pixelRatio = math.min(scaleX, scaleY).clamp(0.1, 1.0);
      final image = await renderObject.toImage(pixelRatio: pixelRatio);
      setSnapshot(
        tab.id,
        image,
        viewportSize: size,
        desktopId: effectiveDesktopId,
      );
    } catch (_) {
      // Keep old snapshot on error
    }
  }

  /// Clears snapshots, pending timers, and alive keys belonging strictly to [desktopId].
  void clearDesktop(String desktopId) {
    final normalized = _normalizeDesktopId(desktopId);
    if (normalized == null) return;

    final pendingToRemove =
        _pendingTimers.keys.where((k) => k.desktopId == normalized).toList();
    for (final key in pendingToRemove) {
      _pendingTimers.remove(key)?.cancel();
    }

    _aliveTabKeys.removeWhere((k) => k.desktopId == normalized);
    _viewportSizes.removeWhere((k, _) => k.desktopId == normalized);
    _lruKeys.removeWhere((k) => k.desktopId == normalized);

    final cacheKeysToRemove =
        _cache.keys.where((k) => k.desktopId == normalized).toList();
    var removedAnyImage = false;
    for (final key in cacheKeysToRemove) {
      final img = _cache.remove(key);
      if (img != null) {
        removedAnyImage = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          img.dispose();
        });
      }
    }

    if (removedAnyImage) {
      notifyListeners();
    }
  }

  void clear() {
    for (final timer in _pendingTimers.values) {
      timer.cancel();
    }
    _pendingTimers.clear();

    for (final img in _cache.values) {
      img.dispose();
    }
    _cache.clear();
    _viewportSizes.clear();
    _lruKeys.clear();
    _aliveTabKeys.clear();
    notifyListeners();
  }
}
