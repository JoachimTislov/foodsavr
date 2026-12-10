import 'dart:math';

import 'package:clock/clock.dart';
import 'package:core/core.dart' show IngestionSource, ObservedShelfLife;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:foodsavr/interfaces/i_validator.dart';
import 'package:foodsavr/validation/validation_error.dart';

import '../constants/preferences_config.dart';
import '../domains/intake/api.dart';
import '../models/collection_model.dart';
import '../models/inventory_command.dart';
import '../models/product_model.dart';
import '../interfaces/i_product_repository.dart';
import '../utils/shelf_life.dart';
import 'barcode_lookup_queue.dart';
import 'ingestion_pipeline.dart';
import 'receipt_barcode_mapping.dart';
import 'open_food_facts_client.dart';

/// The receipt line no longer matches what the caller selected.
class ReceiptLineChanged extends StateError {
  ReceiptLineChanged() : super('Receipt line changed');
}

@lazySingleton
class ProductService {
  static const _cacheTtl = Duration(minutes: 2);

  final IProductRepository _productRepository;
  final IValidator<Product> _productValidator;
  final ShelfLifeService _shelfLifeService;
  final Logger _logger;
  final OpenFoodFactsClient _offClient;
  final BarcodeLookupQueue _lookupQueue;
  final Clock _clock;
  final IngestionPipeline _pipeline;

  final Map<String, (DateTime, List<Product>)> _productsCache = {};
  final Map<String, int> _fetchSequence = {};
  final Map<String, Future<List<Product>>> _pendingFetches = {};
  int _cacheGeneration = 0;

  ProductService(
    this._productRepository,
    this._productValidator,
    this._shelfLifeService,
    this._logger, {
    OpenFoodFactsClient? offClient,
    BarcodeLookupQueue? lookupQueue,
    Clock? clock,
    IngestionPipeline? pipeline,
    IntakeReceiptLineTracker? receiptLines,
  }) : _offClient = offClient ?? OpenFoodFactsClient(_logger),
       _lookupQueue = lookupQueue ?? BarcodeLookupQueue.memory(),
       _clock = clock ?? const Clock(),
       _pipeline = pipeline ?? IngestionPipeline(),
       _receiptLines = receiptLines;

  /// The session-only open receipt lines (S4): the tracker the batch expiry
  /// flow matches a scanned barcode against. Null only where a caller wired
  /// no tracking at all.
  final IntakeReceiptLineTracker? _receiptLines;

  /// Call after writing products past this service.
  void invalidateCache() {
    _productsCache.clear();
    _pendingFetches.clear();
    _cacheGeneration++;
  }

  /// [barcode] as scanned products store it: padded to 13 characters.
  static String normalizeBarcode(String barcode) {
    var normalized = barcode.trim();
    if (normalized.length < 13) {
      normalized = normalized.padLeft(13, '0');
    }
    return normalized;
  }

  static Product? _findByBarcode(List<Product> products, String barcode) {
    final normalized = normalizeBarcode(barcode);
    return products
        .where((p) => p.barcode == normalized || p.barcode == barcode)
        .firstOrNull;
  }

  static bool isStoreBarcode(String barcode) =>
      RegExp(r'^2[0-9][0-9]{11}$').hasMatch(barcode);

  /// The last positive preview, handed to the add that follows it.
  (String, OffFound)? _previewed;

  /// Looks up [barcode] without saving anything. Open Food Facts is searched
  /// for similar products when neither the user nor it knows the barcode.
  Future<ProductLookupResult> lookupByBarcode({
    required String? userId,
    required String barcode,
    String languageCode = 'nb',
  }) async {
    final normalized = normalizeBarcode(barcode);
    if (userId != null &&
        _findByBarcode(await getProducts(userId), barcode.trim()) != null) {
      return const ProductLookupResult(owned: true);
    }
    if (isStoreBarcode(normalized)) return const ProductLookupResult();
    final lookup = await _offClient.lookup(
      normalized,
      languageCode: languageCode,
    );
    switch (lookup) {
      case OffFound(:final product):
        _previewed = (normalized, lookup);
        return ProductLookupResult(candidates: [product], exact: true);
      case OffOffline():
        return const ProductLookupResult(offline: true);
      case OffNotFound():
        return searchCatalog(barcode.trim(), languageCode: languageCode);
    }
  }

  /// Searches Open Food Facts by name, brand or partial text.
  Future<ProductLookupResult> searchCatalog(
    String query, {
    String languageCode = 'nb',
  }) async => switch (await _offClient.searchProducts(
    query,
    languageCode: languageCode,
  )) {
    OffSearchFound(:final products) => ProductLookupResult(
      candidates: products,
    ),
    OffSearchEmpty() => const ProductLookupResult(),
    OffSearchOffline() => const ProductLookupResult(offline: true),
  };

  /// The app category that Open Food Facts [tags] point to, or null.
  static String? categoryForTags(List<String> tags) {
    const markers = {
      'dairy': ['dairies', 'milks', 'cheeses', 'yogurts', 'eggs'],
      'bakery': ['breads', 'pastries', 'bakery'],
      'vegetables': ['vegetables', 'salads'],
      'fruits': ['fruits'],
      'pantry': [
        'canned-foods',
        'pastas',
        'rices',
        'cereals',
        'condiments',
        'sauces',
        'dried-products',
      ],
    };
    // Open Food Facts lists tags from broad to specific, and broad ones such
    // as "fruits-and-vegetables-based-foods" name more than one category.
    for (final tag in tags.reversed) {
      final name = tag.split(':').last.toLowerCase();
      for (final entry in markers.entries) {
        if (entry.value.any(
          (marker) => name == marker || name.endsWith('-$marker'),
        )) {
          return entry.key;
        }
      }
    }
    return null;
  }

  Future<ScanAddProductResult> addOrIncrementByBarcode({
    required String userId,
    required String barcode,
    String languageCode = 'nb',

    /// A date read from a GS1 code. Stored as confirmed, in place of the
    /// shelf-life guess this method otherwise makes.
    DateTime? confirmedExpiry,
  }) async {
    _logger.i('addOrIncrementByBarcode: processing barcode for user $userId');
    final trimmedBarcode = barcode.trim();
    if (trimmedBarcode.isEmpty) {
      throw ArgumentError('Barcode cannot be empty');
    }

    final normalizedBarcode = normalizeBarcode(trimmedBarcode);
    final registeredAt = _clock.now();

    // A scan is matched through the shared ingestion pipeline (#192): only
    // an accepted barcode match is treated as the user's product.
    final owned = await _productRepository.getProducts(userId);
    final scan = _pipeline.ingestBarcode(
      barcode: trimmedBarcode,
      catalog: IngestionPipeline.catalogFromProducts(
        owned,
        receiptLines: _receiptLines,
      ),
      registeredAt: registeredAt,
    );
    final matchedId = scan.isAccepted ? scan.match.product?.id : null;
    final existingProduct = matchedId == null
        ? null
        : owned.where((p) => p.id == matchedId).firstOrNull;

    if (existingProduct != null) {
      _logger.i('Barcode matched existing product: ${existingProduct.name}');

      if (confirmedExpiry != null) {
        final updated = existingProduct.withExpiry(
          confirmedExpiry,
          registeredAt: registeredAt,
        );
        _validateOrThrow(updated);
        await _productRepository.update(updated);
        invalidateCache();
        return ScanAddProductResult(product: updated, matchedExisting: true);
      }

      final observed = existingProduct.observedShelfLifeDays;
      final estimatedExpiry = observed == null
          ? _shelfLifeService.estimateExpiration(
              existingProduct,
              addedDate: registeredAt,
            )
          : ObservedShelfLife.expiryDate(registeredAt, observed);
      final updatedProduct = estimatedExpiry == null
          ? existingProduct.copyWith(
              nonExpiringQuantity: existingProduct.nonExpiringQuantity + 1,
            )
          : existingProduct.withExpiry(
              estimatedExpiry,
              estimated: true,
              fromHistory: observed != null,
              registeredAt: registeredAt,
            );
      _validateOrThrow(updatedProduct);
      await _productRepository.update(updatedProduct);
      invalidateCache();
      return ScanAddProductResult(
        product: updatedProduct,
        matchedExisting: true,
        estimatedExpiryDays:
            observed ?? estimatedExpiry?.difference(registeredAt).inDays,
      );
    }

    final previewed = _previewed;
    _previewed = null;
    final lookup = isStoreBarcode(normalizedBarcode)
        ? const OffNotFound()
        : previewed != null && previewed.$1 == normalizedBarcode
        ? previewed.$2
        : await _offClient.lookup(
            normalizedBarcode,
            languageCode: languageCode,
          );
    switch (lookup) {
      case OffFound(product: final data):
        // The exact lookup is evaluated by the pipeline, which infers the
        // shelf life from the product's tags, then its name.
        final evaluated = _pipeline.ingestBarcode(
          barcode: normalizedBarcode,
          exactMatch: CatalogProduct(
            id: normalizedBarcode,
            name: data.name ?? normalizedBarcode,
            barcode: normalizedBarcode,
          ),
          registeredAt: registeredAt,
          metadata: IngestionMetadata(
            sourceId: 'barcode',
            tags: data.tags,
            imageUrl: data.imageUrl,
          ),
        );
        final shelfLifeDays = evaluated.shelfLifeDays;
        final estimatedExpiry =
            confirmedExpiry ??
            (shelfLifeDays == null
                ? null
                : registeredAt.add(Duration(days: shelfLifeDays)));
        final newProduct = Product(
          id: '',
          name: data.name ?? normalizedBarcode,
          description: '',
          userId: userId,
          nonExpiringQuantity: estimatedExpiry == null ? 1 : 0,
          barcode: normalizedBarcode,
          imageUrl: data.imageUrl,
          tags: data.tags,
          source: IngestionSource.barcode,
          expiries: estimatedExpiry != null
              ? [
                  ExpiryEntry(
                    quantity: 1,
                    expirationDate: estimatedExpiry,
                    estimated: confirmedExpiry == null,
                    registeredAt: registeredAt,
                  ),
                ]
              : [],
        );

        _validateOrThrow(newProduct);
        final addedProduct = await _productRepository.add(newProduct);
        invalidateCache();
        _logger.i('Created new product from OFF API: $normalizedBarcode');
        return ScanAddProductResult(
          product: addedProduct,
          matchedExisting: false,
          // A date from the code is not an assumption about shelf life.
          estimatedExpiryDays: confirmedExpiry != null
              ? null
              : estimatedExpiry?.difference(registeredAt).inDays,
        );
      case OffOffline():
        // Save the barcode now and look it up once the connection returns.
        final placeholder = Product(
          id: '',
          name: normalizedBarcode,
          description: '',
          userId: userId,
          nonExpiringQuantity: confirmedExpiry == null ? 1 : 0,
          barcode: normalizedBarcode,
          source: IngestionSource.barcode,
          expiries: [
            if (confirmedExpiry != null)
              ExpiryEntry(
                quantity: 1,
                expirationDate: confirmedExpiry,
                registeredAt: registeredAt,
              ),
          ],
        );
        _validateOrThrow(placeholder);
        final saved = await _productRepository.add(placeholder);
        invalidateCache();
        await _lookupQueue.enqueue(
          QueuedBarcodeLookup(
            productId: saved.id,
            barcode: normalizedBarcode,
            languageCode: languageCode,
          ),
        );
        _logger.i('Offline: queued lookup for barcode $normalizedBarcode');
        return ScanAddProductResult(
          product: saved,
          matchedExisting: false,
          offline: true,
        );
      case OffNotFound():
        // Return an unsaved draft to prefill the manual-entry form; its empty
        // id is assigned by the repository on save.
        _logger.i('Barcode not found on OFF API: $normalizedBarcode');
        return ScanAddProductResult(
          product: Product(
            id: '',
            name: '',
            description: '',
            userId: userId,
            nonExpiringQuantity: confirmedExpiry == null ? 1 : 0,
            barcode: normalizedBarcode,
            source: IngestionSource.barcode,
            expiries: [
              if (confirmedExpiry != null)
                ExpiryEntry(
                  quantity: 1,
                  expirationDate: confirmedExpiry,
                  registeredAt: registeredAt,
                ),
            ],
          ),
          matchedExisting: false,
          notFound: true,
        );
    }
  }

  Future<int>? _replay;

  /// Looks up barcodes queued while offline and fills in their placeholder
  /// products. Stops at the first lookup that is still offline; returns the
  /// number of products updated. Concurrent calls share one run.
  Future<int> replayQueuedLookups() =>
      _replay ??= _replayQueuedLookups().whenComplete(() => _replay = null);

  Future<int> _replayQueuedLookups() async {
    var resolved = 0;
    for (final entry in _lookupQueue.entries) {
      final lookup = await _offClient.lookup(
        entry.barcode,
        languageCode: entry.languageCode,
      );
      if (lookup is OffOffline) break;
      if (lookup case OffFound(product: final data)) {
        try {
          final current = await _productRepository.get(entry.productId);
          // Skip a placeholder that was deleted or edited in the meantime.
          if (current != null && current.name == entry.barcode) {
            final updated = current.copyWith(
              name: data.name ?? current.name,
              imageUrl: data.imageUrl ?? current.imageUrl,
              tags: {...current.tags, ...data.tags}.toList(),
            );
            _validateOrThrow(updated);
            await _productRepository.update(updated);
            invalidateCache();
            resolved++;
          }
        } catch (error, stack) {
          _logger.w(
            'Failed to update queued product ${entry.productId}',
            error: error,
            stackTrace: stack,
          );
        }
      }
      await _lookupQueue.remove(entry);
    }
    if (resolved > 0) _logger.i('Resolved $resolved queued barcode lookups.');
    return resolved;
  }

  /// Fetches all products for a specific user
  /// Returns empty list if userId is null (no user logged in)
  Future<List<Product>> getProducts(
    String? userId, {
    bool forceRefresh = false,
  }) async {
    if (userId == null) {
      _logger.w('No user logged in, returning empty product list.');
      return [];
    }

    final cached = _productsCache[userId];
    if (!forceRefresh && cached != null) {
      final (fetchedAt, products) = cached;
      if (_clock.now().difference(fetchedAt) < _cacheTtl) {
        _logger.i('Returning cached products for user: $userId');
        return List.of(products);
      }
      _productsCache.remove(userId);
    }
    if (!forceRefresh) {
      // Concurrent callers (the dashboard loads its expired and expiring-soon
      // lists together) share one repository query.
      final pending = _pendingFetches[userId];
      if (pending != null) {
        _logger.i('Joining in-flight product fetch for user: $userId');
        return List.of(await pending);
      }
    }
    final fetch = _fetchProducts(userId);
    _pendingFetches[userId] = fetch;
    try {
      return List.of(await fetch);
    } finally {
      if (identical(_pendingFetches[userId], fetch)) {
        _pendingFetches.remove(userId);
      }
    }
  }

  Future<List<Product>> _fetchProducts(String userId) async {
    final sequence = (_fetchSequence[userId] ?? 0) + 1;
    _fetchSequence[userId] = sequence;
    _logger.i('Fetching products for user: $userId');
    final generation = _cacheGeneration;
    try {
      var products = await _productRepository.getProducts(userId);
      if (generation != _cacheGeneration) {
        _logger.i('Cache invalidated during fetch, retrying for user: $userId');
        products = await _productRepository.getProducts(userId);
      }
      if (sequence == _fetchSequence[userId]) {
        _productsCache[userId] = (_clock.now(), List.of(products));
      }
      _logger.i('Successfully fetched ${products.length} products for user.');
      return products;
    } catch (e) {
      _logger.e('Error fetching user products: $e');
      rethrow;
    }
  }

  /// Fetches personal registry products for a specific user.
  Future<List<Product>> getPersonalProducts(String? userId) async {
    if (userId == null) {
      _logger.w('No user logged in, returning empty personal product list.');
      return [];
    }

    _logger.i('Fetching personal registry products for user: $userId');
    try {
      final products = await _productRepository.getPersonalProducts(userId);
      _logger.i(
        'Successfully fetched ${products.length} personal registry products for user.',
      );
      return products;
    } catch (e) {
      _logger.e('Error fetching personal registry products: $e');
      rethrow;
    }
  }

  /// Returns products for [userId] that expire today or within
  /// [expiringSoonDays] days.
  Future<List<Product>> getExpiringSoon(
    String? userId, {
    int expiringSoonDays = PreferencesConfig.defaultExpiringSoonDays,
  }) async {
    final products = await getProducts(userId);
    final now = _clock.now();
    final upcoming = [
      for (final product in products)
        if (product.daysUntilFirstExpiry(expired: false, now: now)
            case final int days when days == 0 || days <= expiringSoonDays)
          (product: product, days: days),
    ]..sort((a, b) => a.days.compareTo(b.days));
    return [for (final entry in upcoming) entry.product];
  }

  /// Returns products for [userId] with at least one expired quantity, oldest
  /// expiry first.
  Future<List<Product>> getExpired(String? userId) async {
    final products = await getProducts(userId);
    final now = _clock.now();
    final expired = [
      for (final product in products)
        if (product.daysUntilFirstExpiry(expired: true, now: now)
            case final int days)
          (product: product, days: days),
    ]..sort((a, b) => a.days.compareTo(b.days));
    return [for (final entry in expired) entry.product];
  }

  /// Fetches all global products (catalog)
  Future<List<Product>> getAllProducts() async {
    _logger.i('Fetching all global products.');
    try {
      final products = await _productRepository.getGlobalProducts();
      _logger.i('Successfully fetched ${products.length} global products.');
      return products;
    } catch (e) {
      _logger.e('Error fetching global products: $e');
      rethrow;
    }
  }

  Future<Product?> getProductById(String id) async {
    _logger.i('Fetching product by ID: $id');
    try {
      return await _productRepository.get(id);
    } catch (e) {
      _logger.e('Error fetching product: $e');
      rethrow;
    }
  }

  void _validateOrThrow(Product product) {
    final validationResult = _productValidator.validate(product);
    if (!validationResult.isValid) {
      _logger.e('Validation failed for product: ${product.name}');
      throw ValidationException(validationResult.errors.first);
    }
  }

  /// Saves a new product. An empty [Product.id] is replaced by the repository.
  Future<Product> addProduct(Product product) async {
    _logger.i('Adding product: ${product.name}');
    _validateOrThrow(product);
    try {
      final addedProduct = await _productRepository.add(product);
      invalidateCache();
      _logger.i('Successfully added product: ${product.name}');
      return addedProduct;
    } catch (e) {
      _logger.e('Error adding product: $e');
      rethrow;
    }
  }

  /// Saves [draft] as a new current product and returns it with its generated
  /// id. With [withPersonalTemplate], a personal registry template is saved
  /// first and the new product is mapped to it. Everything is validated before
  /// the first write.
  Future<Product> createProduct(
    Product draft, {
    bool withPersonalTemplate = false,
  }) async {
    final current = draft.copyWith(
      id: '',
      isGlobal: false,
      registryType: 'current',
    );
    if (!withPersonalTemplate) return addProduct(current);

    final template = draft.copyWith(
      id: '',
      isGlobal: false,
      registryType: 'personal',
      mappedFromProductId: null,
      expiries: const [],
      nonExpiringQuantity: 0,
    );
    _validateOrThrow(template);
    _validateOrThrow(current);
    final savedTemplate = await addProduct(template);
    return addProduct(current.copyWith(mappedFromProductId: savedTemplate.id));
  }

  Future<void> updateProduct(Product product) async {
    _logger.i('Updating product: ${product.name}');
    _validateOrThrow(product);
    try {
      await _productRepository.update(product);
      invalidateCache();
      _logger.i('Successfully updated product: ${product.name}');
    } catch (e) {
      _logger.e('Error updating product: $e');
      rethrow;
    }
  }

  /// Adds [quantity] expiring on [date] to the stored product [productId].
  ///
  /// [estimated], [unmatched] and [registeredAt] are stored on the entry.
  /// Same-day batches stay separate when estimated, unmatched or registration
  /// time differ.
  Future<Product> addExpiry(
    String productId,
    DateTime date, {
    int quantity = 1,
    bool estimated = false,
    bool fromHistory = false,
    bool unmatched = false,
    DateTime? registeredAt,
  }) async {
    final stored = await _productRepository.get(productId);
    if (stored == null) throw StateError('Product not found: $productId');
    final updated = stored.withExpiry(
      date,
      quantity: quantity,
      estimated: estimated,
      fromHistory: fromHistory,
      unmatched: unmatched,
      registeredAt: registeredAt,
    );
    _validateOrThrow(updated);
    try {
      await _productRepository.update(updated);
      invalidateCache();
      return updated;
    } catch (e) {
      _logger.e('Error adding expiry: $e');
      rethrow;
    }
  }

  /// Matches the open receipt line [line] to [barcode]: moves its quantity to
  /// a real expiry, consumes the line's open units in the session tracker,
  /// and remembers the chain's line-to-barcode choice locally.
  Future<Product> matchReceiptLine(
    Product line,
    String barcode,
    DateTime expiry, {
    required bool estimated,
    required int quantity,
    required DateTime registeredAt,
    bool fromHistory = false,
  }) => _serialized(() async {
    final tracker = _receiptLines;
    final open = tracker?.openUnitsFor(line.id) ?? 0;
    final stored = await _productRepository.get(line.id);
    if (stored == null || stored != line || quantity < 1 || quantity > open) {
      throw ReceiptLineChanged();
    }
    final undated = min(quantity, stored.nonExpiringQuantity);
    var remaining = quantity - undated;
    final entries = <ExpiryEntry>[];
    for (final entry in stored.expiries) {
      final take = entry.unmatched ? min(remaining, entry.quantity) : 0;
      remaining -= take;
      if (entry.quantity > take) {
        entries.add(entry.copyWith(quantity: entry.quantity - take));
      }
    }
    if (remaining > 0) throw ReceiptLineChanged();
    final consumed = tracker?.consume(line.id, quantity);
    final updated = stored
        .copyWith(
          barcode: barcode,
          nonExpiringQuantity: stored.nonExpiringQuantity - undated,
          expiries: entries,
        )
        .withExpiry(
          expiry,
          quantity: quantity,
          registeredAt: registeredAt,
          estimated: estimated,
          fromHistory: fromHistory,
        );
    await updateProduct(updated);
    final chain = consumed?.chain;
    if (chain != null && consumed?.lineName != null) {
      try {
        await ReceiptBarcodeMapping().remember(
          stored.userId,
          chain,
          consumed!.lineName,
          barcode,
        );
      } catch (error) {
        _logger.w(
          'Receipt item saved but the local barcode mapping could not be cached',
          error: error,
        );
      }
    }
    return updated;
  });

  Future<Product> confirmExpiry(
    String productId,
    ExpiryEntry estimate,
    DateTime date,
  ) => _serialized(() async {
    final stored = await _productRepository.get(productId);
    if (stored == null) throw StateError('Product no longer exists');
    final entries = [...stored.expiries];
    if (!estimate.estimated || !entries.remove(estimate)) {
      throw StateError('Expiry changed');
    }
    final confirmed = stored
        .copyWith(expiries: entries)
        .withExpiry(
          date,
          quantity: estimate.quantity,
          registeredAt: estimate.registeredAt,
          unmatched: estimate.unmatched,
        );
    await updateProduct(confirmed);
    return confirmed;
  });

  /// Records that [quantity] units of [productId] were used or thrown away.
  /// The stock change and its events are written together; an out-of-stock
  /// product is kept. Returns what [undoStockCommand] needs.
  Future<StockCommandResult> takeStock(
    String productId, {
    required InventoryCommandType type,
    int quantity = 1,
  }) => _serialized(() => _takeStock(productId, type, quantity));

  Future<void>? _stockQueue;

  /// Runs stock changes one at a time, so a second swipe cannot read the stock
  /// the first one is still writing.
  Future<T> _serialized<T>(Future<T> Function() change) {
    final pending = _stockQueue;
    final result = pending == null ? change() : pending.then((_) => change());
    late final Future<void> settled;
    settled = result.then<void>((_) {}, onError: (Object _) {}).whenComplete(
      () {
        if (identical(_stockQueue, settled)) _stockQueue = null;
      },
    );
    _stockQueue = settled;
    return result;
  }

  Future<StockCommandResult> _takeStock(
    String productId,
    InventoryCommandType type,
    int quantity,
  ) async {
    assert(type != InventoryCommandType.dismissed);
    final stored = await _productRepository.get(productId);
    if (stored == null) throw StateError('Product not found: $productId');
    final (:product, :takes) = stored.takeStock(quantity);
    if (takes.isEmpty) throw StateError('Product is out of stock: $productId');
    final unmatchedUnits = _unmatchedTaken(productId, takes);
    if (unmatchedUnits > 0) {
      _receiptLines?.consume(productId, unmatchedUnits);
    }
    final now = _clock.now();
    // One event per source entry: each records the expiry its units had.
    final commands = [
      for (final take in takes) _command(stored, type, take, now),
    ];
    await _writeStock(stored.userId, product, commands);
    return StockCommandResult(
      product: product,
      commands: commands,
      unmatchedUnits: unmatchedUnits,
    );
  }

  /// Puts the units of [result] back and records compensating events; the
  /// inbox is create-only, so the original events stay.
  Future<Product> undoStockCommand(StockCommandResult result) =>
      _serialized(() => _undoStockCommand(result));

  Future<Product> _undoStockCommand(StockCommandResult result) async {
    var product = await _productRepository.get(result.product.id);
    if (product == null) {
      throw StateError('Product not found: ${result.product.id}');
    }
    final now = _clock.now();
    final commands = <InventoryCommand>[];
    for (final original in result.commands) {
      final take = (
        expirationDate: original.expirationDate,
        quantity: original.quantity,
        estimated: original.estimated,
        registeredAt: original.registeredAt,
        unmatched: original.unmatched,
      );
      product = product!.returnStock(take);
      commands.add(
        _command(
          product,
          InventoryCommandType.dismissed,
          take,
          now,
          dismisses: original.id,
          // One undo per command: the inbox rejects the same id again.
          externalId: 'undo-${original.externalId}',
        ),
      );
    }
    await _writeStock(product!.userId, product, commands);
    if (result.unmatchedUnits > 0) {
      _receiptLines?.restore(result.product.id, result.unmatchedUnits);
    }
    return product;
  }

  /// Unmatched dated units plus undated units still covered by the open
  /// receipt line. Extra undated stock added later is not unmatched.
  int _unmatchedTaken(String productId, List<StockTake> takes) {
    var dated = 0;
    var undated = 0;
    for (final take in takes) {
      if (take.expirationDate == null) {
        undated += take.quantity;
      } else if (take.unmatched) {
        dated += take.quantity;
      }
    }
    final open = _receiptLines?.openUnitsFor(productId) ?? 0;
    return dated + min(undated, max(0, open - dated));
  }

  /// Removes the products the import [importEventId] added, including later
  /// changes to them.
  Future<void> revertImport(
    String userId,
    String importEventId,
    List<String> productIds,
  ) async {
    try {
      await _productRepository.revertImport(
        userId,
        importEventId,
        productIds,
        onRejected: invalidateCache,
      );
      invalidateCache();
    } catch (e) {
      _logger.e('Error reverting an import: ${e.runtimeType}');
      rethrow;
    }
  }

  InventoryCommand _command(
    Product product,
    InventoryCommandType type,
    StockTake take,
    DateTime occurredAt, {
    String? dismisses,
    String? externalId,
  }) => InventoryCommand(
    externalId: externalId ?? _newCommandId(),
    type: type,
    productId: product.id,
    quantity: take.quantity,
    expirationDate: take.expirationDate,
    estimated: take.estimated,
    registeredAt: take.registeredAt,
    unmatched: take.unmatched,
    occurredAt: occurredAt,
    productName: product.name,
    barcode: product.barcode,
    category: product.category,
    dismissesEventId: dismisses,
  );

  static final _random = Random.secure();

  static String _newCommandId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  Future<void> _writeStock(
    String userId,
    Product product,
    List<InventoryCommand> commands,
  ) async {
    _validateOrThrow(product);
    try {
      await _productRepository.updateStock(
        userId,
        product,
        commands,
        // A later rejection rolls the write back; drop the cached stock.
        onRejected: invalidateCache,
      );
      invalidateCache();
    } catch (e) {
      _logger.e('Error updating stock: ${e.runtimeType}');
      rethrow;
    }
  }

  /// The product of [userId] with [barcode], or null.
  Future<Product?> findOwnedByBarcode(String userId, String barcode) async =>
      _findByBarcode(await getProducts(userId), barcode.trim());

  Future<void> deleteProduct(String id) async {
    _logger.i('Deleting product: $id');
    try {
      await _productRepository.delete(id);
      invalidateCache();
      _logger.i('Successfully deleted product: $id');
    } catch (e) {
      _logger.e('Error deleting product: $e');
      rethrow;
    }
  }

  Future<void> deleteCollection(
    Collection source, {
    String? destinationId,
  }) async {
    try {
      await _productRepository.deleteCollection(
        source,
        destinationId: destinationId,
      );
      invalidateCache();
    } catch (e) {
      _logger.e('Error deleting collection: ${e.runtimeType}');
      rethrow;
    }
  }
}

/// A recorded used or thrown-away action.
class StockCommandResult {
  /// The product after the units were taken.
  final Product product;
  final List<InventoryCommand> commands;

  /// Unmatched receipt units this take consumed, restored with the undo.
  final int unmatchedUnits;

  const StockCommandResult({
    required this.product,
    required this.commands,
    this.unmatchedUnits = 0,
  });
}

/// What a barcode or catalog lookup found, before anything is saved.
class ProductLookupResult {
  /// Open Food Facts products the user can choose from.
  final List<OffProductData> candidates;

  /// Open Food Facts knows exactly the barcode that was looked up.
  final bool exact;

  /// The user already has a product with the barcode.
  final bool owned;
  final bool offline;

  const ProductLookupResult({
    this.candidates = const [],
    this.exact = false,
    this.owned = false,
    this.offline = false,
  });
}

class ScanAddProductResult {
  final Product product;
  final bool matchedExisting;
  final bool notFound;

  /// Open Food Facts was unreachable: the barcode was saved as a placeholder
  /// product and its lookup is queued until the connection returns.
  final bool offline;
  final int? estimatedExpiryDays;

  const ScanAddProductResult({
    required this.product,
    required this.matchedExisting,
    this.notFound = false,
    this.offline = false,
    this.estimatedExpiryDays,
  });
}
