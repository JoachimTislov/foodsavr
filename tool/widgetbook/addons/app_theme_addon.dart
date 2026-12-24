import 'package:flutter/material.dart';
import 'package:foodsavr/ui/adaptive_layout.dart';
import 'package:foodsavr/ui/app_theme.dart';
import 'package:widgetbook/widgetbook.dart';

/// Light and Dark Material 3 theme addon backed by FoodSavr's real [AppTheme].
///
/// Must be placed after [AdaptiveViewportAddon] in the Widgetbook addon list so
/// [WindowSize.of] reads the overridden viewport width and dynamically applies
/// [AdaptiveLayout.tokensFor] when switching breakpoints.
class AppThemeAddon extends ThemeAddon<Brightness> {
  AppThemeAddon({Brightness initialBrightness = Brightness.light})
    : super(
        themes: const [
          WidgetbookTheme(name: 'Light', data: Brightness.light),
          WidgetbookTheme(name: 'Dark', data: Brightness.dark),
        ],
        initialTheme: initialBrightness == Brightness.dark
            ? const WidgetbookTheme(name: 'Dark', data: Brightness.dark)
            : const WidgetbookTheme(name: 'Light', data: Brightness.light),
        themeBuilder: (context, brightness, child) {
          final windowSize = WindowSize.of(context);
          final themeData = AppTheme.themeFor(brightness, windowSize);
          return Theme(
            data: themeData,
            child: ColoredBox(
              color: themeData.scaffoldBackgroundColor,
              child: DefaultTextStyle(
                style: themeData.textTheme.bodyMedium ?? const TextStyle(),
                child: child,
              ),
            ),
          );
        },
      );
}
