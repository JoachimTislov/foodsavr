import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';

import '../models/collection_model.dart';
import '../routes/collection_navigation.dart';
import '../service_locator.dart';
import '../services/collection_service.dart';
import '../services/mode_switcher_preferences.dart';
import '../interfaces/i_auth_service.dart';
import '../models/custom_mode.dart';
import '../utils/collection_types.dart';
import '../utils/startup_loader.dart';
import 'collection_detail_view.dart';
import 'collection_list_view.dart';

class DynamicCollectionView extends StatefulWidget {
  final CollectionType type;

  const DynamicCollectionView({super.key, required this.type});

  @override
  State<DynamicCollectionView> createState() => _DynamicCollectionViewState();
}

class _DynamicCollectionViewState extends State<DynamicCollectionView> {
  late Future<List<Collection>> _collectionsFuture;
  late final CollectionService _collectionService;
  late final IAuthService _authService;
  CollectionOpenRequest? _request;

  ValueNotifier<CollectionOpenRequest?> get _requests =>
      CollectionNavigation.requests[widget.type]!;

  @override
  void initState() {
    super.initState();
    _collectionService = getIt<CollectionService>();
    _authService = getIt<IAuthService>();
    _request = _takeRequest();
    _requests.addListener(_onRequest);
    _collectionsFuture = _fetchCollections();
  }

  @override
  void dispose() {
    _requests.removeListener(_onRequest);
    super.dispose();
  }

  CollectionOpenRequest? _takeRequest() {
    final request = _requests.value;
    if (request != null) _requests.value = null;
    return request;
  }

  void _onRequest() {
    final request = _takeRequest();
    if (request == null) return;
    // Reloads too: the requested collection may be new.
    setState(() {
      _request = request;
      _collectionsFuture = _fetchCollections();
    });
  }

  @override
  void didUpdateWidget(covariant DynamicCollectionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.type != widget.type) {
      CollectionNavigation.requests[oldWidget.type]!.removeListener(_onRequest);
      _requests.addListener(_onRequest);
      _request = _takeRequest();
      _collectionsFuture = _fetchCollections();
    }
  }

  void refresh() {
    setState(() {
      _request = null;
      _collectionsFuture = _fetchCollections();
    });
  }

  Future<List<Collection>> _fetchCollections() async {
    var userId = _authService.getUserId();
    if (userId == null) return [];
    try {
      final all = await _collectionService.getCollectionsForUser(userId);
      return all.where((c) => c.type == widget.type).toList();
    } catch (_) {
      if (getIt.isRegistered<StartupLoaderGate>()) {
        getIt<StartupLoaderGate>().ready();
      }
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (getIt.isRegistered<ModeSwitcherService>()) {
      return ListenableBuilder(
        listenable: getIt<ModeSwitcherService>(),
        builder: (context, _) => _buildCollections(),
      );
    }
    return _buildCollections();
  }

  Widget _buildCollections() {
    return FutureBuilder<List<Collection>>(
      future: _collectionsFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Scaffold(
            body: const Center(child: CircularProgressIndicator()),
          );
        } else if (snapshot.hasError) {
          return Scaffold(
            body: Center(child: Text('collection.loadError'.tr())),
          );
        } else {
          final collections = snapshot.data ?? [];
          final custom = getIt.isRegistered<ModeSwitcherService>()
              ? getIt<ModeSwitcherService>().currentCustomMode
              : null;
          final projectedId = custom?.collectionId;
          if (projectedId != null) {
            final match = collections
                .where((collection) => collection.id == projectedId)
                .firstOrNull;
            final wantsInventory =
                widget.type == CollectionType.inventory &&
                (custom!.baseView == CustomModeBaseView.inventory ||
                    custom.baseView == CustomModeBaseView.expiry);
            final wantsShopping =
                widget.type == CollectionType.shoppingList &&
                custom!.baseView == CustomModeBaseView.shopping;
            if (match != null && (wantsInventory || wantsShopping)) {
              return CollectionDetailView(
                key: ValueKey('custom-${custom.id}-${match.id}'),
                collection: match,
              );
            }
          }
          if (collections.length == 1) {
            return CollectionDetailView(
              key: ValueKey(collections.first.id),
              collection: collections.first,
              startEditingTitle:
                  _request?.collection.id == collections.first.id &&
                  _request!.startEditingTitle,
              onChanged: (collection) {
                if (collection == null) refresh();
              },
            );
          } else {
            return CollectionListView(
              key: ObjectKey(_request),
              typeFilter: widget.type,
              openRequest: _request,
            );
          }
        }
      },
    );
  }
}
