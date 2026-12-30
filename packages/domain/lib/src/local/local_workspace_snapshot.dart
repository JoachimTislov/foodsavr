/// Schema-versioned snapshot of local/offline domain workspace state.
///
/// Pure Dart: serializes cleanly to JSON so offline runtimes (such as the text
/// CLI) persist full domain state across invocations without Firestore.
library;

import 'package:contracts/domain_event.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/product_snapshot.dart';
import 'package:contracts/stock_line.dart';

import '../../catalog.dart';
import '../../inventory.dart';
import '../../shopping_lists.dart';

/// One recorded stock effect in the local inventory idempotency ledger.
final class LocalStockEffectLine {
  const LocalStockEffectLine({
    required this.entryId,
    required this.productId,
    required this.productName,
    required this.quantity,
  });

  factory LocalStockEffectLine.fromJson(Map<String, dynamic> json) =>
      LocalStockEffectLine(
        entryId: json['entryId'] as String?,
        productId: json['productId'] as String,
        productName: json['productName'] as String,
        quantity: json['quantity'] as int,
      );

  final String? entryId;
  final String productId;
  final String productName;
  final int quantity;

  Map<String, dynamic> toJson() => {
    'entryId': entryId,
    'productId': productId,
    'productName': productName,
    'quantity': quantity,
  };
}

/// One applied stock effect keyed by `(ownerId, operationId)`.
final class LocalStockEffect {
  const LocalStockEffect({
    required this.ownerId,
    required this.operationId,
    required this.kind,
    required this.lines,
    this.reverted = false,
  });

  factory LocalStockEffect.fromJson(Map<String, dynamic> json) =>
      LocalStockEffect(
        ownerId: json['ownerId'] as String,
        operationId: json['operationId'] as String,
        kind: json['kind'] as String,
        lines: [
          for (final item in json['lines'] as List)
            LocalStockEffectLine.fromJson(item as Map<String, dynamic>),
        ],
        reverted: json['reverted'] as bool? ?? false,
      );

  final String ownerId;
  final String operationId;
  final String kind;
  final List<LocalStockEffectLine> lines;
  final bool reverted;

  Map<String, dynamic> toJson() => {
    'ownerId': ownerId,
    'operationId': operationId,
    'kind': kind,
    'lines': [for (final line in lines) line.toJson()],
    'reverted': reverted,
  };
}

/// Immutable, JSON-serializable snapshot of a complete local workspace.
final class LocalWorkspaceSnapshot {
  const LocalWorkspaceSnapshot({
    this.schemaVersion = currentSchemaVersion,
    this.personalCatalog = const [],
    this.globalCatalog = const [],
    this.catalogCandidates = const [],
    this.sharedCatalogRecords = const [],
    this.inventoryEntries = const [],
    this.inventoryEffects = const [],
    this.nextInventorySeq = 1,
    this.shoppingEntries = const [],
    this.pendingBuys = const [],
    this.nextShoppingSeq = 1,
    this.historyEvents = const [],
    this.purchaseCaptureByOwner = const {},
    this.kvStore = const {},
  });

  static const int currentSchemaVersion = 1;

  factory LocalWorkspaceSnapshot.fromJson(Map<String, dynamic> json) {
    final version = json['schemaVersion'] as int?;
    if (version != currentSchemaVersion) {
      throw FormatException(
        'Unsupported workspace schema version: $version '
        '(expected $currentSchemaVersion)',
      );
    }
    return LocalWorkspaceSnapshot(
      schemaVersion: version!,
      personalCatalog: [
        for (final item in (json['personalCatalog'] as List? ?? const []))
          _catalogEntryFromJson(item as Map<String, dynamic>),
      ],
      globalCatalog: [
        for (final item in (json['globalCatalog'] as List? ?? const []))
          _catalogEntryFromJson(item as Map<String, dynamic>),
      ],
      catalogCandidates: [
        for (final item in (json['catalogCandidates'] as List? ?? const []))
          _catalogCandidateFromJson(item as Map<String, dynamic>),
      ],
      sharedCatalogRecords: [
        for (final item in (json['sharedCatalogRecords'] as List? ?? const []))
          SharedCatalogRecord.fromJson(item as Map<String, dynamic>),
      ],
      inventoryEntries: [
        for (final item in (json['inventoryEntries'] as List? ?? const []))
          _inventoryEntryFromJson(item as Map<String, dynamic>),
      ],
      inventoryEffects: [
        for (final item in (json['inventoryEffects'] as List? ?? const []))
          LocalStockEffect.fromJson(item as Map<String, dynamic>),
      ],
      nextInventorySeq: json['nextInventorySeq'] as int? ?? 1,
      shoppingEntries: [
        for (final item in (json['shoppingEntries'] as List? ?? const []))
          _shoppingEntryFromJson(item as Map<String, dynamic>),
      ],
      pendingBuys: [
        for (final item in (json['pendingBuys'] as List? ?? const []))
          _pendingBuyFromJson(item as Map<String, dynamic>),
      ],
      nextShoppingSeq: json['nextShoppingSeq'] as int? ?? 1,
      historyEvents: [
        for (final item in (json['historyEvents'] as List? ?? const []))
          DomainEvent.fromJson(item as Map<String, dynamic>),
      ],
      purchaseCaptureByOwner: {
        for (final MapEntry(:key, :value)
            in (json['purchaseCaptureByOwner'] as Map<String, dynamic>? ??
                    const {})
                .entries)
          key: value as bool,
      },
      kvStore: {
        for (final MapEntry(:key, :value)
            in (json['kvStore'] as Map<String, dynamic>? ?? const {}).entries)
          if (value is String || value is bool || value is int) key: value,
      },
    );
  }

  final int schemaVersion;
  final List<CatalogEntry> personalCatalog;
  final List<CatalogEntry> globalCatalog;
  final List<CatalogCandidate> catalogCandidates;
  final List<SharedCatalogRecord> sharedCatalogRecords;
  final List<InventoryEntry> inventoryEntries;
  final List<LocalStockEffect> inventoryEffects;
  final int nextInventorySeq;
  final List<ShoppingListEntry> shoppingEntries;
  final List<PendingBuyOperation> pendingBuys;
  final int nextShoppingSeq;
  final List<DomainEvent> historyEvents;
  final Map<String, bool> purchaseCaptureByOwner;
  final Map<String, Object> kvStore;

  bool get isEmpty =>
      personalCatalog.isEmpty &&
      globalCatalog.isEmpty &&
      catalogCandidates.isEmpty &&
      sharedCatalogRecords.isEmpty &&
      inventoryEntries.isEmpty &&
      shoppingEntries.isEmpty &&
      historyEvents.isEmpty;

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'personalCatalog': [for (final e in personalCatalog) catalogEntryToJson(e)],
    'globalCatalog': [for (final e in globalCatalog) catalogEntryToJson(e)],
    'catalogCandidates': [
      for (final c in catalogCandidates) catalogCandidateToJson(c),
    ],
    'sharedCatalogRecords': [for (final r in sharedCatalogRecords) r.toJson()],
    'inventoryEntries': [
      for (final e in inventoryEntries) inventoryEntryToJson(e),
    ],
    'inventoryEffects': [for (final e in inventoryEffects) e.toJson()],
    'nextInventorySeq': nextInventorySeq,
    'shoppingEntries': [
      for (final e in shoppingEntries) shoppingEntryToJson(e),
    ],
    'pendingBuys': [for (final p in pendingBuys) pendingBuyToJson(p)],
    'nextShoppingSeq': nextShoppingSeq,
    'historyEvents': [for (final e in historyEvents) e.toJson()],
    'purchaseCaptureByOwner': purchaseCaptureByOwner,
    'kvStore': kvStore,
  };
}

Map<String, dynamic> catalogEntryToJson(CatalogEntry entry) => {
  'id': entry.id,
  'ownerId': entry.ownerId.toJson(),
  'name': entry.name,
  'barcode': entry.barcode,
  'brand': entry.brand,
  'category': entry.category,
  'defaultShelfLifeDays': entry.defaultShelfLifeDays,
  'unit': entry.unit,
  'imageUrl': entry.imageUrl,
  'source': entry.source,
  'notes': entry.notes,
  'tags': entry.tags,
  'globalProductId': entry.globalProductId,
  'createdAt': entry.createdAt?.toUtc().toIso8601String(),
  'updatedAt': entry.updatedAt?.toUtc().toIso8601String(),
};

Map<String, dynamic> catalogCandidateToJson(CatalogCandidate candidate) => {
  'id': candidate.id,
  'entry': catalogEntryToJson(candidate.entry),
  'status': candidate.status.name,
  'submittedAt': candidate.submittedAt.toUtc().toIso8601String(),
  'reviewedAt': candidate.reviewedAt?.toUtc().toIso8601String(),
  'reviewedBy': candidate.reviewedBy,
  'reviewNote': candidate.reviewNote,
};

CatalogCandidate _catalogCandidateFromJson(Map<String, dynamic> json) =>
    CatalogCandidate(
      id: json['id'] as String,
      entry: _catalogEntryFromJson(json['entry'] as Map<String, dynamic>),
      status: CatalogCandidateStatus.values.byName(json['status'] as String),
      submittedAt: DateTime.parse(json['submittedAt'] as String),
      reviewedAt: _parseDate(json['reviewedAt']),
      reviewedBy: json['reviewedBy'] as String?,
      reviewNote: json['reviewNote'] as String?,
    );

CatalogEntry _catalogEntryFromJson(Map<String, dynamic> json) => CatalogEntry(
  id: json['id'] as String,
  ownerId: OwnerId.fromJson(json['ownerId'] as String),
  name: json['name'] as String,
  barcode: json['barcode'] as String?,
  brand: json['brand'] as String?,
  category: json['category'] as String?,
  defaultShelfLifeDays: json['defaultShelfLifeDays'] as int?,
  unit: json['unit'] as String?,
  imageUrl: json['imageUrl'] as String?,
  source: json['source'] as String?,
  notes: json['notes'] as String?,
  tags: [for (final t in (json['tags'] as List? ?? const [])) t as String],
  globalProductId: json['globalProductId'] as String?,
  createdAt: _parseDate(json['createdAt']),
  updatedAt: _parseDate(json['updatedAt']),
);

Map<String, dynamic> inventoryEntryToJson(InventoryEntry entry) => {
  'id': entry.id.toJson(),
  'ownerId': entry.ownerId.toJson(),
  'product': entry.product.toJson(),
  'quantity': entry.quantity,
  'expiryDate': entry.expiryDate?.toUtc().toIso8601String(),
  'estimated': entry.estimated,
  'estimatedFromHistory': entry.estimatedFromHistory,
  'registeredAt': entry.registeredAt?.toUtc().toIso8601String(),
  'locationId': entry.locationId,
  'notes': entry.notes,
  'tags': entry.tags,
  'legacyProductId': entry.legacyProductId,
  'createdAt': entry.createdAt?.toUtc().toIso8601String(),
  'updatedAt': entry.updatedAt?.toUtc().toIso8601String(),
};

InventoryEntry _inventoryEntryFromJson(Map<String, dynamic> json) =>
    InventoryEntry(
      id: InventoryEntryId.fromJson(json['id'] as String),
      ownerId: OwnerId.fromJson(json['ownerId'] as String),
      product: ProductSnapshot.fromJson(
        json['product'] as Map<String, dynamic>,
      ),
      quantity: json['quantity'] as int,
      expiryDate: _parseDate(json['expiryDate']),
      estimated: json['estimated'] as bool? ?? false,
      estimatedFromHistory: json['estimatedFromHistory'] as bool?,
      registeredAt: _parseDate(json['registeredAt']),
      locationId: json['locationId'] as String?,
      notes: json['notes'] as String?,
      tags: [for (final t in (json['tags'] as List? ?? const [])) t as String],
      legacyProductId: json['legacyProductId'] as String?,
      createdAt: _parseDate(json['createdAt']),
      updatedAt: _parseDate(json['updatedAt']),
    );

Map<String, dynamic> shoppingEntryToJson(ShoppingListEntry entry) => {
  'id': entry.id.toJson(),
  'ownerId': entry.ownerId.toJson(),
  'listId': entry.listId,
  'product': entry.product.toJson(),
  'quantity': entry.quantity,
  'checked': entry.checked,
  'notes': entry.notes,
  'pendingOperationId': entry.pendingOperationId?.toJson(),
  'boughtAt': entry.boughtAt?.toUtc().toIso8601String(),
  'legacyProductId': entry.legacyProductId,
  'legacyTextItemId': entry.legacyTextItemId,
  'createdAt': entry.createdAt?.toUtc().toIso8601String(),
  'updatedAt': entry.updatedAt?.toUtc().toIso8601String(),
};

ShoppingListEntry _shoppingEntryFromJson(Map<String, dynamic> json) =>
    ShoppingListEntry(
      id: ListEntryId.fromJson(json['id'] as String),
      ownerId: OwnerId.fromJson(json['ownerId'] as String),
      listId: json['listId'] as String,
      product: ProductSnapshot.fromJson(
        json['product'] as Map<String, dynamic>,
      ),
      quantity: json['quantity'] as int,
      checked: json['checked'] as bool? ?? false,
      notes: json['notes'] as String?,
      pendingOperationId: json['pendingOperationId'] == null
          ? null
          : OperationId.fromJson(json['pendingOperationId'] as String),
      boughtAt: _parseDate(json['boughtAt']),
      legacyProductId: json['legacyProductId'] as String?,
      legacyTextItemId: json['legacyTextItemId'] as String?,
      createdAt: _parseDate(json['createdAt']),
      updatedAt: _parseDate(json['updatedAt']),
    );

Map<String, dynamic> pendingBuyToJson(PendingBuyOperation op) => {
  'operationId': op.operationId.toJson(),
  'ownerId': op.ownerId.toJson(),
  'listEntryId': op.listEntryId.toJson(),
  'lines': [for (final line in op.lines) line.toJson()],
  'createdAt': op.createdAt?.toUtc().toIso8601String(),
};

PendingBuyOperation _pendingBuyFromJson(Map<String, dynamic> json) =>
    PendingBuyOperation(
      operationId: OperationId.fromJson(json['operationId'] as String),
      ownerId: OwnerId.fromJson(json['ownerId'] as String),
      listEntryId: ListEntryId.fromJson(json['listEntryId'] as String),
      lines: StockLine.listFromJson(json['lines']),
      createdAt: _parseDate(json['createdAt']),
    );

DateTime? _parseDate(Object? value) =>
    value is String ? DateTime.parse(value) : null;
