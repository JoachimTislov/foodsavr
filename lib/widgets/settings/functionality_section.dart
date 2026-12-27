import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:logger/logger.dart';
import 'package:watch_it/watch_it.dart';

import '../../constants/preferences_config.dart';
import '../../contracts/domain_lifecycle.dart';
import '../../controllers/collection_preferences_controller.dart';
import '../../features/third_party_integration/oauth_controller.dart';
import '../../features/third_party_integration/widgets/connections_list.dart';
import '../../interfaces/i_auth_service.dart';
import '../../models/collection_model.dart';
import '../../platform/feature_modules/feature_module_scope.dart';
import '../../register_module.dart';
import '../../services/app_mode_service.dart';
import '../../services/camera_preference_service.dart';
import '../../services/collection_service.dart';
import '../../services/feature_module_registry.dart';
import '../../services/feature_module_resolver.dart';
import 'app_mode_section.dart';
import '../../utils/collection_types.dart';
import '../../utils/config.dart';
import 'action_edge_section.dart';
import 'camera_access_tile.dart';
import 'dashboard_action_section.dart';
import 'domain_lifecycle_section.dart';
import 'feature_modules_section.dart';
import 'settings_section.dart';
import 'settings_tile.dart';
import 'show_mode_button_settings.dart';

/// How the app behaves: windows, action placement, modules, domains and
/// camera access.
class FunctionalitySection extends StatelessWidget {
  final CameraPreferenceService camera;
  final Logger logger;
  final CollectionService collections;
  final IAuthService auth;
  final FeatureModuleResolver? modules;
  final AppModeService? appModes;
  final DomainLifecycle? lifecycle;
  final OAuthController? connections;

  /// Overrides production detection in tests; defaults to production build
  /// configuration (`FLAVOR=production` or `DEPLOY_ENVIRONMENT=production`).
  final bool? isProduction;

  @visibleForTesting
  final bool? isWebOverride;

  const FunctionalitySection({
    super.key,
    required this.camera,
    required this.logger,
    required this.collections,
    required this.auth,
    this.modules,
    this.appModes,
    this.lifecycle,
    this.connections,
    this.isProduction,
    this.isWebOverride,
  });

  bool get _hideDomainLifecycle =>
      isProduction ??
      (Config.isProduction || deployEnvironment == 'production');

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 24);
    final modules = this.modules;
    final appModes = this.appModes;
    final lifecycle = this.lifecycle;
    final connections = this.connections;
    final isWeb = isWebOverride ?? connections?.isWebPlatform ?? kIsWeb;
    final showConnections =
        connections != null &&
        (isWeb
            ? FeatureModuleScope.isEnabled(
                context,
                FeatureModuleIds.storePurchaseSync,
              )
            : (FeatureModuleScope.isEnabled(
                    context,
                    FeatureModuleIds.loyaltyCards,
                  ) ||
                  FeatureModuleScope.isEnabled(
                    context,
                    FeatureModuleIds.storePurchaseSync,
                  )));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BehaviorSettings(collections: collections, auth: auth, logger: logger),
        gap,
        const ActionEdgeSettings(),
        gap,
        const DashboardActionSettings(),
        gap,
        const ShowModeButtonSettings(),
        gap,
        if (appModes != null) ...[AppModeSection(modes: appModes), gap],
        if (modules != null) ...[FeatureModulesSection(resolver: modules), gap],
        if (showConnections) ...[
          OAuthConnectionsList(controller: connections),
          gap,
        ],
        if (lifecycle != null && !_hideDomainLifecycle) ...[
          DomainLifecycleSection(lifecycle: lifecycle),
          gap,
        ],
        SettingsSection(
          title: 'settings.permissions'.tr(),
          children: [CameraAccessTile(service: camera, logger: logger)],
        ),
      ],
    );
  }
}

/// Account-synced behavior preferences (see [CollectionPreferencesController]).
class BehaviorSettings extends WatchingStatefulWidget {
  final CollectionService collections;
  final IAuthService auth;
  final Logger logger;

  const BehaviorSettings({
    super.key,
    required this.collections,
    required this.auth,
    required this.logger,
  });

  @override
  State<BehaviorSettings> createState() => _BehaviorSettingsState();
}

class _BehaviorSettingsState extends State<BehaviorSettings> {
  List<Collection> _inventories = const [];

  @override
  void initState() {
    super.initState();
    _loadInventories();
  }

  Future<void> _loadInventories() async {
    try {
      final inventories = await widget.collections.getCollectionsForUser(
        widget.auth.getUserId(),
        type: CollectionType.inventory,
      );
      if (mounted) setState(() => _inventories = inventories);
    } catch (e) {
      // The default inventory then shows as the first-inventory fallback.
      widget.logger.w('Failed to load inventories for settings: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // Rebuilds the translated labels when the language changes.
    context.locale;
    final preferences = watchIt<CollectionPreferencesController>();
    final defaultInventory = _inventories
        .where((c) => c.id == preferences.defaultInventoryId)
        .firstOrNull;
    final valueStyle = textTheme.bodyMedium?.copyWith(
      color: colorScheme.primary,
      fontWeight: FontWeight.bold,
    );

    return SettingsSection(
      title: 'settings.behavior.title'.tr(),
      children: [
        SettingsTile(
          icon: Icons.hourglass_bottom_outlined,
          title: 'settings.behavior.expiringSoonWindow'.tr(),
          subtitle: 'settings.behavior.expiringSoonWindowHelp'.tr(),
          trailing: Text(
            'product.status_days'.tr(
              namedArgs: {'days': '${preferences.expiringSoonDays}'},
            ),
            style: valueStyle,
          ),
          onTap: () => _showExpiringSoonDialog(context, preferences),
        ),
        SettingsTile(
          icon: Icons.inventory_2_outlined,
          title: 'settings.behavior.defaultInventory'.tr(),
          subtitle: 'settings.behavior.defaultInventoryHelp'.tr(),
          trailing: Text(
            defaultInventory?.name ?? 'settings.behavior.firstInventory'.tr(),
            style: valueStyle,
          ),
          onTap: () => _showInventorySelector(context, preferences),
        ),
      ],
    );
  }

  /// Reports a preference that could not be synced; it stays on this device.
  void _sync(Future<void> update) {
    final messenger = ScaffoldMessenger.of(context);
    update.catchError((Object _) {
      messenger.showSnackBar(
        SnackBar(content: Text('settings.behavior.syncError'.tr())),
      );
    });
  }

  Future<void> _showExpiringSoonDialog(
    BuildContext context,
    CollectionPreferencesController preferences,
  ) {
    var days = preferences.expiringSoonDays;
    return showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          // Each step applies at once; no save confirmation.
          void step(int delta) {
            final next = days + delta;
            if (next < PreferencesConfig.minExpiringSoonDays ||
                next > PreferencesConfig.maxExpiringSoonDays) {
              return;
            }
            setDialogState(() => days = next);
            _sync(preferences.setExpiringSoonDays(next));
          }

          return AlertDialog(
            title: Text('settings.behavior.expiringSoonWindow'.tr()),
            content: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const Icon(Icons.remove),
                  tooltip: 'a11y.decreaseDays'.tr(),
                  onPressed: days > PreferencesConfig.minExpiringSoonDays
                      ? () => step(-1)
                      : null,
                ),
                Text(
                  'product.status_days'.tr(namedArgs: {'days': '$days'}),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: 'a11y.increaseDays'.tr(),
                  onPressed: days < PreferencesConfig.maxExpiringSoonDays
                      ? () => step(1)
                      : null,
                ),
              ],
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('common.done'.tr()),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showInventorySelector(
    BuildContext context,
    CollectionPreferencesController preferences,
  ) {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text('settings.behavior.firstInventory'.tr()),
                trailing: preferences.defaultInventoryId == null
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  _sync(preferences.setDefaultInventoryId(null));
                  Navigator.pop(context);
                },
              ),
              if (_inventories.isEmpty)
                ListTile(
                  enabled: false,
                  title: Text('settings.behavior.noInventories'.tr()),
                ),
              for (final inventory in _inventories)
                ListTile(
                  title: Text(inventory.name),
                  trailing: preferences.defaultInventoryId == inventory.id
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () {
                    _sync(preferences.setDefaultInventoryId(inventory.id));
                    Navigator.pop(context);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
