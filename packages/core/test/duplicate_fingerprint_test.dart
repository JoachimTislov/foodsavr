import 'package:core/core.dart';
import 'package:test/test.dart';

PurchaseFingerprint receipt(
  List<String> names, {
  String storeChain = 'Rema 1000',
  int? totalCents,
  DateTime? purchasedAt,
  String? sourceId,
  String? externalTransactionId,
  List<double> prices = const [],
}) {
  final at = purchasedAt ?? DateTime.utc(2026, 12, 10, 16, 45);
  return PurchaseFingerprint.fromLineItems(
    items: [
      for (var i = 0; i < names.length; i++)
        LineItem(
          id: 'l$i',
          rawName: names[i],
          quantity: 1,
          source: IngestionSource.receipt,
          price: i < prices.length ? prices[i] : null,
          purchasedAt: at,
        ),
    ],
    storeChain: storeChain,
    totalCents: totalCents,
    purchasedAt: at,
    sourceId: sourceId,
    externalTransactionId: externalTransactionId,
  );
}

const basket = [
  'TINE HELMELK',
  'GJESTAL BRØD',
  'FREIA MELK SJOKOLADE',
  'GILDE PØLSE',
  'ODDANESE OST',
];

void main() {
  final matcher = DuplicateMatcher();

  group('PurchaseFingerprint.fromLineItems', () {
    test('normalizes the chain, the day, the items, and the total', () {
      final fp = PurchaseFingerprint.fromLineItems(
        items: [
          LineItem(
            id: 'a',
            rawName: '2 STK TINE HELMELK',
            quantity: 2,
            price: 12.95,
            purchasedAt: DateTime.utc(2026, 12, 10, 16, 45),
          ),
          LineItem(id: 'b', rawName: 'GJESTAL   BRØD!!', price: 39),
        ],
        storeChain: 'Rema   1000',
      );

      expect(fp.storeChain, 'rema 1000');
      expect(fp.purchasedDay, '2026-12-10');
      expect(fp.itemCount, 2);
      expect(fp.itemTokens, {'tine helmelk': 2.0, 'gjestal brød': 1.0});
      // 2 x 12.95 + 39.00 = 64.90 -> 6490 cents -> bucketed to 6500.
      expect(fp.totalCents, 6500);
      expect(fp.hasExternalKey, isFalse);
    });

    test('keeps the total unknown when any line has no price', () {
      final fp = PurchaseFingerprint.fromLineItems(
        items: [
          LineItem(id: 'a', rawName: 'MELK', price: 20),
          LineItem(id: 'b', rawName: 'BRØD'),
        ],
        totalCents: 4000,
      );

      expect(fp.totalCents, 4000);
      expect(
        PurchaseFingerprint.fromLineItems(
          items: [LineItem(id: 'a', rawName: 'MELK', price: 20)],
        ).totalCents,
        2000,
      );
      expect(
        PurchaseFingerprint.fromLineItems(
          items: [LineItem(id: 'a', rawName: 'MELK')],
        ).totalCents,
        isNull,
      );
    });

    test('JSON round-trips without losing a field', () {
      final fp = receipt(
        basket,
        totalCents: 24900,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
      );

      final restored = PurchaseFingerprint.fromJson(fp.toJson());

      expect(restored, fp);
      expect(restored.hasExternalKey, isTrue);
    });
  });

  group('DuplicateMatcher.match', () {
    test('a noisy OCR rescan is a possible duplicate', () {
      final original = receipt(basket, totalCents: 24900);
      final rescan = receipt(
        [
          'TINE HELME1K', // one misread character
          'GJESTAL BR0D', // one misread character
          'FREIA MELK SJOKOLADE',
          'GILDE PØLSE', // the cheese line was dropped
        ],
        totalCents: 25000, // the total was OCR'd a little off
      );

      final match = matcher.match(rescan, original);

      expect(match.kind, DuplicateMatchKind.possibleDuplicate);
      expect(match.similarity, greaterThanOrEqualTo(0.65));
      expect(match.similarity, lessThanOrEqualTo(1));
      expect(match.reason, 'same-day purchase with similar items');
    });

    test('an extra OCR line still matches', () {
      final original = receipt(basket, totalCents: 24900);
      final rescan = receipt(
        [...basket, 'PANT 2,50'], // the deposit line the first pass missed
        totalCents: 24900,
      );

      expect(
        matcher.match(rescan, original).kind,
        DuplicateMatchKind.possibleDuplicate,
      );
    });

    test('the same basket bought another week stays unique', () {
      final monday = receipt(basket, totalCents: 24900);
      final nextWeek = receipt(
        basket,
        totalCents: 24900,
        purchasedAt: DateTime.utc(2026, 12, 17, 16, 45),
      );

      final match = matcher.match(nextWeek, monday);

      expect(match.kind, DuplicateMatchKind.unique);
      expect(match.reason, 'purchase days differ');
    });

    test('a different total on the same day stays unique', () {
      final original = receipt(basket, totalCents: 24900);
      final bigger = receipt(basket, totalCents: 60000);

      expect(matcher.match(bigger, original).kind, DuplicateMatchKind.unique);
    });

    test('a different store on the same day stays unique', () {
      final original = receipt(basket, totalCents: 24900);
      final elsewhere = receipt(
        basket,
        storeChain: 'Coop Extra',
        totalCents: 24900,
      );

      expect(
        matcher.match(elsewhere, original).kind,
        DuplicateMatchKind.unique,
      );
    });

    test('a loyalty re-pull of the same transaction is confirmed', () {
      final first = receipt(
        basket,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
        purchasedAt: DateTime.utc(2026, 12, 10),
      );
      final rePull = receipt(
        ['TINE HELMELK', 'GILDE PØLSE'], // even a partial re-listing
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
        purchasedAt: DateTime.utc(2026, 12, 12),
      );

      final match = matcher.match(rePull, first);

      expect(match.kind, DuplicateMatchKind.confirmedDuplicate);
      expect(match.similarity, 1);
      expect(match.reason, 'same source transaction key');
    });

    test('a loyalty transaction with another id stays unique', () {
      final first = receipt(
        basket,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
      );
      final second = receipt(
        basket,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-456',
      );

      final match = matcher.match(second, first);

      expect(match.kind, DuplicateMatchKind.unique);
      expect(match.reason, 'different source transaction keys');
    });

    test('a misread date still matches one day off behind a strong match', () {
      final original = receipt(basket, totalCents: 24900);
      final misreadDate = receipt(
        basket,
        totalCents: 24900,
        purchasedAt: DateTime.utc(2026, 12, 11, 16, 45),
      );

      expect(
        matcher.match(misreadDate, original).kind,
        DuplicateMatchKind.possibleDuplicate,
      );
    });

    test('one day off without a store chain stays unique', () {
      final original = receipt(basket, storeChain: '', totalCents: 24900);
      final nextDay = receipt(
        basket,
        storeChain: '',
        totalCents: 24900,
        purchasedAt: DateTime.utc(2026, 12, 11, 16, 45),
      );

      expect(matcher.match(nextDay, original).kind, DuplicateMatchKind.unique);
    });

    test('two days off stays unique even behind a strong match', () {
      final original = receipt(basket, totalCents: 24900);
      final later = receipt(
        basket,
        totalCents: 24900,
        purchasedAt: DateTime.utc(2026, 12, 12, 16, 45),
      );

      expect(matcher.match(later, original).kind, DuplicateMatchKind.unique);
    });

    test('a fingerprint without items never soft-matches', () {
      final empty = receipt(const [], totalCents: 24900);
      final full = receipt(basket, totalCents: 24900);

      expect(matcher.match(empty, empty).kind, DuplicateMatchKind.unique);
      expect(matcher.match(empty, full).kind, DuplicateMatchKind.unique);
      expect(matcher.match(full, empty).kind, DuplicateMatchKind.unique);
    });

    test('missing optional fields stay permissive on the soft tier', () {
      // No store, no prices (so no total), no purchase date: the items
      // alone carry the decision.
      final bare = PurchaseFingerprint.fromLineItems(
        items: [
          LineItem(id: 'a', rawName: 'TINE HELMELK'),
          LineItem(id: 'b', rawName: 'GJESTAL BRØD'),
        ],
      );
      final bareRescan = PurchaseFingerprint.fromLineItems(
        items: [
          LineItem(id: 'a', rawName: 'TINE HELME1K'),
          LineItem(id: 'b', rawName: 'GJESTAL BRØD'),
        ],
      );

      final match = matcher.match(bareRescan, bare);

      expect(match.kind, DuplicateMatchKind.possibleDuplicate);
      expect(match.similarity, greaterThan(0.65));
    });

    test('a camera rescan of a registered loyalty purchase only warns', () {
      final loyalty = receipt(
        basket,
        totalCents: 24900,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
      );
      final cameraRescan = receipt(basket, totalCents: 25000);

      // The camera candidate carries no transaction key, so the hard tier
      // cannot fire: the worst case is a confirmation prompt.
      expect(
        matcher.match(cameraRescan, loyalty).kind,
        DuplicateMatchKind.possibleDuplicate,
      );
    });
  });

  group('DuplicateMatcher.assess', () {
    test('returns unique against no or only dissimilar priors', () {
      final candidate = receipt(basket, totalCents: 24900);

      final none = matcher.assess(candidate, const []);
      expect(none.match.kind, DuplicateMatchKind.unique);
      expect(none.matchedPrior, isNull);

      final elsewhere = matcher.assess(candidate, [
        receipt(basket, storeChain: 'Coop Extra', totalCents: 24900),
      ]);
      expect(elsewhere.isDuplicate, isFalse);
    });

    test('keeps the strongest verdict and its prior', () {
      final candidate = receipt(
        basket,
        totalCents: 24900,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
      );
      final confirmed = receipt(
        basket,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
      );
      final similar = receipt([
        'TINE HELME1K',
        'GJESTAL BRØD',
        'FREIA MELK SJOKOLADE',
      ], totalCents: 24000);

      final assessment = matcher.assess(candidate, [similar, confirmed]);

      expect(assessment.match.kind, DuplicateMatchKind.confirmedDuplicate);
      expect(assessment.matchedPrior, same(confirmed));
    });

    test('prefers the more similar possible duplicate', () {
      final candidate = receipt(basket, totalCents: 24900);
      final weaker = receipt([
        'TINE HELME1K',
        'GJESTAL BR0D',
        ...basket.sublist(2),
      ], totalCents: 24900);
      final stronger = receipt([
        ...basket.sublist(0, 4),
        'ODDANESE 0ST',
      ], totalCents: 24900);

      final assessment = matcher.assess(candidate, [weaker, stronger]);

      expect(assessment.match.kind, DuplicateMatchKind.possibleDuplicate);
      expect(assessment.matchedPrior, same(stronger));
      expect(assessment.match.similarity, greaterThan(0.65));
    });

    test(
      'matches a +-1 day strong rescan across a spring-forward DST boundary',
      () {
        // 2026-03-29 -> 2026-03-30 spans Europe/Oslo spring-forward (23h local day).
        final prior = receipt(
          basket,
          purchasedAt: DateTime.utc(2026, 3, 29, 12),
          totalCents: 24900,
        );
        final candidate = receipt(
          basket,
          purchasedAt: DateTime.utc(2026, 3, 30, 12),
          totalCents: 24900,
        );

        final assessment = matcher.assess(candidate, [prior]);
        expect(assessment.match.kind, DuplicateMatchKind.possibleDuplicate);
        expect(assessment.matchedPrior, same(prior));
      },
    );

    test(
      'reserves exact matches before fuzzy allocation regardless of token order',
      () {
        final prior = PurchaseFingerprint(
          itemCount: 2,
          storeChain: 'rema 1000',
          purchasedDay: '2026-12-10',
          totalCents: 10000,
          itemTokens: const {'tine helmelk': 2},
        );
        final noisyFirst = PurchaseFingerprint(
          itemCount: 3,
          storeChain: 'rema 1000',
          purchasedDay: '2026-12-10',
          totalCents: 10000,
          itemTokens: const {'tine helme1k': 1, 'tine helmelk': 2},
        );
        final exactFirst = PurchaseFingerprint(
          itemCount: 3,
          storeChain: 'rema 1000',
          purchasedDay: '2026-12-10',
          totalCents: 10000,
          itemTokens: const {'tine helmelk': 2, 'tine helme1k': 1},
        );

        final simNoisyFirst = matcher.itemSimilarity(noisyFirst, prior);
        final simExactFirst = matcher.itemSimilarity(exactFirst, prior);
        expect(simNoisyFirst, closeTo(2 / 3, 1e-9));
        expect(simExactFirst, closeTo(2 / 3, 1e-9));
        expect(
          matcher.assess(noisyFirst, [prior]).match.kind,
          DuplicateMatchKind.possibleDuplicate,
        );
      },
    );

    test(
      'matches unused candidate quantity against additional compatible prior tokens symmetrically',
      () {
        final split = PurchaseFingerprint(
          itemCount: 2,
          storeChain: 'rema 1000',
          purchasedDay: '2026-12-10',
          totalCents: 10000,
          itemTokens: const {'tine helmelk': 1, 'tine helme1k': 1},
        );
        final combined = PurchaseFingerprint(
          itemCount: 2,
          storeChain: 'rema 1000',
          purchasedDay: '2026-12-10',
          totalCents: 10000,
          itemTokens: const {'tine helmelk': 2},
        );

        final forward = matcher.itemSimilarity(combined, split);
        final reverse = matcher.itemSimilarity(split, combined);
        expect(forward, closeTo(reverse, 1e-9));
        expect(forward, greaterThan(0.9));
        expect(
          matcher.assess(combined, [split]).match.kind,
          DuplicateMatchKind.possibleDuplicate,
        );
      },
    );
  });
}
