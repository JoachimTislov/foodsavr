import 'package:injectable/injectable.dart';

import '../api.dart';

/// The session-only [IntakeReceiptLineTracker]: the open receipt lines live
/// in this object and nowhere else (ADR 0013 D5, S4).
///
/// Nothing here is persisted: when the session ends, the lines are gone, and
/// a later session starts with no open lines (#768).
@LazySingleton(as: IntakeReceiptLineTracker)
class SessionReceiptLineTracker implements IntakeReceiptLineTracker {
  final Map<String, IntakeReceiptLine> _lines = {};
  final Map<String, IntakeReceiptLine> _known = {};

  @override
  void track({
    required String productId,
    required String lineName,
    required int units,
    String? chain,
  }) {
    if (units <= 0) return;
    final line = IntakeReceiptLine(
      productId: productId,
      chain: chain,
      lineName: lineName,
      remainingUnits: units,
    );
    _lines[productId] = line;
    _known[productId] = line;
  }

  @override
  IntakeReceiptLine? entryFor(String productId) => _lines[productId];

  @override
  int openUnitsFor(String productId) => _lines[productId]?.remainingUnits ?? 0;

  @override
  IntakeReceiptLine? consume(String productId, int units) {
    final entry = _lines[productId];
    if (entry == null) return null;
    final remaining = entry.remainingUnits - units;
    if (remaining <= 0) {
      _lines.remove(productId);
    } else {
      _lines[productId] = IntakeReceiptLine(
        productId: productId,
        chain: entry.chain,
        lineName: entry.lineName,
        remainingUnits: remaining,
      );
    }
    return entry;
  }

  @override
  void restore(String productId, int units) {
    if (units <= 0) return;
    final current = _lines[productId];
    final known = current ?? _known[productId];
    if (known == null) return;
    final line = IntakeReceiptLine(
      productId: productId,
      chain: known.chain,
      lineName: known.lineName,
      remainingUnits: (current?.remainingUnits ?? 0) + units,
    );
    _lines[productId] = line;
    _known[productId] = line;
  }

  @override
  void clear() {
    _lines.clear();
    _known.clear();
  }
}
