import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/loyalty_cards/utils/ean13_encoder.dart';

void main() {
  group('EAN-13 validation & check digit', () {
    test('validates known good EAN-13 barcodes', () {
      expect(isValidEan13('4006381333931'), isTrue);
      expect(isValidEan13('7038010000010'), isTrue);
      expect(isValidEan13('5901234123457'), isTrue);
      expect(isValidEan13('0012345678905'), isTrue);
    });

    test('rejects wrong check digits, wrong lengths, and non-digits', () {
      expect(isValidEan13('7038010000018'), isFalse);
      expect(isValidEan13('4006381333932'), isFalse);
      expect(isValidEan13('400638133393'), isFalse);
      expect(isValidEan13('40063813339310'), isFalse);
      expect(isValidEan13('400638133393a'), isFalse);
      expect(isValidEan13(''), isFalse);
    });

    test('computes Modulo-10 check digit and validates 12-digit prefix', () {
      expect(computeEan13CheckDigit('400638133393'), 1);
      expect(computeEan13CheckDigit('703801000001'), 0);
      expect(computeEan13CheckDigit('590123412345'), 7);

      expect(() => computeEan13CheckDigit('40063813339'), throwsArgumentError);
      expect(
        () => computeEan13CheckDigit('4006381333931'),
        throwsArgumentError,
      );
      expect(() => computeEan13CheckDigit('40063813339a'), throwsArgumentError);
    });
  });

  group('EAN-13 ISO/IEC 15420 module encoding', () {
    test('produces 95 bar modules, guards, and quiet zones', () {
      final encoding = encodeEan13('4006381333931');

      expect(encoding.digits, '4006381333931');
      expect(encoding.modules, hasLength(95));
      expect(encoding.leftQuietModules, 11);
      expect(encoding.rightQuietModules, 7);
      expect(encoding.totalModules, 113);
      expect(encoding.guardIndices, {0, 2, 46, 48, 92, 94});

      // Start guard: 101
      expect(encoding.modules.sublist(0, 3), [true, false, true]);
      // Center guard: 01010
      expect(encoding.modules.sublist(45, 50), [
        false,
        true,
        false,
        true,
        false,
      ]);
      // End guard: 101
      expect(encoding.modules.sublist(92, 95), [true, false, true]);

      // Exact ISO/IEC 15420 bar string for 4006381333931 (first digit 4 => LGLLGG).
      const expected =
          '101' // start
          '0001101' // 0 L
          '0100111' // 0 G
          '0101111' // 6 L
          '0111101' // 3 L
          '0001001' // 8 G
          '0110011' // 1 G
          '01010' // center
          '1000010' // 3 R
          '1000010' // 3 R
          '1000010' // 3 R
          '1110100' // 9 R
          '1000010' // 3 R
          '1100110' // 1 R
          '101'; // end
      final actual = encoding.modules.map((b) => b ? '1' : '0').join();
      expect(actual, expected);
    });

    test('throws ArgumentError for invalid EAN-13 input', () {
      expect(() => encodeEan13('7038010000018'), throwsArgumentError);
      expect(() => encodeEan13('not-a-barcode'), throwsArgumentError);
    });
  });
}
