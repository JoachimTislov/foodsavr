import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';

/// The owner most catalog tests act as.
const owner = OwnerId('owner-1');

/// One well-formed personal entry; only the named parts differ per test.
CatalogEntry entry(
  String id, {
  String name = 'Milk',
  String? barcode = '4006381333931',
  OwnerId ownerId = owner,
  DateTime? createdAt,
}) => CatalogEntry(
  id: id,
  ownerId: ownerId,
  name: name,
  barcode: barcode,
  brand: 'Tine',
  category: 'dairy',
  defaultShelfLifeDays: 7,
  unit: 'l',
  imageUrl: 'https://example.com/milk.png',
  source: 'manual',
  notes: 'full fat',
  tags: const ['organic', 'dairy'],
  createdAt: createdAt,
);

/// A scripted external provider.
FakeCatalogLookupProvider provider({
  Map<String, CatalogEntry> found = const {},
  bool unavailable = false,
}) => FakeCatalogLookupProvider(found: found, unavailable: unavailable);
