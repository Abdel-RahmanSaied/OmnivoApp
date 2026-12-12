import 'dart:async';

/// Minimal cooperative cancellation token. Long-running network operations
/// (discovery, pairing) accept one so the UI can always abort them.
final class CancellationToken {
  final Completer<void> _completer = Completer<void>();

  bool get isCancelled => _completer.isCompleted;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _completer.future;

  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}
