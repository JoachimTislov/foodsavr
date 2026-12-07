import 'package:flutter/foundation.dart';

/// Runs one non-idempotent action at a time, so repeated taps while it runs
/// do not submit it again. [busy] drives a busy state on the triggering
/// control.
class InFlightGuard {
  final ValueNotifier<bool> _busy = ValueNotifier(false);

  ValueListenable<bool> get busy => _busy;

  /// Runs [action] unless one is already running; returns null when skipped.
  Future<T?> run<T>(Future<T> Function() action) async {
    if (_busy.value) return null;
    _busy.value = true;
    try {
      return await action();
    } finally {
      _busy.value = false;
    }
  }

  void dispose() => _busy.dispose();
}
