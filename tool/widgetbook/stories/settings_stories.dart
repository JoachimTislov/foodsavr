import 'package:flutter/material.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/views/settings_view.dart';
import 'package:foodsavr/widgets/settings/about_section.dart';
import 'package:foodsavr/widgets/settings/appearance_section.dart';
import 'package:foodsavr/widgets/settings/settings_hub.dart';
import 'package:foodsavr/widgets/settings/settings_section_id.dart';
import 'package:foodsavr/widgets/settings/shorthand_toggles.dart';
import 'package:widgetbook/widgetbook.dart';

import '../fixtures/widgetbook_di.dart';
import '../frames/design_comparison_frame.dart';

/// Baseline `WIDGETS` catalog for Settings, Licenses & Mode Switcher (`design/WIDGETS.md §5`).
WidgetbookCategory buildSettingsStories() {
  return WidgetbookCategory(
    name: 'Settings',
    children: [
      WidgetbookComponent(
        name: 'SettingsView',
        useCases: [
          WidgetbookUseCase(
            name: 'Default (Hub / Split)',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/settings_view.dart',
                  targetSubdir: 'settings/settings/default',
                  child: const SettingsView(),
                ),
              );
            },
          ),
          WidgetbookUseCase(
            name: 'Functionality Section',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/settings_view.dart',
                  targetSubdir: 'settings/mode-switcher/default',
                  child: const SettingsView(
                    section: SettingsSectionId.functionality,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'AppearanceSection & ShorthandToggles',
        useCases: [
          WidgetbookUseCase(
            name: 'Theme & Language Pills',
            builder: (context) {
              ensureWidgetbookDependencies();
              final themeNotifier = getIt<ThemeNotifier>();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/settings/appearance_section.dart',
                  targetSubdir: 'settings/settings/default',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppearanceSection(themeNotifier: themeNotifier),
                          const SizedBox(height: 16),
                          Card.outlined(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  ThemeTogglePill(notifier: themeNotifier),
                                  const LanguageTogglePill(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'AboutSection',
        useCases: [
          WidgetbookUseCase(
            name: 'About & Version',
            builder: (context) {
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/settings/about_section.dart',
                targetSubdir: 'settings/licenses/list',
                child: const Scaffold(
                  body: SingleChildScrollView(
                    padding: EdgeInsets.all(16),
                    child: AboutSection(
                      pwaInstallController: null,
                      version: '1.0.0 (1)',
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'SettingsHub',
        useCases: [
          WidgetbookUseCase(
            name: 'Section Index',
            builder: (context) {
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/settings/settings_hub.dart',
                targetSubdir: 'settings/settings/default',
                child: Scaffold(
                  body: SettingsHub(
                    sections: SettingsSectionId.values,
                    selected: SettingsSectionId.functionality,
                    onSelect: (_) {},
                  ),
                ),
              );
            },
          ),
        ],
      ),
    ],
  );
}
