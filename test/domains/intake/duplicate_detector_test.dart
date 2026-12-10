import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/session_intake_api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';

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

  group('SessionIntakeApi with SessionDuplicateGuard', () {
    List<IntakeItem> intakeItems(List<String> names) => [
      for (final (i, name) in names.indexed)
        IntakeItem(
          product: ProductSnapshot(productId: ProductId('p-$i'), name: name),
          quantity: 1,
        ),
    ];

    test(
      'camera review checks the guard and records only after applyKept',
      () async {
        final inventory = FakeInventoryApi();
        final sessionGuard = SessionDuplicateGuard(
          const CoreIntakeDuplicateDetector(),
        );
        final intake = SessionIntakeApi(
          inventory,
          duplicateGuard: sessionGuard,
        );
        const owner = OwnerId('u1');
        final at = DateTime.utc(2026, 12, 10, 16, 45);

        final first = await intake.review(
          IntakeSubmission.camera(
            ownerId: owner,
            sourceId: 'scan-1',
            items: intakeItems(_basket),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 24900,
          ),
        );
        expect(first.duplicateCheck?.isUnique, isTrue);

        // Unconfirmed review does not record a fingerprint.
        final beforeApply = await intake.review(
          IntakeSubmission.camera(
            ownerId: owner,
            sourceId: 'scan-2',
            items: intakeItems(_basket),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 24900,
          ),
        );
        expect(beforeApply.duplicateCheck?.isUnique, isTrue);

        // Applying records the purchase so a noisy OCR rescan warns.
        await intake.applyKept(first);

        final rescan = await intake.review(
          IntakeSubmission.camera(
            ownerId: owner,
            sourceId: 'scan-3',
            items: intakeItems([
              'TINE HELME1K',
              'GJESTAL BR0D',
              'FREIA MELK SJOKOLADE',
              'GILDE PØLSE',
            ]),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 25000,
          ),
        );
        expect(
          rescan.duplicateCheck?.verdict,
          IntakeDuplicateVerdict.possibleDuplicate,
        );
        expect(rescan.duplicateCheck?.needsConfirmation, isTrue);
      },
    );

    test(
      'external loyalty re-pull flags confirmedDuplicate on review',
      () async {
        final inventory = FakeInventoryApi();
        final sessionGuard = SessionDuplicateGuard(
          const CoreIntakeDuplicateDetector(),
        );
        final intake = SessionIntakeApi(
          inventory,
          duplicateGuard: sessionGuard,
        );
        const owner = OwnerId('u1');
        final at = DateTime.utc(2026, 12, 10, 16, 45);

        final first = await intake.review(
          IntakeSubmission.external(
            ownerId: owner,
            sourceId: 'rema-ae',
            externalId: 'tx-123',
            items: intakeItems(_basket),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 24900,
          ),
        );
        expect(first.duplicateCheck?.isUnique, isTrue);

        await intake.applyKept(first);

        final rePull = await intake.review(
          IntakeSubmission.external(
            ownerId: owner,
            sourceId: 'rema-ae',
            externalId: 'tx-123',
            items: intakeItems(_basket),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 24900,
          ),
        );
        expect(rePull.duplicateCheck?.isConfirmedDuplicate, isTrue);

        final otherTx = await intake.review(
          IntakeSubmission.external(
            ownerId: owner,
            sourceId: 'rema-ae',
            externalId: 'tx-456',
            items: intakeItems(_basket),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 24900,
          ),
        );
        expect(otherTx.duplicateCheck?.isUnique, isTrue);
      },
    );

    test(
      'partial apply records only applied items so rejected items do not false-positive',
      () async {
        final inventory = FakeInventoryApi();
        final sessionGuard = SessionDuplicateGuard(
          const CoreIntakeDuplicateDetector(),
        );
        final intake = SessionIntakeApi(
          inventory,
          duplicateGuard: sessionGuard,
        );
        const owner = OwnerId('u1');
        final at = DateTime.utc(2026, 12, 10, 16, 45);

        final first = await intake.review(
          IntakeSubmission.camera(
            ownerId: owner,
            sourceId: 'scan-partial',
            items: intakeItems(_basket),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 24900,
          ),
        );
        await intake.applyKept(first, only: const {0, 1});

        // Rescanning only the unapplied items is unique.
        final unapplied = await intake.review(
          IntakeSubmission.camera(
            ownerId: owner,
            sourceId: 'scan-rest',
            items: intakeItems(_basket.sublist(2)),
            storeChain: 'Rema 1000',
            purchasedAt: at,
          ),
        );
        expect(unapplied.duplicateCheck?.isUnique, isTrue);

        // Rescanning the actually applied subset flags possibleDuplicate.
        final appliedAgain = await intake.review(
          IntakeSubmission.camera(
            ownerId: owner,
            sourceId: 'scan-applied',
            items: intakeItems(_basket.sublist(0, 2)),
            storeChain: 'Rema 1000',
            purchasedAt: at,
          ),
        );
        expect(appliedAgain.duplicateCheck?.needsConfirmation, isTrue);
      },
    );

    test(
      'reverting a loyalty pass unrecords its external key so re-submitting is unique',
      () async {
        final inventory = FakeInventoryApi();
        final sessionGuard = SessionDuplicateGuard(
          const CoreIntakeDuplicateDetector(),
        );
        final intake = SessionIntakeApi(
          inventory,
          duplicateGuard: sessionGuard,
        );
        const owner = OwnerId('u1');
        final at = DateTime.utc(2026, 12, 10, 16, 45);

        final first = await intake.review(
          IntakeSubmission.external(
            ownerId: owner,
            sourceId: 'rema-ae',
            externalId: 'tx-revert',
            items: intakeItems(_basket),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 24900,
          ),
        );
        final applied = await intake.applyKept(first);
        expect(applied, isNotNull);

        // Before revert: confirmed duplicate.
        final beforeRevert = await intake.review(
          IntakeSubmission.external(
            ownerId: owner,
            sourceId: 'rema-ae',
            externalId: 'tx-revert',
            items: intakeItems(_basket),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 24900,
          ),
        );
        expect(beforeRevert.duplicateCheck?.isConfirmedDuplicate, isTrue);

        // Revert the pass: key and fingerprint are unrecorded.
        final revert = await intake.revertPass(first, applied!.pass);
        expect(revert.reverted, isTrue);

        final afterRevert = await intake.review(
          IntakeSubmission.external(
            ownerId: owner,
            sourceId: 'rema-ae',
            externalId: 'tx-revert',
            items: intakeItems(_basket),
            storeChain: 'Rema 1000',
            purchasedAt: at,
            totalCents: 24900,
          ),
        );
        expect(afterRevert.duplicateCheck?.isUnique, isTrue);
      },
    );

    test(
      'derives purchase total from IntakeItem.price so different totals stay unique',
      () async {
        final inventory = FakeInventoryApi();
        final sessionGuard = SessionDuplicateGuard(
          const CoreIntakeDuplicateDetector(),
        );
        final intake = SessionIntakeApi(
          inventory,
          duplicateGuard: sessionGuard,
        );
        const owner = OwnerId('u1');
        final at = DateTime.utc(2026, 12, 10, 16, 45);

        List<IntakeItem> priced(double unitPrice) => [
          for (final (i, name) in _basket.indexed)
            IntakeItem(
              product: ProductSnapshot(
                productId: ProductId('p-$i'),
                name: name,
              ),
              quantity: 1,
              price: unitPrice,
            ),
        ];

        final first = await intake.review(
          IntakeSubmission.camera(
            ownerId: owner,
            sourceId: 'scan-cheap',
            items: priced(20),
            storeChain: 'Rema 1000',
            purchasedAt: at,
          ),
        );
        await intake.applyKept(first);

        // Same basket, same store and day, but wildly different derived total.
        final differentTotal = await intake.review(
          IntakeSubmission.camera(
            ownerId: owner,
            sourceId: 'scan-expensive',
            items: priced(80),
            storeChain: 'Rema 1000',
            purchasedAt: at,
          ),
        );
        expect(differentTotal.duplicateCheck?.isUnique, isTrue);
      },
    );
  });
}
