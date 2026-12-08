import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';

import '../../constants/material3_config.dart';
import '../../features/third_party_integration/oauth_controller.dart';
import '../../models/dashboard_insights.dart';
import '../../services/camera_capability.dart';
import '../../utils/collection_types.dart';
import '../../utils/collection_create_flow.dart';
import '../../utils/dashboard_actions.dart';
import '../collection/quick_import_shopping_dialog.dart';
import '../common/refresh_on_return.dart';
import 'dashboard_action_button.dart';
import 'dashboard_export_dialog.dart';
import '../../interfaces/i_auth_service.dart';
import '../../services/data_export_service.dart';
import '../../services/feature_module_registry.dart';

/// Hands the [FeatureModuleRegistry] to the entry points below it. Without a
/// scope every module counts as enabled.
class FeatureModuleScope extends InheritedWidget {
  final FeatureModuleRegistry modules;

  const FeatureModuleScope({
    super.key,
    required this.modules,
    required super.child,
  });

  static bool isEnabled(BuildContext context, String moduleId) =>
      context
          .dependOnInheritedWidgetOfExactType<FeatureModuleScope>()
          ?.modules
          .isEnabled(moduleId) ??
      true;

  @override
  bool updateShouldNotify(FeatureModuleScope oldWidget) =>
      modules != oldWidget.modules;
}

/// The dashboard quick actions: every way to add, import and export data.
/// Actions listed in [hidden] are offered elsewhere on the dashboard and
/// skipped here. Receipt scanning needs a camera, and integrations are only
/// offered where one is available.
class DashboardEntryPoints extends StatefulWidget {
  /// Reloads the dashboard after an action changed the user's data.
  final Future<void> Function() onChanged;

  /// Actions already offered by an insight tile.
  final Set<DashboardAction> hidden;

  /// Whether more than one inventory exists, so items can move between them.
  final bool canTransfer;

  final DashboardActions actions;
  final CollectionCreateFlow createFlow;
  final QuickImportShopping quickImport;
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
    required this.quickImport,
    required this.camera,
    required this.newIntegrations,
    required this.logger,
    required this.exportService,
    required this.authService,
    required this.onChanged,
    this.hidden = const {},
    this.canTransfer = false,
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

  Future<void> _import() async =>
      _reloadIf(await widget.quickImport.show(context));

  Future<void> _createInventory() async => _reloadIf(
    await widget.createFlow.run(context, CollectionType.inventory) != null,
  );

  @override
  Widget build(BuildContext context) {
    bool enabled(String id) => FeatureModuleScope.isEnabled(context, id);
    final inventory = enabled(FeatureModuleIds.inventory);
    final expiry = enabled(FeatureModuleIds.expiryTracking);
    final receipts = enabled(FeatureModuleIds.receiptScan);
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
          return Wrap(
            spacing: Material3Config.spacing12,
            runSpacing: Material3Config.spacing12,
            children: [
              if (receipts &&
                  !widget.hidden.contains(DashboardAction.scanReceipt))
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
              if (_integrations?.connections.isNotEmpty ?? false)
                DashboardActionButton(
                  icon: Icons.hub_outlined,
                  label: 'dashboard.integrations'.tr(),
                  primary: true,
                  onTap: () => context.go('/settings'),
                ),
              if (inventory &&
                  !widget.hidden.contains(DashboardAction.addProduct))
                DashboardActionButton(
                  icon: Icons.add_box_outlined,
                  label: 'dashboard.createProduct'.tr(),
                  onTap: () => _run(DashboardAction.addProduct),
                ),
              if (expiry && !widget.hidden.contains(DashboardAction.addExpiry))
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
              if (!widget.hidden.contains(DashboardAction.createShoppingList))
                DashboardActionButton(
                  icon: Icons.add_shopping_cart,
                  label: 'dashboard.createShoppingList'.tr(),
                  onTap: creating
                      ? null
                      : () => _run(DashboardAction.createShoppingList),
                ),
              if (inventory)
                DashboardActionButton(
                  icon: Icons.add_home_outlined,
                  label: 'dashboard.createInventory'.tr(),
                  onTap: creating ? null : _createInventory,
                ),
              if (inventory)
                DashboardActionButton(
                  icon: Icons.public_outlined,
                  label: 'dashboard.globalProducts'.tr(),
                  onTap: () => context.go('/dashboard/registry'),
                ),
              DashboardActionButton(
                icon: Icons.history,
                label: 'activity.title'.tr(),
                onTap: () => context.go('/dashboard/activity'),
              ),
              if (inventory && widget.canTransfer)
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
