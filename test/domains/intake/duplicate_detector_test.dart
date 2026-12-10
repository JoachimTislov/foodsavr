import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/intake/api.dart';

const _basket = [
  'TINE HELMELK',
  'GJESTAL BRØD',
  'FREIA MELK SJOKOLADE',
  'GILDE PØLSE',
  'ODDANESE OST',
];

PurchaseFingerprint _receipt(
  List<String> names, {
  String storeChain = 'Rema 1000',
  int? totalCents,
  DateTime? purchasedAt,
  String? sourceId,
  String? externalTransactionId,
}) {
  final at = purchasedAt ?? DateTime.utc(2026, 12, 10, 16, 45);
  return PurchaseFingerprint.fromLineItems(
    items: [
      for (final name in names)
        LineItem(
          id: 'l-$name',
          rawName: name,
          quantity: 1,
          source: IngestionSource.receipt,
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

void main() {
  late SessionDuplicateGuard guard;

  setUp(
    () => guard = SessionDuplicateGuard(const CoreIntakeDuplicateDetector()),
  );

  test('a noisy OCR rescan warns instead of passing silently', () {
    const owner = OwnerId('u1');
    guard.record(owner, _receipt(_basket, totalCents: 24900));

    final check = guard.check(
      owner,
      _receipt([
        'TINE HELME1K', // one misread character
        'GJESTAL BR0D', // one misread character
        'FREIA MELK SJOKOLADE',
        'GILDE PØLSE', // the cheese line was dropped
      ], totalCents: 25000),
    );

    expect(check.verdict, IntakeDuplicateVerdict.possibleDuplicate);
    expect(check.needsConfirmation, isTrue);
    expect(check.similarity, greaterThanOrEqualTo(0.65));
  });

  test('the same basket another week is not a duplicate', () {
    const owner = OwnerId('u1');
    guard.record(owner, _receipt(_basket, totalCents: 24900));

    final check = guard.check(
      owner,
      _receipt(
        _basket,
        totalCents: 24900,
        purchasedAt: DateTime.utc(2026, 12, 17, 16, 45),
      ),
    );

    expect(check.isUnique, isTrue);
  });

  test('a loyalty re-pull of a registered transaction is confirmed', () {
    const owner = OwnerId('u1');
    guard.record(
      owner,
      _receipt(
        _basket,
        totalCents: 24900,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
      ),
    );

    final rePull = guard.check(
      owner,
      _receipt(
        _basket,
        totalCents: 24900,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
      ),
    );
    expect(rePull.isConfirmedDuplicate, isTrue);

    final otherTransaction = guard.check(
      owner,
      _receipt(
        _basket,
        totalCents: 24900,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-456',
      ),
    );
    expect(otherTransaction.isUnique, isTrue);
  });

  test('a camera rescan of a loyalty purchase only warns', () {
    const owner = OwnerId('u1');
    guard.record(
      owner,
      _receipt(
        _basket,
        totalCents: 24900,
        sourceId: 'rema-ae',
        externalTransactionId: 'tx-123',
      ),
    );

    final check = guard.check(
      owner,
      _receipt(_basket, totalCents: 25000), // no transaction key
    );

    expect(check.needsConfirmation, isTrue);
    expect(check.isConfirmedDuplicate, isFalse);
  });

  test('owners are isolated from each other', () {
    const alice = OwnerId('alice');
    const bob = OwnerId('bob');
    final purchase = _receipt(_basket, totalCents: 24900);
    guard.record(alice, purchase);

    expect(guard.check(bob, purchase).isUnique, isTrue);

    guard.record(bob, purchase);
    expect(guard.check(bob, purchase).needsConfirmation, isTrue);
  });

  test('clearOwner drops everything tracked for the owner', () {
    const owner = OwnerId('u1');
    final purchase = _receipt(
      _basket,
      sourceId: 'rema-ae',
      externalTransactionId: 'tx-123',
    );
    guard
      ..record(owner, purchase)
      ..clearOwner(owner);

    expect(guard.check(owner, purchase).isUnique, isTrue);
  });

  test('the recent window is bounded per owner', () {
    const owner = OwnerId('u1');
    final target = _receipt(_basket, totalCents: 24900);
    for (var i = 0; i < SessionDuplicateGuard.capacityPerOwner; i++) {
      guard.record(
        owner,
        _receipt(
          ['OTHER PURCHASE $i'],
          storeChain: 'Coop Extra $i',
          totalCents: 10000 + i,
          purchasedAt: DateTime.utc(2026, 11, 1 + (i % 20)),
        ),
      );
    }

    // Still at capacity: the target itself fits, and the oldest dropped.
    guard.record(owner, target);
    expect(guard.check(owner, target).needsConfirmation, isTrue);

    // Push the target out with capacity fresh entries: it stops matching.
    for (var i = 0; i < SessionDuplicateGuard.capacityPerOwner; i++) {
      guard.record(
        owner,
        _receipt(
          ['FILLER $i'],
          storeChain: 'Coop Extra f$i',
          totalCents: 20000 + i,
          purchasedAt: DateTime.utc(2026, 11, 2),
        ),
      );
    }
    expect(guard.check(owner, target).isUnique, isTrue);
  });

  test('checkAgainst is a pure stateless check over given priors', () {
    const detector = CoreIntakeDuplicateDetector();
    final original = _receipt(_basket, totalCents: 24900);

    expect(detector.checkAgainst(original, const []).isUnique, isTrue);

    final priors = [_receipt(_basket, totalCents: 24900)];
    final check = detector.checkAgainst(
      _receipt(['TINE HELME1K', ..._basket.sublist(1)], totalCents: 25000),
      priors,
    );

    expect(check.needsConfirmation, isTrue);
    // The detector held on to nothing: the same question answers the same
    // twice, and a different caller's guard sees the same priors.
    expect(detector.checkAgainst(original, priors).similarity, 1);
  });
}
