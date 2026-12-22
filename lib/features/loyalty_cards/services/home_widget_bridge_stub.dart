import 'dart:io';

import 'package:flutter/services.dart';
import 'package:foodsavr/features/loyalty_cards/models/home_widget_payload.dart';

/// Platform bridge that persists sanitized loyalty card snapshots for native
/// Android `AppWidget` and iOS `WidgetKit` home-screen widgets.
abstract interface class HomeWidgetPlatformBridge {
  bool get isSupported;
  Future<void> writePayload(HomeWidgetPayload payload);
  Future<void> clearPayload();
}

/// MethodChannel-backed [HomeWidgetPlatformBridge] for mobile platforms.
///
/// Only active on Android and iOS; desktop targets and unit/widget tests
/// without a native channel handler return early or swallow
/// [MissingPluginException] / [PlatformException] cleanly.
class MethodChannelHomeWidgetBridge implements HomeWidgetPlatformBridge {
  MethodChannelHomeWidgetBridge({
    MethodChannel? channel,
    bool? isSupportedOverride,
  }) : _channel =
           channel ?? const MethodChannel(HomeWidgetPayload.methodChannelName),
       _isSupportedOverride = isSupportedOverride;

  final MethodChannel _channel;
  final bool? _isSupportedOverride;

  @override
  bool get isSupported =>
      _isSupportedOverride ?? (Platform.isAndroid || Platform.isIOS);

  @override
  Future<void> writePayload(HomeWidgetPayload payload) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('updateWidgetPayload', {
        'payloadJson': payload.toJsonString(),
        'appGroupId': HomeWidgetPayload.iosAppGroupId,
        'storageKey': HomeWidgetPayload.payloadStorageKey,
      });
    } on MissingPluginException {
      // Unsupported on platforms/tests without a native widget channel.
    } on PlatformException {
      // Non-fatal: widget update failure must never block app flows.
    }
  }

  @override
  Future<void> clearPayload() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('clearWidgetPayload', {
        'appGroupId': HomeWidgetPayload.iosAppGroupId,
        'storageKey': HomeWidgetPayload.payloadStorageKey,
      });
    } on MissingPluginException {
      // Unsupported on platforms/tests without a native widget channel.
    } on PlatformException {
      // Non-fatal cleanup failure.
    }
  }
}

/// Creates the native IO [HomeWidgetPlatformBridge] implementation.
HomeWidgetPlatformBridge createHomeWidgetPlatformBridge() =>
    MethodChannelHomeWidgetBridge();
