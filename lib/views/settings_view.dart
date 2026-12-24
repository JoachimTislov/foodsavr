import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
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
import '../utils/theme_notifier.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/master_detail_layout.dart';
import '../widgets/settings/about_section.dart';
import '../widgets/settings/appearance_section.dart';
import '../widgets/settings/catalog_review_section.dart';
import '../widgets/settings/data_export_section.dart';
import '../widgets/settings/functionality_section.dart';
import '../widgets/settings/settings_hub.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_section_id.dart';
import '../widgets/settings/social_connections_section.dart';
import 'profile_view.dart';

/// The single settings entry point. Profile, functionality, import/export
/// and the other preferences are sub-sections of this view.
class SettingsView extends StatefulWidget {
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
  SettingsSectionId? _selected;
  bool _canReviewCatalog = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.section;
    _themeNotifier = getIt<ThemeNotifier>();
    _loadVersion();
    _authService = getIt<IAuthService>();
    _authChanges = _authService.authStateChanges;
    if (getIt.isRegistered<PwaInstallController>()) {
      _pwaInstallController = getIt<PwaInstallController>();
    }
    _probeCatalogReviewAccess();
  }

  @override
  void didUpdateWidget(covariant SettingsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.section != oldWidget.section) _selected = widget.section;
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
      // Non-admins and offline probes stay hidden rather than showing a blank pane.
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

  List<SettingsSectionId> _visibleSections(BuildContext context) {
    return [
      for (final section in SettingsSectionId.values)
        if (section != SettingsSectionId.integrations &&
            (section != SettingsSectionId.catalog || _canReviewCatalog))
          section,
    ];
  }

  /// The open sub-section. A wide window shows functionality until one is
  /// chosen, so the detail pane is never an empty column.
  SettingsSectionId? _shown(bool split, List<SettingsSectionId> sections) {
    if (_selected != null && sections.contains(_selected)) return _selected;
    if (split) return SettingsSectionId.functionality;
    return null;
  }

  void _open(SettingsSectionId section) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.go('/settings/${section.path}');
      return;
    }
    setState(() => _selected = section);
  }

  void _closeSection() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.go('/settings');
      return;
    }
    setState(() => _selected = null);
  }

  @override
  Widget build(BuildContext context) {
    // A language change rebuilds this view and, through it, every section
    // that is not const.
    context.locale;
    final split = MasterDetailLayout.isSplit(context);
    if (split && widget.section == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final router = GoRouter.maybeOf(context);
        if (router != null && router.state.uri.path == '/settings') {
          router.go('/settings/${SettingsSectionId.functionality.path}');
        }
      });
    }
    final sections = _visibleSections(context);
    final shown = _shown(split, sections);
    final drilledIn = shown != null && !split;
    final hub = SettingsHub(
      sections: sections,
      selected: shown,
      onSelect: _open,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          drilledIn ? shown.label : 'settings.title'.tr(),
          textAlign: TextAlign.center,
        ),
        centerTitle: true,
        leading: drilledIn && !AppBreadcrumbs.handlesBack(context)
            ? BackButton(onPressed: _closeSection)
            : null,
        automaticallyImplyLeading: false,
      ),
      body: StreamBuilder<User?>(
        stream: _authChanges,
        initialData: _authService.currentUser,
        builder: (context, snapshot) {
          final detail = shown == null ? null : _section(shown);
          if (split) {
            return MasterDetailLayout(master: hub, detail: detail);
          }
          return shown == null ? hub : detail!;
        },
      ),
    );
  }

  Widget _section(SettingsSectionId section) {
    final child = switch (section) {
      SettingsSectionId.profile => const ProfileView(embedded: true),
      SettingsSectionId.functionality => FunctionalitySection(
        camera: getIt<CameraPreferenceService>(),
        logger: getIt<Logger>(),
        collections: getIt<CollectionService>(),
        auth: _authService,
        modules: getIt.isRegistered<FeatureModuleResolver>()
            ? getIt<FeatureModuleResolver>()
            : null,
        appModes: getIt.isRegistered<AppModeService>()
            ? getIt<AppModeService>()
            : null,
        lifecycle: getIt.isRegistered<DomainLifecycle>()
            ? getIt<DomainLifecycle>()
            : null,
        connections: getIt.isRegistered<OAuthController>()
            ? getIt<OAuthController>()
            : null,
      ),
      SettingsSectionId.importExport => DataExportSection(
        key: ValueKey(_authService.getUserId()),
        service: getIt<DataExportService>(),
        authService: _authService,
        logger: getIt<Logger>(),
      ),
      SettingsSectionId.social => SocialConnectionsSection(
        authService: getIt<IAuthService>(),
        logger: getIt<Logger>(),
        onChanged: () {
          if (mounted) setState(() {});
        },
      ),
      SettingsSectionId.language => AppearanceSection(
        themeNotifier: _themeNotifier,
        title: 'settings.language'.tr(),
        showTheme: false,
      ),
      SettingsSectionId.theme => AppearanceSection(
        themeNotifier: _themeNotifier,
        title: 'settings.theme_mode'.tr(),
        showLanguage: false,
      ),
      SettingsSectionId.changelog => AboutSection(
        pwaInstallController: _pwaInstallController,
        version: _version,
        title: 'changelog.title'.tr(),
        showInstall: false,
        showLegal: false,
        showVersion: false,
      ),
      SettingsSectionId.legal => AboutSection(
        pwaInstallController: _pwaInstallController,
        version: _version,
        title: 'settings.sections.legal'.tr(),
        showInstall: false,
        showChangelog: false,
        showVersion: false,
      ),
      SettingsSectionId.integrations => FunctionalitySection(
        camera: getIt<CameraPreferenceService>(),
        logger: getIt<Logger>(),
        collections: getIt<CollectionService>(),
        auth: _authService,
        modules: getIt.isRegistered<FeatureModuleResolver>()
            ? getIt<FeatureModuleResolver>()
            : null,
        appModes: getIt.isRegistered<AppModeService>()
            ? getIt<AppModeService>()
            : null,
        lifecycle: getIt.isRegistered<DomainLifecycle>()
            ? getIt<DomainLifecycle>()
            : null,
        connections: getIt.isRegistered<OAuthController>()
            ? getIt<OAuthController>()
            : null,
      ),
      SettingsSectionId.catalog => CatalogReviewSection(
        catalog: getIt<CatalogApi>(),
        viewer: OwnerId(_authService.getUserId() ?? ''),
      ),
      SettingsSectionId.about => AboutSection(
        pwaInstallController: _pwaInstallController,
        version: _version,
        showLegal: false,
        showChangelog: false,
      ),
    };
    if (section == SettingsSectionId.profile) return child;
    return SingleChildScrollView(
      child: ContentConstraint(
        maxWidth: SettingsSection.maxContentWidth,
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );
  }
}
