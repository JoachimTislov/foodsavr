import 'package:flutter/services.dart';

/// Keeps the screen awake (and optionally bright) during checkout card display.
abstract interface class ScreenWakeLock {
  Future<void> acquire();
  Future<void> release();
}

/// Platform-channel wake lock backed by native Android/iOS handlers.
///
/// Silently ignores [MissingPluginException] and [PlatformException] so desktop
/// targets and widget tests degrade gracefully without platform channels.
class MethodChannelScreenWakeLock implements ScreenWakeLock {
  MethodChannelScreenWakeLock({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'com.foodsavr.app/checkout_screen';

  final MethodChannel _channel;

  @override
  Future<void> acquire() async {
    try {
      await _channel.invokeMethod<void>('acquireWakeLock');
    } on MissingPluginException {
      // Unsupported on platforms without a checkout_screen channel handler.
    } on PlatformException {
      // Non-fatal: barcode remains readable at system brightness.
    }
  }

  @override
  Future<void> release() async {
    try {
      await _channel.invokeMethod<void>('releaseWakeLock');
    } on MissingPluginException {
      // Unsupported on platforms without a checkout_screen channel handler.
    } on PlatformException {
      // Non-fatal cleanup failure.
    }
  }
}

/// Creates the platform-appropriate [ScreenWakeLock] implementation.
ScreenWakeLock createScreenWakeLock() => MethodChannelScreenWakeLock();
