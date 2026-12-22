import 'dart:math';

import 'package:clock/clock.dart';
import 'package:core/core.dart'
    show ObservedShelfLife, ShelfLifeInferer, ShelfLifeEstimate;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../contracts/ids.dart';
import '../contracts/stock_command.dart';
import '../contracts/stock_line.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import 'barcode_lookup_queue.dart';
import 'feature_module_registry.dart';
import 'feature_module_resolver.dart';
import 'product_enrichment_fallback_service.dart';

/// What one scanned barcode resolved to and where its stock went.
sealed class ScanAddOutcome {
  const ScanAddOutcome();
}

/// The barcode named a registration and its stock was written.
final class ScanStockAdded extends ScanAddOutcome {
  const ScanStockAdded({
    required this.entry,
    required this.entryId,
    required this.matchedExisting,
    this.estimatedDays,
  });

  /// The registration facts the barcode resolved to.
  final CatalogEntry entry;

  /// The inventory entry the scan wrote; a product's undated pool has the
  /// deterministic id `p_<productId>`.
  final InventoryEntryId entryId;

  /// True when the barcode was already in the owner's personal registry.
  final bool matchedExisting;

  /// The days the estimated expiry was set from, when it was estimated.
  final int? estimatedDays;
}

/// No registry and no provider knows the barcode: the caller registers it,
/// usually through the product form.
final class ScanStockUnknown extends ScanAddOutcome {
  const ScanStockUnknown({required this.barcode, this.confirmedExpiry});

  /// The normalized barcode nothing knew.
  final String barcode;

  /// A date read from the code itself, kept for the registration form.
  final DateTime? confirmedExpiry;
}

/// The lookup provider was unreachable: a placeholder registration and its
/// undated stock are saved, and the lookup is queued for the next replay.
final class ScanStockQueuedOffline extends ScanAddOutcome {
  const ScanStockQueuedOffline({required this.placeholder});

  /// The personal registration the scan saved under the barcode itself.
  final CatalogEntry placeholder;
}

/// Writes the stock a scanned barcode stands for, through the catalog and
/// inventory domains.
///
/// A scan resolves the barcode against the owner's personal registry, the
/// global registry, and the registered lookup providers (#712). A resolved
/// registration gets one dated, possibly estimated entry batch; a barcode
/// nothing knows is handed back for manual registration; an unreachable
/// provider saves a placeholder registration plus undated stock and queues
/// the lookup. Estimates come from the owner's confirmed shelf-life
/// samples, then the registration's own shelf life, then the tag, category,
/// and name rules.
@lazySingleton
class ScanStockService {
  ScanStockService(
    this._catalog,
    this._inventory,
    this._entries,
    this._queue, {
    Clock? clock,
    Logger? logger,
    FeatureModuleResolver? modules,
    ProductEnrichmentFallbackService? enrichmentFallback,
  }) : _clock = clock ?? const Clock(),
       _logger = logger,
       _modules = modules,
       _enrichmentFallback = enrichmentFallback;

  final CatalogApi _catalog;
  final InventoryApi _inventory;

  /// The same adapter's entry-scoped surface, resolved beside [InventoryApi]
  /// so this service never casts between the two.
  final InventoryEntryApi _entries;
  final BarcodeLookupQueue _queue;
  final Clock _clock;
  final Logger? _logger;
  final FeatureModuleResolver? _modules;
  final ProductEnrichmentFallbackService? _enrichmentFallback;

  /// Dating writes follow the expiry-tracking kill switch. Tests that omit
  /// the resolver keep the previous fail-open dating.
  bool get _expiryOn =>
      _modules?.isEnabled(FeatureModuleIds.expiryTracking) ?? true;

  static final _random = Random.secure();

  /// Adds [quantity] units of what [barcode] names for [ownerId].
  ///
  /// [confirmedExpiry] — a date read from the code itself — is stored as a
  /// confirmed batch date. Without it the expiry is estimated, and when no
  /// estimate exists the units land in the product's undated pool.
  /// While expiry tracking is off, both dates are dropped and the units
  /// land undated. [locationId] places a new dated batch in a storage location.
  Future<ScanAddOutcome> addByBarcode({
    required OwnerId ownerId,
    required String barcode,
    int quantity = 1,
    DateTime? confirmedExpiry,
    String? locationId,
  }) async {
    final normalized = normalizeBarcode(barcode);
    if (normalized.isEmpty) {
      throw ArgumentError.value(barcode, 'barcode', 'must not be blank');
    }
    if (quantity < 1) {
      throw ArgumentError.value(quantity, 'quantity', 'must be positive');
    }
    final now = _clock.now();
    final datedExpiry = _expiryOn ? confirmedExpiry : null;

    switch (await _catalog.lookupBarcode(normalized, ownerId: ownerId)) {
      case final CatalogLookupFound found:
        final entry = found.entry;
        if (datedExpiry != null) {
          final written = await _addDated(
            ownerId,
            entry: entry,
            quantity: quantity,
            expiryDate: datedExpiry,
            estimated: false,
            registeredAt: now,
            locationId: locationId,
          );
          return ScanStockAdded(
            entry: entry,
            entryId: written.id,
            matchedExisting: entry.ownerId == ownerId,
          );
        }
        final estimate = _expiryOn
            ? await estimatedExpiryDays(ownerId: ownerId, entry: entry, at: now)
            : null;
        if (estimate == null) {
          await _addUndated(ownerId, entry, quantity, now);
          return ScanStockAdded(
            entry: entry,
            entryId: _undatedEntryId(entry),
            matchedExisting: entry.ownerId == ownerId,
          );
        }
        final written = await _addDated(
          ownerId,
          entry: entry,
          quantity: quantity,
          expiryDate: ObservedShelfLife.expiryDate(now, estimate.days),
          estimated: true,
          estimatedFromHistory: estimate.fromHistory,
          registeredAt: now,
          locationId: locationId,
        );
        return ScanStockAdded(
          entry: entry,
          entryId: written.id,
          matchedExisting: entry.ownerId == ownerId,
          estimatedDays: estimate.days,
        );
      case CatalogLookupNotFound():
        return ScanStockUnknown(
          barcode: normalized,
          confirmedExpiry: datedExpiry,
        );
      case CatalogLookupUnavailable():
        // Save the barcode now and resolve its facts once a provider is
        // reachable again.
        final placeholder = await _catalog.savePersonal(
          CatalogEntry(
            id: '',
            ownerId: ownerId,
            name: normalized,
            barcode: normalized,
            source: 'barcode',
          ),
        );
        if (datedExpiry != null) {
          await _addDated(
            ownerId,
            entry: placeholder,
            quantity: quantity,
            expiryDate: datedExpiry,
            estimated: false,
            registeredAt: now,
            locationId: locationId,
          );
        } else {
          await _addUndated(ownerId, placeholder, quantity, now);
        }
        await _queue.enqueue(
          QueuedBarcodeLookup(entryId: placeholder.id, barcode: normalized),
        );
        _logger?.i('Queued the offline lookup for barcode $normalized');
        return ScanStockQueuedOffline(placeholder: placeholder);
    }
  }

  /// The estimated shelf life of [entry] for [ownerId], and whether it came
  /// from the owner's own confirmed samples.
  ///
  /// The owner's confirmed batches of the registration are sampled first,
  /// then the registration's own shelf life, then the tag, category, and
  /// name rules, and finally the optional BFF enrichment fallback when no
  /// open/local hint exists. Null when none of them has a number of days.
  Future<({int days, bool fromHistory})?> estimatedExpiryDays({
    required OwnerId ownerId,
    required CatalogEntry entry,
    required DateTime at,
  }) async {
    final entries = await _entries.listEntries(ownerId);
    final localEstimate = estimateFromSources(
      observedDays: [
        for (final e in entries)
          if (e.product.productId.value == entry.id &&
              !e.estimated &&
              e.expiryDate != null &&
              e.registeredAt != null)
            if (ObservedShelfLife.sample(
                  registeredAt: e.registeredAt!,
                  expiresAt: e.expiryDate!,
                )
                case final int days)
              days,
      ],
      defaultShelfLifeDays: entry.defaultShelfLifeDays,
      tags: entry.tags,
      category: entry.category,
      name: entry.name,
    );
    if (localEstimate != null) return localEstimate;

    final fallback = _enrichmentFallback;
    final barcode = entry.barcode?.trim();
    if (fallback == null ||
        barcode == null ||
        barcode.isEmpty ||
        isStoreBarcode(barcode)) {
      return null;
    }
    final hint = await fallback.lookupIfNeeded(
      barcode: barcode,
      hasOpenOrLocalHint: false,
    );
    if (hint == null) return null;
    final days = ProductEnrichmentFallbackService.inferDaysFromHint(hint);
    if (days == null) return null;
    return (days: days, fromHistory: false);
  }

  /// The estimated shelf life from sources the caller already loaded: the
  /// owner's confirmed sample days, then the registration's own shelf life,
  /// then the tag, category, and name rules. Null when none has a number.
  static ({int days, bool fromHistory})? estimateFromSources({
    required Iterable<int> observedDays,
    required int? defaultShelfLifeDays,
    required List<String> tags,
    required String? category,
    required String name,
  }) {
    final median = ObservedShelfLife.median(observedDays);
    if (median != null) return (days: median, fromHistory: true);

    if (defaultShelfLifeDays != null) {
      return (days: defaultShelfLifeDays, fromHistory: true);
    }

    final inferred = ShelfLifeInferer().estimate(
      tags: tags,
      category: category,
      normalizedName: name.trim().toLowerCase(),
    );
    if (inferred case ShelfLifeEstimate(:final days)) {
      return (days: days, fromHistory: false);
    }
    return null;
  }

  /// Looks up the queued barcodes and fills their placeholder registrations
  /// in, stopping at the first provider that is still unreachable. Returns
  /// how many placeholders were resolved. Concurrent calls share one run.
  Future<int> replayQueuedLookups(OwnerId ownerId) => _replay ??=
      _replayQueuedLookups(ownerId).whenComplete(() => _replay = null);

  Future<int>? _replay;

  Future<int> _replayQueuedLookups(OwnerId ownerId) async {
    var resolved = 0;
    for (final queued in _queue.entries) {
      switch (await _catalog.lookupBarcode(queued.barcode)) {
        case CatalogLookupUnavailable():
          return resolved;
        case final CatalogLookupFound found:
          try {
            final placeholder = await _catalog.getPersonal(
              ownerId,
              queued.entryId,
            );
            // Skip a placeholder that was deleted or edited in the
            // meantime.
            if (placeholder != null && placeholder.name == queued.barcode) {
              final facts = found.entry;
              await _catalog.savePersonal(
                CatalogEntry(
                  id: placeholder.id,
                  ownerId: placeholder.ownerId,
                  name: facts.name,
                  barcode: placeholder.barcode,
                  brand: facts.brand ?? placeholder.brand,
                  category: facts.category ?? placeholder.category,
                  defaultShelfLifeDays:
                      facts.defaultShelfLifeDays ??
                      placeholder.defaultShelfLifeDays,
                  unit: facts.unit ?? placeholder.unit,
                  imageUrl: facts.imageUrl ?? placeholder.imageUrl,
                  source: facts.source ?? placeholder.source,
                  notes: placeholder.notes,
                  tags: facts.tags.isNotEmpty ? facts.tags : placeholder.tags,
                  globalProductId: facts.ownerId == placeholder.ownerId
                      ? placeholder.globalProductId
                      : facts.id,
                  createdAt: placeholder.createdAt,
                  updatedAt: placeholder.updatedAt,
                ),
              );
              resolved++;
            }
          } on Object catch (error) {
            _logger?.w(
              'Failed to fill a queued placeholder: ${error.runtimeType}',
            );
          }
        case CatalogLookupNotFound():
          break;
      }
      await _queue.remove(queued);
    }
    if (resolved > 0) {
      _logger?.i('Resolved $resolved queued barcode lookups.');
    }
    return resolved;
  }

  Future<InventoryEntry> _addDated(
    OwnerId ownerId, {
    required CatalogEntry entry,
    required int quantity,
    required DateTime expiryDate,
    required bool estimated,
    bool? estimatedFromHistory,
    required DateTime registeredAt,
    String? locationId,
  }) => _entries.addEntry(
    ownerId,
    product: entry.toSnapshot(),
    quantity: quantity,
    operationId: OperationId(_newOperationId()),
    expiryDate: expiryDate,
    estimated: estimated,
    estimatedFromHistory: estimatedFromHistory,
    registeredAt: registeredAt,
    locationId: locationId,
  );

  Future<void> _addUndated(
    OwnerId ownerId,
    CatalogEntry entry,
    int quantity,
    DateTime now,
  ) => _inventory.applyStock(
    AddStockCommand(
      operationId: OperationId(_newOperationId()),
      ownerId: ownerId,
      lines: [
        StockLine(product: entry.toSnapshot(), quantity: quantity.toDouble()),
      ],
      occurredAt: now,
    ),
  );

  static InventoryEntryId _undatedEntryId(CatalogEntry entry) =>
      InventoryEntryId('p_${entry.id}');

  static String _newOperationId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Pads [barcode] to the 13 digits a scanned registration stores, like the
/// scanner and the registries normalize it.
String normalizeBarcode(String barcode) {
  var normalized = barcode.trim();
  if (normalized.length < 13) {
    normalized = normalized.padLeft(13, '0');
  }
  return normalized;
}

/// Whether [barcode] is a store's internal code: those name a purchase, not
/// a product, so no lookup provider is asked about them.
bool isStoreBarcode(String barcode) =>
    RegExp(r'^2[0-9][0-9]{11}$').hasMatch(barcode);
