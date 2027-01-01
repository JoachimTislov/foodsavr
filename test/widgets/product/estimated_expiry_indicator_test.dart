import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/registration_draft.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/widgets/dashboard/expiring_item_card.dart';
import 'package:foodsavr/widgets/product/estimated_expiry_indicator.dart';
import 'package:foodsavr/widgets/product/expiries_section.dart';
import 'package:foodsavr/widgets/product/product_details_card.dart';

import '../../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);

  const baseProduct = Product(
    id: 'p1',
    name: 'Milk',
    description: '',
    userId: 'u1',
  );

  group('StockedProduct.soonestExpirationIsEstimated', () {
    test('returns false when undated or confirmed soonest batch exists', () {
      const undated = StockedProduct(product: baseProduct);
      expect(undated.soonestExpirationIsEstimated, isFalse);

      final soonest = DateTime(2027, 1, 10);
      final confirmedSoonest = StockedProduct(
        product: baseProduct,
        expiries: [
          ExpiryEntry(expirationDate: soonest, quantity: 1, estimated: false),
          ExpiryEntry(
            expirationDate: DateTime(2027, 1, 20),
            quantity: 1,
            estimated: true,
          ),
        ],
      );
      expect(confirmedSoonest.soonestExpirationIsEstimated, isFalse);

      final tiedWithConfirmed = StockedProduct(
        product: baseProduct,
        expiries: [
          ExpiryEntry(expirationDate: soonest, quantity: 1, estimated: true),
          ExpiryEntry(expirationDate: soonest, quantity: 1, estimated: false),
        ],
      );
      expect(tiedWithConfirmed.soonestExpirationIsEstimated, isFalse);
    });

    test('returns true when soonest batch is solely estimated', () {
      final soonestEstimated = StockedProduct(
        product: baseProduct,
        expiries: [
          ExpiryEntry(
            expirationDate: DateTime(2027, 1, 10),
            quantity: 1,
            estimated: true,
          ),
          ExpiryEntry(
            expirationDate: DateTime(2027, 1, 20),
            quantity: 1,
            estimated: false,
          ),
        ],
      );
      expect(soonestEstimated.soonestExpirationIsEstimated, isTrue);
    });
  });

  group('EstimatedExpiryIndicator surfaces (#681)', () {
    testWidgets(
      'ProductDetailsCard renders icon cue for estimated batches without prefix and removes it on confirm',
      (tester) async {
        final date = DateTime.now().add(const Duration(days: 5));
        final estimated = StockedProduct(
          product: baseProduct,
          expiries: [
            ExpiryEntry(expirationDate: date, quantity: 1, estimated: true),
          ],
        );
        await pumpLocalized(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: ProductDetailsCard(product: estimated),
            ),
          ),
        );

        // Shown beside soonest expiration and beside the estimated batch row.
        expect(find.byType(EstimatedExpiryIndicator), findsNWidgets(2));
        expect(find.textContaining('Estimated:'), findsNothing);
        final tooltip = tester.widget<Tooltip>(find.byType(Tooltip).first);
        expect(tooltip.message, 'Estimated date — confirm when checked');

        // Confirming the date hides the cue completely.
        final confirmed = StockedProduct(
          product: baseProduct,
          expiries: [
            ExpiryEntry(expirationDate: date, quantity: 1, estimated: false),
          ],
        );
        await pumpLocalized(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              child: ProductDetailsCard(product: confirmed),
            ),
          ),
        );
        expect(find.byType(EstimatedExpiryIndicator), findsNothing);
      },
    );

    testWidgets(
      'ExpiringItemCard shows cue only when soonest date is estimated',
      (tester) async {
        final soon = DateTime.now().add(const Duration(days: 2));
        final estimated = StockedProduct(
          product: baseProduct,
          expiries: [
            ExpiryEntry(expirationDate: soon, quantity: 1, estimated: true),
          ],
        );
        await pumpLocalized(
          tester,
          Scaffold(
            body: ExpiringItemCard(product: estimated, onTap: () {}),
          ),
        );
        expect(find.byType(EstimatedExpiryIndicator), findsOneWidget);

        final confirmed = StockedProduct(
          product: baseProduct,
          expiries: [
            ExpiryEntry(expirationDate: soon, quantity: 1, estimated: false),
          ],
        );
        await pumpLocalized(
          tester,
          Scaffold(
            body: ExpiringItemCard(product: confirmed, onTap: () {}),
          ),
        );
        expect(find.byType(EstimatedExpiryIndicator), findsNothing);
      },
    );

    testWidgets('ExpiriesSection marks only estimated draft batches', (
      tester,
    ) async {
      await pumpLocalized(
        tester,
        Scaffold(
          body: ExpiriesSection(
            batches: [
              DraftBatch(
                expiryDate: DateTime(2027, 2, 1),
                quantity: 1,
                estimated: true,
              ),
              DraftBatch(
                expiryDate: DateTime(2027, 2, 10),
                quantity: 2,
                estimated: false,
              ),
            ],
            onAdd: () {},
            onRemove: (_) {},
          ),
        ),
      );
      expect(find.byType(EstimatedExpiryIndicator), findsOneWidget);
    });
  });
}
