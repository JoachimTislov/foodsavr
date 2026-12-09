import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../scripts/ci/check_shape_sync.dart';

void main() {
  final registry = File('specs/registries/domains.yaml').readAsStringSync();
  final schema = File(domainsRegistrySchema).readAsStringSync();
  final labels = File(labelsConfig).readAsStringSync();

  test('the bundled domain registry validates against its schema', () {
    expect(domainsRegistryErrors(registry, schema, labels), isEmpty);
  });

  test('a registry that breaks the schema is reported', () {
    final broken = registry.replaceFirst('status: spec-ahead', 'status: x');

    expect(domainsRegistryErrors(broken, schema, labels), isNotEmpty);
  });

  test('a collection path outside an owner is reported', () {
    final broken = registry.replaceFirst(
      'owners/{ownerId}/history',
      'owners/{ownerId}/historyEvents',
    );

    expect(domainsRegistryErrors(broken, schema, labels), isNotEmpty);
  });

  test('a cyclic domain dependency graph is reported', () {
    final cyclic = registry.replaceFirst(
      'dependencies: []\n    status: spec-ahead\n  - id: inventory',
      'dependencies: [inventory]\n    status: spec-ahead\n  - id: inventory',
    );
    expect(cyclic, isNot(registry));

    expect(
      domainsRegistryErrors(cyclic, schema, labels),
      contains(contains('domain dependency cycle')),
    );
  });

  test('a dependency on a domain outside the registry is reported', () {
    final unknown = registry.replaceFirst(
      'dependencies: [catalogue, inventory, history]',
      'dependencies: [catalogue, inventory, orders]',
    );

    expect(domainsRegistryErrors(unknown, schema, labels), isNotEmpty);
  });

  test('domain labels must match the labels config in both directions', () {
    final missing = labels.replaceFirst(
      '"name": "domain/insights",',
      '"name": "domain/retired",',
    );

    expect(
      domainsRegistryErrors(registry, schema, missing),
      containsAll([
        contains('domain label missing from $labelsConfig: domain/insights'),
        contains(
          'label in $labelsConfig is not a registered domain: domain/retired',
        ),
      ]),
    );
  });
}
