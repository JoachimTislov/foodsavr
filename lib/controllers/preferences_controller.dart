import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../interfaces/i_auth_service.dart';
import '../interfaces/i_preferences_repository.dart';
import '../models/action_edge.dart';
import '../models/dashboard_entry_action.dart';
import '../models/user_preferences_model.dart';

/// Holds the signed-in user's [UserPreferences] and keeps them in sync with
/// the backend. Starts from the local cache for an instant first frame, then
/// refreshes from the backend; widgets rebuild reactively via watch_it.
///
/// This controller owns the account-level plumbing and the feature-module
/// visibility (ADR 0008). Domain behavior preferences such as the expiring
/// window, the default inventory and the shopping check-off behavior live in
/// [CollectionPreferencesController], which reuses this controller's store.
@lazySingleton
class PreferencesController extends ChangeNotifier {
  final IAuthService _authService;
  final IPreferencesRepository _repository;
  final Logger _logger;
  late final StreamSubscription<Object?> _authSubscription;

  String? _userId;
  UserPreferences _preferences = const UserPreferences();
  int _generation = 0;
  Future<void>? _initialLoad;

  PreferencesController(this._authService, this._repository, this._logger) {
    _switchUser(_authService.getUserId());
    _authSubscription = _authService.authStateChanges.listen(
      (user) => _switchUser(user?.uid),
    );
  }

  UserPreferences get preferences => _preferences;

  /// The signed-in user, or null while signed out.
  String? get userId => _userId;

  /// Ids of the feature modules the user hid.
  Set<String> get hiddenModules => _preferences.hiddenModules;

  /// Edge where list and view action groups dock. Trailing until the user
  /// chooses otherwise.
  ActionEdge get actionEdge => _preferences.actionEdge;

  Future<void> setActionEdge(ActionEdge edge) =>
      update((current) => current.copyWith(actionEdge: edge));

  /// Whether compact and medium windows show the mode switcher button.
  bool get showModeButton => _preferences.showModeButton;

  Future<void> setShowModeButton(bool shown) =>
      update((current) => current.copyWith(showModeButton: shown));

  /// Whether [action] belongs in Quick Actions. An unset preference uses
  /// [DashboardEntryAction.shownByDefault]; a stored set is taken as written.
  bool showsDashboardAction(DashboardEntryAction action) {
    final chosen = _preferences.shownDashboardActions;
    if (chosen == null) return action.shownByDefault;
    return chosen.contains(action.name);
  }

  /// Records that the user wants [action] shown, or not. Waits out a load
  /// still in flight so the edit applies to the stored set rather than
  /// replacing it with the defaults.
  Future<void> setDashboardActionShown(
    DashboardEntryAction action,
    bool shown,
  ) async {
    final pendingLoad = _initialLoad;
    final userId = _userId;
    if (pendingLoad != null) {
      await pendingLoad;
      if (_userId != userId) return;
    }
    final next = {
      ..._preferences.shownDashboardActions ?? DashboardEntryAction.defaultIds,
    };
    shown ? next.add(action.name) : next.remove(action.name);
    return _update(_preferences.copyWith(shownDashboardActions: next));
  }

  Future<void> setModuleHidden(String moduleId, bool hidden) async {
    final pendingLoad = _initialLoad;
    final userId = _userId;
    if (pendingLoad != null) {
      await pendingLoad;
      if (_userId != userId) return;
    }
    final next = {...hiddenModules};
    hidden ? next.add(moduleId) : next.remove(moduleId);
    return _update(_preferences.copyWith(hiddenModules: next));
  }

  /// Refreshes the preferences from the backend for the signed-in user.
  Future<void> load() async {
    final userId = _userId;
    if (userId == null) return;
    final generation = _generation;
    try {
      final loaded = await _repository.load(userId);
      if (generation == _generation) _apply(loaded);
    } catch (e) {
      _logger.w('Failed to load preferences: $e');
    }
  }

  /// Applies [change] to the stored preferences and syncs the result.
  ///
  /// Domain controllers use this to persist their fields in the same
  /// document and local cache, so every persisted key keeps its shape.
  Future<void> update(
    UserPreferences Function(UserPreferences current) change,
  ) => _update(change(_preferences));

  /// Applies [next] locally (and to the device cache), then syncs it. A failed
  /// sync is rethrown so the caller can tell the user the change is kept on
  /// this device only.
  Future<void> _update(UserPreferences next) async {
    final userId = _userId;
    if (userId == null || next == _preferences) return;
    // A load still in flight read the backend before this change; drop it.
    _generation++;
    _apply(next);
    try {
      await _repository.save(userId, next);
    } catch (e) {
      _logger.e('Failed to save preferences: $e');
      rethrow;
    }
  }

  void _switchUser(String? userId) {
    if (userId == _userId) return;
    _userId = userId;
    _generation++;
    _initialLoad = null;
    _apply(
      userId == null
          ? const UserPreferences()
          : _repository.getCached(userId) ?? const UserPreferences(),
    );
    if (userId != null) {
      late final Future<void> pending;
      pending = load().whenComplete(() {
        if (identical(_initialLoad, pending)) _initialLoad = null;
      });
      _initialLoad = pending;
      unawaited(pending);
    }
  }

  void _apply(UserPreferences next) {
    if (next == _preferences) return;
    _preferences = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _authSubscription.cancel();
    super.dispose();
  }
}
