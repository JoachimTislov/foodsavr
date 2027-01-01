import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/expiry_review_queue.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';

void main() {
  test('reviews shortest estimates first, prioritizing defaults on ties', () {
    StockedProduct item(
      String id,
      int day, {
      bool history = false,
      String? category,
    }) => StockedProduct(
      product: Product(
        id: id,
        name: id,
        description: '',
        userId: 'u',
        category: category,
      ),
      expiries: [
        ExpiryEntry(
          quantity: 1,
          estimated: true,
          estimatedFromHistory: history,
          expirationDate: DateTime(2027, 1, day),
        ),
      ],
    );
    final products = [
      item('history', 4, history: true),
      item('default', 4),
      item('first', 2),
      item('cans', 1, category: 'pantry'),
    ];
    expect(expiryReviewQueue(products).map((b) => b.product.id), [
      'first',
      'default',
      'history',
    ]);
    expect(
      expiryReviewQueue(products, includeLongLife: true).first.product.id,
      'cans',
    );
  });

  test('one taxonomy: the same product gets the same category through '
      'ingestion and through the expiry queue', () {
    final pipeline = IngestionPipeline();
    final now = DateTime(2026, 12, 1);
    const longLife = {
      FoodCategory.pantry,
      FoodCategory.frozen,
      FoodCategory.beverages,
    };
    for (final (rawName, metadataCategory, expected) in [
      ('2 STK TINE HELMELK', null, FoodCategory.dairy),
      ('GROVBRØD', null, FoodCategory.bakery),
      ('BRUS', null, FoodCategory.beverages),
      ('Zzyzx', 'pantry', FoodCategory.pantry),
      ('Zzyzx', 'bread', FoodCategory.bakery),
    ]) {
      final evaluated = pipeline.ingest(
        IngestionInput(
          id: rawName,
          rawName: rawName,
          source: IngestionSource.freeText,
          metadata: IngestionMetadata(category: metadataCategory),
        ),
      );
      final draft = pipeline.toProduct(evaluated, userId: 'u1', now: now);
      final stocked = StockedProduct(
        product: draft.product,
        expiries: [
          ExpiryEntry(
            quantity: 1,
            estimated: true,
            expirationDate: now.add(const Duration(days: 3)),
          ),
        ],
      );

      // Path 1 (writer): the field holds the taxonomy key.
      expect(draft.product.category, expected.name, reason: rawName);
      // Path 2 (reader): the queue resolves the same category.
      expect(reviewCategory(stocked), expected, reason: rawName);
      expect(foodCategoryFromKey(draft.product.category), expected);
      // The long-life skip follows that same taxonomy.
      expect(expiryReviewQueue([stocked], includeLongLife: true), hasLength(1));
      expect(
        expiryReviewQueue([stocked]).length,
        longLife.contains(expected) ? 0 : 1,
        reason: rawName,
      );
    }
  });
}
