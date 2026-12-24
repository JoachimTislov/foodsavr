// The bundled app-mode catalog (#952): presentation modes for the Settings >
// Functionality picker. Pure Dart, so scripts can load it too. A mode selects
// which module UI surfaces are visible; it never gates module APIs (ADR 0008).
import 'package:yaml/yaml.dart';

/// The catalog: the spec registry itself, bundled as an asset.
const appModeCatalogAsset = 'specs/registries/app-modes.yaml';

/// Id of the mode that shows every UI surface; the default preference.
const appModeAll = 'all';

/// Preference value when [shownModuleUis] matches no bundled mode.
const appModeCustom = 'custom';

/// One bundled mode; [uiSurfaces] are feature-module ids whose UI the mode
/// shows. Dependencies of a visible module are not implicitly included.
class AppMode {
  final String id;
  final String description;
  final List<String> uiSurfaces;

  const AppMode({
    required this.id,
    required this.description,
    required this.uiSurfaces,
  });

  factory AppMode.fromYaml(Map<dynamic, dynamic> yaml) => AppMode(
    id: yaml['id'] as String,
    description: yaml['description'] as String,
    uiSurfaces: List<String>.from(yaml['uiSurfaces'] as List),
  );
}

/// The parsed app-mode catalog. Throws a [FormatException] for duplicate mode
/// ids or an empty surface list on a non-`all` mode.
class AppModeCatalog {
  final Map<String, AppMode> _modes;

  AppModeCatalog(Iterable<AppMode> modes) : _modes = _index(modes) {
    if (!_modes.containsKey(appModeAll)) {
      throw const FormatException('the catalog must define the `all` mode');
    }
    for (final mode in _modes.values) {
      if (mode.id != appModeAll && mode.uiSurfaces.isEmpty) {
        throw FormatException('${mode.id}: uiSurfaces must not be empty');
      }
    }
  }

  static Map<String, AppMode> _index(Iterable<AppMode> modes) {
    final index = <String, AppMode>{};
    for (final mode in modes) {
      if (index.containsKey(mode.id)) {
        throw FormatException('duplicate app mode id ${mode.id}');
      }
      index[mode.id] = mode;
    }
    return index;
  }

  factory AppModeCatalog.parse(String yaml) => AppModeCatalog([
    for (final entry in (loadYaml(yaml) as YamlMap)['modes'] as YamlList)
      AppMode.fromYaml(entry as YamlMap),
  ]);

  Iterable<AppMode> get modes => _modes.values;

  AppMode mode(String id) =>
      _modes[id] ?? (throw ArgumentError.value(id, 'id', 'unknown app mode'));

  bool has(String id) => _modes.containsKey(id);

  /// Module ids the catalog treats as UI surfaces. Other modules stay visible
  /// under every mode.
  Set<String> get uiSurfaces => {...mode(appModeAll).uiSurfaces};

  /// The bundled mode whose surface set equals [uiSurfaces], or null when the
  /// selection is custom.
  AppMode? matching(Set<String> uiSurfaces) {
    for (final mode in _modes.values) {
      if (mode.uiSurfaces.length == uiSurfaces.length &&
          uiSurfaces.containsAll(mode.uiSurfaces)) {
        return mode;
      }
    }
    return null;
  }
}
