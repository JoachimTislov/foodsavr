import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/shared_catalog.dart';
import 'package:foodsavr/contracts/shared_catalog_command.dart';
import 'package:foodsavr/domains/catalogue/testing.dart';

void main() {
  late MemorySharedCatalogApi catalogue;

  setUp(() {
    catalogue = MemorySharedCatalogApi();
  });

  group('SharedCatalogApi seed and GTIN query', () {
    test('loads fixture seed and returns full provenance by GTIN', () async {
      final json =
          jsonDecode(
                File('assets/seed/shared_catalog_seed.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final records = (json['products'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map(SharedCatalogRecord.fromJson)
          .toList();

      final loaded = await catalogue.loadSeed(records);
      expect(loaded, records.length);

      final gtin = Gtin('7038010009457');
      final found = await catalogue.getByGtin(gtin);
      expect(found, isNotNull);
      expect(found!.gtin, gtin);
      expect(found.name, isNotEmpty);
      expect(found.provenance.sourceId, 'fixture');
      expect(found.provenance.confidence, 1.0);
      expect(found.provenance.license, 'internal-fixture');
      expect(found.netContent, 1000);
      expect(found.unit, 'ml');
    });

    test('upsert is idempotent on operationId and publishes events', () async {
      final record = SharedCatalogRecord(
        gtin: Gtin('4006381333931'),
        name: 'Fixture coffee',
        brand: 'Fixture Brand',
        provenance: const SharedCatalogProvenance(
          sourceId: 'fixture',
          confidence: 1.0,
        ),
      );
      final command = UpsertSharedCatalogCommand(
        operationId: const OperationId('op-1'),
        record: record,
        occurredAt: DateTime.utc(2026, 3, 17),
      );

      final first = await catalogue.upsert(command);
      final second = await catalogue.upsert(command);

      expect(first, isA<SharedCatalogUpserted>());
      expect((first as SharedCatalogUpserted).created, isTrue);
      expect(second, same(first));
      expect(catalogue.publishedEvents, hasLength(1));
      expect(
        catalogue.publishedEvents.single.record.gtin.value,
        '4006381333931',
      );
    });

    test('rejects records without usable provenance confidence', () async {
      final outcome = await catalogue.upsert(
        UpsertSharedCatalogCommand(
          operationId: const OperationId('bad'),
          record: SharedCatalogRecord(
            gtin: Gtin('7035620058468'),
            name: 'Bread',
            provenance: const SharedCatalogProvenance(
              sourceId: 'fixture',
              confidence: 1.5,
            ),
          ),
          occurredAt: DateTime.utc(2026, 3, 17),
        ),
      );
      expect(outcome, isA<SharedCatalogRejected>());
      expect(await catalogue.getByGtin(Gtin('7035620058468')), isNull);
    });

    test('list returns records sorted by GTIN', () async {
      await catalogue.loadSeed([
        SharedCatalogRecord(
          gtin: Gtin('7038010009457'),
          name: 'B',
          provenance: const SharedCatalogProvenance(
            sourceId: 'fixture',
            confidence: 1.0,
          ),
        ),
        SharedCatalogRecord(
          gtin: Gtin('4006381333931'),
          name: 'A',
          provenance: const SharedCatalogProvenance(
            sourceId: 'fixture',
            confidence: 1.0,
          ),
        ),
      ]);
      final listed = await catalogue.list();
      expect(listed.map((r) => r.gtin.value), [
        '4006381333931',
        '7038010009457',
      ]);
    });
  });

  group('Gtin and SharedCatalogRecord contracts', () {
    test('Gtin rejects non-standard lengths', () {
      expect(() => Gtin('123'), throwsFormatException);
      expect(() => Gtin('abc'), throwsFormatException);
    });

    test('record JSON round-trips with provenance', () {
      final record = SharedCatalogRecord(
        gtin: Gtin('7038010009457'),
        name: 'Fixture dairy drink',
        brand: 'Fixture Brand',
        category: 'Dairy drinks',
        netContent: 1000,
        unit: 'ml',
        provenance: SharedCatalogProvenance(
          sourceId: 'fixture',
          confidence: 1.0,
          license: 'internal-fixture',
          retrievedAt: DateTime.utc(2026, 3, 17),
        ),
      );
      expect(SharedCatalogRecord.fromJson(record.toJson()), record);
    });
  });
}
