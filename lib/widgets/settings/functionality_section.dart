import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:logger/logger.dart';
import 'package:watch_it/watch_it.dart';

import '../../constants/preferences_config.dart';
import '../../contracts/domain_lifecycle.dart';
import '../../controllers/collection_preferences_controller.dart';
import '../../interfaces/i_auth_service.dart';
import '../../models/collection_model.dart';
import '../../services/camera_preference_service.dart';
import '../../services/collection_service.dart';
import '../../services/feature_module_resolver.dart';
import '../../utils/collection_types.dart';
import 'camera_access_tile.dart';
import 'domain_lifecycle_section.dart';
import 'feature_modules_section.dart';
import 'settings_section.dart';
import 'settings_tile.dart';

/// How the app behaves: windows, modules, domains and camera access.
///
/// The action-edge preference from #804 is a later section of this same
/// surface; it is not part of this view.
class FunctionalitySection extends StatelessWidget {
  final CameraPreferenceService camera;
  final Logger logger;
  final CollectionService collections;
  final IAuthService auth;
  final FeatureModuleResolver? modules;
  final DomainLifecycle? lifecycle;

  const FunctionalitySection({
    super.key,
    required this.camera,
    required this.logger,
    required this.collections,
    required this.auth,
    this.modules,
    this.lifecycle,
  });

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 24);
    final modules = this.modules;
    final lifecycle = this.lifecycle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BehaviorSettings(collections: collections, auth: auth, logger: logger),
        gap,
        if (modules != null) ...[FeatureModulesSection(resolver: modules), gap],
        if (lifecycle != null) ...[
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
        builder: (context, setDialogState) => AlertDialog(
          title: Text('settings.behavior.expiringSoonWindow'.tr()),
          content: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.remove),
                tooltip: 'a11y.decreaseDays'.tr(),
                onPressed: days > PreferencesConfig.minExpiringSoonDays
                    ? () => setDialogState(() => days--)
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
                    ? () => setDialogState(() => days++)
                    : null,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('common.cancel'.tr()),
            ),
            FilledButton(
              onPressed: () {
                _sync(preferences.setExpiringSoonDays(days));
                Navigator.of(context).pop();
              },
              child: Text('common.save'.tr()),
            ),
          ],
        ),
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
