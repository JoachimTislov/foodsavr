import 'package:foodsavr_core/src/line_item.dart';
import 'package:foodsavr_core/src/normalizer.dart';
import 'package:test/test.dart';

void main() {
  final n = Normalizer();

  group('Normalizer.normalize', () {
    test('folds case and collapses whitespace', () {
      final r = n.normalize('  Ice   Cream!!  ');
      expect(r.name, 'ice cream');
      expect(r.quantity, 1);
      expect(r.unit, LineItemUnit.piece);
    });

    test('extracts liter quantity prefix', () {
      final r = n.normalize('1l milk');
      expect(r.name, 'milk');
      expect(r.quantity, 1);
      expect(r.unit, LineItemUnit.liter);
    });

    test('extracts unit regardless of case and spacing', () {
      final r = n.normalize('MELK 1 L');
      expect(r.name, 'melk');
      expect(r.quantity, 1);
      expect(r.unit, LineItemUnit.liter);
    });

    test('extracts Norwegian piece tokens', () {
      final r = n.normalize('2 STK TINE MELK');
      expect(r.name, 'tine melk');
      expect(r.quantity, 2);
      expect(r.unit, LineItemUnit.piece);
    });

    test('extracts decimal quantity with comma', () {
      final r = n.normalize('0,5 KG KJØTTDEIG');
      expect(r.name, 'kjøttdeig');
      expect(r.quantity, 0.5);
      expect(r.unit, LineItemUnit.kilogram);
    });

    test('strips promotional noise tokens', () {
      final r = n.normalize('MELK TILBUD');
      expect(r.name, 'melk');
    });

    test('a bare leading number is part of the name, not a count', () {
      for (final raw in ['7 UP', '2 Grandiosa']) {
        final r = n.normalize(raw);
        expect(r.name, raw.toLowerCase(), reason: raw);
        expect(r.quantity, 1, reason: raw);
        expect(r.unit, LineItemUnit.piece, reason: raw);
      }
    });

    test('extracts explicit multiplier counts', () {
      for (final raw in ['2x TINE MELK', '2 X TINE MELK', 'TINE MELK x2']) {
        final r = n.normalize(raw);
        expect(r.name, 'tine melk', reason: raw);
        expect(r.quantity, 2, reason: raw);
        expect(r.unit, LineItemUnit.piece, reason: raw);
      }
    });

    test('a multiplier needs a separate token', () {
      final r = n.normalize('2XL BURGER');
      expect(r.name, '2xl burger');
      expect(r.quantity, 1);
    });
    test('quantity-only input keeps a usable name', () {
      final r = n.normalize('500g');
      expect(r.name, '500g');
    });
    test('keeps unicode letters like æøå', () {
      final r = n.normalize('RØMMERØRE');
      expect(r.name, 'rømmerøre');
    });
  });
}
