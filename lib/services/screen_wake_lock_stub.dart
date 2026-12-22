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

  static const channelName = 'com.foodsavr.app/screen_wake_lock';

  final MethodChannel _channel;

  @override
  Future<void> acquire() async {
    try {
      await _channel.invokeMethod<void>('acquire');
    } on MissingPluginException {
      // Unsupported on platforms without a screen_wake_lock channel handler.
    } on PlatformException {
      // Non-fatal: barcode remains readable at system brightness.
    }
  }

  @override
  Future<void> release() async {
    try {
      await _channel.invokeMethod<void>('release');
    } on MissingPluginException {
      // Unsupported on platforms without a screen_wake_lock channel handler.
    } on PlatformException {
      // Non-fatal cleanup failure.
    }
  }
}

/// Creates the platform-appropriate [ScreenWakeLock] implementation.
ScreenWakeLock createScreenWakeLock() => MethodChannelScreenWakeLock();
