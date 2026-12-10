import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';

void main() {
  late SessionReceiptLineTracker tracker;

  setUp(() => tracker = SessionReceiptLineTracker());

  test('tracks a line and reports its open units', () {
    tracker.track(
      productId: 'p-1',
      lineName: 'TINE HELMELK',
      units: 2,
      chain: 'Rema 1000',
    );

    expect(
      tracker.entryFor('p-1'),
      const IntakeReceiptLine(
        productId: 'p-1',
        chain: 'Rema 1000',
        lineName: 'TINE HELMELK',
        remainingUnits: 2,
      ),
    );
    expect(tracker.openUnitsFor('p-1'), 2);
  });

  test('an untracked or fully matched product has zero open units', () {
    expect(tracker.openUnitsFor('unknown'), 0);
    tracker.track(productId: 'p-1', lineName: 'Milk', units: 1);
    tracker.consume('p-1', 1);
    expect(tracker.openUnitsFor('p-1'), 0);
    expect(tracker.entryFor('p-1'), isNull);
  });

  test('consume returns the pre-consume entry and decrements the line', () {
    tracker.track(
      productId: 'p-1',
      lineName: 'APL',
      units: 3,
      chain: 'Store A',
    );

    final first = tracker.consume('p-1', 1);

    expect(first?.chain, 'Store A');
    expect(first?.lineName, 'APL');
    expect(first?.remainingUnits, 3);
    expect(tracker.openUnitsFor('p-1'), 2);

    final exhausted = tracker.consume('p-1', 2);

    expect(exhausted?.remainingUnits, 2);
    expect(tracker.entryFor('p-1'), isNull);
    expect(tracker.consume('p-1', 1), isNull);
  });

  test('a later track of the same product replaces its line', () {
    tracker
      ..track(productId: 'p-1', lineName: 'Milk', units: 1)
      ..track(productId: 'p-1', lineName: 'MELK', units: 4);

    expect(tracker.entryFor('p-1')?.lineName, 'MELK');
    expect(tracker.openUnitsFor('p-1'), 4);
  });

  test('restore reopens an exhausted line with its last chain and label', () {
    tracker.track(
      productId: 'p-1',
      lineName: 'APL',
      units: 1,
      chain: 'Store A',
    );
    tracker.consume('p-1', 1);

    tracker.restore('p-1', 1);

    expect(
      tracker.entryFor('p-1'),
      const IntakeReceiptLine(
        productId: 'p-1',
        chain: 'Store A',
        lineName: 'APL',
        remainingUnits: 1,
      ),
    );
  });

  test('restore adds units back onto a still-open line', () {
    tracker.track(productId: 'p-1', lineName: 'Milk', units: 2);
    tracker.consume('p-1', 1);

    tracker.restore('p-1', 1);

    expect(tracker.openUnitsFor('p-1'), 2);
  });

  test('restore ignores unknown products and non-positive units', () {
    tracker.restore('unknown', 1);
    tracker.track(productId: 'p-1', lineName: 'Milk', units: 1);
    tracker.restore('p-1', 0);

    expect(tracker.entryFor('unknown'), isNull);
    expect(tracker.openUnitsFor('p-1'), 1);
  });

  test('clear drops every tracked line', () {
    tracker
      ..track(productId: 'p-1', lineName: 'Milk', units: 1)
      ..track(productId: 'p-2', lineName: 'Bread', units: 2)
      ..clear();

    expect(tracker.entryFor('p-1'), isNull);
    expect(tracker.entryFor('p-2'), isNull);
  });
}
