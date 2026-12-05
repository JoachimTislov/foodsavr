import 'package:foodsavr_core/foodsavr_core.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime(2026, 12, 3);
  const gs = '\u001d';

  test('rejects malformed Digital Links without throwing', () {
    for (final raw in [
      'https://example.com/01/07038010000065/10/%FF',
      'https:///01/07038010000065',
      'https://example.com/01/07038010000065/10',
    ]) {
      expect(Gs1Code.parse(raw), isNull);
    }
  });

  group('Gs1Code.parse element strings', () {
    test('reads GTIN, expiry and a lot terminated by the GS separator', () {
      final code = Gs1Code.parse(
        ']d2010703801000006517271231${'10'}LOT42${gs}15271130',
        now: now,
      )!;

      expect(code.gtin, '07038010000065');
      expect(code.lot, 'LOT42');
      expect(code.expiry, DateTime(2027, 12, 31));
      expect(code.bestBefore, DateTime(2027, 11, 30));
      expect(code.bestExpiry, DateTime(2027, 12, 31));
    });

    test('reads fixed-length identifiers without separators', () {
      final code = Gs1Code.parse('01070380100000651727022815270415', now: now)!;

      expect(code.gtin, '07038010000065');
      expect(code.expiry, DateTime(2027, 2, 28));
      expect(code.bestBefore, DateTime(2027, 4, 15));
      expect(code.bestExpiry, DateTime(2027, 2, 28));
    });

    test('accepts QR and Code 128 symbology identifiers', () {
      expect(
        Gs1Code.parse(']Q3010703801000006517270101', now: now)!.expiry,
        DateTime(2027, 1, 1),
      );
      expect(
        Gs1Code.parse(']C1010703801000006517270101', now: now)!.barcode,
        '7038010000065',
      );
    });

    test('day 00 is the last day of that month', () {
      expect(
        Gs1Code.parse('010703801000006517270400', now: now)!.expiry,
        DateTime(2027, 4, 30),
      );
      expect(
        Gs1Code.parse('010703801000006517270200', now: now)!.expiry,
        DateTime(2027, 2, 28),
      );
      expect(
        Gs1Code.parse('010703801000006517280200', now: now)!.expiry,
        DateTime(2028, 2, 29),
        reason: '2028 is a leap year',
      );
    });

    test('reads the human-readable form with parentheses', () {
      final code = Gs1Code.parse(
        '(01)07038010000065(17)270100(10)A1',
        now: now,
      )!;

      expect(code.lot, 'A1');
      expect(code.expiry, DateTime(2027, 1, 31), reason: 'day 00 is month end');
    });

    test(
      'prefers expiry, then expiry time, then best before, then sell by',
      () {
        expect(
          Gs1Code.parse('010703801000006516270201', now: now)!.bestExpiry,
          DateTime(2027, 2, 1),
        );
        expect(
          Gs1Code.parse(
            '01070380100000651627020115270205',
            now: now,
          )!.bestExpiry,
          DateTime(2027, 2, 5),
          reason: 'best before outranks sell by',
        );
        expect(
          Gs1Code.parse(
            '0107038010000065162702011527020570032702101830',
            now: now,
          )!.bestExpiry,
          DateTime(2027, 2, 10, 18, 30),
          reason: 'expiry time outranks best before',
        );
        expect(
          Gs1Code.parse(
            '01070380100000651727020170032702101830',
            now: now,
          )!.bestExpiry,
          DateTime(2027, 2, 1),
          reason: 'expiry date outranks expiry time',
        );
      },
    );

    test('drops the leading zero of a GTIN-14 for the stored barcode', () {
      final code = Gs1Code.parse('0107038010000065', now: now)!;

      expect(code.barcode, '7038010000065');
    });

    test('applies the sliding century to two-digit years', () {
      final code = Gs1Code.parse('010703801000006517990101', now: now)!;

      expect(code.expiry, DateTime(1999, 1, 1));
    });

    test('a plain EAN-13 is not a GS1 element string', () {
      expect(Gs1Code.parse('7038010000065', now: now), isNull);
    });

    test('a lot without a GS separator swallows what follows it', () {
      final code = Gs1Code.parse('010703801000006510LOT4217270101', now: now)!;

      expect(code.lot, 'LOT4217270101');
      expect(code.expiry, isNull);
    });

    test('rejects a wrong GTIN check digit, bad dates and leftovers', () {
      expect(Gs1Code.parse('0107038010000064', now: now), isNull);
      expect(Gs1Code.parse('010703801000006517271341', now: now), isNull);
      expect(Gs1Code.parse('010703801000006517270000', now: now), isNull);
      expect(Gs1Code.parse('01070380100000651727', now: now), isNull);
      expect(Gs1Code.parse(']d2', now: now), isNull);
      expect(Gs1Code.parse(gs, now: now), isNull);
      expect(Gs1Code.parse('hello', now: now), isNull);
      expect(Gs1Code.parse('', now: now), isNull);
      expect(Gs1Code.parse('   ', now: now), isNull);
    });
  });

  group('Gs1Code.parse Digital Link', () {
    test('reads the GTIN and lot from the path and dates from the query', () {
      final code = Gs1Code.parse(
        'https://id.gs1.org/01/07038010000065/10/ABC?17=270315&15=270301',
        now: now,
      )!;

      expect(code.gtin, '07038010000065');
      expect(code.lot, 'ABC');
      expect(code.expiry, DateTime(2027, 3, 15));
      expect(code.bestBefore, DateTime(2027, 3, 1));
    });

    test('accepts an uppercase URL scheme', () {
      final code = Gs1Code.parse(
        'HTTPS://ID.GS1.ORG/01/07038010000065?17=270315',
        now: now,
      );
      expect(code?.expiry, DateTime(2027, 3, 15));
    });

    test('pads a shorter GTIN and allows a path prefix', () {
      final code = Gs1Code.parse(
        'https://brand.example/products/01/7038010000065?17=270315',
        now: now,
      )!;

      expect(code.gtin, '07038010000065');
      expect(code.barcode, '7038010000065');
    });

    test('a URL without a GTIN is not a GS1 code', () {
      expect(Gs1Code.parse('https://example.com/menu?17=270315'), isNull);
    });

    test('a Digital Link with a bad GTIN or date is rejected', () {
      expect(
        Gs1Code.parse(
          'https://id.gs1.org/01/07038010000064?17=270315',
          now: now,
        ),
        isNull,
      );
      expect(
        Gs1Code.parse(
          'https://id.gs1.org/01/07038010000065?17=271332',
          now: now,
        ),
        isNull,
      );
    });
  });
}
