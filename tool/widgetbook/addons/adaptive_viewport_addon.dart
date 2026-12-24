import 'package:flutter/material.dart' hide Viewport;
import 'package:foodsavr/ui/adaptive_layout.dart';
import 'package:widgetbook/widgetbook.dart';

/// Standard breakpoints tested across FoodSavr stories.
abstract final class AdaptiveViewports {
  static const compact = ViewportData(
    name: 'Compact (390×844)',
    width: 390,
    height: 844,
    pixelRatio: 3.0,
    platform: TargetPlatform.android,
  );

  static const compactNarrow = ViewportData(
    name: 'Compact narrow (320×568)',
    width: 320,
    height: 568,
    pixelRatio: 2.0,
    platform: TargetPlatform.android,
  );

  static const medium = ViewportData(
    name: 'Medium (768×1024)',
    width: 768,
    height: 1024,
    pixelRatio: 2.0,
    platform: TargetPlatform.iOS,
  );

  static const expanded = ViewportData(
    name: 'Expanded (1280×800)',
    width: 1280,
    height: 800,
    pixelRatio: 1.0,
    platform: TargetPlatform.linux,
  );

  static const all = [compact, compactNarrow, medium, expanded];

  static const smokeTest = [compact, medium, expanded];

  static WindowSize windowSizeFor(ViewportData data) =>
      WindowSize.fromWidth(data.width);
}

/// Overrides [MediaQuery] and host frame size so [WindowSize.of] and
/// [AdaptiveLayout.tokensOf] resolve identically to real devices.
class AdaptiveViewportAddon extends ViewportAddon {
  AdaptiveViewportAddon() : super(AdaptiveViewports.all);
}
