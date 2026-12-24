import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/utils/app_locales.dart';
import 'package:widgetbook/widgetbook.dart';

import 'addons/adaptive_viewport_addon.dart';
import 'addons/app_mode_knob.dart';
import 'addons/app_theme_addon.dart';
import 'addons/feature_module_knob.dart';
import 'addons/feedback_addon.dart';
import 'addons/locale_sync_addon.dart';
import 'stories/dashboard_stories.dart';
import 'stories/lists_stories.dart';
import 'stories/products_stories.dart';
import 'stories/settings_stories.dart';
import 'stories/shell_stories.dart';

/// All 5 baseline `WIDGETS` catalog categories (`design/WIDGETS.md`, `design/WIDGETBOOK_PLAN.md`).
List<WidgetbookNode> buildWidgetbookDirectories() => [
  buildShellStories(),
  buildDashboardStories(),
  buildListsStories(),
  buildProductsStories(),
  buildSettingsStories(),
];

/// Global Widgetbook addons ordered so [AdaptiveViewportAddon] overrides
/// [MediaQuery] before [AppThemeAddon] reads [WindowSize.of(context)].
List<WidgetbookAddon> buildWidgetbookAddons(BuildContext context) => [
  AdaptiveViewportAddon(),
  AppThemeAddon(),
  AppLocalizationAddon(
    locales: supportedAppLocales,
    localizationsDelegates: context.localizationDelegates,
    initialLocale: enLocale,
  ),
  AppModeAddon(),
  FeatureModuleAddon(),
  FeedbackAddon(),
];
