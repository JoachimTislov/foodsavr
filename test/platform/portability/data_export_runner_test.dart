import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/portability.dart';
import 'package:foodsavr/platform/portability/data_export_runner.dart';

const u1 = OwnerId('u1');

class _Section implements ExportContributor {
  const _Section(this.domain, this.data);

  final String domain;
  final Map<String, dynamic> data;

  @override
  Future<ExportSection> export(OwnerId ownerId) async =>
      ExportSection(domain: domain, data: {...data, 'ownerId': ownerId.value});
}

DataExportRunner runner(List<ExportContributor> contributors) =>
    DataExportRunner(
      contributors: () => contributors,
      clock: Clock(() => DateTime.utc(2026, 12, 10, 9)),
    );

void main() {
  test('merges every section in sorted domain order', () async {
    final bundle = await runner([
      const _Section('shopping_lists', {'entries': 3}),
      const _Section('inventory', {'entries': 1}),
      const _Section('catalogue', {'entries': 2}),
    ]).exportOwner(u1);

    // The map iterates in sorted domain order, so serialization is
    // deterministic however the contributors were registered.
    expect(bundle.sections.keys.toList(), [
      'catalogue',
      'inventory',
      'shopping_lists',
    ]);
    expect(bundle.sections['inventory'], {'entries': 1, 'ownerId': 'u1'});
    expect(bundle.ownerId, u1);
    expect(bundle.exportedAt, DateTime.utc(2026, 12, 10, 9));
  });

  test('serializes to JSON with the owner, time and sections', () async {
    final bundle = await runner([
      const _Section('inventory', {'entries': 1}),
    ]).exportOwner(u1);

    expect(bundle.toJson(), {
      'ownerId': 'u1',
      'exportedAt': '2026-12-10T09:00:00.000Z',
      'sections': {
        'inventory': {'entries': 1, 'ownerId': 'u1'},
      },
    });
  });

  test('exports cleanly when no domain contributes anything', () async {
    final bundle = await runner([]).exportOwner(u1);

    expect(bundle.sections, isEmpty);
    expect(bundle.toJson()['sections'], isEmpty);
  });

  test('fails loudly when two contributors claim one domain', () async {
    await expectLater(
      runner([
        const _Section('inventory', {'entries': 1}),
        const _Section('inventory', {'entries': 2}),
      ]).exportOwner(u1),
      throwsStateError,
    );
  });

  test('resolves the contributors lazily, on every export', () async {
    var resolved = 0;
    final bundle = DataExportRunner(
      contributors: () {
        resolved++;
        return [
          const _Section('inventory', {'entries': 1}),
        ];
      },
      clock: Clock(() => DateTime.utc(2026, 12, 10, 9)),
    );

    expect(resolved, 0);
    await bundle.exportOwner(u1);
    await bundle.exportOwner(u1);
    expect(resolved, 2);
  });
}
