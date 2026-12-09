/// A shared in-memory [InventoryApi] fake for the tests of other domains.
///
/// It mirrors the Firestore adapter's semantics exactly: idempotent
/// `applyStock` per `operationId`, revert-once `revertEffect`, and the
/// partial-consumption shortfall of D6, so a caller's tests run against the
/// same behavior as production without Firestore.
library;

import '../../contracts/ids.dart';
import '../../contracts/stock_command.dart';
import '../../contracts/stock_outcome.dart';
import 'api.dart';

/// An [InventoryApi] that keeps stock in memory and records every call.
class FakeInventoryApi implements InventoryApi {
  final Map<String, num> _stock = {};
  final Map<String, _FakeEffect> _effects = {};

  /// Every command this fake applied, in call order.
  final List<StockCommand> appliedCommands = [];

  /// Every revert this fake was asked to perform, in call order.
  final List<(OwnerId, OperationId)> revertCalls = [];

  /// The quantity of [productId] currently in stock.
  num stockOf(ProductId productId) => _stock[productId.value] ?? 0;

  /// Whether [operationId] was applied and not reverted since.
  bool hasEffect(OperationId operationId) =>
      _effects[operationId.value]?.reverted == false;

  @override
  Future<StockOutcome> applyStock(StockCommand command) async {
    final existing = _effects[command.operationId.value];
    if (existing != null) {
      return StockOutcome(
        operationId: command.operationId,
        ownerId: command.ownerId,
        entries: [
          for (final line in command.lines)
            StockEntry(
              product: line.product,
              quantity: stockOf(line.product.productId).toDouble(),
            ),
        ],
        duplicate: true,
      );
    }

    appliedCommands.add(command);
    final lines = <(ProductId, num)>[];
    final entries = <StockEntry>[];
    for (final line in command.lines) {
      final productId = line.product.productId.value;
      final current = _stock[productId] ?? 0;
      final applied = command is AddStockCommand
          ? line.quantity
          : line.quantity < current
          ? line.quantity
          : current;
      _stock[productId] = command is AddStockCommand
          ? current + applied
          : current - applied;
      lines.add((line.product.productId, applied));
      entries.add(
        StockEntry(
          product: line.product,
          quantity: _stock[productId]!.toDouble(),
        ),
      );
    }
    _effects[command.operationId.value] = _FakeEffect(
      ownerId: command.ownerId.value,
      kind: command.type,
      lines: lines,
    );
    return StockOutcome(
      operationId: command.operationId,
      ownerId: command.ownerId,
      entries: entries,
      duplicate: false,
    );
  }

  @override
  Future<RevertOutcome> revertEffect(
    OwnerId ownerId,
    OperationId operationId,
  ) async {
    revertCalls.add((ownerId, operationId));
    final effect = _effects[operationId.value];
    if (effect == null || effect.reverted || effect.ownerId != ownerId.value) {
      return RevertOutcome(
        operationId: operationId,
        ownerId: ownerId,
        reverted: false,
      );
    }

    var shortfall = 0;
    for (final (productId, quantity) in effect.lines) {
      final key = productId.value;
      final current = _stock[key] ?? 0;
      if (effect.kind == 'add') {
        final removed = quantity < current ? quantity : current;
        _stock[key] = current - removed;
        shortfall += (quantity - removed).round();
      } else {
        _stock[key] = current + quantity;
      }
    }
    effect.reverted = true;
    return RevertOutcome(
      operationId: operationId,
      ownerId: ownerId,
      reverted: true,
      shortfall: shortfall,
    );
  }
}

class _FakeEffect {
  _FakeEffect({required this.ownerId, required this.kind, required this.lines});

  final String ownerId;
  final String kind;
  final List<(ProductId, num)> lines;
  bool reverted = false;
}
