/// Runs asynchronous tasks one at a time, in the order they were submitted.
///
/// Built for rapid-fire barcode scanning: a camera or scan gun can raise
/// several detections before the first one's Odoo round trip returns, and
/// dispatching each straight to the server lets them interleave — two scans
/// of the same product can both read "0 done" and both write "1 done"
/// instead of "2". Routing every scan through one [SerialQueue] makes each
/// task's read-then-write atomic with respect to the others, while every
/// caller still gets back its own task's own result, in order, unaffected by
/// how many other tasks are queued ahead of or behind it.
///
/// A task throwing does not stop the queue: the exception is delivered to
/// that task's own caller and the next queued task still runs.
class SerialQueue {
  Future<void> _tail = Future.value();
  int _pending = 0;

  /// Number of tasks submitted but not yet finished, including the one
  /// currently running.
  int get pendingCount => _pending;

  /// Whether a task is currently running or waiting to run.
  bool get isBusy => _pending > 0;

  /// Completes when every task submitted so far has finished. Never fails.
  Future<void> get idle => _tail;

  /// Submits [task] to run after every previously submitted task has
  /// finished, and returns its result (or rethrows its error) once it does.
  Future<T> run<T>(Future<T> Function() task) {
    _pending++;
    // Chained on `_tail` regardless of whether the previous task succeeded or
    // failed, so one failing task never wedges the queue.
    final result = _tail.then((_) => task());
    _tail = result.then((_) {}, onError: (_) {});
    return result.whenComplete(() => _pending--);
  }
}
