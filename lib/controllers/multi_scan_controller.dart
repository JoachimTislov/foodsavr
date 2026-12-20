import 'dart:math' as math;

import 'package:core/core.dart' show IngestionSource, ObservedShelfLife;
import 'package:flutter/foundation.dart';

import '../contracts/ids.dart';
import '../contracts/stock_command.dart';
import '../contracts/stock_line.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../models/registration_draft.dart';
import '../services/feature_module_registry.dart';
import '../services/feature_module_resolver.dart';
import '../services/scan_stock_service.dart';

class ScannedBatch {
  ScannedBatch(this.barcode, this.scannedAt, this.date);
  final String barcode;
  final DateTime scannedAt;
  DateTime? date;
  bool estimated = false;
  bool fromHistory = false;
  int quantity = 1;
  String? name;
  String? imageUrl;
  List<String> tags = const [];
  bool saved = false;

  /// The registration the barcode resolved to, when one did.
  CatalogEntry? resolved;
}

/// A single barcode that failed to save during [MultiScanController.finish].
class MultiScanFailure {
  MultiScanFailure(this.barcode, this.error);

  final String barcode;
  final Object error;
}

/// The outcome of a [MultiScanController.finish] call: how many distinct
/// barcodes were saved, how many were attempted, and which ones failed.
class MultiScanFinishResult {
  MultiScanFinishResult({
    required this.savedCount,
    required this.totalCount,
    required this.failures,
    this.ran = true,
  });

  final int savedCount;
  final int totalCount;
  final List<MultiScanFailure> failures;

  /// Whether the commit loop ran at all; false when finish returned early
  /// (already saving, no batches, or a module kill switch).
  final bool ran;

  /// True when every attempted barcode saved and none failed.
  bool get isComplete => ran && failures.isEmpty && savedCount == totalCount;
}

/// Holds the camera session in memory until Done. Successful writes are kept
/// on retry if a later batch or the form fails.
///
/// Every scanned barcode resolves against the owner's registries and the
/// registered lookup providers: a resolved batch is named, estimated from
/// the owner's confirmed shelf life, and saved at Done without the form; an
/// unresolved one is registered manually through the product form (#797).
class MultiScanController extends ChangeNotifier {
  MultiScanController(
    this._catalog,
    this._inventory,
    this._scans,
    this.userId, {
    this.expiryTracking = true,
    this.modules,
  });

  final CatalogApi _catalog;
  final InventoryApi _inventory;
  final ScanStockService _scans;
  final String userId;

  /// When false, resolved scans stay undated and printed dates are dropped.
  final bool expiryTracking;

  /// Live kill switch. When set, dating follows the resolver at accept and
  /// finish, so a toggle mid-session still leaves new stock undated.
  final FeatureModuleResolver? modules;

  bool get _expiryOn =>
      modules?.isEnabled(FeatureModuleIds.expiryTracking) ?? expiryTracking;
  final batches = <ScannedBatch>[];
  (String barcode, DateTime? printed)? _visibleCode;
  final _pending = <Future<void>>{};
  bool saving = false;
  bool _closed = false;

  /// A frame without barcodes allows the same package code to be read again.
  void clearFrame() => _visibleCode = null;

  Future<void> accept(
    String barcode,
    String language, {
    DateTime? at,
    DateTime? printed,
  }) async {
    if (saving) return;
    barcode = normalizeBarcode(barcode);
    final code = (barcode, printed);
    if (_visibleCode == code) return;
    _visibleCode = code;
    final existing = batches
        .where(
          (b) =>
              b.barcode == barcode &&
              (printed == null
                  ? b.estimated || b.date == null
                  : !b.estimated && b.date == printed) &&
              !b.saved,
        )
        .firstOrNull;
    if (existing != null) {
      existing.quantity++;
      notifyListeners();
      return;
    }
    final batch = ScannedBatch(
      barcode,
      at ?? DateTime.now(),
      _expiryOn ? printed : null,
    );
    batches.add(batch);
    notifyListeners();
    final task = _resolve(batch);
    _pending.add(task);
    try {
      await task;
    } finally {
      _pending.remove(task);
    }
  }

  OwnerId get _owner => OwnerId(userId);

  Future<void> _resolve(ScannedBatch batch) async {
    try {
      final outcome = await _catalog.lookupBarcode(
        batch.barcode,
        ownerId: _owner,
      );
      if (outcome case CatalogLookupFound(:final entry)) {
        batch
          ..resolved = entry
          ..name = entry.name
          ..imageUrl = entry.imageUrl
          ..tags = entry.tags;
        if (_expiryOn && batch.date == null) {
          // A resolved scan always carries an estimated date: the owner's
          // confirmed samples, then the registration's shelf life, then the
          // tag, category, and name rules, then the typical default.
          final estimate =
              await _scans.estimatedExpiryDays(
                ownerId: _owner,
                entry: entry,
                at: batch.scannedAt,
              ) ??
              (days: 14, fromHistory: false);
          batch.fromHistory = estimate.fromHistory;
          batch.date = ObservedShelfLife.expiryDate(
            batch.scannedAt,
            estimate.days,
          );
          batch.estimated = true;
        }
      }
    } catch (_) {
      // The row stays available for manual registration.
    }
    if (!_closed) notifyListeners();
  }

  void adjust(ScannedBatch batch, int delta) {
    if (saving || batch.saved) return;
    batch.quantity += delta;
    if (batch.quantity <= 0) batches.remove(batch);
    notifyListeners();
  }

  /// Saves the scanned batches as inventory entries and, for a barcode no
  /// registry knows, hands a [RegistrationDraft] to [editUnknown].
  ///
  /// Each barcode is attempted independently: a throw inside one barcode's
  /// write is recorded in the result's [MultiScanFinishResult.failures] and
  /// the loop continues with the next barcode. Rows written before a failure
  /// keep `saved = true`, so a retry re-attempts only the failures.
  Future<MultiScanFinishResult> finish(
    String? collectionId,
    Future<bool> Function(RegistrationDraft draft) editUnknown,
  ) async {
    if (saving || batches.isEmpty) {
      return MultiScanFinishResult(
        savedCount: 0,
        totalCount: 0,
        failures: const [],
        ran: false,
      );
    }
    final live = modules;
    if (live != null &&
        (!live.isEnabled(FeatureModuleIds.inventory) ||
            !live.isEnabled(FeatureModuleIds.barcodeScan))) {
      return MultiScanFinishResult(
        savedCount: 0,
        totalCount: 0,
        failures: const [],
        ran: false,
      );
    }
    saving = true;
    notifyListeners();
    try {
      await Future.wait(_pending.toList());
      final targets = [
        for (final barcode in batches.map((b) => b.barcode).toSet())
          if (batches.any((b) => b.barcode == barcode && !b.saved)) barcode,
      ];
      final failures = <MultiScanFailure>[];
      var savedCount = 0;
      for (final barcode in targets) {
        final rows = batches
            .where((b) => b.barcode == barcode && !b.saved)
            .toList();
        final resolved = rows.first.resolved;
        if (resolved == null || (rows.first.name ?? '').trim().isEmpty) {
          try {
            final done = await _registerUnknown(
              rows,
              collectionId,
              editUnknown,
            );
            if (!done) {
              // The user declined the form; stop here as before.
              return MultiScanFinishResult(
                savedCount: savedCount,
                totalCount: targets.length,
                failures: failures,
              );
            }
            savedCount++;
          } catch (error) {
            failures.add(MultiScanFailure(barcode, error));
          }
          continue;
        }
        try {
          await _writeKnown(rows, resolved, collectionId);
          for (final b in rows) {
            b.saved = true;
          }
          savedCount++;
        } catch (error) {
          failures.add(MultiScanFailure(barcode, error));
        }
      }
      return MultiScanFinishResult(
        savedCount: savedCount,
        totalCount: targets.length,
        failures: failures,
      );
    } finally {
      saving = false;
      if (!_closed) notifyListeners();
    }
  }

  /// Writes the resolved batches: the undated units go into the product's
  /// pool, each dated scan becomes its own entry, both placed in
  /// [collectionId] when there is one.
  Future<void> _writeKnown(
    List<ScannedBatch> rows,
    CatalogEntry entry,
    String? collectionId,
  ) async {
    final snapshot = entry.toSnapshot();
    final undated = rows
        .where((b) => !_expiryOn || b.date == null)
        .fold<int>(0, (sum, b) => sum + b.quantity);
    if (undated > 0) {
      await _inventory.applyStock(
        AddStockCommand(
          operationId: OperationId(_operationId()),
          ownerId: _owner,
          lines: [StockLine(product: snapshot, quantity: undated.toDouble())],
          occurredAt: DateTime.now(),
        ),
      );
      if (collectionId != null) {
        await (_inventory as InventoryEntryApi).moveEntry(
          _owner,
          InventoryEntryId('p_${entry.id}'),
          locationId: collectionId,
        );
      }
    }
    for (final batch in rows.where((b) => _expiryOn && b.date != null)) {
      await (_inventory as InventoryEntryApi).addEntry(
        _owner,
        product: snapshot,
        quantity: batch.quantity,
        operationId: OperationId(_operationId()),
        expiryDate: batch.date,
        estimated: batch.estimated,
        estimatedFromHistory: batch.fromHistory ? true : null,
        registeredAt: batch.scannedAt,
        locationId: collectionId,
      );
    }
  }

  /// Hands the unknown barcode's stock to the registration form; true when
  /// the rows were saved (the form can save and still report failure, so
  /// the rows are re-checked against the registries afterwards).
  Future<bool> _registerUnknown(
    List<ScannedBatch> rows,
    String? collectionId,
    Future<bool> Function(RegistrationDraft draft) editUnknown,
  ) async {
    final first = rows.first;
    final draft = RegistrationDraft(
      barcode: first.barcode,
      name: first.name ?? '${first.barcode} (${_hhmm(first.scannedAt)})',
      imageUrl: first.imageUrl,
      tags: first.tags,
      source: IngestionSource.barcode,
      undatedQuantity: rows
          .where((b) => !_expiryOn || b.date == null)
          .fold<int>(0, (sum, b) => sum + b.quantity),
      batches: [
        for (final b in rows.where((b) => _expiryOn && b.date != null))
          DraftBatch(
            quantity: b.quantity,
            expiryDate: b.date!,
            estimated: b.estimated,
            estimatedFromHistory: b.fromHistory,
            registeredAt: b.scannedAt,
          ),
      ],
    );
    if (!await editUnknown(draft)) {
      // The form can register and still report failure; the rows must not
      // be applied again on retry.
      final resolved = await _catalog.lookupBarcode(
        first.barcode,
        ownerId: _owner,
      );
      if (resolved case CatalogLookupFound(
        :final entry,
      ) when entry.ownerId == _owner) {
        for (final b in rows) {
          b.saved = true;
        }
      }
      return false;
    }
    for (final b in rows) {
      b.saved = true;
    }
    return true;
  }

  /// Formats a scan time as HH:MM, language-neutral, for the draft's
  /// placeholder name when no registry knew the barcode.
  static String _hhmm(DateTime at) =>
      '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

  static final _random = math.Random.secure();

  static String _operationId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
