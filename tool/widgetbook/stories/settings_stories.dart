import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:foodsavr/contracts/domain_lifecycle.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/services/data_export_service.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/widgets/settings/custom_mode_sheet.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/views/open_source_licenses_view.dart';
import 'package:foodsavr/views/profile_view.dart';
import 'package:foodsavr/views/settings_view.dart';
import 'package:foodsavr/widgets/settings/about_section.dart';
import 'package:foodsavr/widgets/settings/app_mode_section.dart';
import 'package:foodsavr/widgets/settings/license_row.dart';
import 'package:foodsavr/widgets/settings/license_text_viewer.dart';
import 'package:foodsavr/services/license_catalog.dart';
import 'package:foodsavr/widgets/settings/action_edge_section.dart';
import 'package:foodsavr/widgets/settings/appearance_section.dart';
import 'package:foodsavr/widgets/settings/dashboard_action_section.dart';
import 'package:foodsavr/widgets/settings/data_export_section.dart';
import 'package:foodsavr/widgets/settings/domain_lifecycle_section.dart';
import 'package:foodsavr/widgets/settings/feature_modules_section.dart';
import 'package:foodsavr/widgets/settings/mode_config_row.dart';
import 'package:foodsavr/widgets/settings/mode_switcher_section.dart';
import 'package:foodsavr/widgets/settings/functionality_section.dart';
import 'package:foodsavr/widgets/settings/settings_section_id.dart';
import 'package:foodsavr/widgets/settings/show_mode_button_settings.dart';
import 'package:foodsavr/widgets/settings/shorthand_toggles.dart';
import 'package:foodsavr/widgets/settings/social_connections_section.dart';
import 'package:logger/logger.dart';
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
            name: 'Single-page column',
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
            name: 'Deep-linked functionality',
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
        name: 'AppearanceSection & Toggle Pills',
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
        name: 'OpenSourceLicensesView',
        useCases: [
          WidgetbookUseCase(
            name: 'Package list',
            builder: (context) {
              return DesignComparisonFrame(
                widgetPath: 'lib/views/open_source_licenses_view.dart',
                targetSubdir: 'settings/licenses/list',
                child: OpenSourceLicensesView(
                  loadLicenses: () => Stream.fromIterable(const []),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'LicenseRow',
        useCases: [
          WidgetbookUseCase(
            name: 'BSD package',
            builder: (context) {
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/settings/license_row.dart',
                targetSubdir: 'settings/licenses/list',
                child: Scaffold(
                  body: LicenseRow(
                    license: const PackageLicense(
                      name: 'go_router',
                      notices: ['BSD 3-Clause License'],
                      spdx: 'BSD-3-Clause',
                    ),
                    onTap: () {},
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'LicenseTextViewer',
        useCases: [
          WidgetbookUseCase(
            name: 'Verbatim notice',
            builder: (context) {
              return DesignComparisonFrame(
                widgetPath: 'lib/widgets/settings/license_text_viewer.dart',
                targetSubdir: 'settings/licenses/detail',
                child: const Scaffold(
                  body: LicenseTextViewer(
                    license: PackageLicense(
                      name: 'go_router',
                      notices: [
                        'Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:',
                      ],
                      spdx: 'BSD-3-Clause',
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'FunctionalitySection',
        useCases: [
          WidgetbookUseCase(
            name: 'Modules, domains & actions',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/settings/functionality_section.dart',
                  targetSubdir: 'settings/settings/default',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: FunctionalitySection(
                        camera: getIt<CameraPreferenceService>(),
                        logger: getIt<Logger>(),
                        collections: getIt<CollectionService>(),
                        auth: getIt<IAuthService>(),
                        lifecycle: getIt<DomainLifecycle>(),
                        connections: getIt<OAuthController>(),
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
        name: 'AppModeSection',
        useCases: [
          WidgetbookUseCase(
            name: 'Mode picker',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/settings/app_mode_section.dart',
                  targetSubdir: 'settings/settings/default',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: FutureBuilder<AppModeService>(
                        future: rootBundle
                            .loadString(appModeCatalogAsset)
                            .then(
                              (yaml) => AppModeService(
                                AppModeCatalog.parse(yaml),
                                getIt<PreferencesController>(),
                              ),
                            ),
                        builder: (context, snapshot) => AppModeSection(
                          modes:
                              snapshot.data ??
                              AppModeService(
                                AppModeCatalog(const [
                                  AppMode(
                                    id: appModeAll,
                                    description: 'All',
                                    uiSurfaces: [],
                                  ),
                                ]),
                                getIt<PreferencesController>(),
                              ),
                        ),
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
        name: 'DataExportSection',
        useCases: [
          WidgetbookUseCase(
            name: 'Import & export',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/settings/data_export_section.dart',
                  targetSubdir: 'settings/settings/default',
                  child: Scaffold(
                    body: DataExportSection(
                      service: getIt<DataExportService>(),
                      authService: getIt<IAuthService>(),
                      logger: getIt<Logger>(),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'SocialConnectionsSection',
        useCases: [
          WidgetbookUseCase(
            name: 'Linked providers',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath:
                      'lib/widgets/settings/social_connections_section.dart',
                  targetSubdir: 'settings/settings/default',
                  child: Scaffold(
                    body: SocialConnectionsSection(
                      authService: getIt<IAuthService>(),
                      logger: getIt<Logger>(),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'ProfileView',
        useCases: [
          WidgetbookUseCase(
            name: 'Embedded account',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/profile_view.dart',
                  targetSubdir: 'settings/settings/default',
                  child: const ProfileView(embedded: true),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'Settings supporting sections',
        useCases: [
          WidgetbookUseCase(
            name: 'Modules, lifecycle & preferences',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath:
                      'lib/widgets/settings/feature_modules_section.dart',
                  targetSubdir: 'settings/settings/default',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FeatureModulesSection(
                            resolver: getIt<FeatureModuleResolver>(),
                          ),
                          const SizedBox(height: 16),
                          DomainLifecycleSection(
                            lifecycle: getIt<DomainLifecycle>(),
                          ),
                          const SizedBox(height: 16),
                          const ActionEdgeSettings(),
                          const SizedBox(height: 16),
                          const DashboardActionSettings(),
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
        name: 'ModeSwitcherSection',
        useCases: [
          WidgetbookUseCase(
            name: 'Predefined modes',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/settings/mode_switcher_section.dart',
                  targetSubdir: 'settings/mode-switcher/default',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          ModeSwitcherSection(
                            modules: getIt<FeatureModuleResolver>(),
                            collections: getIt<CollectionService>(),
                            auth: getIt<IAuthService>(),
                            logger: getIt<Logger>(),
                          ),
                          const ShowModeButtonSettings(),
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
        name: 'ModeConfigRow',
        useCases: [
          WidgetbookUseCase(
            name: 'Pinned Dashboard',
            builder: (context) {
              return const Scaffold(
                body: ModeConfigRow(
                  modeId: 'dashboard',
                  enabled: true,
                  pinned: true,
                ),
              );
            },
          ),
          WidgetbookUseCase(
            name: 'Custom mode row',
            builder: (context) {
              return Scaffold(
                body: CustomModeConfigRow(
                  name: 'Freezer stock',
                  subtitle: 'Inventory · Freezer · Expiry',
                  icon: 'ac_unit',
                  onEdit: () {},
                  onDelete: () {},
                  onOpen: () {},
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'CustomModeSheet',
        useCases: [
          WidgetbookUseCase(
            name: 'Add custom mode',
            builder: (context) {
              ensureWidgetbookDependencies();
              return const WidgetbookScenarioHost(
                emptyAccount: false,
                child: Scaffold(
                  body: CustomModeSheet(inventories: [], shoppingLists: []),
                ),
              );
            },
          ),
        ],
      ),
    ],
  );
}
