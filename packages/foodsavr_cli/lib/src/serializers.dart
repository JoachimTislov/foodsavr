/// JSON serializers for domain models exposed by the FoodSavr text CLI.
library;

import 'package:contracts/domain_event.dart';
import 'package:contracts/product_snapshot.dart';
import 'package:contracts/stock_outcome.dart';
import 'package:core/core.dart';
import 'package:domain/catalog.dart';
import 'package:domain/insights.dart';
import 'package:domain/inventory.dart';
import 'package:domain/local.dart';
import 'package:domain/shopping_lists.dart';
import 'package:domain/suggestions.dart';

/// Formats [date] as `YYYY-MM-DD`, or `null` when absent.
String? formatIsoDate(DateTime? date) {
  if (date == null) return null;
  final u = date.toUtc();
  final y = u.year.toString().padLeft(4, '0');
  final m = u.month.toString().padLeft(2, '0');
  final d = u.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Parses an ISO date (`YYYY-MM-DD`) into a UTC calendar day.
DateTime parseIsoDate(String raw) {
  final trimmed = raw.trim();
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(trimmed);
  if (match == null) {
    throw FormatException('Expected YYYY-MM-DD date, got "$raw"');
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final parsed = DateTime.utc(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    throw FormatException('Invalid calendar date "$raw"');
  }
  return parsed;
}

Map<String, Object?> productSnapshotToJson(ProductSnapshot product) => {
  'productId': product.productId.value,
  'name': product.name,
  if (product.barcode != null) 'barcode': product.barcode,
  if (product.category != null) 'category': product.category,
  if (product.unit != null) 'unit': product.unit,
};

Map<String, Object?> inventoryEntryToJson(InventoryEntry entry) => {
  'id': entry.id.value,
  'ownerId': entry.ownerId.value,
  'product': productSnapshotToJson(entry.product),
  'quantity': entry.quantity,
  'expiryDate': formatIsoDate(entry.expiryDate),
  'estimated': entry.estimated,
  if (entry.estimatedFromHistory != null)
    'estimatedFromHistory': entry.estimatedFromHistory,
  if (entry.registeredAt != null)
    'registeredAt': entry.registeredAt!.toUtc().toIso8601String(),
  if (entry.locationId != null) 'locationId': entry.locationId,
  if (entry.notes != null) 'notes': entry.notes,
  if (entry.tags.isNotEmpty) 'tags': entry.tags,
  if (entry.createdAt != null)
    'createdAt': entry.createdAt!.toUtc().toIso8601String(),
  if (entry.updatedAt != null)
    'updatedAt': entry.updatedAt!.toUtc().toIso8601String(),
};

Map<String, Object?> stockOutcomeToJson(StockOutcome outcome) =>
    outcome.toJson();

Map<String, Object?> revertOutcomeToJson(RevertOutcome outcome) =>
    outcome.toJson();

Map<String, Object?> shoppingEntryToJson(ShoppingListEntry entry) => {
  'id': entry.id.value,
  'ownerId': entry.ownerId.value,
  'listId': entry.listId,
  'product': productSnapshotToJson(entry.product),
  'quantity': entry.quantity,
  'checked': entry.checked,
  if (entry.notes != null) 'notes': entry.notes,
  if (entry.pendingOperationId != null)
    'pendingOperationId': entry.pendingOperationId!.value,
  if (entry.boughtAt != null)
    'boughtAt': entry.boughtAt!.toUtc().toIso8601String(),
  if (entry.createdAt != null)
    'createdAt': entry.createdAt!.toUtc().toIso8601String(),
  if (entry.updatedAt != null)
    'updatedAt': entry.updatedAt!.toUtc().toIso8601String(),
};

Map<String, Object?> pendingBuyToJson(PendingBuyOperation op) => {
  'operationId': op.operationId.value,
  'ownerId': op.ownerId.value,
  'listEntryId': op.listEntryId.value,
  'lines': [for (final line in op.lines) line.toJson()],
  if (op.createdAt != null)
    'createdAt': op.createdAt!.toUtc().toIso8601String(),
};

Map<String, Object?> buyOutcomeToJson(BuyEntryOutcome outcome) => {
  'entry': shoppingEntryToJson(outcome.entry),
  'duplicate': outcome.duplicate,
  'queued': outcome.queued,
  if (outcome.stockOutcome != null)
    'stockOutcome': stockOutcomeToJson(outcome.stockOutcome!),
};

Map<String, Object?> catalogEntryToJson(CatalogEntry entry) => {
  'id': entry.id,
  'ownerId': entry.ownerId.value,
  'name': entry.name,
  if (entry.barcode != null) 'barcode': entry.barcode,
  if (entry.brand != null) 'brand': entry.brand,
  if (entry.category != null) 'category': entry.category,
  if (entry.defaultShelfLifeDays != null)
    'defaultShelfLifeDays': entry.defaultShelfLifeDays,
  if (entry.unit != null) 'unit': entry.unit,
  if (entry.updatedAt != null)
    'updatedAt': entry.updatedAt!.toUtc().toIso8601String(),
};

Map<String, Object?> pipelineResultToJson(PipelineResult result) => {
  'item': {
    'id': result.item.id,
    'rawName': result.item.rawName,
    'normalizedName': result.item.normalizedName,
    'quantity': result.item.quantity,
    'unit': result.item.unit.name,
    if (result.item.barcode != null) 'barcode': result.item.barcode,
    'source': result.item.source.name,
    if (result.item.matchedProductId != null)
      'matchedProductId': result.item.matchedProductId,
    'matchConfidence': result.item.matchConfidence,
    if (result.item.inferredShelfLifeDays != null)
      'inferredShelfLifeDays': result.item.inferredShelfLifeDays,
  },
  'match': result.match.hasMatch
      ? {
          'productId': result.match.product!.id,
          'name': result.match.product!.name,
          if (result.match.product!.barcode != null)
            'barcode': result.match.product!.barcode,
          'confidence': result.match.confidence,
        }
      : null,
  'decision': result.decision.name,
  'needsConfirmation': result.needsConfirmation,
  'shelfLifeDays': result.shelfLifeDays,
};

Map<String, Object?> intakeIngestResultToJson(IntakeIngestResult result) => {
  'pipeline': pipelineResultToJson(result.pipelineResult),
  'committed': result.committed,
  'inferredExpiryDate': formatIsoDate(result.inferredExpiryDate),
  if (result.entry != null) 'entry': inventoryEntryToJson(result.entry!),
};

Map<String, Object?> expiringSnapshotToJson(ExpiringSnapshot snapshot) => {
  'asOf': snapshot.asOf.toUtc().toIso8601String(),
  'windowDays': snapshot.windowDays,
  'totalUnitsAtRisk': snapshot.totalUnitsAtRisk,
  'expired': [for (final e in snapshot.expired) inventoryEntryToJson(e)],
  'expiringSoon': [
    for (final e in snapshot.expiringSoon) inventoryEntryToJson(e),
  ],
};

Map<String, Object?> wasteProjectionToJson(WasteProjection projection) => {
  'since': projection.since.toUtc().toIso8601String(),
  'until': projection.until.toUtc().toIso8601String(),
  'consumedUnits': projection.consumedUnits,
  'discardedUnits': projection.discardedUnits,
  'revertedShortfallUnits': projection.revertedShortfallUnits,
  'wasteRatio': projection.wasteRatio,
  'topDiscardedProducts': [
    for (final item in projection.topDiscardedProducts)
      {
        'product': productSnapshotToJson(item.product),
        'discardedUnits': item.discardedUnits,
        'consumedUnits': item.consumedUnits,
      },
  ],
};

Map<String, Object?> spendProjectionToJson(SpendProjection projection) => {
  'since': projection.since.toUtc().toIso8601String(),
  'until': projection.until.toUtc().toIso8601String(),
  'observedPurchaseCount': projection.observedPurchaseCount,
  'totalsByCurrency': projection.totalsByCurrency,
  'totalsByStore': projection.totalsByStore,
};

Map<String, Object?> activityEntryToJson(ActivityFeedEntry entry) => {
  'eventId': entry.eventId,
  'ownerId': entry.ownerId.value,
  'occurredAt': entry.occurredAt.toUtc().toIso8601String(),
  'kind': entry.kind.name,
  if (entry.summaryName != null) 'summaryName': entry.summaryName,
  'quantity': entry.quantity,
  if (entry.shortfall != null) 'shortfall': entry.shortfall,
};

Map<String, Object?> shoppingSuggestionToJson(ShoppingSuggestion suggestion) =>
    {
      'product': productSnapshotToJson(suggestion.product),
      'suggestedQuantity': suggestion.suggestedQuantity,
      'reason': suggestion.reason.name,
      'score': suggestion.score,
      if (suggestion.averageIntervalDays != null)
        'averageIntervalDays': suggestion.averageIntervalDays,
      if (suggestion.lastConsumedAt != null)
        'lastConsumedAt': suggestion.lastConsumedAt!.toUtc().toIso8601String(),
    };

Map<String, Object?> learnedShelfLifeToJson(LearnedShelfLife shelfLife) => {
  'productId': shelfLife.productId.value,
  'medianDays': shelfLife.medianDays,
  'sampleCount': shelfLife.sampleCount,
  'minDays': shelfLife.minDays,
  'maxDays': shelfLife.maxDays,
  'updatedAt': shelfLife.updatedAt.toUtc().toIso8601String(),
};

Map<String, Object?> domainEventToJson(DomainEvent event) => event.toJson();

Map<String, Object?> workspaceSummaryToJson(WorkspaceSummary summary) => {
  'ownerId': summary.ownerId.value,
  'inStockEntryCount': summary.inStockEntryCount,
  'totalUnitsInStock': summary.totalUnitsInStock,
  'expiredCount': summary.expiringSnapshot.expired.length,
  'expiringSoonCount': summary.expiringSnapshot.expiringSoon.length,
  'totalUnitsAtRisk': summary.expiringSnapshot.totalUnitsAtRisk,
  'uncheckedShoppingCount': summary.uncheckedShoppingCount,
  'pendingBuyCount': summary.pendingBuyCount,
  'catalogCount': summary.catalogCount,
  'wasteProjection': wasteProjectionToJson(summary.wasteProjection),
  'topSuggestions': [
    for (final s in summary.topSuggestions) shoppingSuggestionToJson(s),
  ],
};

Map<String, Object?> catalogCandidateToJson(CatalogCandidate candidate) => {
  'id': candidate.id,
  'status': candidate.status.name,
  'submittedAt': candidate.submittedAt.toUtc().toIso8601String(),
  if (candidate.reviewedAt != null)
    'reviewedAt': candidate.reviewedAt!.toUtc().toIso8601String(),
  if (candidate.reviewedBy != null) 'reviewedBy': candidate.reviewedBy,
  if (candidate.reviewNote != null) 'reviewNote': candidate.reviewNote,
  'entry': catalogEntryToJson(candidate.entry),
};
