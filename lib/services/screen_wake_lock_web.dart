import 'dart:async';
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
/// Re-acquires the wake lock when the document becomes visible again because
/// browsers automatically release `WakeLockSentinel` when a tab is hidden.
/// Degrades silently on browsers without `navigator.wakeLock` or when a wake
/// lock request is rejected (for instance due to battery saver mode).
class WebScreenWakeLock implements ScreenWakeLock {
  web.WakeLockSentinel? _sentinel;
  web.EventListener? _visibilityListener;
  bool _active = false;

  @override
  Future<void> acquire() async {
    _active = true;
    _attachVisibilityListener();
    await _requestSentinel();
  }

  Future<void> _requestSentinel() async {
    try {
      final navigator = web.window.navigator;
      if (!(navigator as JSObject).has('wakeLock')) return;
      final existing = _sentinel;
      if (existing != null && !existing.released) return;
      final sentinel = await navigator.wakeLock.request('screen').toDart;
      if (!_active) {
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

  void _attachVisibilityListener() {
    if (_visibilityListener != null) return;
    final listener = ((web.Event _) {
      if (_active && web.document.visibilityState == 'visible') {
        unawaited(_requestSentinel());
      }
    }).toJS;
    _visibilityListener = listener;
    web.document.addEventListener('visibilitychange', listener);
  }

  void _detachVisibilityListener() {
    final listener = _visibilityListener;
    _visibilityListener = null;
    if (listener != null) {
      web.document.removeEventListener('visibilitychange', listener);
    }
  }

  @override
  Future<void> release() async {
    _active = false;
    _detachVisibilityListener();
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
