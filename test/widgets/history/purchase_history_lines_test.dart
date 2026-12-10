import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/purchase_observed.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/services/purchase_history_service.dart';
import 'package:foodsavr/widgets/history/purchase_history_lines.dart';

const _owner = OwnerId('user');

void main() {
  final at = DateTime.utc(2026, 3, 2, 12);
  final earlier = DateTime.utc(2026, 3, 1, 12);

  PurchaseRecorded receipt({
    required String name,
    double? unitPrice,
    String? currency,
    double quantity = 1,
    DateTime? occurredAt,
  }) {
    final when = occurredAt ?? at;
    final item = PurchasedItem(
      product: ProductSnapshot(productId: ProductId(name), name: name),
      quantity: quantity,
      unitPrice: unitPrice,
      currency: currency,
    );
    return PurchaseRecorded(
      eventId: 'purchase:receipt:$name',
      ownerId: _owner,
      occurredAt: when,
      observation: PurchaseObserved(
        observationId: 'purchase:receipt:$name',
        ownerId: _owner,
        occurredAt: when,
        store: 'Kiwi',
        items: [item],
      ),
    );
  }

  test('keeps a receipt line with name, time, source, and spend', () {
    final lines = purchaseHistoryLines(
      events: [
        PurchaseRecorded(
          eventId: 'purchase:receipt:trip',
          ownerId: _owner,
          occurredAt: at,
          observation: PurchaseObserved(
            observationId: 'purchase:receipt:trip',
            ownerId: _owner,
            occurredAt: at,
            items: const [
              PurchasedItem(
                product: ProductSnapshot(
                  productId: ProductId('milk'),
                  name: 'Milk',
                ),
                quantity: 2,
                unitPrice: 25.5,
                currency: 'NOK',
              ),
              PurchasedItem(
                product: ProductSnapshot(
                  productId: ProductId('bag'),
                  name: 'Paper bag',
                ),
                quantity: 1,
              ),
            ],
          ),
        ),
        ItemBought(
          eventId: 'buy-1',
          ownerId: _owner,
          occurredAt: at,
          listEntryId: const ListEntryId('entry-1'),
          line: const StockLine(
            product: ProductSnapshot(
              productId: ProductId('oats'),
              name: 'Shopping oats',
            ),
            quantity: 1,
          ),
        ),
      ],
      local: [
        {
          'productId': 'bananas',
          'name': 'Weekly bananas',
          'quantity': 1,
          'source': PurchaseSource.manual.name,
          'purchasedAt': at.toIso8601String(),
        },
      ],
    );

    expect(lines, [
      PurchaseHistoryLine(
        name: 'Milk',
        purchasedAt: at,
        origin: PurchaseHistoryOrigin.receipt,
        spend: 51,
        currency: 'NOK',
      ),
      PurchaseHistoryLine(
        name: 'Paper bag',
        purchasedAt: at,
        origin: PurchaseHistoryOrigin.receipt,
      ),
    ]);
    expect(lines.map((line) => line.spendLabel), ['51.00 NOK', null]);
  });

  test('a connected store purchase is the same kind of line', () {
    final lines = purchaseHistoryLines(
      events: [
        PurchaseRecorded(
          eventId: 'purchase:rema:tx-9',
          ownerId: _owner,
          occurredAt: at,
          observation: PurchaseObserved(
            observationId: 'purchase:rema:tx-9',
            ownerId: _owner,
            occurredAt: at,
            store: 'Rema 1000',
            items: const [
              PurchasedItem(
                product: ProductSnapshot(
                  productId: ProductId('yogurt'),
                  name: 'Yogurt',
                ),
                quantity: 1,
                unitPrice: 32,
                currency: 'NOK',
              ),
            ],
          ),
        ),
      ],
      local: const [],
    );

    expect(lines.single.store, 'Rema 1000');
    expect(lines.single.origin, PurchaseHistoryOrigin.store);
    expect(lines.single.spendLabel, '32.00 NOK');
  });

  test('a store purchase without a chain uses no store name', () {
    final lines = purchaseHistoryLines(
      events: [
        PurchaseRecorded(
          eventId: 'purchase:rema:tx-10',
          ownerId: _owner,
          occurredAt: at,
          observation: PurchaseObserved(
            observationId: 'purchase:rema:tx-10',
            ownerId: _owner,
            occurredAt: at,
            items: const [
              PurchasedItem(
                product: ProductSnapshot(
                  productId: ProductId('bread'),
                  name: 'Bread',
                ),
                quantity: 1,
                unitPrice: 10,
              ),
            ],
          ),
        ),
      ],
      local: const [],
    );

    expect(lines.single.store, isNull);
    expect(lines.single.spendLabel, '10.00');
  });

  test('drops a negative price and a blank name', () {
    final lines = purchaseHistoryLines(
      events: [
        receipt(name: '  ', unitPrice: 5, currency: 'NOK'),
        receipt(name: 'Mystery', unitPrice: -1, currency: 'NOK'),
      ],
      local: const [],
    );

    expect(lines.single.name, 'Mystery');
    expect(lines.single.spend, isNull);
  });

  test('a device receipt entry is a line and a check-off is not', () {
    final lines = purchaseHistoryLines(
      events: const [],
      local: [
        {
          'name': 'Bread',
          'source': PurchaseSource.receipt.name,
          'purchasedAt': earlier.toIso8601String(),
        },
        {
          'name': 'Weekly bananas',
          'source': PurchaseSource.manual.name,
          'purchasedAt': at.toIso8601String(),
        },
      ],
    );

    expect(lines, [
      PurchaseHistoryLine(
        name: 'Bread',
        purchasedAt: earlier,
        origin: PurchaseHistoryOrigin.receipt,
      ),
    ]);
  });

  test('orders lines newest first', () {
    final lines = purchaseHistoryLines(
      events: [receipt(name: 'Older', occurredAt: earlier)],
      local: [
        {
          'name': 'Newer',
          'source': PurchaseSource.receipt.name,
          'purchasedAt': at.toIso8601String(),
        },
      ],
    );

    expect(lines.map((line) => line.name), ['Newer', 'Older']);
  });
}
