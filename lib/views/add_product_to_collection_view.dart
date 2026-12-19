import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:logger/logger.dart';

import '../constants/product_categories.dart';
import '../contracts/ids.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../interfaces/i_auth_service.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../service_locator.dart';
import '../services/collection_service.dart';
import '../services/feature_module_registry.dart';
import '../services/feature_module_resolver.dart';
import '../utils/user_error.dart';
import '../widgets/common/adaptive_sheet.dart';
import '../widgets/common/feature_module_resolver_scope.dart';
import '../widgets/product/product_icon.dart';
import '../widgets/product/product_save_error_banner.dart';

enum _ProductSourceFilter { all, personal, essentials }

/// Displays user's personal products and global essentials for adding to a
/// collection in 1-2 taps.
class AddProductToCollectionView extends StatelessWidget {
  final String collectionId;

  const AddProductToCollectionView({super.key, required this.collectionId});

  /// Shows the product picker as an adaptive sheet/dialog.
  /// Returns `true` if products were added.
  static Future<bool?> show(BuildContext context, String collectionId) {
    if (!FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.shoppingLists,
    )) {
      return Future<bool?>.value();
    }
    // The sheet can open above the shell, so it keeps the caller's modules.
    final resolver =
        context
            .findAncestorWidgetOfExactType<FeatureModuleResolverScope>()
            ?.resolver ??
        (getIt.isRegistered<FeatureModuleResolver>()
            ? getIt<FeatureModuleResolver>()
            : null);
    final scope = context.getInheritedWidgetOfExactType<FeatureModuleScope>();
    return AdaptiveSheet.show<bool>(
      context,
      builder: (_) {
        final content = ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 560),
          child: _AddProductSheet(collectionId: collectionId),
        );
        if (resolver != null) {
          return FeatureModuleResolverScope(resolver: resolver, child: content);
        }
        return scope == null
            ? content
            : FeatureModuleScope(modules: scope.modules, child: content);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // This widget exists only for its static show() method.
    return const SizedBox.shrink();
  }
}

class _LoadedRegistry {
  final List<CatalogEntry> personal;
  final List<CatalogEntry> essentials;

  const _LoadedRegistry({required this.personal, required this.essentials});

  List<CatalogEntry> get all => [...personal, ...essentials];
}

class _AddProductSheet extends StatefulWidget {
  final String collectionId;

  const _AddProductSheet({required this.collectionId});

  @override
  State<_AddProductSheet> createState() => _AddProductSheetState();
}

class _AddProductSheetState extends State<_AddProductSheet> {
  late final CatalogApi _catalog;
  late final InventoryApi? _inventory;
  late final InventoryEntryApi? _entries;
  late final CollectionService _collectionService;
  late final IAuthService _authService;
  late final UserErrors? _errors;
  late final Logger? _logger;
  late Future<_LoadedRegistry> _registryFuture;

  final TextEditingController _searchController = TextEditingController();
  final Set<String> _selectedIds = {};
  String _searchQuery = '';
  String? _selectedCategory;
  _ProductSourceFilter _sourceFilter = _ProductSourceFilter.all;
  bool _isSaving = false;
  String? _saveError;
  bool _startedLoad = false;
  bool _sharedPresent = false;
  bool _closingForModule = false;

  @override
  void initState() {
    super.initState();
    _catalog = getIt<CatalogApi>();
    _inventory = getIt.isRegistered<InventoryApi>()
        ? getIt<InventoryApi>()
        : null;
    _entries = getIt.isRegistered<InventoryEntryApi>()
        ? getIt<InventoryEntryApi>()
        : null;
    _collectionService = getIt<CollectionService>();
    _authService = getIt<IAuthService>();
    _errors = getIt.isRegistered<UserErrors>() ? getIt<UserErrors>() : null;
    _logger = getIt.isRegistered<Logger>() ? getIt<Logger>() : null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_closingForModule &&
        !FeatureModuleScope.isEnabled(
          context,
          FeatureModuleIds.shoppingLists,
        )) {
      _closingForModule = true;
      scheduleModuleOffPop(context);
    }
    if (_startedLoad) return;
    _startedLoad = true;
    _sharedPresent = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.sharedCatalog,
    );
    if (!_sharedPresent && _sourceFilter == _ProductSourceFilter.essentials) {
      _sourceFilter = _ProductSourceFilter.personal;
    }
    _registryFuture = _loadProducts(includeGlobal: _sharedPresent);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<_LoadedRegistry> _loadProducts({required bool includeGlobal}) async {
    final userId = _authService.getUserId();
    final personal = userId != null
        ? await _catalog.listPersonal(OwnerId(userId))
        : const <CatalogEntry>[];
    final essentials = includeGlobal
        ? await _catalog.listGlobal()
        : const <CatalogEntry>[];
    return _LoadedRegistry(personal: personal, essentials: essentials);
  }

  List<CatalogEntry> _filterProducts(List<CatalogEntry> entries) {
    final query = _searchQuery.trim().toLowerCase();
    return [
      for (final entry in entries)
        if (_matchesCategory(entry) && _matchesQuery(entry, query)) entry,
    ];
  }

  bool _matchesCategory(CatalogEntry entry) {
    if (_selectedCategory == null) return true;
    return ProductCategory.normalize(entry.category) == _selectedCategory;
  }

  bool _matchesQuery(CatalogEntry entry, String query) {
    if (query.isEmpty) return true;
    if (entry.name.toLowerCase().contains(query)) return true;
    final notes = entry.notes;
    if (notes != null && notes.toLowerCase().contains(query)) return true;
    final barcode = entry.barcode;
    if (barcode != null && barcode.toLowerCase().contains(query)) return true;
    final category = entry.category;
    if (category != null &&
        ProductCategory.label(category).toLowerCase().contains(query)) {
      return true;
    }
    return false;
  }

  void _toggleSelection(String productId) {
    setState(() {
      _saveError = null;
      if (_selectedIds.contains(productId)) {
        _selectedIds.remove(productId);
      } else {
        _selectedIds.add(productId);
      }
    });
  }

  Future<void> _addSelected() async {
    if (!FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.shoppingLists,
    )) {
      return;
    }
    if (_selectedIds.isEmpty) return;
    final userId = _authService.getUserId();
    if (userId == null) return;
    setState(() {
      _isSaving = true;
      _saveError = null;
    });
    final owner = OwnerId(userId);
    final createdPersonalIds = <String>[];
    final createdEntries =
        <({InventoryEntryId entryId, OperationId operationId})>[];
    var addedToCollection = false;
    var addedProductIds = <String>[];
    try {
      final registry = await _registryFuture;
      final selectedEntries = registry.all
          .where((entry) => _selectedIds.contains(entry.id))
          .toList();
      final registrations = <CatalogEntry>[];
      await _prepareRegistrations(
        owner,
        selectedEntries,
        registrations,
        createdPersonalIds,
      );
      addedProductIds = [for (final entry in registrations) entry.id];
      // Verify and attach collection membership before writing inventory or
      // firing StockAdded domain events, so a failed collection write leaves
      // zero orphaned stock or history events.
      await _collectionService.addProductsToCollection(
        widget.collectionId,
        addedProductIds,
      );
      addedToCollection = true;
      await _addInventoryEntries(owner, registrations, createdEntries);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error, stack) {
      await _rollbackAdd(
        owner,
        createdEntries: createdEntries,
        createdPersonalIds: createdPersonalIds,
        addedProductIds: addedToCollection ? addedProductIds : const [],
      );
      final fallback = 'collection.saveError'.tr();
      final message = _errors != null
          ? _errors.message(error, fallback, stack)
          : fallback;
      if (_errors == null) {
        _logger?.e(
          'Failed to add products to collection ${widget.collectionId}',
          error: error,
          stackTrace: stack,
        );
      }
      if (mounted) setState(() => _saveError = message);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _prepareRegistrations(
    OwnerId owner,
    List<CatalogEntry> selectedEntries,
    List<CatalogEntry> registrations,
    List<String> createdPersonalIds,
  ) async {
    for (final source in selectedEntries) {
      final CatalogEntry registration;
      if (source.ownerId == owner) {
        registration = source;
      } else {
        registration = await _catalog.savePersonal(
          _personalCopyOf(source, owner),
        );
        createdPersonalIds.add(registration.id);
      }
      registrations.add(registration);
    }
  }

  CatalogEntry _personalCopyOf(CatalogEntry source, OwnerId owner) =>
      CatalogEntry(
        id: '',
        ownerId: owner,
        name: source.name,
        barcode: source.barcode,
        brand: source.brand,
        category: source.category,
        defaultShelfLifeDays: source.defaultShelfLifeDays,
        unit: source.unit,
        imageUrl: source.imageUrl,
        source: source.source,
        notes: source.notes,
        tags: source.tags,
        globalProductId: source.id,
      );

  Future<void> _addInventoryEntries(
    OwnerId owner,
    List<CatalogEntry> registrations,
    List<({InventoryEntryId entryId, OperationId operationId})> createdEntries,
  ) async {
    final entries = _entries;
    if (entries == null) return;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < registrations.length; i++) {
      final registration = registrations[i];
      final operationId = OperationId(
        'add-col-${widget.collectionId}-${registration.id}-$stamp-$i',
      );
      final created = await entries.addEntry(
        owner,
        product: registration.toSnapshot(),
        quantity: 1,
        operationId: operationId,
        locationId: widget.collectionId,
      );
      createdEntries.add((entryId: created.id, operationId: operationId));
    }
  }

  Future<void> _rollbackAdd(
    OwnerId owner, {
    required List<({InventoryEntryId entryId, OperationId operationId})>
    createdEntries,
    required List<String> createdPersonalIds,
    required List<String> addedProductIds,
  }) async {
    final inventory = _inventory;
    final entries = _entries;
    for (final entry in createdEntries) {
      await _bestEffort(() async {
        if (inventory != null) {
          await inventory.revertEffect(owner, entry.operationId);
        } else if (entries != null) {
          await entries.deleteEntry(owner, entry.entryId);
        }
      });
    }
    for (final productId in addedProductIds) {
      await _bestEffort(
        () => _collectionService.removeProductFromCollection(
          widget.collectionId,
          productId,
        ),
      );
    }
    for (final productId in createdPersonalIds) {
      await _bestEffort(() => _catalog.deletePersonal(owner, productId));
    }
  }

  Future<void> _bestEffort(Future<void> Function() action) async {
    try {
      await action();
    } on Object {
      // Best-effort cleanup.
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'product.select'.tr(),
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'common.close'.tr(),
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: 'listQuery.search'.tr(),
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear),
                    tooltip: 'a11y.clearSearch'.tr(),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                : null,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (value) => setState(() => _searchQuery = value),
        ),
        if (_sharedPresent) ...[
          const SizedBox(height: 8),
          SegmentedButton<_ProductSourceFilter>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: _ProductSourceFilter.all,
                label: Text('product.essentials.allSources'.tr()),
              ),
              ButtonSegment(
                value: _ProductSourceFilter.personal,
                label: Text('product.essentials.yourProducts'.tr()),
              ),
              ButtonSegment(
                value: _ProductSourceFilter.essentials,
                label: Text('product.essentials.title'.tr()),
              ),
            ],
            selected: {_sourceFilter},
            onSelectionChanged: (selection) =>
                setState(() => _sourceFilter = selection.first),
          ),
        ],
        const SizedBox(height: 8),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  label: Text('listQuery.anyCategory'.tr()),
                  selected: _selectedCategory == null,
                  onSelected: (_) => setState(() => _selectedCategory = null),
                ),
              ),
              for (final categoryKey in ProductCategory.allKeys)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: Text(ProductCategory.label(categoryKey)),
                    selected: _selectedCategory == categoryKey,
                    onSelected: (selected) => setState(
                      () => _selectedCategory = selected ? categoryKey : null,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        Expanded(
          child: FutureBuilder<_LoadedRegistry>(
            future: _registryFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('common.error_loading_data'.tr()));
              }
              final registry =
                  snapshot.data ??
                  const _LoadedRegistry(personal: [], essentials: []);
              final showPersonal =
                  _sourceFilter != _ProductSourceFilter.essentials;
              final showEssentials =
                  _sourceFilter != _ProductSourceFilter.personal;
              final personal = showPersonal
                  ? _filterProducts(registry.personal)
                  : const <CatalogEntry>[];
              final essentials = showEssentials
                  ? _filterProducts(registry.essentials)
                  : const <CatalogEntry>[];

              if (personal.isEmpty && essentials.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.inventory_2_outlined,
                          size: 48,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          registry.all.isEmpty
                              ? 'product.noProductsFound'.tr()
                              : 'listQuery.noMatches'.tr(),
                          style: textTheme.titleMedium,
                          textAlign: TextAlign.center,
                        ),
                        if (registry.all.isEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'product.addFirst'.tr(),
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }

              return ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  if (personal.isNotEmpty) ...[
                    _SectionHeader(
                      title: 'product.essentials.yourProducts'.tr(),
                      count: personal.length,
                    ),
                    for (final entry in personal)
                      _SelectableProductTile(
                        entry: entry,
                        isSelected: _selectedIds.contains(entry.id),
                        onTap: () => _toggleSelection(entry.id),
                      ),
                  ],
                  if (essentials.isNotEmpty) ...[
                    if (personal.isNotEmpty) const SizedBox(height: 8),
                    _SectionHeader(
                      title: 'product.essentials.title'.tr(),
                      count: essentials.length,
                    ),
                    for (final entry in essentials)
                      _SelectableProductTile(
                        entry: entry,
                        isSelected: _selectedIds.contains(entry.id),
                        onTap: () => _toggleSelection(entry.id),
                      ),
                  ],
                ],
              );
            },
          ),
        ),
        const Divider(height: 1),
        if (_saveError case final message?)
          ProductSaveErrorBanner(message: message),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: FilledButton(
            onPressed: _selectedIds.isEmpty || _isSaving ? null : _addSelected,
            child: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    _selectedIds.isEmpty
                        ? 'common.add'.tr()
                        : 'product.essentials.addSelected'.plural(
                            _selectedIds.length,
                            name: 'count',
                          ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;

  const _SectionHeader({required this.title, required this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Row(
        children: [
          Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectableProductTile extends StatelessWidget {
  final CatalogEntry entry;
  final bool isSelected;
  final VoidCallback onTap;

  const _SelectableProductTile({
    required this.entry,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      selected: isSelected,
      selectedTileColor: colorScheme.primaryContainer.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      onTap: onTap,
      leading: ProductIcon(
        name: entry.name,
        category: entry.category,
        size: 40,
      ),
      title: Text(
        entry.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
      ),
      subtitle: entry.category != null
          ? Text(
              ProductCategory.label(entry.category!),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            )
          : null,
      trailing: ExcludeSemantics(
        child: Icon(
          isSelected ? Icons.check_circle : Icons.circle_outlined,
          color: isSelected
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
