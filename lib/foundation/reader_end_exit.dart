/// Counts consecutive "next page" attempts at the very end of a comic
/// (last page of the last chapter) and reports when the reader should
/// exit: the third consecutive attempt.
///
/// A single instance is shared by every next-page entry point (tap,
/// swipe, mouse wheel, keyboard, volume keys and the floating gesture
/// buttons all funnel into the reader's page-turn dispatch), so attempts
/// from different entries accumulate on the same counter.
class ReaderEndExitCounter {
  ReaderEndExitCounter({this.requiredAttempts = 3});

  final int requiredAttempts;

  /// Attempts closer together than this are treated as one physical
  /// gesture reported by multiple listeners, not separate attempts.
  static const Duration dedupeWindow = Duration(milliseconds: 80);

  int _count = 0;
  String? _identity;
  DateTime? _lastAttemptAt;

  int get count => _count;

  void reset() {
    _count = 0;
    _identity = null;
    _lastAttemptAt = null;
  }

  /// Register one user "next page" attempt.
  ///
  /// [identity] identifies the comic/chapter/end position; a change of
  /// identity restarts counting so attempts never leak across chapters
  /// or comics. Returns true exactly when this attempt reaches
  /// [requiredAttempts] and the reader should exit.
  bool registerNextAttempt({
    required bool atLastPage,
    required bool hasNextChapter,
    required bool isTransitioning,
    required String identity,
    required DateTime now,
  }) {
    if (!atLastPage || hasNextChapter) {
      reset();
      return false;
    }
    if (isTransitioning) {
      // A page/chapter switch is in flight: ignore, do not count and
      // do not reset the attempts gathered so far.
      return false;
    }
    if (_identity != identity) {
      _count = 0;
      _identity = identity;
      _lastAttemptAt = null;
    }
    final last = _lastAttemptAt;
    if (last != null && now.difference(last) < dedupeWindow) {
      return false;
    }
    _lastAttemptAt = now;
    _count++;
    if (_count >= requiredAttempts) {
      reset();
      return true;
    }
    return false;
  }
}
