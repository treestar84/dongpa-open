/// One queue per broker and environment in the app isolate. Clients recreated
/// by a provider refresh must not reset an in-flight request budget.
class OutboundRateLimiter {
  OutboundRateLimiter({required this.minInterval, DateTime Function()? clock})
    : _now = clock == null
          ? (() => _elapsed.elapsed)
          : (() => Duration(microseconds: clock().microsecondsSinceEpoch));

  static final _elapsed = Stopwatch()..start();

  static final kisMock = OutboundRateLimiter(
    minInterval: const Duration(milliseconds: 520),
  );
  static final kisLive = OutboundRateLimiter(
    minInterval: const Duration(milliseconds: 65),
  );
  // The mock per-TR limit is one per second. A shared budget is conservative
  // even when the TR changes. Live also respects the US peak-hour limit.
  static final kiwoomMock = OutboundRateLimiter(
    minInterval: const Duration(milliseconds: 1050),
  );
  static final kiwoomLive = OutboundRateLimiter(
    minInterval: const Duration(milliseconds: 350),
  );

  final Duration minInterval;
  final Duration Function() _now;
  Future<void> _tail = Future<void>.value();
  Duration? _lastDispatch;
  Duration? _lastFx;

  /// Include token resolution and the final local permission check in the
  /// queue. A delayed token must not release a burst of authorized requests.
  /// [prepare] must not make other requests through this queue.
  Future<void> acquire({Future<void> Function()? prepare, bool fx = false}) {
    if (minInterval <= Duration.zero) return prepare?.call() ?? Future.value();
    final current = _tail.then((_) async {
      final now = _now();
      var wait = (_lastDispatch ?? (now - minInterval)) + minInterval - now;
      if (fx && _lastFx != null) {
        final fxWait = _lastFx! + const Duration(milliseconds: 1050) - now;
        if (fxWait > wait) wait = fxWait;
      }
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      await prepare?.call();
      _lastDispatch = _now();
      if (fx) _lastFx = _lastDispatch;
    });
    // A failed preflight rejects that caller only.
    _tail = current.catchError((_) {});
    return current;
  }
}
