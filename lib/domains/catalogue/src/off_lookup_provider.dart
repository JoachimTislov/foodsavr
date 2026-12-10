/// The Open Food Facts lookup provider (ADR 0013, #766).
///
/// One implementation of the catalogue domain's pluggable regional lookup
/// (see `CatalogueLookupProvider`). It calls `package:openfoodfacts`
/// directly: the catalogue domain never depends on the legacy client, so the
/// provider can move with the domain and another country's provider plugs in
/// beside it under its own name.
library;

import 'dart:async';
import 'dart:io' show IOException;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:openfoodfacts/openfoodfacts.dart' as off;

import '../api.dart';
import '../../../contracts/ids.dart';

/// One fetch against Open Food Facts, injectable so unit tests never touch
/// the network.
typedef OffFetch = Future<off.ProductResultV3> Function(
  off.ProductQueryConfiguration,
);

/// One search against Open Food Facts.
typedef OffSearchFetch = Future<off.SearchResult> Function(
  off.ProductSearchQueryConfiguration,
);

/// The global-registry owner: entries a provider returns belong to everyone.
const _globalOwner = OwnerId('global');

/// The Open Food Facts regional lookup provider.
///
/// Lookups and searches time out honestly: an unreachable provider answers
/// [CatalogueLookupUnavailable] or [CatalogueSearchUnavailable] instead of
/// pretending the product is unknown.
@Named('openfoodfacts')
@LazySingleton(as: CatalogueLookupProvider)
class OpenFoodFactsLookupProvider implements CatalogueLookupProvider {
  OpenFoodFactsLookupProvider(this._logger)
    : _fetch = off.OpenFoodAPIClient.getProductV3,
      _search = _searchOpenFoodFacts,
      _timeout = defaultTimeout;

  /// A provider with injectable fetch callbacks, for unit tests.
  @visibleForTesting
  OpenFoodFactsLookupProvider.withFetch(
    this._logger, {
    required OffFetch fetch,
    OffSearchFetch search = _searchOpenFoodFacts,
    Duration timeout = defaultTimeout,
  }) : _fetch = fetch,
       _search = search,
       _timeout = timeout;

  static const defaultTimeout = Duration(seconds: 8);

  static const _languageCode = 'nb';

  static final _fields = [
    off.ProductField.BARCODE,
    off.ProductField.NAME,
    off.ProductField.BRANDS,
    off.ProductField.IMAGE_FRONT_URL,
    off.ProductField.LABELS_TAGS,
    off.ProductField.CATEGORIES_TAGS,
  ];

  final Logger _logger;
  final OffFetch _fetch;
  final OffSearchFetch _search;
  final Duration _timeout;

  @override
  String get id => 'openfoodfacts';

  @override
  Future<CatalogueLookupOutcome> lookupBarcode(String barcode) async {
    final code = barcode.trim();
    if (code.isEmpty) return const CatalogueLookupNotFound();
    final configuration = off.ProductQueryConfiguration(
      code,
      language: _language(languageCode: _languageCode),
      version: off.ProductQueryVersion.latestVersion,
      fields: _fields,
    );
    try {
      final result = await _fetch(configuration).timeout(_timeout);
      final product = result.product;
      final name = _blankToNull(product?.productName);
      if (result.status != off.ProductResultV3.statusSuccess ||
          product == null ||
          name == null ||
          _blankToNull(product.barcode) == null) {
        // A product without a name and a barcode cannot become a registry
        // entry, so Open Food Facts effectively does not know it.
        return const CatalogueLookupNotFound();
      }
      return CatalogueLookupFound(_entry(product, name));
    } on Object catch (error) {
      if (isOfflineError(error)) {
        _logger.w('Open Food Facts lookup unavailable: ${error.runtimeType}');
        return const CatalogueLookupUnavailable();
      }
      _logger.e('Open Food Facts lookup failed: ${error.runtimeType}');
      return const CatalogueLookupNotFound();
    }
  }

  @override
  Future<CatalogueSearchOutcome> search(String query) async {
    final terms = query.trim();
    if (terms.isEmpty) return const CatalogueSearchEmpty();
    final configuration = off.ProductSearchQueryConfiguration(
      parametersList: [
        off.SearchTerms(terms: [terms]),
        const off.PageSize(size: pageSize),
      ],
      language: _language(languageCode: _languageCode),
      version: off.ProductQueryVersion.latestVersion,
      fields: _fields,
    );
    try {
      final result = await _search(configuration).timeout(_timeout);
      final entries = <CatalogueEntry>[];
      for (final product in result.products ?? const <off.Product>[]) {
        final name = _blankToNull(product.productName);
        if (name == null || _blankToNull(product.barcode) == null) continue;
        entries.add(_entry(product, name));
      }
      if (entries.length > pageSize) {
        entries.removeRange(pageSize, entries.length);
      }
      return entries.isEmpty
          ? const CatalogueSearchEmpty()
          : CatalogueSearchFound(entries);
    } on Object catch (error) {
      if (isOfflineError(error) ||
          error is off.TooManyRequestsException ||
          error is off.HttpStatusException) {
        _logger.w('Open Food Facts search unavailable: ${error.runtimeType}');
        return const CatalogueSearchUnavailable();
      }
      _logger.e('Open Food Facts search failed: ${error.runtimeType}');
      return const CatalogueSearchEmpty();
    }
  }

  /// How many search results one page holds.
  static const pageSize = 8;

  CatalogueEntry _entry(off.Product product, String name) => CatalogueEntry(
    id: product.barcode!.trim(),
    ownerId: _globalOwner,
    name: name,
    barcode: _blankToNull(product.barcode),
    brand: _blankToNull(product.brands),
    imageUrl: _blankToNull(product.imageFrontUrl),
    tags: [...?product.labelsTags, ...?product.categoriesTags],
    source: id,
  );

  static String? _blankToNull(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  /// Whether [error] means the request never reached the server: an I/O
  /// failure, a timeout, or the HTTP client's connection errors.
  @visibleForTesting
  static bool isOfflineError(Object error) =>
      error is TimeoutException ||
      error is IOException ||
      error is http.ClientException;

  static Future<off.SearchResult> _searchOpenFoodFacts(
    off.ProductSearchQueryConfiguration configuration,
  ) => off.OpenFoodAPIClient.searchProducts(null, configuration);

  static off.OpenFoodFactsLanguage _language({required String languageCode}) =>
      switch (languageCode) {
        'nb' || 'no' => off.OpenFoodFactsLanguage.NORWEGIAN,
        _ => off.OpenFoodFactsLanguage.ENGLISH,
      };
}
