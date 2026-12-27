import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../constants/adaptive_layout.dart';
import '../contracts/ids.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../interfaces/i_auth_service.dart';
import '../models/registration_draft.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../routes/page_trail.dart';
import '../service_locator.dart';
import '../services/feature_module_registry.dart';
import '../services/owned_stock.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/product/catalog_product_row.dart';
import 'catalog_product_detail_view.dart';
import 'product_form_view.dart';

/// Consumer catalog hub: shared GTIN products with household ownership (C8).
class CatalogHubView extends StatefulWidget {
  const CatalogHubView({super.key, this.catalog, this.entries});

  final CatalogApi? catalog;
  final InventoryEntryApi? entries;

  @override
  State<CatalogHubView> createState() => _CatalogHubViewState();
}

class _CatalogHubViewState extends State<CatalogHubView> {
  late final CatalogApi _catalog = widget.catalog ?? getIt<CatalogApi>();
  final _search = TextEditingController();
  List<CatalogEntry> _entries = const [];
  Set<String> _ownedKeys = {};
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await _catalog.listGlobal();
      final owned = await _loadOwnedKeys();
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _ownedKeys = owned;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<Set<String>> _loadOwnedKeys() async {
    final userId = getIt.isRegistered<IAuthService>()
        ? getIt<IAuthService>().getUserId()
        : null;
    if (userId == null) return {};
    final api =
        widget.entries ??
        (getIt.isRegistered<InventoryEntryApi>()
            ? getIt<InventoryEntryApi>()
            : null);
    if (api != null) {
      final stock = await api.listEntries(OwnerId(userId));
      return {
        for (final entry in stock) ...[
          entry.product.productId.value,
          if (entry.legacyProductId != null) entry.legacyProductId!,
          if (entry.product.barcode != null) entry.product.barcode!,
        ],
      };
    }
    if (!getIt.isRegistered<OwnedStock>()) return {};
    final rows = await getIt<OwnedStock>().list(userId);
    return {
      for (final row in rows) ...[
        row.id,
        if (row.barcode != null) row.barcode!,
      ],
    };
  }

  bool _owns(CatalogEntry entry) =>
      _ownedKeys.contains(entry.id) ||
      (entry.barcode != null && _ownedKeys.contains(entry.barcode));

  List<CatalogEntry> get _visible {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return _entries;
    return [
      for (final entry in _entries)
        if (entry.name.toLowerCase().contains(query) ||
            (entry.barcode?.contains(query) ?? false) ||
            (entry.brand?.toLowerCase().contains(query) ?? false))
          entry,
    ];
  }

  Future<void> _open(CatalogEntry entry) async {
    await PageTrail.push<void>(
      context,
      label: entry.name,
      builder: (_) => CatalogProductDetailView(entry: entry),
    );
    if (mounted) await _reload();
  }

  Future<void> _createPersonal() async {
    final query = _search.text.trim();
    final digits = query.replaceAll(RegExp(r'\s'), '');
    final barcode = RegExp(r'^\d{8,14}$').hasMatch(digits) ? digits : null;
    await ProductFormView.show(
      context,
      prefill: RegistrationDraft(
        barcode: barcode,
        name: barcode == null ? query : null,
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _scan() async {
    await context.push('/barcode-scan');
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final query = _search.text.trim();
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.inventory,
    );
    return Scaffold(
      floatingActionButton:
          FeatureModuleScope.offersUi(context, FeatureModuleIds.barcodeScan)
          ? FloatingActionButton.extended(
              onPressed: _scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: Text('catalog.hub.scan'.tr()),
            )
          : null,
      body: ContentConstraint(
        maxWidth: AdaptiveLayout.pageMaxWidth,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? EmptyStateWidget(
                icon: Icons.public_off,
                title: 'catalog.hub.loadError'.tr(),
              )
            : ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'catalog.hub.search'.tr(),
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: () {
                                  _search.clear();
                                  setState(() {});
                                },
                              ),
                      ),
                    ),
                  ),
                  if (query.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        'catalog.hub.matchCount'.tr(
                          namedArgs: {'count': '${visible.length}'},
                        ),
                      ),
                    ),
                  if (visible.isEmpty)
                    EmptyStateWidget(
                      icon: Icons.public_off,
                      title: 'catalog.hub.noMatch'.tr(),
                      subtitle: 'catalog.hub.noMatchHint'.tr(),
                      actions: [
                        if (writesOn)
                          FilledButton.icon(
                            onPressed: _createPersonal,
                            icon: const Icon(Icons.add),
                            label: Text('catalog.hub.createPersonal'.tr()),
                          ),
                      ],
                    )
                  else ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: Text(
                        '${'catalog.hub.registry'.tr()}  ${visible.length}',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    for (final entry in visible)
                      CatalogProductRow(
                        entry: entry,
                        owned: _owns(entry),
                        onTap: () => _open(entry),
                      ),
                  ],
                ],
              ),
      ),
    );
  }
}
