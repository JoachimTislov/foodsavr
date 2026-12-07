import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:injectable/injectable.dart';

import '../interfaces/i_auth_service.dart';
import '../models/collection_model.dart';
import '../routes/collection_navigation.dart';
import '../services/collection_service.dart';
import 'collection_types.dart';
import 'in_flight_guard.dart';
import 'user_error.dart';

/// Creates a collection under a unique default name and opens it with its
/// title ready to be renamed.
@lazySingleton
class CollectionCreateFlow {
  CollectionCreateFlow(
    this._authService,
    this._collectionService,
    this._errors,
  );

  final IAuthService _authService;
  final CollectionService _collectionService;
  final UserErrors _errors;

  /// Shared by every create entry point, so one create runs at a time.
  final InFlightGuard guard = InFlightGuard();

  /// Returns the created collection, or null when it could not be created or
  /// another create is still running. See
  /// [CollectionNavigation.open] for when it completes.
  Future<Collection?> run(BuildContext context, CollectionType type) async {
    final userId = _authService.getUserId();
    if (userId == null) return null;
    final baseName = type == CollectionType.shoppingList
        ? 'collection.defaultShoppingListName'.tr()
        : 'collection.defaultInventoryName'.tr();
    final Collection? created;
    try {
      created = await guard.run(
        () => _collectionService.createWithDefaultName(
          userId,
          type,
          baseName: baseName,
        ),
      );
    } catch (e, stack) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _errors.message(e, 'collection.saveError'.tr(), stack),
            ),
          ),
        );
      }
      return null;
    }
    if (created == null || !context.mounted) return created;
    await CollectionNavigation.open(context, created, startEditingTitle: true);
    return created;
  }
}
