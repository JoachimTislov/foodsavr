// The bundled feature-module catalog (ADR 0008). Pure Dart, so that
// scripts/ci/check_shape_sync.dart can load it too.
import 'package:yaml/yaml.dart';

/// The catalog: the spec registry itself, bundled as an asset.
const featureModuleCatalogAsset = 'specs/registries/feature-modules.yaml';

/// Ids of the modules whose entry points ask the registry.
abstract final class FeatureModuleIds {
  static const inventory = 'inventory';
  static const barcodeScan = 'barcodeScan';
  static const receiptScan = 'receiptScan';
  static const expiryTracking = 'expiryTracking';

  static const wired = [inventory, barcodeScan, receiptScan, expiryTracking];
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
    status: yaml['status'] as String,
    anchor: yaml['anchor'] as String?,
    issues: List<String>.from(yaml['issues'] as List? ?? const []),
  );

  bool get isBuilt => status == 'built';
}

/// The seam every feature entry point asks before offering a module.
class FeatureModuleRegistry {
  final Map<String, FeatureModule> _modules = {};

  /// The remote step: whether the Remote Config parameter leaves its module on.
  final bool Function(String key) _remoteEnabled;

  /// Throws a [FormatException] for a catalog whose ids, Remote Config keys or
  /// dependencies are inconsistent.
  FeatureModuleRegistry(
    Iterable<FeatureModule> modules, {
    bool Function(String key) remoteEnabled = _allOn,
  }) : _remoteEnabled = remoteEnabled {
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

  factory FeatureModuleRegistry.parse(
    String catalog, {
    bool Function(String key) remoteEnabled = _allOn,
  }) => FeatureModuleRegistry([
    for (final entry in (loadYaml(catalog) as YamlMap)['modules'] as YamlList)
      FeatureModule.fromYaml(entry as YamlMap),
  ], remoteEnabled: remoteEnabled);

  static bool _allOn(String key) => true;

  FeatureModule module(String id) =>
      _modules[id] ??
      (throw ArgumentError.value(id, 'id', 'unknown feature module'));

  /// True when the module and everything it depends on is built and not
  /// switched off. A module that is not kill-switchable skips only the
  /// remote step (ADR 0008); it still has to be built.
  bool isEnabled(String moduleId) {
    final entry = module(moduleId);
    final built = entry.isBuilt && entry.dependencies.every(isEnabled);
    if (!entry.killSwitchable) return built;
    return built && _remoteEnabled(entry.remoteConfigKey!);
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
