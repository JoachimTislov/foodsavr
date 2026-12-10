import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/shelf_life.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';

import '../support/fake_product_repository.dart';

void main() {
  final date = DateTime(2027, 1, 15);
  final registered = DateTime(2026, 12, 10);

  Product unmatchedLine({int units = 3}) => Product(
    id: 'line',
    name: 'Milk',
    description: '',
    userId: 'user-1',
    expiries: [
      ExpiryEntry(
        quantity: units,
        expirationDate: date,
        estimated: true,
        unmatched: true,
        registeredAt: registered,
      ),
    ],
  );

  (ProductService, FakeProductRepository, SessionReceiptLineTracker) serviceFor(
    Product product,
  ) {
    final repository = FakeProductRepository([product]);
    final tracker = SessionReceiptLineTracker()
      ..track(
        productId: product.id,
        lineName: 'MELK',
        units: product.quantity,
        chain: 'Rema 1000',
      );
    final service = ProductService(
      repository,
      ProductModelValidator(),
      ShelfLifeService(),
      Logger(level: Level.off),
      receiptLines: tracker,
    );
    return (service, repository, tracker);
  }

  test(
    'matching consumes unmatched units so they cannot be matched again',
    () async {
      final line = unmatchedLine();
      final (service, repository, tracker) = serviceFor(line);

      final first = await service.matchReceiptLine(
        line,
        '7038010000065',
        date,
        estimated: false,
        quantity: 1,
        registeredAt: DateTime(2026, 12, 11),
      );

      expect(tracker.openUnitsFor(line.id), 2);
      expect(first.expiries.where((e) => e.unmatched).single.quantity, 2);
      expect(first.expiries.where((e) => !e.unmatched).single.quantity, 1);

      await service.matchReceiptLine(
        repository.products.single,
        '7038010000065',
        date,
        estimated: false,
        quantity: 2,
        registeredAt: DateTime(2026, 12, 12),
      );

      expect(tracker.openUnitsFor(line.id), 0);
      expect(
        repository.products.single.expiries.any((e) => e.unmatched),
        isFalse,
      );
      await expectLater(
        service.matchReceiptLine(
          repository.products.single,
          '7038010000065',
          date,
          estimated: false,
          quantity: 1,
          registeredAt: DateTime(2026, 12, 13),
        ),
        throwsA(isA<ReceiptLineChanged>()),
      );
    },
  );

  test(
    'matching on the same date as the estimate keeps leftover unmatched units',
    () async {
      final line = unmatchedLine();
      final (service, _, tracker) = serviceFor(line);

      final matched = await service.matchReceiptLine(
        line,
        '7038010000065',
        date,
        estimated: false,
        quantity: 1,
        registeredAt: DateTime(2026, 12, 11),
      );

      expect(matched.expiries, hasLength(2));
      expect(
        matched.expiries.singleWhere((e) => e.unmatched),
        ExpiryEntry(
          quantity: 2,
          expirationDate: date,
          estimated: true,
          unmatched: true,
          registeredAt: registered,
        ),
      );
      expect(
        matched.expiries.singleWhere((e) => !e.unmatched).estimated,
        isFalse,
      );
      expect(tracker.openUnitsFor(line.id), 2);
    },
  );

  test(
    'confirming the last estimated batch keeps the receipt line open',
    () async {
      final line = unmatchedLine(units: 1);
      final (service, _, tracker) = serviceFor(line);
      final confirmedDate = DateTime(2027, 1, 20);

      final confirmed = await service.confirmExpiry(
        line.id,
        line.expiries.single,
        confirmedDate,
      );

      expect(confirmed.expiries.single.estimated, isFalse);
      expect(confirmed.expiries.single.unmatched, isTrue);
      expect(confirmed.expiries.single.registeredAt, registered);
      expect(tracker.openUnitsFor(line.id), 1);
    },
  );

  test(
    'confirming onto an occupied date keeps the original registration date',
    () async {
      final occupiedAt = DateTime(2026, 11, 1);
      final occupied = unmatchedLine(units: 1).copyWith(
        expiries: [
          ExpiryEntry(
            quantity: 1,
            expirationDate: date,
            registeredAt: occupiedAt,
          ),
          unmatchedLine(units: 1).expiries.single,
        ],
      );
      final (service, _, _) = serviceFor(occupied);

      final confirmed = await service.confirmExpiry(
        occupied.id,
        occupied.expiries.last,
        date,
      );

      expect(confirmed.expiries.map((e) => e.registeredAt), [
        occupiedAt,
        registered,
      ]);
      expect(confirmed.expiries.first.unmatched, isFalse);
      expect(confirmed.expiries.last.unmatched, isTrue);
    },
  );

  test('takeStock consumes unmatched units and undo restores them', () async {
    final line = unmatchedLine();
    final (service, _, tracker) = serviceFor(line);

    final taken = await service.takeStock(
      line.id,
      type: InventoryCommandType.consumed,
      quantity: 1,
    );

    expect(taken.unmatchedUnits, 1);
    expect(tracker.openUnitsFor(line.id), 2);
    expect(taken.commands.single.unmatched, isTrue);

    final restored = await service.undoStockCommand(taken);

    expect(tracker.openUnitsFor(line.id), 3);
    expect(restored.expiries.single.unmatched, isTrue);
    expect(restored.quantity, 3);
  });
}
