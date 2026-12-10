import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_command.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/contracts/stock_outcome.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/session_intake_api.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';

const owner = OwnerId('owner-1');
const milk = ProductSnapshot(productId: ProductId('milk'), name: 'Milk');
const bread = ProductSnapshot(productId: ProductId('bread'), name: 'Bread');
const cheese = ProductSnapshot(productId: ProductId('cheese'), name: 'Cheese');
final occurredAt = DateTime.utc(2026, 12, 9);

IntakeSubmission cameraSubmit({
  String sourceId = 'receipt-1',
  List<IntakeItem> items = const [],
}) => IntakeSubmission.camera(ownerId: owner, sourceId: sourceId, items: items);

/// An [InventoryApi] wrapper that records how many calls ever ran at the
/// same time, so a test can prove that ingests of one source serialize.
class TrackingInventoryApi implements InventoryApi {
  TrackingInventoryApi(this.inner);

  final FakeInventoryApi inner;
  int active = 0;
  int peak = 0;

  @override
  Future<StockOutcome> applyStock(StockCommand command) async {
    active++;
    peak = math.max(peak, active);
    // A real await, so calls that are not serialized would overlap here.
    await Future<void>.delayed(Duration.zero);
    try {
      return await inner.applyStock(command);
    } finally {
      active--;
    }
  }

  @override
  Future<RevertOutcome> revertEffect(
    OwnerId ownerId,
    OperationId operationId,
  ) async {
    active++;
    peak = math.max(peak, active);
    await Future<void>.delayed(Duration.zero);
    try {
      return await inner.revertEffect(ownerId, operationId);
    } finally {
      active--;
    }
  }

  /// A forwarding double owns no legacy data, so it migrates nothing.
  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async => 0;
}

void main() {
  group('SessionIntakeApi', () {
    test(
      'review is stateless: no inventory write, nothing persisted',
      () async {
        final inventory = FakeInventoryApi();
        final intake = SessionIntakeApi(inventory);

        final review = await intake.review(
          cameraSubmit(items: [IntakeItem(product: milk, quantity: 2)]),
        );

        expect(inventory.appliedCommands, isEmpty);
        expect(inventory.revertCalls, isEmpty);
        expect(review.isPart, true);
        expect(review.pending.single.product, milk);
      },
    );

    test('an external submit without its external id is rejected', () async {
      final intake = SessionIntakeApi(FakeInventoryApi());

      await expectLater(
        intake.review(
          const IntakeSubmission(
            ownerId: owner,
            sourceId: 'receipt-1',
            channel: IntakeChannel.external,
            items: [],
          ),
        ),
        throwsArgumentError,
      );
    });

    test('a camera pass applies under a fresh explicit operation id', () async {
      final inventory = FakeInventoryApi();
      final intake = SessionIntakeApi(inventory);
      final review = await intake.review(
        cameraSubmit(items: [IntakeItem(product: milk, quantity: 2)]),
      );

      final applied = await intake.applyKept(review);
      expect(applied, isNotNull);
      expect(applied!.pass.operationId.value, startsWith('camera-'));
      expect(
        inventory.appliedCommands.single.operationId,
        applied.pass.operationId,
      );
      expect(inventory.appliedCommands.single, isA<AddStockCommand>());
      expect(inventory.stockOf(const ProductId('milk')), 2);

      // A rescan is a new submit, so its pass gets its own fresh id.
      final rescan = await intake.review(
        cameraSubmit(items: [IntakeItem(product: milk, quantity: 1)]),
      );
      final appliedAgain = await intake.applyKept(rescan);
      expect(appliedAgain!.pass.operationId, isNot(applied.pass.operationId));
      expect(inventory.stockOf(const ProductId('milk')), 3);
    });

    test(
      'an external pass applies under a deterministic source-namespaced operation id',
      () async {
        final inventory = FakeInventoryApi();
        final intake = SessionIntakeApi(inventory);
        final items = [IntakeItem(product: milk, quantity: 2)];
        final review = await intake.review(
          IntakeSubmission.external(
            ownerId: owner,
            sourceId: 'loyalty-1',
            externalId: 'tx-42',
            items: items,
          ),
        );

        final applied = await intake.applyKept(review);
        expect(applied!.pass.operationId.value, 'u:loyalty-1:tx-42#1');

        // Re-ingesting the same external transaction in a second session maps
        // to the same operation id, so the inventory reports a duplicate
        // instead of adding twice.
        final rescan = await intake.review(
          IntakeSubmission.external(
            ownerId: owner,
            sourceId: 'loyalty-1',
            externalId: 'tx-42',
            items: items,
          ),
        );
        final again = await intake.applyKept(rescan);
        expect(again!.outcome.duplicate, true);
        expect(again.pass.operationId.value, 'u:loyalty-1:tx-42#1');
        expect(inventory.stockOf(const ProductId('milk')), 2);
        expect(inventory.appliedCommands, hasLength(1));

        // A different provider reporting the same externalId gets its own
        // operation id and still adds stock.
        final otherProvider = await intake.review(
          IntakeSubmission.external(
            ownerId: owner,
            sourceId: 'loyalty-2',
            externalId: 'tx-42',
            items: [IntakeItem(product: milk, quantity: 3)],
          ),
        );
        final appliedOther = await intake.applyKept(otherProvider);
        expect(appliedOther!.outcome.duplicate, false);
        expect(appliedOther.pass.operationId.value, 'u:loyalty-2:tx-42#1');
        expect(inventory.stockOf(const ProductId('milk')), 5);
        expect(inventory.appliedCommands, hasLength(2));
      },
    );

    test(
      'external operation ids avoid separator collisions and stay within 200 chars',
      () async {
        final inventory = FakeInventoryApi();
        final intake = SessionIntakeApi(inventory);

        final first = await intake.applyKept(
          await intake.review(
            IntakeSubmission.external(
              ownerId: owner,
              sourceId: 'a:b',
              externalId: 'c/d',
              items: [IntakeItem(product: milk, quantity: 1)],
            ),
          ),
        );
        final second = await intake.applyKept(
          await intake.review(
            IntakeSubmission.external(
              ownerId: owner,
              sourceId: 'a',
              externalId: 'b:c/d',
              items: [IntakeItem(product: milk, quantity: 1)],
            ),
          ),
        );
        expect(first!.pass.operationId, isNot(second!.pass.operationId));
        expect(first.pass.operationId.value, isNot(contains('/')));
        expect(second.pass.operationId.value, isNot(contains('/')));
        expect(inventory.stockOf(const ProductId('milk')), 2);

        final longExternalId = 'x' * 220;
        final longFirst = await intake.applyKept(
          await intake.review(
            IntakeSubmission.external(
              ownerId: owner,
              sourceId: 'provider',
              externalId: longExternalId,
              items: [IntakeItem(product: bread, quantity: 1)],
            ),
          ),
        );
        final longSecond = await intake.applyKept(
          await intake.review(
            IntakeSubmission.external(
              ownerId: owner,
              sourceId: 'provider',
              externalId: longExternalId,
              items: [IntakeItem(product: bread, quantity: 1)],
            ),
          ),
        );
        expect(longFirst!.pass.operationId.value, startsWith('h:'));
        expect(longFirst.pass.operationId.value.length, lessThanOrEqualTo(200));
        expect(longFirst.pass.operationId, longSecond!.pass.operationId);
        expect(longSecond.outcome.duplicate, true);
      },
    );

    test(
      'apply-match adds to the matched product and revert restores it',
      () async {
        final inventory = FakeInventoryApi();
        final intake = SessionIntakeApi(inventory);
        final review = await intake.review(
          cameraSubmit(items: [IntakeItem(product: milk, quantity: 5)]),
        );

        final applied = await intake.applyKept(review);
        expect(inventory.stockOf(const ProductId('milk')), 5);

        final reverted = await intake.revertPass(review, applied!.pass);
        expect(reverted.reverted, true);
        expect(reverted.shortfall, 0);
        expect(inventory.stockOf(const ProductId('milk')), 0);
        expect(applied.pass.reverted, true);
        expect(review.pending.single.product, milk);
      },
    );

    test(
      'reverting an applied match reports a partial-consumption shortfall',
      () async {
        final inventory = FakeInventoryApi();
        final intake = SessionIntakeApi(inventory);
        final review = await intake.review(
          cameraSubmit(items: [IntakeItem(product: milk, quantity: 5)]),
        );
        final applied = await intake.applyKept(review);

        // Two of the five units were eaten before the user changed their mind.
        await inventory.applyStock(
          ConsumeStockCommand(
            operationId: const OperationId('eat-2'),
            ownerId: owner,
            lines: [const StockLine(product: milk, quantity: 2)],
            occurredAt: occurredAt,
          ),
        );

        final reverted = await intake.revertPass(review, applied!.pass);
        expect(reverted.reverted, true);
        expect(reverted.shortfall, 2);
        expect(inventory.stockOf(const ProductId('milk')), 0);
      },
    );

    test(
      'double submits of one source apply once, serialized (#731)',
      () async {
        final inventory = TrackingInventoryApi(FakeInventoryApi());
        final intake = SessionIntakeApi(inventory);
        final review = await intake.review(
          cameraSubmit(items: [IntakeItem(product: milk, quantity: 5)]),
        );

        final results = await Future.wait([
          intake.applyKept(review),
          intake.applyKept(review),
        ]);

        // One of the two double submits wrote the stock; the other found
        // nothing pending.
        expect(results.whereType<IntakeApply>(), hasLength(1));
        expect(inventory.inner.stockOf(const ProductId('milk')), 5);
        expect(inventory.inner.appliedCommands, hasLength(1));
        // No two calls of the same source ever ran at the same time.
        expect(inventory.peak, 1);
      },
    );

    test('an apply and a revert of one source serialize (#731)', () async {
      final inventory = TrackingInventoryApi(FakeInventoryApi());
      final intake = SessionIntakeApi(inventory);
      final review = await intake.review(
        cameraSubmit(items: [IntakeItem(product: milk, quantity: 5)]),
      );
      final applied = await intake.applyKept(review);
      inventory.active = 0;
      inventory.peak = 0;

      await Future.wait([
        intake.revertPass(review, applied!.pass),
        intake.applyKept(review),
      ]);

      expect(inventory.peak, 1);
      expect(inventory.inner.stockOf(const ProductId('milk')), anyOf(0, 5));
    });

    test(
      'multi-pass confirmation keeps a part pending until it is applied (#193)',
      () async {
        final inventory = FakeInventoryApi();
        final intake = SessionIntakeApi(inventory);
        final review = await intake.review(
          cameraSubmit(
            items: [
              IntakeItem(product: milk, quantity: 1),
              IntakeItem(product: bread, quantity: 2),
              IntakeItem(product: cheese, quantity: 3),
            ],
          ),
        );

        // The first pass confirms only the first line.
        final first = await intake.applyKept(review, only: {0});
        expect(first!.pass.itemIndexes, {0});
        expect(review.isPart, true);
        expect(review.isComplete, false);
        expect(inventory.stockOf(const ProductId('milk')), 1);
        expect(inventory.stockOf(const ProductId('bread')), 0);

        // The user discards the second line and the last pass adds the rest.
        review.items[1].keep = false;
        final second = await intake.applyKept(review);
        expect(second!.pass.itemIndexes, {2});
        expect(review.isComplete, true);
        expect(inventory.stockOf(const ProductId('bread')), 0);
        expect(inventory.stockOf(const ProductId('cheese')), 3);
        expect(review.passes, hasLength(2));
      },
    );

    test(
      'discarding every line finishes the review without an apply',
      () async {
        final inventory = FakeInventoryApi();
        final intake = SessionIntakeApi(inventory);
        final review = await intake.review(
          cameraSubmit(items: [IntakeItem(product: milk, quantity: 1)]),
        );

        review.items.single.keep = false;
        expect(await intake.applyKept(review), isNull);
        expect(review.isComplete, true);
        expect(inventory.appliedCommands, isEmpty);
      },
    );

    test('items of one product merge into a single stock line', () async {
      final inventory = FakeInventoryApi();
      final intake = SessionIntakeApi(inventory);
      final review = await intake.review(
        cameraSubmit(
          items: [
            IntakeItem(product: milk, quantity: 2),
            IntakeItem(product: milk, quantity: 3),
          ],
        ),
      );

      final applied = await intake.applyKept(review);
      expect(inventory.appliedCommands.single.lines, hasLength(1));
      expect(inventory.appliedCommands.single.lines.single.quantity, 5);
      expect(applied!.pass.itemIndexes, {0, 1});
    });

    test(
      'caps each pass at 100 distinct products and leaves excess items pending',
      () async {
        final inventory = FakeInventoryApi();
        final intake = SessionIntakeApi(inventory);
        final items = [
          for (var i = 0; i < 101; i++)
            IntakeItem(
              product: ProductSnapshot(
                productId: ProductId('prod-$i'),
                name: 'Product $i',
              ),
              quantity: 1,
            ),
        ];
        final review = await intake.review(cameraSubmit(items: items));

        final first = await intake.applyKept(review);
        expect(first, isNotNull);
        expect(inventory.appliedCommands.single.lines, hasLength(100));
        expect(first!.pass.itemIndexes, hasLength(100));
        expect(review.isPart, true);
        expect(
          review.pending.single.product.productId,
          const ProductId('prod-100'),
        );
        expect(inventory.stockOf(const ProductId('prod-99')), 1);
        expect(inventory.stockOf(const ProductId('prod-100')), 0);

        final second = await intake.applyKept(review);
        expect(second, isNotNull);
        expect(inventory.appliedCommands, hasLength(2));
        expect(inventory.appliedCommands.last.lines, hasLength(1));
        expect(second!.pass.itemIndexes, {100});
        expect(review.isComplete, true);
        expect(inventory.stockOf(const ProductId('prod-100')), 1);
      },
    );
  });
}
