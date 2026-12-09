/// The inventory domain's public boundary (ADR 0013, #771).
///
/// Everything behind this interface is the domain's own: the caller names a
/// change with a [StockCommand] and learns its result through
/// [StockOutcome] and [RevertOutcome], without knowing where or how the
/// stock is kept. A backend swap inside `src/` changes neither a contract
/// nor a caller.
library;

import '../../contracts/ids.dart';
import '../../contracts/stock_command.dart';
import '../../contracts/stock_outcome.dart';

/// Applies and reverts stock effects for an owner.
abstract class InventoryApi {
  /// Applies [command] under its [StockCommand.operationId].
  ///
  /// Applying the same `operationId` twice is a no-op the second time: the
  /// outcome reports `duplicate: true` and the state that operation left
  /// behind, and stock is not mutated again. A revert of the effect is also
  /// a later `revertEffect` call away.
  Future<StockOutcome> applyStock(StockCommand command);

  /// Reverts the effect [operationId] applied for [ownerId], once.
  ///
  /// A partially consumed effect is reverted as far as it can be: only the
  /// remaining units are removed, stock never goes negative, and the outcome
  /// reports the unrestorable units in [RevertOutcome.shortfall] (D6).
  /// Reverting a missing or already-reverted operation reports
  /// `reverted: false` and changes nothing.
  Future<RevertOutcome> revertEffect(OwnerId ownerId, OperationId operationId);
}
