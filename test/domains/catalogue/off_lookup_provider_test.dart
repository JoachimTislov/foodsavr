import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:openfoodfacts/openfoodfacts.dart' as off;

import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalogue/api.dart';
import 'package:foodsavr/domains/catalogue/src/off_lookup_provider.dart';

/// A well-formed Open Food Facts product.
off.Product offProduct({
  String barcode = '4006381333931',
  String name = 'Milk',
  String? brands = 'Tine',
}) => off.Product(
  barcode: barcode,
  productName: name,
  brands: brands,
  imageFrontUrl: 'https://example.com/milk.png',
  labelsTags: const ['en:organic'],
  categoriesTags: const ['en:dairies'],
);

/// A successful single-product answer.
off.ProductResultV3 offResult([off.Product? product]) => off.ProductResultV3()
  ..status = off.ProductResultV3.statusSuccess
  ..product = product ?? offProduct();

/// A successful search answer over [products].
off.SearchResult offSearch(Iterable<off.Product> products) => off.SearchResult(
  page: 1,
  pageSize: 8,
  count: products.length,
  products: products.toList(),
);

OpenFoodFactsLookupProvider providerFor({
  required Future<off.ProductResultV3> Function() fetch,
  Future<off.SearchResult> Function()? search,
}) => OpenFoodFactsLookupProvider.withFetch(
  Logger(),
  fetch: (configuration) => fetch(),
  search: search == null
      ? (_) => throw UnimplementedError()
      : (configuration) => search(),
  timeout: const Duration(seconds: 8),
);

void main() {
  test('a known barcode maps to a global-owner entry', () async {
    final provider = providerFor(fetch: () async => offResult());

    final outcome = await provider.lookupBarcode('4006381333931');

    expect(outcome, isA<CatalogueLookupFound>());
    final entry = (outcome as CatalogueLookupFound).entry;
    expect(entry.id, '4006381333931');
    expect(entry.ownerId, const OwnerId('global'));
    expect(entry.name, 'Milk');
    expect(entry.barcode, '4006381333931');
    expect(entry.brand, 'Tine');
    expect(entry.imageUrl, 'https://example.com/milk.png');
    expect(entry.tags, ['en:organic', 'en:dairies']);
    expect(entry.source, 'openfoodfacts');
  });

  test('a failed status is an honest not found', () async {
    final provider = providerFor(
      fetch: () async =>
          (off.ProductResultV3()..status = off.ProductResultV3.statusFailure),
    );

    expect(
      await provider.lookupBarcode('4006381333931'),
      isA<CatalogueLookupNotFound>(),
    );
  });

  test('a product without a name or barcode cannot be told apart', () async {
    final nameless = providerFor(
      fetch: () async => offResult(off.Product(barcode: '4006381333931')),
    );
    final codeless = providerFor(
      fetch: () async => offResult(off.Product(productName: 'Milk')),
    );

    expect(
      await nameless.lookupBarcode('4006381333931'),
      isA<CatalogueLookupNotFound>(),
    );
    expect(
      await codeless.lookupBarcode('4006381333931'),
      isA<CatalogueLookupNotFound>(),
    );
  });

  test('an unreachable lookup is unavailable, not unknown', () async {
    final provider = providerFor(
      fetch: () async => throw TimeoutException('offline'),
    );

    expect(
      await provider.lookupBarcode('4006381333931'),
      isA<CatalogueLookupUnavailable>(),
    );
  });

  test('a blank barcode never leaves the device', () async {
    final provider = providerFor(
      fetch: () async => throw StateError('should not be called'),
    );

    expect(await provider.lookupBarcode('  '), isA<CatalogueLookupNotFound>());
  });

  test('a search maps every resolvable product', () async {
    final provider = providerFor(
      fetch: () async => throw UnimplementedError(),
      search: () async => offSearch([
        offProduct(),
        offProduct(barcode: '7044410000000', name: 'Juice'),
      ]),
    );

    final outcome = await provider.search('milk');

    expect(outcome, isA<CatalogueSearchFound>());
    final entries = (outcome as CatalogueSearchFound).entries;
    expect(entries.map((entry) => entry.name), ['Milk', 'Juice']);
  });

  test('an empty answer is an honest empty search', () async {
    final provider = providerFor(
      fetch: () async => throw UnimplementedError(),
      search: () async => offSearch(const []),
    );

    expect(await provider.search('nothing'), isA<CatalogueSearchEmpty>());
  });

  test('an unreachable search is unavailable', () async {
    final provider = providerFor(
      fetch: () async => throw UnimplementedError(),
      search: () async => throw http.ClientException('offline'),
    );

    expect(await provider.search('milk'), isA<CatalogueSearchUnavailable>());
  });

  test('a blank query is an empty search without a request', () async {
    final provider = providerFor(
      fetch: () async => throw UnimplementedError(),
      search: () => throw StateError('should not be called'),
    );

    expect(await provider.search('  '), isA<CatalogueSearchEmpty>());
  });
}
