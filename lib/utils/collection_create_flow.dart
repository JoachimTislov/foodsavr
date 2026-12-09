import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:injectable/injectable.dart';

import '../interfaces/i_auth_service.dart';
import '../models/collection_model.dart';
import '../app/route_intents.dart';
import '../contracts/contracts.dart';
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
    this._routes,
  );

  final IAuthService _authService;
  final CollectionService _collectionService;
  final UserErrors _errors;
  final IntentRoutes _routes;

  /// Shared by every create entry point, so one create runs at a time.
  final InFlightGuard guard = InFlightGuard();

  /// Returns the created collection, or null when it could not be created or
  /// another create is still running. See
  /// [IntentRoutes.open] for when it completes.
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
    await _routes.open<void>(
      context,
      CollectionIntent(created.id, startEditingTitle: true),
    );
    return created;
  }
}
