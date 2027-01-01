import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:logger/logger.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../contracts/domain_lifecycle.dart';
import '../contracts/ids.dart';
import '../controllers/pwa_install_controller.dart';
import '../domains/catalog/api.dart';
import '../features/third_party_integration/oauth_controller.dart';
import '../interfaces/i_auth_service.dart';
import '../service_locator.dart';
import '../services/app_mode_service.dart';
import '../services/camera_preference_service.dart';
import '../services/collection_service.dart';
import '../services/data_export_service.dart';
import '../services/feature_module_resolver.dart';
import '../services/mode_switcher_preferences.dart';
import '../utils/theme_notifier.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/settings/about_section.dart';
import '../widgets/settings/appearance_section.dart';
import '../widgets/settings/app_mode_section.dart';
import '../widgets/settings/catalog_review_section.dart';
import '../widgets/settings/data_export_section.dart';
import '../widgets/settings/feature_modules_section.dart';
import '../widgets/settings/functionality_section.dart';
import '../widgets/settings/mode_switcher_section.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_section_id.dart';
import '../widgets/settings/social_connections_section.dart';
import 'profile_view.dart';

/// The single settings page: one calm centered column with every section
/// (F3) — account, appearance, functionality, data and connections, and
/// about — on all window sizes.
class SettingsView extends StatefulWidget {
  /// The sub-section deep-linked to. The page shows the whole column; the
  /// value only keeps old sub-route URLs rendering instead of a 404.
  final SettingsSectionId? section;

  const SettingsView({super.key, this.section});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late final IAuthService _authService;
  late final ThemeNotifier _themeNotifier;
  late final Stream<User?> _authChanges;
  PwaInstallController? _pwaInstallController;
  String? _version;
  bool _canReviewCatalog = false;

  @override
  void initState() {
    super.initState();
    _themeNotifier = getIt<ThemeNotifier>();
    _loadVersion();
    _authService = getIt<IAuthService>();
    _authChanges = _authService.authStateChanges;
    if (getIt.isRegistered<PwaInstallController>()) {
      _pwaInstallController = getIt<PwaInstallController>();
    }
    _probeCatalogReviewAccess();
  }

  Future<void> _probeCatalogReviewAccess() async {
    if (!getIt.isRegistered<CatalogApi>()) return;
    final userId = _authService.getUserId();
    if (userId == null || userId.isEmpty) return;
    try {
      final allowed = await getIt<CatalogApi>().canReviewGlobalCandidates(
        OwnerId(userId),
      );
      if (mounted && allowed != _canReviewCatalog) {
        setState(() => _canReviewCatalog = allowed);
      }
    } catch (_) {
      // Non-admins and offline probes just leave the section out.
    }
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => _version = '${info.version} (${info.buildNumber})');
      }
    } catch (e) {
      getIt<Logger>().w('Failed to read the app version: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // A language change rebuilds this view and, through it, every section
    // that is not const.
    context.locale;
    return Scaffold(
      appBar: AppBar(
        title: Text('settings.title'.tr(), textAlign: TextAlign.center),
        centerTitle: true,
      ),
      body: StreamBuilder<User?>(
        stream: _authChanges,
        initialData: _authService.currentUser,
        builder: (context, snapshot) {
          return SingleChildScrollView(
            child: ContentConstraint(
              maxWidth: SettingsSection.maxContentWidth,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingsSectionLabel(title: 'profile.title'.tr()),
                    const ProfileView(embedded: true),
                    const SizedBox(height: 24),
                    AppearanceSection(themeNotifier: _themeNotifier),
                    const SizedBox(height: 24),
                    if (getIt.isRegistered<ModeSwitcherService>()) ...[
                      ModeSwitcherSection(
                        modules: getIt.isRegistered<FeatureModuleResolver>()
                            ? getIt<FeatureModuleResolver>()
                            : null,
                        collections: getIt.isRegistered<CollectionService>()
                            ? getIt<CollectionService>()
                            : null,
                        auth: _authService,
                        logger: getIt.isRegistered<Logger>()
                            ? getIt<Logger>()
                            : null,
                      ),
                      const SizedBox(height: 24),
                    ],
                    if (getIt.isRegistered<AppModeService>()) ...[
                      AppModeSection(modes: getIt<AppModeService>()),
                      const SizedBox(height: 24),
                    ],
                    if (getIt.isRegistered<FeatureModuleResolver>()) ...[
                      FeatureModulesSection(
                        resolver: getIt<FeatureModuleResolver>(),
                        modes: getIt.isRegistered<AppModeService>()
                            ? getIt<AppModeService>()
                            : null,
                      ),
                      const SizedBox(height: 24),
                    ],
                    _functionality(),
                    const SizedBox(height: 24),
                    DataExportSection(
                      key: ValueKey(_authService.getUserId()),
                      service: getIt<DataExportService>(),
                      authService: _authService,
                      logger: getIt<Logger>(),
                    ),
                    const SizedBox(height: 24),
                    SocialConnectionsSection(
                      authService: getIt<IAuthService>(),
                      logger: getIt<Logger>(),
                    ),
                    const SizedBox(height: 24),
                    if (_canReviewCatalog &&
                        getIt.isRegistered<CatalogApi>()) ...[
                      CatalogReviewSection(
                        catalog: getIt<CatalogApi>(),
                        viewer: OwnerId(_authService.getUserId() ?? ''),
                      ),
                    ],
                    AboutSection(
                      pwaInstallController: _pwaInstallController,
                      version: _version,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _functionality() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSectionLabel(title: 'settings.sections.functionality'.tr()),
        SettingsSectionScope(text: 'settings.sections.functionalityScope'.tr()),
        FunctionalitySection(
          camera: getIt<CameraPreferenceService>(),
          logger: getIt<Logger>(),
          collections: getIt<CollectionService>(),
          auth: _authService,
          lifecycle: getIt.isRegistered<DomainLifecycle>()
              ? getIt<DomainLifecycle>()
              : null,
          connections: getIt.isRegistered<OAuthController>()
              ? getIt<OAuthController>()
              : null,
        ),
      ],
    );
  }
}
