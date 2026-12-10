import 'dart:math';

import 'package:clock/clock.dart';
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
import 'receipt_barcode_mapping.dart';

/// The receipt line no longer matches what the caller selected.
class ReceiptLineChanged extends StateError {
  ReceiptLineChanged() : super('Receipt line changed');
}

@lazySingleton
class ProductService {
  static const _cacheTtl = Duration(minutes: 2);

  final IProductRepository _productRepository;
  final IValidator<Product> _productValidator;
  final Logger _logger;
  final Clock _clock;

  final Map<String, (DateTime, List<Product>)> _productsCache = {};
  final Map<String, int> _fetchSequence = {};
  final Map<String, Future<List<Product>>> _pendingFetches = {};
  final Set<String> _removedIds = {};
  int _cacheGeneration = 0;

  ProductService(
    this._productRepository,
    this._productValidator,
    this._logger, {
    Clock? clock,
    IntakeReceiptLineTracker? receiptLines,
  }) : _clock = clock ?? const Clock(),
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
        return List.of(_withoutRemoved(products));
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
      var products = _withoutRemoved(
        await _productRepository.getProducts(userId),
      );
      if (generation != _cacheGeneration) {
        _logger.i('Cache invalidated during fetch, retrying for user: $userId');
        products = _withoutRemoved(
          await _productRepository.getProducts(userId),
        );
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

  Future<void> deleteProduct(String id) async {
    _logger.i('Deleting product: $id');
    try {
      await _productRepository.delete(id);
      _removedIds.add(id);
      invalidateCache();
      _logger.i('Successfully deleted product: $id');
    } catch (e) {
      _logger.e('Error deleting product: $e');
      rethrow;
    }
  }

  List<Product> _withoutRemoved(List<Product> products) => [
    for (final product in products)
      if (!_removedIds.contains(product.id)) product,
  ];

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
