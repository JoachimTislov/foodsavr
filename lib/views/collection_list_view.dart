import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../controllers/collection_list_controller.dart';
import '../interfaces/i_auth_service.dart';
import '../models/collection_model.dart';
import '../service_locator.dart';
import '../app/route_intents.dart';
import '../contracts/contracts.dart';
import '../routes/collection_navigation.dart';
import '../services/camera_capability.dart';
import '../services/collection_service.dart';
import '../utils/collection_create_flow.dart';
import '../constants/material3_config.dart';
import '../utils/collection_types.dart';
import '../utils/startup_loader.dart';
import '../widgets/collection/collection_card.dart';
import '../widgets/collection/collection_kickstart_card.dart';
import '../widgets/collection/collection_quick_actions.dart';
import '../widgets/collection/quick_import_shopping_dialog.dart';
import '../widgets/common/master_detail_layout.dart';
import '../widgets/common/refresh_on_return.dart';
import '../widgets/common/retry_scaffold.dart';
import 'collection_detail_view.dart';
import '../utils/product_add_helper.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../services/feature_module_registry.dart';

class CollectionListView extends StatefulWidget {
  final CollectionType? typeFilter;

  /// A collection to open as soon as the list is shown.
  final CollectionOpenRequest? openRequest;

  const CollectionListView({super.key, this.typeFilter, this.openRequest});

  @override
  State<CollectionListView> createState() => _CollectionListViewState();
}

class _CollectionListViewState extends State<CollectionListView> {
  late final CollectionService _collectionService;
  late final CollectionListController _controller;
  Collection? _selected;
  String? _editTitleId;
  Map<String, int> _productCounts = {};
  int _fetchGeneration = 0;

  @override
  void initState() {
    super.initState();
    _collectionService = getIt<CollectionService>();
    _controller = CollectionListController();
    final request = widget.openRequest;
    if (request != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openRequested(request);
      });
    }
  }

  Future<void> _openRequested(CollectionOpenRequest request) async {
    if (MasterDetailLayout.isSplit(context)) {
      setState(() {
        _selected = request.collection;
        if (request.startEditingTitle) _editTitleId = request.collection.id;
      });
      return;
    }
    await getIt<IntentRoutes>().open<void>(
      context,
      CollectionIntent(
        request.collection.id,
        startEditingTitle: request.startEditingTitle,
      ),
    );
    if (mounted) await _refreshAfterChange();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // similar to collection detail view
  Future<void> _fetchCollections() async {
    final generation = ++_fetchGeneration;
    final userId = getIt<IAuthService>().getUserId();
    if (userId == null) {
      _controller.clear();
      return;
    }
    final all = await _collectionService.getCollectionsForUser(userId);
    final counts = await _collectionService.resolveCounts(userId, all);
    if (!mounted || generation != _fetchGeneration) return;
    _productCounts = counts;
    _controller.loadCollections(all, widget.typeFilter);
  }

  Future<void> _refreshAfterChange() async {
    if (!mounted) return;
    try {
      await _fetchCollections();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('collection.loadError'.tr()),
          action: SnackBarAction(
            label: 'common.tryAgain'.tr(),
            onPressed: _refreshAfterChange,
          ),
        ),
      );
    }
  }

  bool get _writesOn {
    final shopping = widget.typeFilter == CollectionType.shoppingList;
    return FeatureModuleScope.isEnabled(
      context,
      shopping ? FeatureModuleIds.shoppingLists : FeatureModuleIds.inventory,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final writesOn = _writesOn;
    final master = RetryScaffold(
      errorMessage: 'collection.loadError'.tr(),
      onRefresh: _fetchCollections,
      onFirstLoad: () {
        if (getIt.isRegistered<StartupLoaderGate>()) {
          getIt<StartupLoaderGate>().ready();
        }
      },
      fetchOnInit: true,
      isBodyScrollable: true,
      floatingActionButton: !writesOn
          ? null
          : ListenableBuilder(
              listenable: _controller,
              // The kickstart offers the first one.
              builder: (context, _) => _controller.collections.isEmpty
                  ? const SizedBox.shrink()
                  : ValueListenableBuilder<bool>(
                      valueListenable: getIt<CollectionCreateFlow>().guard.busy,
                      builder: (context, busy, _) => FloatingActionButton(
                        heroTag:
                            'collection_list_fab_${widget.typeFilter?.name ?? 'all'}',
                        tooltip:
                            widget.typeFilter == CollectionType.shoppingList
                            ? 'collection.add_shopping_list'.tr()
                            : 'collection.add_inventory'.tr(),
                        onPressed: busy ? null : _createCollection,
                        child: busy
                            ? const SizedBox.square(
                                dimension: 24, // Material icon size.
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.add),
                      ),
                    ),
            ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(
                  left: Material3Config.spacing16,
                  top:
                      MediaQuery.paddingOf(context).top +
                      Material3Config.spacing8,
                  right: Material3Config.spacing16,
                  bottom: Material3Config.spacing8,
                ),
                child: Text(
                  widget.typeFilter == CollectionType.shoppingList
                      ? 'dashboard.shoppingList'.tr()
                      : 'dashboard.myInventory'.tr(),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (_controller.collections.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                // This tab stays alive while a collection can be created
                // from another one.
                child: RefreshOnReturn(
                  onReturn: _refreshAfterChange,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: CollectionKickstartCard(
                        type: widget.typeFilter ?? CollectionType.inventory,
                        onChanged: _refreshAfterChange,
                        productAdd: getIt<ProductAddHelper>(),
                        createFlow: getIt<CollectionCreateFlow>(),
                        camera: getIt<CameraCapability>(),
                      ),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.only(
                  top: 12,
                  bottom: Material3Config.fabClearance,
                ),
                sliver: SliverList.builder(
                  itemCount: _controller.collections.length,
                  itemBuilder: (context, index) {
                    final collection = _controller.collections[index];
                    return CollectionQuickActions(
                      key: ValueKey(collection.id),
                      collection: collection,
                      productAdd: getIt<ProductAddHelper>(),
                      quickImport: getIt<QuickImportShopping>(),
                      onOpen: () => _navigateToCollectionDetail(collection),
                      onChanged: _refreshAfterChange,
                      child: CollectionCard(
                        collection: collection,
                        productCount: _productCounts[collection.id] ?? 0,
                        onTap: () => _navigateToCollectionDetail(collection),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
    final selected = _selected;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => MasterDetailLayout(
        enabled: _controller.collections.isNotEmpty,
        master: master,
        detail: selected == null
            ? null
            : CollectionDetailView(
                key: ValueKey(selected.id),
                collection: selected,
                startEditingTitle: selected.id == _editTitleId,
                onChanged: _onSelectedChanged,
              ),
      ),
    );
  }

  void _onSelectedChanged(Collection? collection) {
    setState(() => _selected = collection);
    _refreshAfterChange();
  }

  Future<void> _createCollection() async {
    if (!_writesOn) return;
    final created = await getIt<CollectionCreateFlow>().run(
      context,
      widget.typeFilter ?? CollectionType.inventory,
    );
    if (created != null && mounted) await _refreshAfterChange();
  }

  Future<void> _navigateToCollectionDetail(Collection collection) async {
    if (MasterDetailLayout.isSplit(context)) {
      setState(() {
        _selected = collection;
        _editTitleId = null;
      });
      return;
    }
    await getIt<IntentRoutes>().open<bool>(
      context,
      CollectionIntent(collection.id),
    );
    if (mounted) await _refreshAfterChange();
  }
}
