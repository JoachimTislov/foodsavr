import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/material3_config.dart';
import '../constants/product_categories.dart';
import '../controllers/personal_products_controller.dart';
import '../domains/catalog/api.dart';
import '../interfaces/i_auth_service.dart';
import '../models/action_edge.dart';
import '../controllers/preferences_controller.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../service_locator.dart';
import '../services/camera_capability.dart';
import '../services/feature_module_registry.dart';
import '../services/owned_stock.dart';
import '../services/product_service.dart';
import '../utils/app_theme.dart';
import '../utils/product_add_helper.dart';
import '../utils/registration_mirror.dart';
import '../utils/startup_loader.dart';
import '../utils/user_error.dart';
import '../widgets/collection/quick_import_shopping_dialog.dart';
import '../widgets/common/action_dock.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/common/master_detail_layout.dart';
import '../widgets/common/retry_scaffold.dart';
import '../widgets/common/search_field.dart';
import '../widgets/product/add_product_quick_actions.dart';
import '../widgets/product/product_icon.dart';
import 'product_detail_view.dart';
import 'product_form_view.dart';

/// The personal Products tab (#1241): every base product the user owns,
/// including products with zero stock, listed from the personal catalog.
///
/// This surface carries no expiry dates, expiry-status filters, or batch
/// editing — those live on the inventory and expiry surfaces. The only stock
/// information here is a read-only unit summary, plus a link into
/// [ProductDetailView] where stock instances are managed.
class PersonalProductsView extends StatefulWidget {
  const PersonalProductsView({super.key});

  @override
  State<PersonalProductsView> createState() => _PersonalProductsViewState();
}

class _PersonalProductsViewState extends State<PersonalProductsView> {
  late final PersonalProductsController _controller;
  late final TextEditingController _search;
  final GlobalKey _searchKey = GlobalKey();
  PersonalProductRow? _selected;

  @override
  void initState() {
    super.initState();
    _controller = PersonalProductsController(
      catalog: getIt<CatalogApi>(),
      stock: getIt<OwnedStock>(),
      auth: getIt<IAuthService>(),
      productService: getIt<ProductService>(),
    );
    _search = TextEditingController();
  }

  @override
  void dispose() {
    _search.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _reload({bool forceRefresh = false}) async {
    try {
      await _controller.load(forceRefresh: forceRefresh);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('product.errorLoading'.tr())));
    }
    if (!mounted) return;
    final selected = _selected;
    if (selected != null) {
      final current = _controller.rows
          .where((row) => row.id == selected.id)
          .firstOrNull;
      if (current == null) {
        setState(() => _selected = null);
      }
    }
  }

  void _openDetail(PersonalProductRow row) {
    final product = _controller.stockedFor(row);
    if (MasterDetailLayout.isSplit(context)) {
      setState(() => _selected = row);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ProductDetailView(
          product: product,
          onChanged: () {
            if (mounted) _reload();
          },
        ),
      ),
    );
  }

  Future<void> _editRow(PersonalProductRow row) async {
    final result = await ProductFormView.show(context, product: row.entry);
    if (result == true && mounted) await _reload(forceRefresh: true);
  }

  Future<void> _deleteRow(PersonalProductRow row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('product.delete'.tr()),
        content: Text(
          'product.deleteConfirmMessage'.tr(namedArgs: {'name': row.name}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _controller.deleteRow(row);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('product.deleted'.tr(namedArgs: {'name': row.name})),
        ),
      );
    } catch (e, stack) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            getIt<UserErrors>().message(e, 'product.deleteError'.tr(), stack),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.inventory,
    );

    final master = RetryScaffold(
      errorMessage: 'product.errorLoading'.tr(),
      onRefresh: () => _reload(forceRefresh: true),
      onFirstLoad: () {
        if (getIt.isRegistered<StartupLoaderGate>()) {
          getIt<StartupLoaderGate>().ready();
        }
      },
      fetchOnInit: true,
      isBodyScrollable: true,
      floatingActionButton: writesOn
          ? AddProductQuickActions(
              productAdd: getIt<ProductAddHelper>(),
              quickImport: getIt<QuickImportShopping>(),
              camera: getIt<CameraCapability>(),
              onChanged: () async {
                if (mounted) await _reload(forceRefresh: true);
              },
              child: FloatingActionButton.extended(
                heroTag: 'personal_products_fab',
                onPressed: () async {
                  final result = await getIt<ProductAddHelper>()
                      .startAddProductFlow(context);
                  if (result == true && mounted) {
                    await _reload(forceRefresh: true);
                  }
                },
                icon: const Icon(Icons.add),
                label: Text('product.add'.tr()),
              ),
            )
          : null,
      body: ListenableBuilder(
        listenable: Listenable.merge([_controller, _search]),
        builder: (context, _) => _buildBody(context, theme, colorScheme),
      ),
    );
    final selected = _selected;
    return MasterDetailLayout(
      master: master,
      detail: selected == null
          ? null
          : ProductDetailView(
              key: ObjectKey(selected),
              product: _controller.stockedFor(selected),
              onChanged: () {
                if (mounted) _reload();
              },
              onDeleted: () {
                setState(() => _selected = null);
                _reload();
              },
            ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final layoutPreferences = getIt.isRegistered<PreferencesController>()
        ? getIt<PreferencesController>()
        : null;
    final rows = _controller.filtered;
    final categories =
        _controller.rows
            .map((row) => row.category)
            .whereType<String>()
            .where((category) => category.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(
              left: AppBreadcrumbs.handlesBack(context)
                  ? Material3Config.spacing16
                  : Material3Config.spacing4,
              top: MediaQuery.paddingOf(context).top + Material3Config.spacing4,
              right: Material3Config.spacing8,
              bottom: Material3Config.spacing4,
            ),
            child: Row(
              children: [
                if (!AppBreadcrumbs.handlesBack(context)) ...[
                  IconButton(
                    icon: const Icon(Icons.arrow_back),
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: Material3Config.spacing8),
                ],
                Expanded(
                  child: ActionDock(
                    edge: layoutPreferences?.actionEdge ?? ActionEdge.trailing,
                    content: Text(
                      'dashboard.products'.tr(),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    actions: const [],
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Material3Config.spacing16,
            ),
            child: Row(
              children: [
                Expanded(
                  child: SearchField(
                    key: _searchKey,
                    controller: _search,
                    onChanged: _controller.searchFor,
                  ),
                ),
                if (categories.isNotEmpty || _controller.category != null)
                  PopupMenuButton<String>(
                    onSelected: (value) =>
                        _controller.setCategory(value.isEmpty ? null : value),
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: '',
                        child: Text('listQuery.anyCategory'.tr()),
                      ),
                      for (final category in categories)
                        CheckedPopupMenuItem(
                          value: category,
                          checked: _controller.category == category,
                          child: Text(ProductCategory.label(category)),
                        ),
                    ],
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: kMinInteractiveDimension,
                      ),
                      child: Center(
                        widthFactor: 1,
                        child: Chip(
                          materialTapTargetSize: MaterialTapTargetSize.padded,
                          label: Text(
                            _controller.category == null
                                ? 'listQuery.category'.tr()
                                : ProductCategory.label(_controller.category!),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (rows.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyStateWidget(
              icon: Icons.widgets_outlined,
              title: _controller.rows.isEmpty
                  ? 'productsTab.noProducts'.tr()
                  : 'listQuery.noMatches'.tr(),
              subtitle: _controller.rows.isEmpty
                  ? 'product.addFirst'.tr()
                  : 'listQuery.noMatchesSubtitle'.tr(
                      namedArgs: {'count': '${_controller.rows.length}'},
                    ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.only(top: 4, bottom: 80),
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) => _PersonalProductTile(
                key: ValueKey(rows[index].id),
                row: rows[index],
                onTap: () => _openDetail(rows[index]),
                onEdit: () => _editRow(rows[index]),
                onAddStock: () => _openDetail(rows[index]),
                onDelete: () => _deleteRow(rows[index]),
              ),
            ),
          ),
      ],
    );
  }
}

/// One base-product row: identity facts plus a read-only stock summary and
/// base-product actions. No expiry dates or batch actions (#1241).
class _PersonalProductTile extends StatelessWidget {
  final PersonalProductRow row;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onAddStock;
  final VoidCallback onDelete;

  const _PersonalProductTile({
    super.key,
    required this.row,
    required this.onTap,
    required this.onEdit,
    required this.onAddStock,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final product = productFromCatalogEntry(row.entry, row.entry.ownerId.value);
    final subtitle = [
      if (row.brand != null && row.brand!.isNotEmpty) row.brand!,
      if (row.category != null) ProductCategory.label(row.category!),
    ].join(' · ');
    return Card(
      elevation: 1,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: colorScheme.surface,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(Material3Config.spacing16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProductIcon.fromProduct(
                product,
                size: AppSizes.controlLarge,
                iconSize: 30,
                borderRadius: BorderRadius.circular(12),
              ),
              const SizedBox(width: Material3Config.spacing16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.name,
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (row.barcode != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        row.barcode!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: Material3Config.spacing8),
                    Chip(
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        row.stockUnits == 0
                            ? 'productsTab.noStock'.tr()
                            : 'productsTab.stockUnits'.plural(
                                row.stockUnits,
                                namedArgs: {'count': '${row.stockUnits}'},
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<_TileAction>(
                onSelected: (action) => switch (action) {
                  _TileAction.edit => onEdit(),
                  _TileAction.addStock => onAddStock(),
                  _TileAction.delete => onDelete(),
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: _TileAction.edit,
                    child: ListTile(
                      leading: const Icon(Icons.edit_outlined),
                      title: Text('product.edit'.tr()),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  PopupMenuItem(
                    value: _TileAction.addStock,
                    child: ListTile(
                      leading: const Icon(Icons.add_box_outlined),
                      title: Text('productsTab.addStock'.tr()),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  PopupMenuItem(
                    value: _TileAction.delete,
                    child: ListTile(
                      leading: const Icon(Icons.delete_outline),
                      title: Text('product.delete'.tr()),
                      contentPadding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _TileAction { edit, addStock, delete }
