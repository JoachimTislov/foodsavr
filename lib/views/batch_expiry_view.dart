import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../constants/adaptive_layout.dart';
import '../controllers/batch_expiry_controller.dart';
import '../controllers/collection_preferences_controller.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../domains/intake/api.dart';
import '../interfaces/i_auth_service.dart';
import '../service_locator.dart';
import '../services/camera_capability.dart';
import '../services/feature_module_registry.dart';
import '../services/feature_module_resolver.dart';
import '../utils/expiry_capture.dart';
import '../utils/user_error.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/feature_module_resolver_scope.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../widgets/expiry/batch_expiry_step.dart';
import '../widgets/expiry/batch_product_step.dart';
import '../widgets/expiry/registered_expiry_list.dart';

/// Registers expiry dates for many products in one session: scan or pick a
/// product (new or existing), capture its expiry, repeat.
class BatchExpiryView extends StatefulWidget {
  final String? collectionId;

  const BatchExpiryView({super.key, this.collectionId});

  /// Opens the session above the whole app, keeping the caller's feature
  /// modules; returns true when anything was saved.
  static Future<bool?> show(
    BuildContext context, {
    String? collectionId,
    FeatureModuleRegistry? modules,
  }) {
    final resolver =
        context
            .findAncestorWidgetOfExactType<FeatureModuleResolverScope>()
            ?.resolver ??
        (getIt.isRegistered<FeatureModuleResolver>()
            ? getIt<FeatureModuleResolver>()
            : null);
    final resolved =
        resolver?.modules ??
        modules ??
        context.getInheritedWidgetOfExactType<FeatureModuleScope>()?.modules;
    if (resolved != null &&
        !resolved.isEnabled(FeatureModuleIds.expiryTracking)) {
      return Future<bool?>.value();
    }
    return Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) {
          final view = BatchExpiryView(collectionId: collectionId);
          if (resolver != null) {
            return FeatureModuleResolverScope(resolver: resolver, child: view);
          }
          return resolved == null
              ? view
              : FeatureModuleScope(modules: resolved, child: view);
        },
      ),
    );
  }

  @override
  State<BatchExpiryView> createState() => _BatchExpiryViewState();
}

class _BatchExpiryViewState extends State<BatchExpiryView> {
  late final BatchExpiryController _controller;
  bool _canScan = false;
  bool _completing = false;
  bool _closingForModule = false;

  @override
  void initState() {
    super.initState();
    _controller = BatchExpiryController(
      catalog: getIt<CatalogApi>(),
      inventory: getIt<InventoryApi>() as InventoryEntryApi,
      preferences: getIt<CollectionPreferencesController>(),
      auth: getIt<IAuthService>(),
      receiptLines: getIt<IntakeReceiptLineTracker>(),
      collectionId: widget.collectionId,
    );
    _controller.load().catchError(_report);
    getIt<CameraCapability>().hasCamera().then((value) {
      if (mounted) setState(() => _canScan = value);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_closingForModule &&
        !FeatureModuleScope.isEnabled(
          context,
          FeatureModuleIds.expiryTracking,
        )) {
      _closingForModule = true;
      scheduleModuleOffPop(context, result: _controller.registered.isNotEmpty);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _report(Object error, [StackTrace? stack]) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          getIt<UserErrors>().message(
            error,
            'batchExpiry.saveError'.tr(),
            stack,
          ),
        ),
      ),
    );
  }

  Future<void> _scan() async {
    final languageCode = context.locale.languageCode;
    try {
      final result = await context.push<Object>('/barcode-scan?single=1');
      if (!mounted) return;
      await _controller.handleScan(result, languageCode);
    } catch (e, stack) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            getIt<UserErrors>().message(
              e,
              'batchExpiry.lookupError'.tr(),
              stack,
            ),
          ),
        ),
      );
    }
  }

  Future<void> _save() async {
    if (_completing) return;
    if (!FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.expiryTracking,
    )) {
      return;
    }
    try {
      await _controller.save(
        expiryOn: () =>
            mounted &&
            FeatureModuleScope.isEnabled(
              context,
              FeatureModuleIds.expiryTracking,
            ),
      );
    } catch (e, stack) {
      _report(e, stack);
    }
  }

  void _leave() => Navigator.of(context).pop(_controller.registered.isNotEmpty);

  Future<void> _done() async {
    if (_controller.saving || _completing) return;
    setState(() => _completing = true);
    try {
      await _controller.completeSession();
      if (mounted) _leave();
    } catch (error, stack) {
      if (mounted) setState(() => _completing = false);
      _report(error, stack);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !_controller.saving && !_completing) _leave();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text('batchExpiry.title'.tr()),
        actions: [
          TextButton(
            onPressed: _controller.saving || _completing ? null : _done,
            child: Text('batchExpiry.done'.tr()),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ContentConstraint(
            maxWidth: AdaptiveLayout.detailMaxWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_controller.hasProduct)
                  BatchExpiryStep(
                    controller: _controller,
                    expiryCapture: getIt<ExpiryCapture>(),
                    onSave: _save,
                  )
                else
                  BatchProductStep(
                    controller: _controller,
                    onScan:
                        _canScan &&
                            FeatureModuleScope.isEnabled(
                              context,
                              FeatureModuleIds.barcodeScan,
                            )
                        ? _scan
                        : null,
                  ),
                const SizedBox(height: 24),
                RegisteredExpiryList(items: _controller.registered),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
