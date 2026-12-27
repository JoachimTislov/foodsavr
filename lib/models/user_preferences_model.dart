import 'package:freezed_annotation/freezed_annotation.dart';

import '../constants/preferences_config.dart';
import 'action_edge.dart';
import 'collection_model.dart';
import 'custom_mode.dart';
import 'dashboard_entry_action.dart';
import 'mode_switcher_preferences.dart';

part 'user_preferences_model.freezed.dart';
part 'user_preferences_model.g.dart';

/// Per-account behavior preferences, stored at
/// `users/{uid}/settings/preferences` and synced across devices.
///
/// Every field has a default, so a missing document or a document written by
/// an older client still parses. A group (#197) can later hold a document of
/// the same shape as shared defaults; a member's own document then overrides
/// it key by key (the repository writes with merge semantics).
@freezed
abstract class UserPreferences with _$UserPreferences {
  const UserPreferences._();

  const factory UserPreferences({
    /// Days ahead (1 to [PreferencesConfig.maxExpiringSoonDays]) in which a
    /// product counts as expiring soon.
    @Default(PreferencesConfig.defaultExpiringSoonDays) int expiringSoonDays,

    /// Inventory that receives new products when no collection is given.
    /// Null falls back to the user's first inventory.
    String? defaultInventoryId,

    /// Whether checking a shopping-list item moves it into the default
    /// inventory at once, instead of on "Done shopping".
    @Default(false) bool moveBoughtImmediately,

    /// Ids of the feature modules the user hid (ADR 0008). Only modules
    /// marked `userHideable` in the catalog are affected.
    @Default(<String>{}) Set<String> hiddenModules,

    /// The bundled app mode (specs/registries/app-modes.yaml, #952) whose UI
    /// surfaces are shown. Presentation only: it never hides a module API, so
    /// it is stored separately from [hiddenModules]. `custom` means
    /// [shownModuleUis] holds a selection no bundled mode matches.
    @Default('all') String appMode,

    /// The module UI surfaces shown under the current [appMode]. Null means
    /// every otherwise-available surface (the `all` mode). An explicit set —
    /// including an empty one — is a custom selection. Unknown ids are kept so
    /// a newer client's choices survive a round trip.
    Set<String>? shownModuleUis,

    /// Edge where list and view action groups dock (#804). An unknown value
    /// from a newer client falls back to trailing so this client still loads.
    @JsonKey(unknownEnumValue: ActionEdge.trailing)
    @Default(ActionEdge.trailing)
    ActionEdge actionEdge,

    /// Optional dashboard actions the user wants under Quick Actions (#810).
    ///
    /// Null means every [DashboardEntryAction] stays shown. An explicit set,
    /// including an empty one, replaces that default. Ids this client does
    /// not know are kept so a newer client's choices survive a round trip.
    Set<String>? shownDashboardActions,

    /// Whether compact and medium windows show the mode switcher button.
    /// Default on. Turning it off hides the button and its clearance.
    @Default(true) bool showModeButton,

    /// Mode switcher order, enabled modes, FAB edge, and start mode (#1126).
    /// Distinct from [appMode] and [showModeButton].
    @ModeSwitcherPreferencesConverter()
    @Default(ModeSwitcherPreferences.defaults)
    ModeSwitcherPreferences modeSwitcher,

    /// State-constrained custom modes (#1127). Capped at
    /// [CustomMode.maxCustomModes]. Unknown extra entries from a newer
    /// client are kept until this client writes.
    @CustomModeListConverter()
    @Default(<CustomMode>[])
    List<CustomMode> customModes,

    /// Active global switcher mode: a [ShellModeIds] value or a
    /// [CustomMode.id]. Defaults to dashboard.
    @Default(ShellModeIds.dashboard) String currentModeId,
  }) = _UserPreferences;

  factory UserPreferences.fromJson(Map<String, dynamic> json) =>
      _$UserPreferencesFromJson(json);

  /// [expiringSoonDays] limited to the supported range, so a malformed
  /// synced value cannot disable or stretch the window.
  int get effectiveExpiringSoonDays => expiringSoonDays.clamp(
    PreferencesConfig.minExpiringSoonDays,
    PreferencesConfig.maxExpiringSoonDays,
  );

  /// The inventory to use as a default target: [defaultInventoryId] when it
  /// is still one of [inventories], otherwise the first inventory, or null
  /// when there is none.
  String? resolveDefaultInventoryId(List<Collection> inventories) {
    if (inventories.isEmpty) return null;
    final configured = defaultInventoryId;
    if (configured != null && inventories.any((c) => c.id == configured)) {
      return configured;
    }
    return inventories.first.id;
  }
}
