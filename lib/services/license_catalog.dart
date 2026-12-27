import 'package:flutter/foundation.dart';

/// One bundled package and the verbatim notices Flutter registered for it.
class PackageLicense {
  final String name;
  final List<String> notices;
  final String spdx;

  const PackageLicense({
    required this.name,
    required this.notices,
    required this.spdx,
  });

  /// Combined notice text shown in the reader and copied to the clipboard.
  String get text => notices.join('\n\n');
}

/// Groups [LicenseRegistry] entries and filters them by search and SPDX.
class LicenseCatalog {
  LicenseCatalog._();

  static const otherSpdx = 'Other';

  /// Collects every entry from [licenses] into a package-sorted catalog.
  static Future<List<PackageLicense>> load(
    Stream<LicenseEntry> licenses,
  ) async {
    return fromEntries(await licenses.toList());
  }

  /// Groups [entries] by package name.
  static List<PackageLicense> fromEntries(Iterable<LicenseEntry> entries) {
    final noticesByPackage = <String, List<String>>{};
    for (final entry in entries) {
      final text = [
        for (final paragraph in entry.paragraphs) paragraph.text,
      ].join('\n\n');
      if (text.trim().isEmpty) continue;
      for (final package in entry.packages) {
        noticesByPackage.putIfAbsent(package, () => []).add(text);
      }
    }
    final packages = [
      for (final entry in noticesByPackage.entries)
        PackageLicense(
          name: entry.key,
          notices: entry.value,
          spdx: classifySpdx(entry.value.join('\n')),
        ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return packages;
  }

  /// Packages whose name, SPDX id, or notice text match [query] and [spdx].
  static List<PackageLicense> filter(
    List<PackageLicense> packages, {
    String query = '',
    String? spdx,
  }) {
    final needle = query.trim().toLowerCase();
    return [
      for (final package in packages)
        if ((spdx == null || package.spdx == spdx) &&
            (needle.isEmpty ||
                package.name.toLowerCase().contains(needle) ||
                package.spdx.toLowerCase().contains(needle) ||
                package.text.toLowerCase().contains(needle)))
          package,
    ];
  }

  /// SPDX ids present in [packages], with a package count for each id.
  static Map<String, int> spdxCounts(List<PackageLicense> packages) {
    final counts = <String, int>{};
    for (final package in packages) {
      counts[package.spdx] = (counts[package.spdx] ?? 0) + 1;
    }
    final keys = counts.keys.toList()..sort();
    return {for (final key in keys) key: counts[key]!};
  }

  /// Best-effort SPDX identifier for a verbatim license notice.
  static String classifySpdx(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('apache license') && lower.contains('version 2.0')) {
      return 'Apache-2.0';
    }
    if (lower.contains('permission is hereby granted, free of charge') ||
        lower.contains('mit license')) {
      return 'MIT';
    }
    if (lower.contains('redistribution and use in source and binary forms') &&
        lower.contains('neither the name')) {
      return 'BSD-3-Clause';
    }
    if (lower.contains('redistribution and use in source and binary forms')) {
      return 'BSD-2-Clause';
    }
    if (lower.contains('isc license')) return 'ISC';
    if (lower.contains('mozilla public license')) return 'MPL-2.0';
    if (lower.contains('gnu lesser general public license')) {
      return 'LGPL-2.1';
    }
    if (lower.contains('gnu general public license')) return 'GPL-3.0';
    return otherSpdx;
  }
}
