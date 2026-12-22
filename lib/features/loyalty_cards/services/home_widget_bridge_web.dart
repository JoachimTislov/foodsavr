import 'package:foodsavr/features/loyalty_cards/models/home_widget_payload.dart';

/// Platform bridge that persists sanitized loyalty card snapshots for native
/// Android `AppWidget` and iOS `WidgetKit` home-screen widgets.
abstract interface class HomeWidgetPlatformBridge {
  bool get isSupported;
  Future<void> writePayload(HomeWidgetPayload payload);
  Future<void> clearPayload();
}

/// No-op [HomeWidgetPlatformBridge] for Web/PWA builds.
class WebHomeWidgetBridge implements HomeWidgetPlatformBridge {
  const WebHomeWidgetBridge();

  @override
  bool get isSupported => false;

  @override
  Future<void> writePayload(HomeWidgetPayload payload) async {}

  @override
  Future<void> clearPayload() async {}
}

/// Creates the Web no-op [HomeWidgetPlatformBridge] implementation.
HomeWidgetPlatformBridge createHomeWidgetPlatformBridge() =>
    const WebHomeWidgetBridge();
