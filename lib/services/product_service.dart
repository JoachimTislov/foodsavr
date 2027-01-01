import 'dart:math';

import 'package:clock/clock.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:foodsavr/interfaces/i_validator.dart';
import 'package:foodsavr/validation/validation_error.dart';

import '../contracts/ids.dart';
import '../contracts/stock_command.dart';
import '../contracts/stock_line.dart';
import '../domains/catalog/api.dart';
import '../domains/intake/api.dart';
import '../domains/inventory/api.dart';
import '../models/collection_model.dart';
import '../models/inventory_command.dart';
import '../contracts/product_snapshot.dart';
import '../models/product_model.dart';
import '../models/expiry_entry.dart';
import '../interfaces/i_auth_service.dart';
import '../interfaces/i_product_repository.dart';
import 'feature_module_registry.dart';
import 'feature_module_resolver.dart';
import 'owned_stock.dart';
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
  final InventoryApi? _inventory;
  final InventoryEntryApi? _entries;
  final OwnedStock? _stock;
  final FeatureModuleResolver? _modules;
  final CatalogApi? _catalog;
  final IAuthService? _auth;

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
    InventoryApi? inventory,
    InventoryEntryApi? entries,
    OwnedStock? stock,
    FeatureModuleResolver? modules,
    CatalogApi? catalog,
    IAuthService? auth,
  }) : _clock = clock ?? const Clock(),
       _receiptLines = receiptLines,
       _inventory = inventory,
       _entries = entries,
       _stock = stock,
       _modules = modules,
       _catalog = catalog,
       _auth = auth;

  /// Dating writes follow the expiry-tracking kill switch. Tests that omit
  /// the resolver keep the previous fail-open dating.
  bool get _expiryOn =>
      _modules?.isEnabled(FeatureModuleIds.expiryTracking) ?? true;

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
      final product = await _productRepository.get(id);
      if (product != null) return product;
      // #866 moved personal products into owners/{uid}/catalog, so a product
      // referenced by an inventory entry may no longer exist in the shared
      // products collection. Fall back to the caller's own registry (#1216).
      final catalog = _catalog;
      final userId = _auth?.getUserId();
      if (catalog != null && userId != null) {
        final entry = await catalog.getPersonal(OwnerId(userId), id);
        if (entry != null) {
          return Product(
            id: entry.id,
            name: entry.name,
            description: entry.notes ?? '',
            userId: entry.ownerId.value,
            category: entry.category,
            imageUrl: entry.imageUrl,
            barcode: entry.barcode,
            registryType: 'personal',
            tags: entry.tags,
          );
        }
      }
      return null;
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

  /// Adds [quantity] expiring on [date] as an inventory batch of [productId].
  ///
  /// The product document is not changed. [estimated], [unmatched] and
  /// [registeredAt] are stored on the batch. [unmatched] is kept for callers
  /// that still name a receipt line; inventory batches do not store it.
  Future<Product> addExpiry(
    String productId,
    DateTime date, {
    int quantity = 1,
    bool estimated = false,
    bool fromHistory = false,
    bool unmatched = false,
    DateTime? registeredAt,
  }) async {
    if (quantity < 1) {
      throw ArgumentError.value(quantity, 'quantity', 'must be positive');
    }
    // An unmatched receipt line is still just a batch: inventory has no
    // separate unmatched flag, so the argument only documents the caller.
    if (unmatched) {
      _logger.i('Adding a receipt batch still waiting for a barcode match');
    }
    final stored = await _productRepository.get(productId);
    if (stored == null) throw StateError('Product not found: $productId');
    final entries = _requireEntries();
    try {
      await entries.addEntry(
        OwnerId(stored.userId),
        product: stored.snapshot,
        quantity: quantity,
        operationId: OperationId(_newCommandId()),
        expiryDate: _expiryOn ? date : null,
        estimated: _expiryOn && estimated,
        estimatedFromHistory: _expiryOn && fromHistory ? true : null,
        registeredAt: registeredAt,
      );
      return stored;
    } catch (e) {
      _logger.e('Error adding expiry: $e');
      rethrow;
    }
  }

  /// Matches the open receipt line [line] to [barcode]: moves its quantity to
  /// a dated inventory batch, consumes the line's open units in the session
  /// tracker, and remembers the chain's line-to-barcode choice locally.
  /// The product document gains the barcode only.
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
    if (stored == null ||
        stored.id != line.id ||
        quantity < 1 ||
        quantity > open) {
      throw ReceiptLineChanged();
    }
    final entries = _requireEntries();
    final inventory = _requireInventory();
    final owner = OwnerId(stored.userId);
    final mine = [
      for (final entry in await entries.listEntries(owner))
        if (_owns(entry, stored.id)) entry,
    ];
    final available = mine.fold<int>(0, (sum, entry) => sum + entry.quantity);
    if (quantity > available) throw ReceiptLineChanged();
    final consumed = tracker?.consume(line.id, quantity);
    final now = _clock.now();
    await inventory.applyStock(
      ConsumeStockCommand(
        operationId: OperationId(_newCommandId()),
        ownerId: owner,
        lines: [
          StockLine(product: stored.snapshot, quantity: quantity.toDouble()),
        ],
        occurredAt: now,
      ),
    );
    await entries.addEntry(
      owner,
      product: ProductSnapshot(
        productId: stored.snapshot.productId,
        name: stored.snapshot.name,
        barcode: barcode,
        category: stored.snapshot.category,
        unit: stored.snapshot.unit,
      ),
      quantity: quantity,
      operationId: OperationId(_newCommandId()),
      expiryDate: _expiryOn ? expiry : null,
      estimated: _expiryOn && estimated,
      estimatedFromHistory: fromHistory ? true : null,
      registeredAt: registeredAt,
    );
    final updated = stored.copyWith(barcode: barcode);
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
    if (!_expiryOn) return stored;
    if (!estimate.estimated) throw StateError('Expiry changed');
    final entries = _requireEntries();
    final owner = OwnerId(stored.userId);
    final id = estimate.inventoryEntryId;
    final entryId = id == null
        ? null
        : (await entries.listEntries(owner))
              .where(
                (entry) =>
                    entry.id.value == id &&
                    _owns(entry, productId) &&
                    entry.estimated,
              )
              .firstOrNull
              ?.id;
    if (entryId == null) throw StateError('Expiry changed');
    await entries.setEntryExpiry(
      owner,
      entryId,
      expiryDate: date,
      estimated: false,
      registeredAt: estimate.registeredAt,
    );
    return stored;
  });

  /// Records that [quantity] units of [productId] were used or thrown away.
  /// The change is an inventory command. The product document is kept and
  /// is not given a quantity. Returns what [undoStockCommand] needs.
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
    final entries = _requireEntries();
    final inventory = _requireInventory();
    final owner = OwnerId(stored.userId);
    final mine = [
      for (final entry in await entries.listEntries(owner))
        if (_owns(entry, productId)) entry,
    ];
    final available = mine.fold<int>(0, (sum, entry) => sum + entry.quantity);
    if (quantity < 1 || available <= 0) {
      throw StateError('Product is out of stock: $productId');
    }
    final take = min(quantity, available);
    final open = _receiptLines?.openUnitsFor(productId) ?? 0;
    final unmatchedUnits = min(take, open);
    if (unmatchedUnits > 0) {
      _receiptLines?.consume(productId, unmatchedUnits);
    }
    final operationId = OperationId(_newCommandId());
    final line = StockLine(product: stored.snapshot, quantity: take.toDouble());
    final now = _clock.now();
    final command = type == InventoryCommandType.consumed
        ? ConsumeStockCommand(
            operationId: operationId,
            ownerId: owner,
            lines: [line],
            occurredAt: now,
          )
        : DiscardStockCommand(
            operationId: operationId,
            ownerId: owner,
            lines: [line],
            occurredAt: now,
          );
    await inventory.applyStock(command);
    return StockCommandResult(
      product: stored,
      commands: const [],
      unmatchedUnits: unmatchedUnits,
      operationId: operationId.value,
      units: take,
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
    final operation = result.operationId;
    if (operation != null) {
      await _requireInventory().revertEffect(
        OwnerId(product.userId),
        OperationId(operation),
      );
      if (result.unmatchedUnits > 0) {
        _receiptLines?.restore(result.product.id, result.unmatchedUnits);
      }
      return product;
    }
    final now = _clock.now();
    final commands = <InventoryCommand>[];
    final entries = _requireEntries();
    final owner = OwnerId(product.userId);
    for (final original in result.commands) {
      final take = (
        expirationDate: original.expirationDate,
        quantity: original.quantity,
        estimated: original.estimated,
        registeredAt: original.registeredAt,
        unmatched: original.unmatched,
      );
      final date = original.expirationDate;
      // The same command restores the same effect, so a retry after a
      // failed dismissal does not add the units a second time.
      final restorationId = OperationId('undo-${original.externalId}');
      if (date == null) {
        await _requireInventory().applyStock(
          AddStockCommand(
            operationId: restorationId,
            ownerId: owner,
            lines: [
              StockLine(
                product: product.snapshot,
                quantity: original.quantity.toDouble(),
              ),
            ],
            occurredAt: now,
          ),
        );
      } else {
        await entries.addEntry(
          owner,
          product: product.snapshot,
          quantity: original.quantity,
          operationId: restorationId,
          expiryDate: date,
          estimated: original.estimated,
          registeredAt: original.registeredAt,
        );
      }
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
    await _writeStock(product.userId, product, commands);
    if (result.unmatchedUnits > 0) {
      _receiptLines?.restore(result.product.id, result.unmatchedUnits);
    }
    return product;
  }

  InventoryApi _requireInventory() {
    final inventory = _inventory;
    if (inventory == null) {
      throw StateError('Inventory is unavailable');
    }
    return inventory;
  }

  InventoryEntryApi _requireEntries() {
    final entries = _entries;
    if (entries == null) throw StateError('Inventory is unavailable');
    return entries;
  }

  static bool _owns(InventoryEntry entry, String productId) =>
      entry.product.productId.value == productId ||
      entry.legacyProductId == productId;

  /// Removes the products the import [importEventId] added, including later
  /// changes to them.
  Future<void> revertImport(
    String userId,
    String importEventId,
    List<String> productIds,
  ) async {
    void invalidate() {
      invalidateCache();
      _stock?.invalidateCache(userId);
    }

    try {
      await _productRepository.revertImport(
        userId,
        importEventId,
        productIds,
        onRejected: invalidate,
      );
      if (_stock != null) {
        await _stock.removeAll(userId, productIds);
      } else if (_entries != null && productIds.isNotEmpty) {
        final owner = OwnerId(userId);
        final targets = productIds.toSet();
        for (final entry in await _entries.listEntries(owner)) {
          if (targets.any((id) => _owns(entry, id))) {
            await _entries.deleteEntry(owner, entry.id);
          }
        }
      }
      invalidate();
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

  Future<void> deleteProduct(String id, {String? userId}) async {
    _logger.i('Deleting product: $id');
    try {
      await _productRepository.delete(id);
      if (userId != null) {
        if (_stock != null) {
          await _stock.remove(userId, id);
        } else if (_entries != null) {
          final owner = OwnerId(userId);
          for (final entry in await _entries.listEntries(owner)) {
            if (_owns(entry, id)) {
              await _entries.deleteEntry(owner, entry.id);
            }
          }
        }
      } else {
        _stock?.invalidateCache();
      }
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
      _stock?.invalidateCache(source.userId);
    } catch (e) {
      _logger.e('Error deleting collection: ${e.runtimeType}');
      rethrow;
    }
  }
}

/// A recorded used or thrown-away action.
class StockCommandResult {
  /// The product the units belong to. Its document is not a stock record.
  final Product product;
  final List<InventoryCommand> commands;

  /// Unmatched receipt units this take consumed, restored with the undo.
  final int unmatchedUnits;

  /// Inventory effect to revert, when this take was applied there.
  final String? operationId;

  /// Units this take removed, when [commands] is empty.
  final int units;

  const StockCommandResult({
    required this.product,
    required this.commands,
    this.unmatchedUnits = 0,
    this.operationId,
    this.units = 0,
  });
}
