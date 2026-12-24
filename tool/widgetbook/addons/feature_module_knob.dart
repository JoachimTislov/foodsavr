import 'package:flutter/widgets.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:widgetbook/widgetbook.dart';

/// ADR 0008 presets documented in `design/WIDGETBOOK_PLAN.md` and `A12`.
enum Adr0008Preset {
  full('Full (all modules)'),
  partialNoExpiry('Partial — no expiry/receipt'),
  singleModeInventory('Single mode — inventory only'),
  allOffReadOnly('All switchable off — read-only'),
  emptyFirstRun('Empty first run'),
  emptyAllOff('Empty all off');

  const Adr0008Preset(this.label);

  final String label;

  bool get isEmptyAccount => this == emptyFirstRun || this == emptyAllOff;
}

/// Per-module override mode in the Widgetbook addons panel.
enum ModuleToggleOverride {
  preset('Preset'),
  enabled('On'),
  disabled('Off');

  const ModuleToggleOverride(this.label);

  final String label;
}

/// Selected ADR 0008 configuration resolved by [FeatureModuleAddon].
class FeatureModuleSelection {
  const FeatureModuleSelection({
    this.preset = Adr0008Preset.full,
    this.overrides = const {},
  });

  final Adr0008Preset preset;
  final Map<String, ModuleToggleOverride> overrides;

  FeatureModuleRegistry toRegistry() => buildWidgetbookFeatureModules(
    preset: preset,
    overrides: {
      for (final entry in overrides.entries)
        if (entry.value != ModuleToggleOverride.preset)
          entry.key: entry.value == ModuleToggleOverride.enabled,
    },
  );
}

/// Inherited holder exposing the active [Adr0008Preset] to stories (such as
/// zero-data Dashboard variants) alongside [FeatureModuleScope].
class WidgetbookFeaturePresetScope extends InheritedWidget {
  const WidgetbookFeaturePresetScope({
    super.key,
    required this.preset,
    required super.child,
  });

  final Adr0008Preset preset;

  static Adr0008Preset of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<WidgetbookFeaturePresetScope>()
          ?.preset ??
      Adr0008Preset.full;

  @override
  bool updateShouldNotify(WidgetbookFeaturePresetScope oldWidget) =>
      preset != oldWidget.preset;
}

const List<String> _toggleableModuleIds = [
  FeatureModuleIds.inventory,
  FeatureModuleIds.shoppingLists,
  FeatureModuleIds.expiryTracking,
  FeatureModuleIds.activity,
  FeatureModuleIds.receiptScan,
  FeatureModuleIds.basicInsights,
  FeatureModuleIds.autoShoppingList,
  FeatureModuleIds.sharedCatalog,
  FeatureModuleIds.loyaltyCards,
];

/// Builds a pure in-memory [FeatureModuleRegistry] without asset I/O or
/// Firebase Remote Config so Widgetbook and smoke tests can switch presets
/// synchronously.
FeatureModuleRegistry buildWidgetbookFeatureModules({
  Adr0008Preset preset = Adr0008Preset.full,
  Map<String, bool> overrides = const {},
}) {
  final disabledRemoteKeys = switch (preset) {
    Adr0008Preset.full || Adr0008Preset.emptyFirstRun => <String>{},
    Adr0008Preset.partialNoExpiry => <String>{
      'module_expiry_tracking',
      'module_receipt_scan',
    },
    Adr0008Preset.singleModeInventory => <String>{
      'module_shopping_lists',
      'module_expiry_tracking',
      'module_receipt_scan',
      'module_activity',
      'module_basic_insights',
      'module_auto_shopping_list',
      'module_shared_catalog',
      'module_barcode_scan',
      'module_transfers',
      'module_purchase_history',
      'module_store_purchase_sync',
      'module_loyalty_cards',
    },
    Adr0008Preset.allOffReadOnly || Adr0008Preset.emptyAllOff => <String>{
      'module_inventory',
      'module_shopping_lists',
      'module_expiry_tracking',
      'module_receipt_scan',
      'module_activity',
      'module_basic_insights',
      'module_auto_shopping_list',
      'module_shared_catalog',
      'module_barcode_scan',
      'module_transfers',
      'module_purchase_history',
      'module_store_purchase_sync',
      'module_facebook_auth',
      'module_loyalty_cards',
    },
  };

  final modules = _catalogModules();
  final byId = {for (final m in modules) m.id: m};
  final remoteStates = <String, bool>{
    for (final m in modules)
      if (m.remoteConfigKey != null)
        m.remoteConfigKey!: !disabledRemoteKeys.contains(m.remoteConfigKey),
  };

  for (final entry in overrides.entries) {
    final key = byId[entry.key]?.remoteConfigKey;
    if (key != null) {
      remoteStates[key] = entry.value;
    }
  }

  return FeatureModuleRegistry(
    modules,
    remoteEnabled: (key) => remoteStates[key] ?? true,
    planIncludes: (_) => true,
  );
}

List<FeatureModule> _catalogModules() => const [
  FeatureModule(
    id: FeatureModuleIds.inventoryData,
    dependencies: [],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: false,
    trialable: false,
    killSwitchable: false,
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.inventory,
    dependencies: [FeatureModuleIds.inventoryData],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: true,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_inventory',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.shoppingLists,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: true,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_shopping_lists',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.barcodeScan,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: true,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_barcode_scan',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.sharedCatalog,
    dependencies: [],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: true,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_shared_catalog',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.receiptScan,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: true,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_receipt_scan',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.expiryTracking,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: false,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_expiry_tracking',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.transfers,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: false,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_transfers',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.purchaseHistory,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: false,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_purchase_history',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.facebookAuth,
    dependencies: [],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: false,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_facebook_auth',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.activity,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: true,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_activity',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.basicInsights,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: true,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_basic_insights',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.autoShoppingList,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: true,
    trialable: true,
    killSwitchable: true,
    remoteConfigKey: 'module_auto_shopping_list',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.storePurchaseSync,
    dependencies: [FeatureModuleIds.inventory],
    costClass: 'cloud',
    entitlement: 'standard',
    userHideable: true,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_store_purchase_sync',
    status: 'built',
  ),
  FeatureModule(
    id: FeatureModuleIds.loyaltyCards,
    dependencies: [],
    costClass: 'onDevice',
    entitlement: 'standard',
    userHideable: true,
    trialable: false,
    killSwitchable: true,
    remoteConfigKey: 'module_loyalty_cards',
    status: 'built',
  ),
];

/// Widgetbook addon providing ADR 0008 presets and per-module toggles wrapped
/// in [FeatureModuleScope].
class FeatureModuleAddon extends WidgetbookAddon<FeatureModuleSelection> {
  FeatureModuleAddon() : super(name: 'ADR 0008 Modules');

  @override
  List<Field> get fields => [
    ObjectDropdownField<Adr0008Preset>(
      name: 'preset',
      values: Adr0008Preset.values,
      initialValue: Adr0008Preset.full,
      labelBuilder: (preset) => preset.label,
    ),
    for (final moduleId in _toggleableModuleIds)
      ObjectDropdownField<ModuleToggleOverride>(
        name: moduleId,
        values: ModuleToggleOverride.values,
        initialValue: ModuleToggleOverride.preset,
        labelBuilder: (toggle) => '$moduleId: ${toggle.label}',
      ),
  ];

  @override
  FeatureModuleSelection valueFromQueryGroup(Map<String, String> group) {
    final preset =
        valueOf<Adr0008Preset>('preset', group) ?? Adr0008Preset.full;
    final overrides = <String, ModuleToggleOverride>{
      for (final moduleId in _toggleableModuleIds)
        moduleId:
            valueOf<ModuleToggleOverride>(moduleId, group) ??
            ModuleToggleOverride.preset,
    };
    return FeatureModuleSelection(preset: preset, overrides: overrides);
  }

  @override
  Widget buildUseCase(
    BuildContext context,
    Widget child,
    FeatureModuleSelection setting,
  ) {
    return WidgetbookFeaturePresetScope(
      preset: setting.preset,
      child: FeatureModuleScope(modules: setting.toRegistry(), child: child),
    );
  }
}

/// Optional per-story knob override returning `null` when following the
/// Addons panel [FeatureModuleAddon] (including per-module toggles).
Adr0008Preset? adr0008PresetOverrideKnob(
  BuildContext context, {
  Adr0008Preset? initialOption,
}) {
  final hasScope =
      context.dependOnInheritedWidgetOfExactType<WidgetbookScope>() != null;
  if (!hasScope) {
    return initialOption;
  }
  return context.knobs.objectOrNull.dropdown<Adr0008Preset>(
    label: 'ADR 0008 preset',
    options: Adr0008Preset.values,
    initialOption: initialOption,
    defaultToNull: initialOption == null,
    labelBuilder: (preset) => preset.label,
  );
}

/// Optional per-story knob allowing individual stories to expose an ADR 0008
/// preset override inside the Knobs panel while following [FeatureModuleAddon]
/// by default.
Adr0008Preset adr0008PresetKnob(
  BuildContext context, {
  Adr0008Preset? initialOption,
}) {
  return adr0008PresetOverrideKnob(context, initialOption: initialOption) ??
      WidgetbookFeaturePresetScope.of(context);
}
