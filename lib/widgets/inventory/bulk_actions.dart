import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../interfaces/i_bulk_items_repository.dart';
import '../../models/collection_model.dart';
import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/bulk_items_service.dart';
import '../../services/collection_service.dart';
import '../../utils/collection_types.dart';
import '../../utils/user_error.dart';

/// Runs the actions of selection mode and offers Undo. [onStart] runs as soon
/// as the writes begin, so they cannot be started twice. [onChanged] runs after a
/// change, its undo and a failure; it may run after the caller was disposed.
class BulkActions {
  final BulkItemsService _service;
  final CollectionService _collections;
  final UserErrors _errors;

  const BulkActions(this._service, this._collections, this._errors);

  /// Asks for an inventory and moves [productIds] there. False when nothing
  /// was moved.
  Future<bool> move(
    BuildContext context, {
    required String userId,
    required Set<String> productIds,
    String? fromId,
    required String moduleId,
    required VoidCallback onStart,
    required VoidCallback onChanged,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final List<Collection> inventories;
    try {
      inventories = [
        for (final inventory in await _collections.getCollectionsForUser(
          userId,
          type: CollectionType.inventory,
        ))
          if (inventory.id != fromId) inventory,
      ];
    } catch (e, stack) {
      _showError(messenger, e, stack);
      return false;
    }
    if (!context.mounted) return false;
    if (inventories.isEmpty) {
      messenger.showSnackBar(
        SnackBar(content: Text('selection.noDestination'.tr())),
      );
      return false;
    }
    final destination = await showDialog<Collection>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('collection.moveDestination'.tr()),
        children: [
          for (final inventory in inventories)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, inventory),
              child: Text(inventory.name),
            ),
        ],
      ),
    );
    if (destination == null) return false;
    if (!context.mounted) return false;
    if (!FeatureModuleScope.isEnabled(context, moduleId)) return false;
    onStart();
    return _run(
      messenger,
      onChanged,
      (onRejected) async => (
        message: 'selection.moved'.tr(
          namedArgs: {
            'count': '${productIds.length}',
            'name': destination.name,
          },
        ),
        undo: await _service.move(
          userId,
          productIds,
          toId: destination.id,
          fromId: fromId,
          onRejected: onRejected,
        ),
      ),
    );
  }

  Future<bool> delete(
    BuildContext context, {
    required String userId,
    required Set<String> productIds,
    String? listId,
    Set<String> textItemIds = const {},
    required VoidCallback onStart,
    required VoidCallback onChanged,
  }) {
    final messenger = ScaffoldMessenger.of(context);
    onStart();
    return _run(messenger, onChanged, (onRejected) async {
      final deletion = await _service.delete(
        userId,
        productIds,
        listId: listId,
        textItemIds: textItemIds,
        onRejected: onRejected,
      );
      return (
        message: 'selection.deleted'.tr(
          namedArgs: {'count': '${deletion.count}'},
        ),
        undo: deletion.undo,
      );
    });
  }

  void _showError(
    ScaffoldMessengerState messenger,
    Object error,
    StackTrace stack,
  ) => messenger.showSnackBar(
    SnackBar(
      content: Text(_errors.message(error, 'selection.error'.tr(), stack)),
    ),
  );

  Future<bool> _run(
    ScaffoldMessengerState messenger,
    VoidCallback onChanged,
    Future<({String message, BulkUndo undo})> Function(VoidCallback onRejected)
    change,
  ) async {
    // The server's rejection rolls the change back, so the list is reloaded.
    void rejected() {
      messenger.showSnackBar(SnackBar(content: Text('selection.error'.tr())));
      onChanged();
    }

    Future<void> undo(BulkUndo revert) async {
      try {
        await revert();
      } catch (e, stack) {
        _showError(messenger, e, stack);
      }
      onChanged();
    }

    try {
      final result = await change(rejected);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 6),
            persist: false,
            content: Text(result.message),
            action: SnackBarAction(
              label: 'common.undo'.tr(),
              onPressed: () => unawaited(undo(result.undo)),
            ),
          ),
        );
      onChanged();
      return true;
    } catch (e, stack) {
      _showError(messenger, e, stack);
      onChanged();
      return false;
    }
  }
}
