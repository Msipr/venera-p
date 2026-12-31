import 'dart:async';
import 'dart:math' as math;

/// Foreground-only effective reading-time tracker.
///
/// Time accrues only while the app is in the foreground
/// ([AppLifecycleState.resumed] equivalent, driven via [setForeground])
/// AND the reader tab is visible (driven via [setTabVisible], wired to
/// `TickerMode` in the reader). While inactive the checkpoint is null
/// and elapsed wall-clock time contributes exactly 0 seconds.
///
/// While active a periodic timer (60s by default) settles the elapsed
/// segment and flushes it through [onFlush], so a process kill loses
/// at most one tick interval. A single segment is capped at
/// [maxSegmentSeconds] (capped-and-counted, never discarded) to guard
/// against system-clock jumps / sleep-wake anomalies.
class ReadingTimeTracker {
  ReadingTimeTracker({
    required void Function(int seconds) onFlush,
    DateTime Function()? now,
    this.tickInterval = const Duration(seconds: 60),
    this.maxSegmentSeconds = 120,
    this.enableTimer = true,
  }) : _onFlush = onFlush,
       _now = now ?? DateTime.now;

  final void Function(int seconds) _onFlush;
  final DateTime Function() _now;
  final Duration tickInterval;

  /// Upper bound credited for one settle segment (clock-jump guard).
  final int maxSegmentSeconds;

  /// False in unit tests that drive [tick] manually with a virtual clock.
  final bool enableTimer;

  bool _isAppForeground = true;
  bool _isTabVisible = true;
  bool _started = false;
  bool _disposed = false;
  DateTime? _lastCheckpoint;
  Timer? _timer;
  int _pendingSeconds = 0;
  int _sessionEffectiveSeconds = 0;

  bool get isActive => _isAppForeground && _isTabVisible;
  bool get isAppForeground => _isAppForeground;
  bool get isTabVisible => _isTabVisible;
  int get pendingSeconds => _pendingSeconds;
  int get sessionEffectiveSeconds => _sessionEffectiveSeconds;
  DateTime? get lastCheckpoint => _lastCheckpoint;

  void start() {
    if (_disposed || _started) return;
    _started = true;
    if (isActive) {
      _lastCheckpoint = _now();
      _restartTimer();
    }
  }

  void setForeground(bool foreground) {
    if (_disposed || _isAppForeground == foreground) return;
    final wasActive = isActive;
    _isAppForeground = foreground;
    _onActiveChanged(wasActive);
  }

  void setTabVisible(bool visible) {
    if (_disposed || _isTabVisible == visible) return;
    final wasActive = isActive;
    _isTabVisible = visible;
    _onActiveChanged(wasActive);
  }

  void _onActiveChanged(bool wasActive) {
    if (!_started) return;
    if (wasActive && !isActive) {
      // Leaving foreground/visibility: settle what was read, then stop
      // the clock entirely (checkpoint null => background counts 0).
      _settle();
      _lastCheckpoint = null;
      _timer?.cancel();
      _timer = null;
      _flush();
    } else if (!wasActive && isActive) {
      // Returning: restart from now; the inactive gap is never counted.
      _lastCheckpoint = _now();
      _restartTimer();
    }
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    if (!enableTimer || _disposed || !isActive) return;
    _timer = Timer.periodic(tickInterval, (_) => tick());
  }

  /// Periodic checkpoint: settle the elapsed segment (capped, never
  /// discarded) and flush it immediately.
  void tick() {
    if (_disposed || !_started || !isActive) return;
    _settle();
    _lastCheckpoint = _now();
    _flush();
  }

  void _settle() {
    final checkpoint = _lastCheckpoint;
    if (checkpoint == null) return;
    var delta = _now().difference(checkpoint).inSeconds;
    if (delta <= 0) return;
    delta = math.min(delta, maxSegmentSeconds);
    _pendingSeconds += delta;
    _sessionEffectiveSeconds += delta;
  }

  void _flush() {
    if (_pendingSeconds <= 0) return;
    final seconds = _pendingSeconds;
    _pendingSeconds = 0;
    _onFlush(seconds);
  }

  /// Settle + flush the current session and return its total effective
  /// foreground seconds. Resets the session counter; if still active
  /// the clock keeps running for the next session (comic switch).
  int finishSession() {
    if (isActive && _started) {
      _settle();
      _lastCheckpoint = _now();
    }
    _flush();
    final total = _sessionEffectiveSeconds;
    _sessionEffectiveSeconds = 0;
    return total;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
