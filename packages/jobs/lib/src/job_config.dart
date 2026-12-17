/// Declared job configurations owned by the jobs module (YAML).
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'job_id.dart';
import 'run_options.dart';

/// One named source inside a [JobConfig].
final class JobSourceConfig {
  const JobSourceConfig({
    required this.id,
    required this.kind,
    required this.license,
    this.path,
    this.notes,
    this.rateLimitPerMinute,
    this.honorRobotsTxt = true,
    this.honorTdmReservation = true,
    this.enabledByDefault = true,
    this.requiresApiKey,
  });

  factory JobSourceConfig.fromMap(Map<dynamic, dynamic> map) {
    return JobSourceConfig(
      id: (map['id'] as String).trim(),
      kind: (map['kind'] as String).trim(),
      license: (map['license'] as String).trim(),
      path: map['path'] as String?,
      notes: map['notes'] as String?,
      rateLimitPerMinute: map['rateLimitPerMinute'] as int?,
      honorRobotsTxt: map['honorRobotsTxt'] as bool? ?? true,
      honorTdmReservation: map['honorTdmReservation'] as bool? ?? true,
      enabledByDefault: map['enabledByDefault'] as bool? ?? true,
      requiresApiKey: map['requiresApiKey'] as String?,
    );
  }

  final String id;
  final String kind;
  final String license;
  final String? path;
  final String? notes;
  final int? rateLimitPerMinute;
  final bool honorRobotsTxt;
  final bool honorTdmReservation;
  final bool enabledByDefault;

  /// Env var name for the API key when required (e.g. `SERPAPI_API_KEY`).
  final String? requiresApiKey;
}

/// Market / category scope — groceries first, extensible.
final class JobScope {
  const JobScope({
    required this.market,
    this.categories = const ['grocery'],
  });

  factory JobScope.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) {
      return const JobScope(market: 'no', categories: ['grocery']);
    }
    final categoriesRaw = map['categories'];
    final categories = <String>[];
    if (categoriesRaw is Iterable) {
      for (final item in categoriesRaw) {
        final value = item.toString().trim();
        if (value.isNotEmpty) categories.add(value);
      }
    }
    return JobScope(
      market: (map['market'] as String? ?? 'no').trim(),
      categories: categories.isEmpty ? const ['grocery'] : categories,
    );
  }

  /// ISO market, e.g. `no`.
  final String market;

  /// Extensible product families; start with `grocery`.
  final List<String> categories;

  bool includesCategory(String category) =>
      categories.map((c) => c.toLowerCase()).contains(category.toLowerCase());
}

/// Schedule / period settings for system-triggered runs.
final class JobSchedule {
  const JobSchedule({
    this.runAs = 'system',
    this.period = JobPeriod.weekly,
    this.seedFrom,
  });

  factory JobSchedule.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) return const JobSchedule();
    final periodRaw = map['period'] as String?;
    return JobSchedule(
      runAs: (map['runAs'] as String? ?? 'system').trim(),
      period: periodRaw == null
          ? JobPeriod.weekly
          : JobPeriod.parse(periodRaw),
      seedFrom: map['seedFrom'] as String?,
    );
  }

  /// `system` or `system_on_behalf_of_user`.
  final String runAs;

  final JobPeriod period;

  /// SQL table to seed from (e.g. `shared_catalog_facts` for discounts).
  final String? seedFrom;

  bool get isOnBehalfOfUser => runAs == 'system_on_behalf_of_user';
}

/// A checked-in job declaration owned by this module.
final class JobConfig {
  const JobConfig({
    required this.id,
    required this.domain,
    required this.kind,
    required this.description,
    required this.sources,
    required this.scope,
    required this.schedule,
    this.filters = const {},
    this.legal = const [],
    this.enabled = true,
  });

  factory JobConfig.fromYaml(String yamlText) {
    final doc = loadYaml(yamlText);
    if (doc is! YamlMap) {
      throw const FormatException('job config root must be a mapping');
    }
    final map = Map<dynamic, dynamic>.from(doc);
    final sourcesRaw = map['sources'];
    if (sourcesRaw is! YamlList && sourcesRaw is! List) {
      throw const FormatException('sources must be a list');
    }
    final sources = <JobSourceConfig>[
      for (final item in sourcesRaw as Iterable)
        JobSourceConfig.fromMap(Map<dynamic, dynamic>.from(item as Map)),
    ];
    final filtersRaw = map['filters'];
    final filters = <String, Object?>{};
    if (filtersRaw is YamlMap || filtersRaw is Map) {
      for (final entry
          in Map<dynamic, dynamic>.from(filtersRaw as Map).entries) {
        filters[entry.key.toString()] = entry.value;
      }
    }
    final legalRaw = map['legal'];
    final legal = <String>[];
    if (legalRaw is YamlList || legalRaw is List) {
      for (final item in legalRaw as Iterable) {
        legal.add(item.toString());
      }
    }
    final id = JobId.parse(map['id'] as String);
    final domain = (map['domain'] as String).trim();
    final kind = (map['kind'] as String).trim();
    if (domain.isEmpty || kind.isEmpty) {
      throw const FormatException('domain and kind are required');
    }
    final scopeRaw = map['scope'];
    final scheduleRaw = map['schedule'];
    return JobConfig(
      id: id,
      domain: domain,
      kind: kind,
      description: (map['description'] as String? ?? '').trim(),
      sources: sources,
      scope: JobScope.fromMap(
        scopeRaw is Map ? Map<dynamic, dynamic>.from(scopeRaw) : null,
      ),
      schedule: JobSchedule.fromMap(
        scheduleRaw is Map ? Map<dynamic, dynamic>.from(scheduleRaw) : null,
      ),
      filters: filters,
      legal: legal,
      enabled: map['enabled'] as bool? ?? true,
    );
  }

  final JobId id;
  final String domain;
  final String kind;
  final String description;
  final List<JobSourceConfig> sources;
  final JobScope scope;
  final JobSchedule schedule;
  final Map<String, Object?> filters;
  final List<String> legal;
  final bool enabled;

  JobSourceConfig? sourceById(String sourceId) {
    for (final source in sources) {
      if (source.id == sourceId) return source;
    }
    return null;
  }
}

/// Loads every job YAML under `config/`. Ownership stays in the jobs module.
final class JobConfigRegistry {
  JobConfigRegistry(this.configs);

  factory JobConfigRegistry.loadDirectory(String configDir) {
    final dir = Directory(configDir);
    if (!dir.existsSync()) {
      throw StateError('config directory missing: $configDir');
    }
    final configs = <String, JobConfig>{};
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.yaml') || f.path.endsWith('.yml'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final config = JobConfig.fromYaml(file.readAsStringSync());
      configs[config.id.value] = config;
    }
    return JobConfigRegistry(configs);
  }

  factory JobConfigRegistry.loadPackageDefaults({String? packageRoot}) {
    final root = packageRoot ?? _guessPackageRoot();
    return JobConfigRegistry.loadDirectory(p.join(root, 'config'));
  }

  final Map<String, JobConfig> configs;

  JobConfig require(JobId jobId) {
    final config = configs[jobId.value];
    if (config == null) {
      throw ArgumentError.value(
        jobId.value,
        'jobId',
        'unknown job; known: ${configs.keys.join(', ')}',
      );
    }
    return config;
  }

  List<JobConfig> forDomain(String domainId) => [
        for (final config in configs.values)
          if (config.domain == domainId) config,
      ];

  static String _guessPackageRoot() {
    final candidates = [
      Directory.current.path,
      p.join(Directory.current.path, 'packages', 'jobs'),
    ];
    for (final candidate in candidates) {
      if (File(p.join(candidate, 'pubspec.yaml')).existsSync() &&
          Directory(p.join(candidate, 'config')).existsSync()) {
        return candidate;
      }
    }
    final fromBin = p.normalize(p.join(Directory.current.path, '..'));
    if (File(p.join(fromBin, 'pubspec.yaml')).existsSync()) {
      return fromBin;
    }
    return Directory.current.path;
  }
}
