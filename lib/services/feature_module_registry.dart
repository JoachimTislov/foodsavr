// The bundled feature-module catalog (ADR 0008). Pure Dart, so that
// scripts/ci/check_shape_sync.dart can load it too.
import 'package:yaml/yaml.dart';

/// The catalog: the spec registry itself, bundled as an asset.
const featureModuleCatalogAsset = 'specs/registries/feature-modules.yaml';

/// Ids of the modules whose entry points ask the registry.
abstract final class FeatureModuleIds {
  static const inventoryData = 'inventoryData';
  static const inventory = 'inventory';
  static const shoppingLists = 'shoppingLists';
  static const barcodeScan = 'barcodeScan';
  static const sharedCatalog = 'sharedCatalog';
  static const receiptScan = 'receiptScan';
  static const expiryTracking = 'expiryTracking';
  static const transfers = 'transfers';
  static const purchaseHistory = 'purchaseHistory';
  static const facebookAuth = 'facebookAuth';
  static const activity = 'activity';
  static const basicInsights = 'basicInsights';
  static const autoShoppingList = 'autoShoppingList';
  static const storePurchaseSync = 'storePurchaseSync';
  static const loyaltyCards = 'loyaltyCards';

  static const wired = [
    inventory,
    shoppingLists,
    barcodeScan,
    sharedCatalog,
    receiptScan,
    expiryTracking,
    transfers,
    purchaseHistory,
    facebookAuth,
    activity,
    basicInsights,
    loyaltyCards,
  ];
}

/// One catalog entry; its fields are the schema's `module` properties.
class FeatureModule {
  final String id;
  final String? description;
  final List<String> dependencies;
  final String costClass;
  final String entitlement;
  final bool userHideable;
  final bool trialable;
  final bool killSwitchable;
  final String? remoteConfigKey;
  final bool? productionDefault;

  /// Server-side early-access group (`<feature>_<stage>`, e.g.
  /// `catalog_beta`), enforced in Firestore rules — never Remote Config. A
  /// member (or an admin) gets the module without the remote step.
  final String? betaGroup;
  final String status;
  final String? anchor;
  final List<String> issues;

  const FeatureModule({
    required this.id,
    required this.dependencies,
    required this.costClass,
    required this.entitlement,
    required this.userHideable,
    required this.trialable,
    required this.status,
    this.description,
    required this.killSwitchable,
    this.remoteConfigKey,
    this.productionDefault,
    this.betaGroup,
    this.anchor,
    this.issues = const [],
  });

  factory FeatureModule.fromYaml(Map<dynamic, dynamic> yaml) => FeatureModule(
    id: yaml['id'] as String,
    description: yaml['description'] as String?,
    dependencies: List<String>.from(yaml['dependencies'] as List),
    costClass: yaml['costClass'] as String,
    entitlement: yaml['entitlement'] as String,
    userHideable: yaml['userHideable'] as bool,
    trialable: yaml['trialable'] as bool,
    killSwitchable: yaml['killSwitchable'] as bool? ?? true,
    remoteConfigKey: yaml['remoteConfigKey'] as String?,
    productionDefault: yaml['productionDefault'] as bool?,
    betaGroup: yaml['betaGroup'] as String?,
    status: yaml['status'] as String,
    anchor: yaml['anchor'] as String?,
    issues: List<String>.from(yaml['issues'] as List? ?? const []),
  );

  bool get isBuilt => status == 'built';
}

/// The seam every feature entry point asks before offering a module.
class FeatureModuleRegistry {
  final Map<String, FeatureModule> _modules;

  /// The remote step: whether the Remote Config parameter leaves its module on.
  final bool Function(String key) _remoteEnabled;

  /// The plan step: whether the user's plan includes the module.
  final bool Function(FeatureModule module) _planIncludes;

  /// The beta step: whether the user is in the module's server-side
  /// early-access group (or an admin). Beta access skips only the remote
  /// step below; the module still has to be built and in-plan.
  final bool Function(FeatureModule module) _betaIncludes;

  /// The user step: ids of the modules the user hid.
  final Set<String> hidden;

  /// Throws a [FormatException] for a catalog whose ids, Remote Config keys or
  /// dependencies are inconsistent.
  FeatureModuleRegistry(
    Iterable<FeatureModule> modules, {
    bool Function(String key) remoteEnabled = _allOn,
    bool Function(FeatureModule module) planIncludes = freePlanIncludes,
    bool Function(FeatureModule module) betaIncludes = _noBeta,
    this.hidden = const {},
  }) : _modules = {},
       _remoteEnabled = remoteEnabled,
       _planIncludes = planIncludes,
       _betaIncludes = betaIncludes {
    final keys = <String>{};
    for (final module in modules) {
      if (_modules.containsKey(module.id)) {
        throw FormatException('duplicate module id ${module.id}');
      }
      _modules[module.id] = module;
      final key = module.remoteConfigKey;
      if (module.killSwitchable != (key != null)) {
        throw FormatException(
          '${module.id}: a Remote Config key is required exactly when the '
          'module is kill-switchable',
        );
      }
      if (key != null && !keys.add(key)) {
        throw FormatException('duplicate Remote Config key $key');
      }
    }
    _checkDependencies();
  }

  FeatureModuleRegistry._resolved(
    this._modules,
    this._remoteEnabled,
    this._planIncludes,
    this._betaIncludes,
    this.hidden,
  );

  factory FeatureModuleRegistry.parse(
    String catalog, {
    bool Function(String key) remoteEnabled = _allOn,
    bool Function(FeatureModule module) planIncludes = freePlanIncludes,
    Set<String> hidden = const {},
  }) => FeatureModuleRegistry(
    [
      for (final entry in (loadYaml(catalog) as YamlMap)['modules'] as YamlList)
        FeatureModule.fromYaml(entry as YamlMap),
    ],
    remoteEnabled: remoteEnabled,
    planIncludes: planIncludes,
    hidden: hidden,
  );

  static bool _allOn(String key) => true;

  static bool _noBeta(FeatureModule module) => false;

  /// Everyone is on the free plan until billing lands: only standard
  /// modules. Trials and Plus picks plug in here later.
  static bool freePlanIncludes(FeatureModule module) =>
      module.entitlement == 'standard';

  /// The same catalog resolved with other remote switches or hidden modules.
  FeatureModuleRegistry resolve({
    bool Function(String key)? remoteEnabled,
    bool Function(FeatureModule module)? planIncludes,
    bool Function(FeatureModule module)? betaIncludes,
    Set<String>? hidden,
  }) => FeatureModuleRegistry._resolved(
    _modules,
    remoteEnabled ?? _remoteEnabled,
    planIncludes ?? _planIncludes,
    betaIncludes ?? _betaIncludes,
    hidden ?? this.hidden,
  );

  Iterable<FeatureModule> get modules => _modules.values;

  FeatureModule module(String id) =>
      _modules[id] ??
      (throw ArgumentError.value(id, 'id', 'unknown feature module'));

  /// Bundled Remote Config defaults, so an unreachable Remote Config keeps
  /// standard modules on (unless `productionDefault: false` is declared) and,
  /// in [production], paid modules off until the pre-paid-launch sign-off
  /// (ADR 0008, ADR 0009).
  Map<String, bool> remoteConfigDefaults({required bool production}) => {
    for (final module in modules)
      ?module.remoteConfigKey:
          !production ||
          (module.productionDefault ?? module.entitlement == 'standard'),
  };

  /// Client Remote Config template for one environment, matching
  /// [remoteConfigDefaults]. Publish is an owner step (ADR 0003).
  Map<String, Object?> remoteConfigTemplate({required bool production}) {
    final defaults = remoteConfigDefaults(production: production);
    return {
      'parameters': {
        for (final module in modules)
          ?module.remoteConfigKey: {
            'defaultValue': {'value': '${defaults[module.remoteConfigKey]}'},
            'valueType': 'BOOLEAN',
            'description': ?module.description,
          },
      },
    };
  }

  /// True when the module passes the ADR 0008 resolution order (built, not
  /// switched off remotely, in the plan, not hidden by the user) and so does
  /// everything it depends on. A module that is not kill-switchable skips
  /// only the remote step; it still has to be built.
  bool isEnabled(String moduleId) => _resolves(moduleId, honorHidden: true);

  /// Whether the user can hide or show the module: it is hideable and would
  /// be enabled if the user hid nothing.
  bool isHideable(String moduleId) =>
      module(moduleId).userHideable && _resolves(moduleId, honorHidden: false);

  bool _resolves(String moduleId, {required bool honorHidden}) {
    final entry = module(moduleId);
    final key = entry.remoteConfigKey;
    return entry.isBuilt &&
        (!entry.killSwitchable ||
            _remoteEnabled(key!) ||
            (entry.betaGroup != null && _betaIncludes(entry))) &&
        _planIncludes(entry) &&
        !(honorHidden && entry.userHideable && hidden.contains(moduleId)) &&
        entry.dependencies.every(
          (id) => _resolves(id, honorHidden: honorHidden),
        );
  }

  void _checkDependencies() {
    final checked = <String>{};
    final path = <String>{};
    void visit(FeatureModule module) {
      if (checked.contains(module.id)) return;
      if (!path.add(module.id)) {
        throw FormatException('dependency cycle: ${path.join(' -> ')}');
      }
      for (final id in module.dependencies) {
        final dependency = _modules[id];
        if (dependency == null) {
          throw FormatException('${module.id}: unknown dependency $id');
        }
        // Otherwise a kill switch would reach it through the dependency.
        if (!module.killSwitchable && dependency.killSwitchable) {
          throw FormatException(
            '${module.id} is not kill-switchable but depends on $id',
          );
        }
        visit(dependency);
      }
      path.remove(module.id);
      checked.add(module.id);
    }

    _modules.values.forEach(visit);
  }
}
