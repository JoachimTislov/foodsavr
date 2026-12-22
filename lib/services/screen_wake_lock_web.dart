import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Keeps the screen awake (and optionally bright) during checkout card display.
abstract interface class ScreenWakeLock {
  Future<void> acquire();
  Future<void> release();
}

/// Browser Screen Wake Lock API (`navigator.wakeLock`) implementation for PWA.
///
/// Degrades silently on browsers without `navigator.wakeLock` or when a wake
/// lock request is rejected (for instance due to battery saver mode).
class WebScreenWakeLock implements ScreenWakeLock {
  web.WakeLockSentinel? _sentinel;
  bool _releasedBeforeAcquire = false;

  @override
  Future<void> acquire() async {
    _releasedBeforeAcquire = false;
    try {
      final navigator = web.window.navigator;
      if (!(navigator as JSObject).has('wakeLock')) return;
      final sentinel = await navigator.wakeLock.request('screen').toDart;
      if (_releasedBeforeAcquire) {
        if (!sentinel.released) {
          await sentinel.release().toDart;
        }
        return;
      }
      _sentinel = sentinel;
    } catch (_) {
      // Unsupported browser or rejected Wake Lock promise; degrade silently.
    }
  }

  @override
  Future<void> release() async {
    _releasedBeforeAcquire = true;
    final sentinel = _sentinel;
    _sentinel = null;
    if (sentinel == null) return;
    try {
      if (!sentinel.released) {
        await sentinel.release().toDart;
      }
    } catch (_) {
      // Non-fatal release error.
    }
  }
}

/// Creates the web [ScreenWakeLock] implementation.
ScreenWakeLock createScreenWakeLock() => WebScreenWakeLock();
