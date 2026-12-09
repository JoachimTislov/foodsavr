import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../constants/preferences_config.dart';
import '../models/user_preferences_model.dart';
import '../services/collection_service.dart';
import '../utils/collection_types.dart';
import 'preferences_controller.dart';

/// The behavior preferences shared by the inventory and shopping-list flows:
/// the expiring-soon window, the default inventory and the immediate
/// check-off move.
///
/// The values are stored in the same [UserPreferences] document and local
/// cache that [PreferencesController] owns, so every persisted key and every
/// value from an older client stays intact. This controller only gives the
/// domain-facing operations their own seam, and it is the only controller that
/// touches [CollectionService].
@lazySingleton
class CollectionPreferencesController extends ChangeNotifier {
  final PreferencesController _preferences;
  final CollectionService _collectionService;
  final Logger _logger;

  CollectionPreferencesController(
    this._preferences,
    this._collectionService,
    this._logger,
  ) {
    _preferences.addListener(notifyListeners);
  }

  /// Refreshes the shared preferences store from the backend.
  Future<void> load() => _preferences.load();

  int get expiringSoonDays =>
      _preferences.preferences.effectiveExpiringSoonDays;

  /// The explicitly chosen default inventory, or null for "first inventory".
  String? get defaultInventoryId => _preferences.preferences.defaultInventoryId;

  /// Whether a checked shopping-list item moves to the inventory at once.
  bool get moveBoughtImmediately =>
      _preferences.preferences.moveBoughtImmediately;

  Future<void> setMoveBoughtImmediately(bool value) => _preferences.update(
    (current) => current.copyWith(moveBoughtImmediately: value),
  );

  Future<void> setExpiringSoonDays(int days) => _preferences.update(
    (current) => current.copyWith(
      expiringSoonDays: days.clamp(
        PreferencesConfig.minExpiringSoonDays,
        PreferencesConfig.maxExpiringSoonDays,
      ),
    ),
  );

  /// Sets the default inventory; null restores the "first inventory" fallback.
  Future<void> setDefaultInventoryId(String? inventoryId) => _preferences
      .update((current) => current.copyWith(defaultInventoryId: inventoryId));

  /// Drops the stored default once [inventoryId] was deleted, restoring the
  /// "first inventory" fallback. A failed sync keeps the change on this device;
  /// [resolveDefaultInventoryId] ignores a stale ID either way.
  Future<void> forgetDefaultInventory(String inventoryId) async {
    if (defaultInventoryId != inventoryId) return;
    try {
      await setDefaultInventoryId(null);
    } catch (_) {
      // Already logged by the failed save.
    }
  }

  /// The inventory that should receive new products when no collection is
  /// given: the chosen default when it still exists, otherwise the user's
  /// first inventory, or null when there is none. [userId] defaults to the
  /// signed-in user; another user's inventories ignore the local choice.
  Future<String?> resolveDefaultInventoryId({String? userId}) async {
    final id = userId ?? _preferences.userId;
    if (id == null) return null;
    try {
      final inventories = await _collectionService.getCollectionsForUser(
        id,
        type: CollectionType.inventory,
      );
      final preferences = id == _preferences.userId
          ? _preferences.preferences
          : const UserPreferences();
      return preferences.resolveDefaultInventoryId(inventories);
    } catch (e) {
      // No target is a valid outcome: the product is created standalone.
      _logger.w('Could not resolve the default inventory: $e');
      return null;
    }
  }

  @override
  void dispose() {
    _preferences.removeListener(notifyListeners);
    super.dispose();
  }
}
