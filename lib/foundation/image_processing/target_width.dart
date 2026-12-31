import 'dart:async';

import 'logical_page.dart';

typedef TargetWidthTimerFactory =
    Timer Function(Duration duration, void Function() callback);

/// Debounces viewport physical width and display target-box updates so window
/// dragging or rapid layout changes do not re-trigger expensive image
/// processing and cache writes.
///
/// The first valid observation establishes [stableWidth] / [stableBox]
/// immediately so the initial page load is never delayed; subsequent updates
/// must hold steady for [debounceDuration] before advancing.
class StableTargetWidthTracker {
  StableTargetWidthTracker({
    this.debounceDuration = const Duration(milliseconds: 300),
    this.onStableWidthChanged,
    this.onStableBoxChanged,
    TargetWidthTimerFactory? timerFactory,
  }) : _timerFactory = timerFactory ?? Timer.new;

  final Duration debounceDuration;
  final void Function(int width)? onStableWidthChanged;
  final void Function(DisplayTargetBox box)? onStableBoxChanged;
  final TargetWidthTimerFactory _timerFactory;

  int? _stableWidth;
  int? _pendingWidth;
  Timer? _timer;

  DisplayTargetBox? _stableBox;
  DisplayTargetBox? _pendingBox;
  Timer? _boxTimer;

  bool _disposed = false;

  int? get stableWidth => _stableWidth;
  int? get pendingWidth => _pendingWidth;

  DisplayTargetBox? get stableBox => _stableBox;
  DisplayTargetBox? get pendingBox => _pendingBox;

  /// Records [rawPhysicalWidth] and returns the current stable target width.
  int? updateWidth(int? rawPhysicalWidth) {
    if (_disposed || rawPhysicalWidth == null || rawPhysicalWidth <= 0) {
      return _stableWidth;
    }
    if (_stableWidth == null) {
      _stableWidth = rawPhysicalWidth;
      _pendingWidth = null;
      _timer?.cancel();
      _timer = null;
      return _stableWidth;
    }
    if (rawPhysicalWidth == _stableWidth) {
      _pendingWidth = null;
      _timer?.cancel();
      _timer = null;
      return _stableWidth;
    }
    if (_pendingWidth == rawPhysicalWidth && _timer != null && _timer!.isActive) {
      return _stableWidth;
    }
    _pendingWidth = rawPhysicalWidth;
    _timer?.cancel();
    _timer = _timerFactory(debounceDuration, () {
      if (_disposed) return;
      final next = _pendingWidth;
      _pendingWidth = null;
      _timer = null;
      if (next != null && next > 0 && next != _stableWidth) {
        _stableWidth = next;
        onStableWidthChanged?.call(next);
      }
    });
    return _stableWidth;
  }

  /// Records [rawBox] and returns the current stable [DisplayTargetBox].
  DisplayTargetBox? updateBox(DisplayTargetBox? rawBox) {
    if (_disposed || rawBox == null || !rawBox.isValid) {
      return _stableBox;
    }
    if (_stableBox == null) {
      _stableBox = rawBox;
      _pendingBox = null;
      _boxTimer?.cancel();
      _boxTimer = null;
      return _stableBox;
    }
    if (rawBox == _stableBox) {
      _pendingBox = null;
      _boxTimer?.cancel();
      _boxTimer = null;
      return _stableBox;
    }
    if (_pendingBox == rawBox && _boxTimer != null && _boxTimer!.isActive) {
      return _stableBox;
    }
    _pendingBox = rawBox;
    _boxTimer?.cancel();
    _boxTimer = _timerFactory(debounceDuration, () {
      if (_disposed) return;
      final next = _pendingBox;
      _pendingBox = null;
      _boxTimer = null;
      if (next != null && next.isValid && next != _stableBox) {
        _stableBox = next;
        onStableBoxChanged?.call(next);
      }
    });
    return _stableBox;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _pendingWidth = null;
    _boxTimer?.cancel();
    _boxTimer = null;
    _pendingBox = null;
  }
}
