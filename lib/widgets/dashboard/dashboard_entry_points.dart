import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:watch_it/watch_it.dart';

import '../../constants/material3_config.dart';
import '../../controllers/preferences_controller.dart';
import '../../features/third_party_integration/oauth_controller.dart';
import '../../platform/feature_modules/feature_module_scope.dart';
import '../../models/dashboard_entry_action.dart';
import '../../models/dashboard_insights.dart';
import '../../services/camera_capability.dart';
import '../../utils/collection_types.dart';
import '../../utils/collection_create_flow.dart';
import '../../utils/dashboard_actions.dart';
import '../common/refresh_on_return.dart';
import 'dashboard_action_button.dart';
import 'dashboard_export_dialog.dart';
import '../../interfaces/i_auth_service.dart';
import '../../services/data_export_service.dart';
import '../../services/feature_module_registry.dart';

/// The dashboard quick actions: the ways to add, import and export data
/// that the user has turned on, plus Import, which always stays.
///
/// Actions listed in [hidden] are offered elsewhere on the dashboard and
/// skipped here even when the user left them on. Receipt scanning needs a
/// camera, and integrations are only offered where one is available.
class DashboardEntryPoints extends WatchingStatefulWidget {
  /// Reloads the dashboard after an action changed the user's data.
  final Future<void> Function() onChanged;

  /// Actions already offered by an insight tile.
  final Set<DashboardAction> hidden;

  /// Whether more than one inventory exists, so items can move between them.
  final bool canTransfer;

  /// Read-only `My data` floor: write actions drop out and JSON export stays.
  final bool readOnly;

  final DashboardActions actions;
  final CollectionCreateFlow createFlow;
  final CameraCapability camera;

  /// Creates the integrations controller once for this state; returns null
  /// where integrations are unavailable.
  final OAuthController? Function() newIntegrations;
  final Logger logger;
  final DataExportService exportService;
  final IAuthService authService;

  const DashboardEntryPoints({
    super.key,
    required this.actions,
    required this.createFlow,
    required this.camera,
    required this.newIntegrations,
    required this.logger,
    required this.exportService,
    required this.authService,
    required this.onChanged,
    this.hidden = const {},
    this.canTransfer = false,
    this.readOnly = false,
  });

  @override
  State<DashboardEntryPoints> createState() => _DashboardEntryPointsState();
}

class _DashboardEntryPointsState extends State<DashboardEntryPoints> {
  late final OAuthController? _integrations = widget.newIntegrations();

  /// Null while the camera is still being detected.
  bool? _hasCamera;

  @override
  void initState() {
    super.initState();
    _detectAvailability();
  }

  void _detectAvailability() {
    _detectCamera();
    _loadIntegrations();
  }

  Future<void> _detectCamera() async {
    final hasCamera = await widget.camera.canScanReceipts();
    if (mounted && hasCamera != _hasCamera) {
      setState(() => _hasCamera = hasCamera);
    }
  }

  Future<void> _loadIntegrations() async {
    try {
      await _integrations?.loadConnections();
    } catch (e) {
      // The entry point stays hidden; Settings reports connection problems.
      widget.logger.w('Could not load the integrations: $e');
    }
  }

  Future<void> _reloadIf(bool? changed) async {
    if (changed == true) await widget.onChanged();
  }

  Future<void> _run(DashboardAction action) async =>
      _reloadIf(await widget.actions.run(context, action));

  Future<void> _import() async {
    await context.push('/import');
    if (mounted) await widget.onChanged();
  }

  Future<void> _createInventory() async => _reloadIf(
    await widget.createFlow.run(context, CollectionType.inventory) != null,
  );

  /// The user asked for [action], and an insight tile is not already offering
  /// it. Import is not an entry in [DashboardEntryAction]; it always stays.
  bool _wants(PreferencesController preferences, DashboardEntryAction action) {
    final insight = switch (action) {
      DashboardEntryAction.scanReceipt => DashboardAction.scanReceipt,
      DashboardEntryAction.addProduct => DashboardAction.addProduct,
      DashboardEntryAction.addExpiry => DashboardAction.addExpiry,
      DashboardEntryAction.createShoppingList =>
        DashboardAction.createShoppingList,
      _ => null,
    };
    if (insight != null && widget.hidden.contains(insight)) return false;
    return preferences.showsDashboardAction(action);
  }

  bool _offersUi(BuildContext context, String id) =>
      FeatureModuleScope.offersUi(context, id);

  @override
  Widget build(BuildContext context) {
    final preferences = watchIt<PreferencesController>();
    final inventory = _offersUi(context, FeatureModuleIds.inventory);
    final expiry = _offersUi(context, FeatureModuleIds.expiryTracking);
    final receipts = _offersUi(context, FeatureModuleIds.receiptScan);
    // The camera setting and the connections can change on another tab.
    return RefreshOnReturn(
      onReturn: _detectAvailability,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          _integrations,
          widget.createFlow.guard.busy,
        ]),
        builder: (context, _) {
          // Both create buttons share the guard, so either create disables
          // both.
          final creating = widget.createFlow.guard.busy.value;
          if (widget.readOnly) {
            return Wrap(
              spacing: Material3Config.spacing12,
              runSpacing: Material3Config.spacing12,
              children: [
                DashboardActionButton(
                  icon: Icons.download,
                  label: 'dashboard.exportStoredJson'.tr(),
                  onTap: () => DashboardExportDialog.show(
                    context,
                    service: widget.exportService,
                    authService: widget.authService,
                    logger: widget.logger,
                  ),
                ),
                DashboardActionButton(
                  icon: Icons.delete_forever_outlined,
                  label: 'dashboard.deleteAccountData'.tr(),
                  onTap: () => GoRouter.maybeOf(context)?.go('/settings'),
                ),
              ],
            );
          }
          return Wrap(
            spacing: Material3Config.spacing12,
            runSpacing: Material3Config.spacing12,
            children: [
              if (receipts &&
                  _wants(preferences, DashboardEntryAction.scanReceipt))
                DashboardActionButton(
                  icon: Icons.receipt_long,
                  label: 'receipt.scanShort'.tr(),
                  primary: true,
                  onTap: _hasCamera == true
                      ? () => _run(DashboardAction.scanReceipt)
                      : null,
                  disabledReason: _hasCamera == false
                      ? 'dashboard.noCamera'.tr()
                      : null,
                  tooltip: _hasCamera == false
                      ? 'dashboard.noCameraHint'.tr()
                      : null,
                ),
              if (_offersUi(context, FeatureModuleIds.storePurchaseSync) &&
                  (_integrations?.connections.isNotEmpty ?? false) &&
                  _wants(preferences, DashboardEntryAction.integrations))
                DashboardActionButton(
                  icon: Icons.hub_outlined,
                  label: 'dashboard.integrations'.tr(),
                  primary: true,
                  onTap: () => context.go('/settings/functionality'),
                ),
              if (inventory &&
                  _wants(preferences, DashboardEntryAction.addProduct))
                DashboardActionButton(
                  icon: Icons.add_box_outlined,
                  label: 'dashboard.createProduct'.tr(),
                  onTap: () => _run(DashboardAction.addProduct),
                ),
              if (expiry && _wants(preferences, DashboardEntryAction.addExpiry))
                DashboardActionButton(
                  icon: Icons.event_available_outlined,
                  label: 'product.add_expiry'.tr(),
                  onTap: () => _run(DashboardAction.addExpiry),
                ),
              DashboardActionButton(
                icon: Icons.playlist_add,
                label: 'dashboard.import'.tr(),
                onTap: _import,
              ),
              if (_wants(preferences, DashboardEntryAction.exportData))
                DashboardActionButton(
                  icon: Icons.download,
                  label: 'dashboard.export'.tr(),
                  onTap: () => DashboardExportDialog.show(
                    context,
                    service: widget.exportService,
                    authService: widget.authService,
                    logger: widget.logger,
                  ),
                ),
              if (_offersUi(context, FeatureModuleIds.shoppingLists) &&
                  _wants(preferences, DashboardEntryAction.createShoppingList))
                DashboardActionButton(
                  icon: Icons.add_shopping_cart,
                  label: 'dashboard.createShoppingList'.tr(),
                  onTap: creating
                      ? null
                      : () => _run(DashboardAction.createShoppingList),
                ),
              if (inventory &&
                  _wants(preferences, DashboardEntryAction.createInventory))
                DashboardActionButton(
                  icon: Icons.add_home_outlined,
                  label: 'dashboard.createInventory'.tr(),
                  onTap: creating ? null : _createInventory,
                ),
              if (inventory &&
                  _offersUi(context, FeatureModuleIds.sharedCatalog) &&
                  _wants(preferences, DashboardEntryAction.globalProducts))
                DashboardActionButton(
                  icon: Icons.public_outlined,
                  label: 'dashboard.globalProducts'.tr(),
                  onTap: () => context.go('/dashboard/registry'),
                ),
              if (_offersUi(context, FeatureModuleIds.activity) &&
                  _wants(preferences, DashboardEntryAction.activity))
                DashboardActionButton(
                  icon: Icons.history,
                  label: 'activity.title'.tr(),
                  onTap: () => context.go('/dashboard/activity'),
                ),
              if (_offersUi(context, FeatureModuleIds.transfers) &&
                  widget.canTransfer &&
                  _wants(preferences, DashboardEntryAction.transfer))
                DashboardActionButton(
                  icon: Icons.move_up,
                  label: 'dashboard.transfer'.tr(),
                  onTap: () => context.go('/dashboard/transfer'),
                ),
            ],
          );
        },
      ),
    );
  }
}
